-- 0175 ID-8b: a merge links two records (owner, 1 December 2026: "link with
-- Ola's condition"). The planned contract's "ID-8: Merge an unknown or
-- duplicate record into the real one, with a 30-day undo", routes 4 and 7;
-- Rahman's design note on hid-system#258 (1 December 2026, "ID-8b"). Written on
-- ID-8a (now 0174, #352) merged with Release G (0001-0154), as provisional
-- 0208; numbered 0173 for release J (#258, 4 Dec). Re-cut at 0173
-- after Ola's review (#361, 7 Dec) and the owner's answer ("merge-undo list
-- yes"): undo reports what changed on both records while the link stood
-- (L6), approve lists the source's own orders still in work (L6), and the
-- order notices name the kept record (L10). Renumbered 0175 on 17-18
-- December 2026 (#258) after lane D's 0165-0169, the Outreach health checks'
-- 0170-0171, #430's 0172 (the admin dashboard counts), SX-6's 0173 and
-- ID-8a's 0174, before CHW-1's 0176. The renumber rewrote the number in the
-- file name, this header, the other comments outside the function bodies,
-- the refusal and notice texts ("0175: ...") and the comments on the index,
-- the policies and the functions (" 0175 (ID-8b, Q9)" in the notice list's
-- and Seen's). The dollar-quote tags carry no number, and the file writes
-- no audit row of its own. The function bodies were not touched: seven
-- bodies this file replaces (the consent gate, identity.list_unknown_patients,
-- identify_unknown_patient, decide_unknown_patient, patient_self_access_log
-- and the two own-work tests) carry comments "-- 0173 (ID-8b): ..." written
-- under the old number. They are body text, which this file's post-checks
-- and other suites pin by md5 (and the order-notices suite finds the gate's
-- by that text), so they keep 0173 and every md5 stayed; the file's sha256
-- changed. The declaration in
-- config/production-schema-compatibility.json stays unsigned until the owner
-- signs this file under this number.
--
-- Nothing moves: rows stay on the record they were written on (the source),
-- and 0174's identity.patient_merges row, status 'merged', links the source to
-- the kept record (the target); undo sets it to 'undone'. 0174 reserved every
-- column this needs, so there is no ALTER TABLE. The owner's answers are
-- built: the gate maps read_records, and write_records only inside a named
-- correction (Q1: the kept record's chart may correct the source's existing
-- rows; ehr-api allows the five named state changes only, marks each with
-- app.merged_record_correction, and every create names the chart patient);
-- approve refuses a source still in care and closes nothing (Q4); the source's pending
-- access requests become 'expired' (Q5); any approver at the facility may
-- undo, with a typed reason (Q6); the portal shows no linked rows (Q3:
-- ehr.patient_self_context is unchanged); order routes do not follow the link
-- (Q7: no route function changes); the facility's own lab and pharmacy keep
-- working on their existing items for the merged record, under both records'
-- deny directives, and nothing new is made on it as the services behave (Q10
-- A, L9). Notices (Q9: they name the kept record; bills stay on the
-- source): ORD-11's order notices (0168) apply before this file in release
-- J order, and this file builds Q9 for them (L10): the notice list and Seen
-- name the kept record for an order of a live link's source, and mark the
-- row fromMergedRecord. Access to a notice's order follows the gate, as
-- before. A source has no login and never an order route (L2), and 0087's
-- patient inbox skips a patient whose status is not active, so no patient
-- notice is queued for a merged source. Undo reverts nothing (L6): a
-- correction made through the link, and a row written or changed on the
-- kept record while it stood, stay as they are; undo reports them, for a
-- clinician to review.
--
-- What it adds or replaces (nothing else):
-- L1 One live link per source: the partial unique index
--    patient_merges_one_live_link_per_source_ux on identity.patient_merges
--    (source_patient_id) where status = 'merged'.
-- L2 The consent gate, identity.has_active_consent_grant (0104's body, md5
--    732d11892dd4e27e1ff9093ae3b7de5a), replaced in place: the effective
--    patient is the target of a live link whose source is request_patient_id,
--    else request_patient_id. The gate answers only read_records and
--    write_records (0104's first test), and for both the grants, break-glass
--    (read_records only, as 0104) and 0104's records-processing cover use the
--    effective patient; the deny directives of both the effective and the
--    requested patient apply (never wider than either): in the grant branch
--    as one test, in the cover branch as the cover's own test of the target
--    and the same test of the source, read as the cover reads it (purposes
--    records processing or direct care). So a grant on a live source itself,
--    for example one made by a grant maker that read the source as active
--    while approve ran, opens nothing for any action: only the kept record's
--    basis does. write_records on a live source is answered by the kept
--    record's basis only while the transaction's setting
--    app.merged_record_correction equals that source's id as a uuid prints
--    (current_setting('app.merged_record_correction', true) =
--    request_patient_id::text); otherwise false (unset, another patient, or
--    a transaction-local setting made in another transaction).
--    read_records does not read the setting. ehr-api sets it only inside the
--    five named corrections (Q1: stop or hold a medicine, an allergy or a
--    diagnosis entered in error, cancel an open lab request, end the visit),
--    for the row's own patient, with set_config(..., true) only (a jest case
--    pins the statement), so it ends with the transaction (as 0133's
--    app.own_facility_work marks own work). A session-level setting (SET,
--    or set_config(..., false)) would outlive its transaction and stay on a
--    pooled connection, opening that source's writes to later requests on
--    it, so nothing may make one. This is a guard against a write
--    path that was not meant to reach a source (a create, another field or
--    status, a write by another service on the kept record's basis), not a
--    privilege boundary against the runtime itself: any session can set the
--    setting, and then the kept record's write basis decides as before,
--    whatever the row or field. The lookup is inline (one
--    scalar subquery on identity.patient_merges, no new function call), so
--    the set of functions the gate reaches is unchanged (current_setting is
--    pg_catalog's). Everything else is 0104's text. Owner, ACL, SECURITY
--    DEFINER, STABLE, LANGUAGE sql and its search_path (identity, auth,
--    pg_temp) are kept. Every staff read that ends in the gate follows the
--    link, and every staff write inside a correction: ehr.context_allows
--    (0005), 0086's lab and pharmacy wrappers, the imported-records reader,
--    the definer card readers and 0143's my orders. 0086's wrappers OR the
--    gate with the order-route basis (ehr.order_route_access_allows, 0090;
--    ehr.order_route_allows for work items), which reads the route of the
--    row's own patient and never the gate (Q7). A merge source never has an
--    order route: ehr.send_order_route (V12) needs the patient's active app
--    account, 0174 refuses a source with an account (no path clears
--    account_id), and an unknown record refuses a login; so no routed work
--    on a source exists to carry over, and nothing here would change one
--    (the link suite's 5r cases keep this as defence, on route rows its
--    fixture makes). 0133's own-work basis (identity.lab_work_patient_allows,
--    identity.pharmacy_work_patient_allows) is not the gate and does not
--    follow the link: L9 keeps it on the merged record itself, for the
--    facility's own existing items (Q10 A), and applies the kept record's
--    deny directives there too. What it does not open:
--    identity-api's authorize needs an exact active grant row on the
--    requested patient (approve revokes the source's); the patient card
--    needs status 'active'; the
--    facility test in ehr.context_allows stays; identity.own_facility_basis
--    does not call the gate.
-- L3 identity.patient_record_ids(requested_patient_id uuid) returns uuid[]
--    (language sql, STABLE, STRICT, SECURITY DEFINER, search_path pg_catalog,
--    pg_temp, every name qualified; the gate's owner): array[p] || the live
--    sources of p (ordered by merged_at, then source id) when
--    identity.has_active_consent_grant(p, platform.current_actor_subject(),
--    platform.current_membership_id(), platform.current_facility_id(),
--    'read_records', platform.current_purpose_of_use()) is true, else
--    array[p]. The services read patient_id = any(identity.patient_record_ids(
--    $n::uuid)), evaluated once per statement; row-level security still
--    filters every row. EXECUTE to hid_ehr_runtime, hid_lab_runtime,
--    hid_pharmacy_runtime, hid_identity_runtime and hid_schema_test_runtime,
--    each where it exists; nothing to PUBLIC. Its name is not like
--    patient_merge (0174's re-run counts those).
-- L4 0145's unknown-record functions guard a live source: the list
--    (identity.list_unknown_patients) does not list it; identify and decide
--    (identity.identify_unknown_patient, identity.decide_unknown_patient)
--    answer not_found (audit notFoundReason 'merged'), read after their row
--    lock on identity.unknown_patients, which approve and undo take too.
--    decide_unknown_patient is md5-pinned (d14aa8da...) by Emergency's 0163
--    (release I), which applies before this file by its number.
-- L5 Two owner readers, as 0141's ehr.consultation_draft_held: each is owned by
--    its table's owner (whose policy alone reads the forced table), runs as
--    plpgsql (so creating it locks nothing) and may be executed only by this
--    file's functions' owner: identity.record_merge_source_held(patient)
--    (platform.legal_holds, 0096: an unreleased hold whose subject is the
--    patient) and identity.record_merge_target_deletion_pending(patient)
--    (identity.patient_account_deletion_requests, 0096: a request for the
--    patient in awaiting_confirmation or pending, the predicate of
--    patient_account_deletion_open_uq).
-- L6 identity.approve_patient_merge(merge, expected version, key, sha256) and
--    identity.undo_patient_merge(merge, expected version, reason, key,
--    sha256), SECURITY DEFINER, as 0174's refuse and cancel: each needs
--    identity.patient_merge_actor() with identity.registration.approve at the
--    merge's facility (MERGE_DENIED), checks its input (MERGE_INVALID), replays
--    by key (the same SHA-256 answers again, replayed: true and audited;
--    another one, or the key on another request, is 23505
--    IDEMPOTENCY_KEY_REUSED), and answers (merge jsonb, replayed boolean),
--    0174's item; refusals raise through identity.patient_merge_refusal (the
--    DETAIL carries the merge's and both patients' ids) and write nothing.
--    Approve: never the member who asked (MERGE_SECOND_PERSON_REQUIRED, Q127
--    A); 'requested' only (MERGE_ALREADY_DECIDED; a replay of an approve
--    since undone too); the version (40001 VERSION_CONFLICT). Then the locks,
--    in this order: the source's identity.unknown_patients row (FOR UPDATE, if
--    any), 0174's advisory key of the source, both records' allergy keys
--    (hashtext('ehr.allergy:' || id), as ehr-api's check) in UUID order, and
--    last both identity.patients rows in UUID order: the source FOR UPDATE,
--    the target FOR NO KEY UPDATE. FOR UPDATE conflicts with the KEY SHARE a
--    foreign key check takes, so a transaction that has already written a row
--    naming the source (a waiting-list entry, a grant, an access request, a
--    clinical row) commits before approve reads anything below, and one that
--    writes such a row later waits until approve commits; the target's
--    lighter lock leaves the kept record's own writes alone. The order is
--    not deadlock-free. identify and decide take the unknown record first,
--    0174's request takes the source's key before it writes, and every taker
--    of both patients rows (approve, undo) takes them last, in UUID order;
--    but an ehr-api create on the source (an allergy, or a prescription
--    through its allergy check) inserts its ehr.idempotency_keys row, whose
--    foreign key takes KEY SHARE on the patient's row, before it takes the
--    allergy key. Racing approve, it can hold that KEY SHARE and wait for
--    the allergy key while approve holds the key and waits for FOR UPDATE:
--    a deadlock. PostgreSQL cancels one of the two (40P01), and neither is
--    half-written. In practice it cancels approve, which starts waiting
--    first (its check fires first), and identity-api retries it; rarely it
--    cancels the create, which answers an error, and a retry after approve
--    commits is refused on the merged source (it is made on the kept
--    record). Undo takes the same locks, but a merged source's creates are
--    refused before they write. Reversing the order would not help: the
--    prescribing paths take the allergy key and then write rows naming the
--    patient. Known residual (Q4: nothing is closed
--    automatically): a writer that read the source as active before these
--    locks and writes after them (one function call: a check-in, a grant
--    maker, an access request) waits, then writes on the merged source. Its
--    grant opens nothing (L2) and undo revokes it; its access request can
--    never be approved (a source has no login) and undo expires it; its
--    waiting-list entry stays open until the desk closes it. After the locks:
--    the source rule (0174 D2) and the target rule (active, standard,
--    the seals) again (MERGE_SOURCE_NOT_ALLOWED, MERGE_TARGET_NOT_ALLOWED);
--    MERGE_CHAIN (the source is the target of a live link); MERGE_SOURCE_HELD
--    (an unreleased legal hold on the source); MERGE_TARGET_DELETION_PENDING
--    (an open account deletion of the target); MERGE_SOURCE_IN_CARE (Q4), the
--    DETAIL's open naming each of: waiting_list (an open ehr.visit_queue
--    entry, any facility), emergency_department (an ehr.ed_attendances row not
--    closed, when that table exists: 0163), appointments (an ehr.appointments
--    row still 'booked' whose day is today or later, when that table exists:
--    0155; the day is 0155's own, the Lagos date of starts_at, which is its
--    appointment_day and what its check-in compares with today's Lagos date,
--    so a booking that started earlier today and was not checked in counts,
--    and one left booked on an earlier day does not; also today's
--    appointment marked no_show today, which its check-in still takes on the
--    same Lagos day), lab_work (an open
--    (active, on hold) lab request of the source that a facility's own lab
--    has taken in: an own lab.work_items row, no route, for that request;
--    both read through 0145's marker, L8), pharmacy_work (an own prescription
--    send pending, or an own pharmacy item's live undispensed claim, each by
--    its own item: 0133 D6, D14), consultation_draft (a draft not expired,
--    0141). A lab request no lab has taken in is not care in progress: it
--    carries over, and the kept record's chart may cancel it (Q1). (The
--    no-route tests are defence: a source never has an order route, L2.)
--    Nothing open is closed. Own work a facility's lab or pharmacy already
--    holds for the source goes on after approve (Q10 A, L9): a collected
--    sample whose request a clinician completed early (lab_work reads the
--    request's status, so approve passes it) is received, resulted, checked
--    and released as before; a released result is corrected; a dispensing
--    is reversed and a remaining refill dispensed; the items stay in the
--    lab's and pharmacy's work lists. Their rows stay on the source and the
--    kept record's chart reads them through the link.
--    Then, with one clock_timestamp() t: the merge row 'merged' (the decision
--    columns, merged_at t, undo_until t + 30 days, version + 1); the source's
--    identity.patients.status 'merged', row_version + 1; every active grant on
--    the source at any facility (consent, own facility, break-glass) revoked
--    (revoked_at t, revoked_by the approver's account, revoked_reason 'Record
--    merged'); every pending access request of the source 'expired' (Q5).
--    The answer adds grantsClosed and requestsClosed (Q8), and ordersInWork
--    with ordersInWorkCount (S3 of Ola's review): the source's own orders
--    that can still send a notice to the doctor who asked for them, each
--    with that account. They are every own lab item of the source (no
--    route: its result can still be released or corrected) and every own
--    pharmacy claim of the source that is not released (a reversal, or a
--    first fill left by the race below, can still come). Each entry is
--    kind (lab or pharmacy), orderId (the lab request or prescription),
--    workItemId, facilityId and requestedByAccountId: the lab item's
--    requested_by, or the prescription's created_by, whom ORD-11 notifies.
--    Such a doctor's grants on the source end here, so a notice about that
--    order shows access ended until they hold a basis on the kept record:
--    the desk arranges it (Q8) before results come back, and the notice
--    then names the kept record (L10). The items are read under 0145's
--    marker, as the care check reads them (L8). A replay reads them again,
--    as they are then.
--    Undo (any approver at the merge's facility, Q6; a legal hold does not
--    block it): the reason (8-500, trimmed); 'merged' only (MERGE_NOT_MERGED);
--    before undo_until (MERGE_UNDO_EXPIRED); the version; the same locks as
--    approve; then the merge row 'undone' (undone_at, undone_by_*, the reason,
--    the undo key, version + 1) and the source's status back to 'active' when
--    it is 'merged'. Grants ended at merge are not restored. Undo reverts
--    nothing and deletes nothing clinical: a correction made through the
--    link stays on the source's row, and a row written or changed on the
--    kept record while the link stood stays as it is. Undo reports them, for
--    a clinician to review (owner, 7 December 2026: "merge-undo list yes";
--    S1 of Ola's review): the answer's undoReport, read from
--    ehr.record_versions (one version row for every create and update of
--    the five tables below, with who, when, the facility and the state
--    before and after) over the link's life, merged_at to the undo, under
--    0145's marker (L8):
--    correctionsDuringLink, each update of a source row then (the kept
--    record's chart writes a source row only by the five named corrections,
--    Q1), sorted by the change into allergiesEnteredInError,
--    medicinesStoppedOrHeld (a prescription to on_hold or cancelled),
--    diagnosesEnteredInError, labRequestsCancelled and visitsEnded (a visit
--    to completed or cancelled), and any other change in otherChanges;
--    keptRecordChanges, each update of a kept record's row then, its own
--    rows too (a clinician misled by the merged history may have marked the
--    kept patient's own allergy entered in error, or stopped its medicine),
--    sorted the same way; and writtenOnKeptRecord, each row created on the
--    kept record then, as allergies, diagnoses, prescriptions, labRequests
--    and visits. Each entry is the row's id, kind, status (and
--    previousStatus for a change), versionNo, at, byAccountId,
--    byMembershipId and facilityId: ids, kinds, times and who, never a
--    name, a reason or a clinical text. The report
--    also has from, until, counts (each list's length), reviewItems (all
--    entries), listed and complete. An allergy entered in error stays so:
--    0117's guard refuses setting it back, so the clinician records it again
--    if it is real. A replay reads the same window again (version rows never
--    change), so it answers the same report.
--    Before the source is a record of its own
--    again, undo sweeps what the race above can leave: every grant still
--    active on the source is revoked (a grant maker needs status 'active', so
--    any such grant was made while approve ran) and every pending access
--    request of the source expires, as approve does (undone_at, 'Record
--    merged', one close row each); the answer adds grantsClosed and
--    requestsClosed (zero when nothing raced) and the undo report.
--    EXECUTE to hid_identity_runtime alone, where it exists.
-- L7 Audit, in the command's transaction, through 0174's
--    identity.patient_merge_audit (ids, outcome and counts only; never a
--    name, date of birth, phone or Health ID): approve and undo write one row
--    for the source (details record 'source', targetPatientId, ...) and one
--    for the target (record 'target', sourcePatientId), replays included;
--    approve (and undo's sweep) writes one identity.consent-grant.close row
--    per grant revoked and one identity.access-request.close row per request
--    expired (patient the source, cause record-merged, the item's id and
--    facility in details). Approve's source row carries ordersInWork and
--    ordersInWorkCount; undo's source row carries the undo report, and its
--    target row the report's from, until, counts and reviewItems. A details
--    value may not pass 64 kB (audit.events' check), so a row lists at most
--    100 orders, and at most 100 entries of the report in its order
--    (the corrections first, then the kept record's changes, then the rows
--    written on it); the counts are always whole, and the answer lists
--    everything.
--    identity.patient_self_access_log (0138's body, md5
--    5c90ad906fc73ddf25a8eef4d1f19129) is replaced with two more kinds from
--    the target's rows (a replay's row is not counted again):
--    records_merged_in and records_merge_undone (no CHECK holds the kinds;
--    identity-api's ACCESS_LOG_ACTIONS drops a kind it does not know until it
--    lists them).
-- L8 The owner's marker reads of lab.work_items and ehr.record_versions, as
--    0145 D11's of the clinical tables: the policies
--    lab_work_items_cancel_check_read and record_versions_cancel_check_read
--    (for SELECT, to PUBLIC, permissive) open to the table's owner only while
--    ehr.unknown_patient_cancel_scans holds this backend transaction's marker
--    (ehr.unknown_patient_cancel_scan_open(), one scalar subquery per
--    statement); each tests the owner's membership first, so every other
--    reader sees what it saw before (the test is executable by PUBLIC, as
--    0145 left it, which 1 checks). Approve holds the marker only around its
--    lab_work read and its orders in work (which also read ehr.prescriptions
--    through 0145's own marker policy); undo holds it only around its report
--    (L6). 0145's cancel check, the other holder, reads neither table.
--    Row-level security on both is forced and no other policy admits the
--    owner (ehr.record_versions' record_versions_read asks
--    ehr.context_allows for the session, which an approver has no basis
--    for), which is why these reads need them. 0125's snapshot read of
--    ehr.record_versions (D6) is unchanged: it never runs while this
--    backend's transaction holds a marker.
-- L9 0133's two own-work tests, the row's half of each of 0133's
--    staff_own_work_* policies (identity.lab_work_patient_allows, 0133's
--    body md5 ef568a87ef2d6d35004638e12796f969, and
--    identity.pharmacy_work_patient_allows, cfc636db0a3457b5661adde458d4d07a;
--    one text with the kind as a literal), replaced in place from one text
--    again. The owner's decision Q10 A (#258 7328240646): "ID-8b Q10 A:
--    after approve, the facility's own lab and pharmacy keep working on
--    their existing items for the merged record; no new items on it." Two
--    changes to 0133's text:
--    (1) a patient whose status is 'merged' and who is the source of a live
--    link (its identity.patient_merges row 'merged') is accepted exactly
--    where an active patient is; any other status, a merged record with no
--    link, and one with no live link (5s14: only requested, refused and
--    cancelled rows) are not, as in 0133;
--    (2) the deny directives of both records apply, as the gate applies
--    them (L2; the owner accepted that rule): in the deny test a directive
--    on the kept record of a live link whose source is the row's patient
--    counts as one on the row's patient (directive.patient_id in
--    (row_patient_id, that link's target)), whatever the kept record's
--    status. So a deny on the kept record stops the facility's own work on
--    the merged record's items, as it hides the chart's reads of them; a
--    deny on the merged record stops it, as in 0133; after undo (no live
--    link) only the item's own patient's directives count, as in 0133.
--    Every other rule is 0133's text: the session's membership, facility,
--    actor and purpose read again, that membership and its account active,
--    the patient's own work of the kind listed at the row's facility (0133
--    D15), and the rest of the deny test. Both lookups are inline, on
--    identity.patient_merges's live-link index (an EXISTS run only for a
--    patient that is not active; a scalar subquery in the deny test, run
--    for every patient that reaches it), so the functions each reaches are
--    0133's. Their cost is the plan's two more subplans, set up on every
--    call, and the deny test's index probe: as the Lab runtime, with the
--    owner of production, 50,000 calls for an active, listed patient took
--    1.96 s against 0133's 1.75 s (medians of nine, runs interleaved; 1.90 s
--    with (1) alone; a second set 1.89 s against 1.68 s), about 4 us a call,
--    so an estimated 0.4 s on the lab scientist's list at 0133's 4,012
--    items (93,314 calls; not measured here).
--    Owner, ACL, LANGUAGE sql, STABLE, STRICT, SECURITY DEFINER and
--    search_path (pg_catalog, pg_temp) are kept. Undo needs nothing more:
--    the source is active again, with no link.
--    What they open is what 0133 opens for an active patient, item by item:
--    every caller decides a row of an own item that exists (each of the 46
--    staff_own_work_* policies: an own item, no route, or a row of its
--    chain; 0133 D5's read of an own item's source prescription for the
--    dispensing check; 0124's cards; the work lists' bases, states, steps,
--    changes after dispensing and refills; lab.own_work_access_for and
--    pharmacy.own_work_access_for, which lab-api and pharmacy-api ask before
--    Identity). So the lab lists, receives, results, checks, releases and
--    corrects on an item it already holds, and the pharmacy keeps its
--    reversals and remaining refills: approve refuses while an own claim is
--    undispensed or an own send pending (L6), so after approve a first
--    dispensing is reachable only on an item from the race residual below.
--    Another facility gains nothing (its items are listed at its own
--    facility only).
--    Nothing new is made on a merged record as lab-api, pharmacy-api and
--    ehr-api behave, and none of it goes through these tests: an own item
--    is made only under the work items' insert policies (0086's
--    lab.work_item_allows and pharmacy.work_item_allows: the gate's
--    write_records or an order route), and the gate answers a live
--    source's write_records false unless app.merged_record_correction names
--    it (L2). lab-api's intake and pharmacy-api's acceptance ask Identity
--    first, which refuses a merged record even for a member holding the
--    kept record's write grant; none of the three sets the setting around a
--    create (ehr-api sets it only inside the five named corrections, L2). A
--    runtime that sets the setting itself, for the source, and whose member
--    holds a write grant on the kept record could make a new item there: the
--    setting is not a privilege boundary against the runtime (L2). A claim
--    (0133 D14) and a listing (D15) are made only with an item. ehr-api
--    sends to its pharmacy only a prescription it locks naming the chart
--    patient, so from the kept record's chart never a source's, and naming
--    the source it is a write the gate refuses. Called on its own by the
--    EHR runtime (no ehr-api path does), 0133's D7
--    (ehr.send_prescription_to_own_pharmacy) makes no item and no claim on
--    a source for its prescriber holding the kept record's grant (0100's
--    check reads the prescription FOR SHARE as its owner, which needs the
--    write basis the gate refuses), but leaves its send row pending, as it
--    does for any patient the prescriber may read and not write; an owner
--    that bypasses row-level security is not held by those policies (a
--    superuser-owned build's definer functions never are). Known residual
--    (L6's): an intake or an acceptance whose insert passed its policy
--    before approve's locks waits for approve at its foreign key to
--    identity.patients; if it then commits, its item is on the merged
--    record, and the facility works on it like the others.
-- L10 Q9 for ORD-11's order notices (S2 of Ola's review; 0168 applies first
--    in release J order and is required): ehr.list_order_notices (0168's
--    body, md5 77acb39a9641a5cd47d61ec973834afa) and
--    ehr.mark_order_notice_seen (5e2695adee178d8c35e4c608ac295b91) are
--    replaced with 0168's text and three changes. (1) For an order the
--    session may read (0168's test, unchanged: the order's own patient, its
--    facility the session's, and ehr.context_allows on that patient, which
--    follows the link through the gate, L2), the card names the kept record
--    of a live link whose source is the order's patient (identity.patient_merges
--    by its live-link index, L1), else the order's patient as before. (2) Each
--    row answers one more column, from_merged_record: true when the card
--    names a kept record for a source's order. (3) The audit: the list's
--    ehr.order-notice.list row adds viaMerge and recordPatientIds (the sources
--    whose orders were shown under their kept record), and its .list.shown
--    rows name the patients shown, the kept record among them; Seen's
--    ehr.order-notice.seen row names the kept record, with viaMerge and
--    recordPatientId (the order's own patient) in its details. Nothing else:
--    who may read, which rows, the cursor, the summary, mark read and the
--    sweep are 0168's. A result column cannot be added in place, so each is
--    dropped and made again: owner (the gate's, as 0168 made it), its ACL
--    as it was (EXECUTE to the EHR runtime and its login role, through
--    runtime-grants.sql), comment, plpgsql, VOLATILE, SECURITY DEFINER and
--    search_path (pg_catalog, pg_temp) kept, and checked after. An old
--    ehr-api reads the columns it names, so the new column is ignored
--    there; after undo (no live link) both answer exactly as 0168's.
--    The two functions they call, ehr.order_notice_session() and
--    ehr.context_allows, are md5-pinned. Approve's ordersInWork (L6) and the
--    desk's basis on the kept record (Q8) are how a critical result released
--    after approve reaches a doctor who can open it (S3 of Ola's review).
--
-- Locks (measured with pg_locks before commit and compared by the migrations
-- suite), taken first, NOWAIT: SHARE on identity.patient_merges (the new
-- index); ACCESS EXCLUSIVE on lab.work_items and ehr.record_versions (L8:
-- CREATE POLICY takes it; lab staff's reads of their work lists, and every
-- clinical write, which writes a version row, wait for the rest of this
-- transaction); and ACCESS SHARE on the tables the gate's SQL body names,
-- which is parsed when it is replaced (identity.consent_grants, auth.accounts,
-- identity.purpose_of_use_codes, identity.consent_directives,
-- identity.consent_directive_versions, identity.staff_facility_memberships),
-- on the two more that L9's two SQL bodies name, parsed the same way
-- (identity.own_work_patients, identity.patients; their other tables are the
-- gate's, and identity.patient_merges, which the SHARE lock covers), and on
-- identity.unknown_patients, whose %rowtype identify and decide
-- declare: plpgsql's validator builds that type when they are replaced, and
-- the type cache opens the table (in a new backend, as the runner's always
-- is), as 0139 declares auth.admin_command_idempotency. Replacing a function
-- locks none of its callers (the policies and functions that call L9's two
-- name them by oid), so L9 needs nothing stronger. Nothing else: every
-- other plpgsql body is not analysed when created (L10's two included, and
-- dropping a function locks no table), L3's body names only
-- identity.patient_merges, and the preconditions and post-checks read the
-- catalog (policies with pg_get_expr(expression, 0), which opens no table).
-- No other ehr., lab. or pharmacy. table is locked, and no other policy
-- changes. SHARE does not block reads; a write to identity.patient_merges in
-- flight stops the attempt, and so does any session using lab.work_items or
-- ehr.record_versions (a clinical write, or a read of a record's history). A
-- busy table fails the attempt at once, and its subtransaction releases what
-- it took. The attempt is made 50 times, 100 ms apart (about 5 seconds), then
-- 55P03 (nothing applied). When this transaction already holds an earlier
-- migration's locks that stop other sessions' reads or writes (the runner's
-- dry run), one attempt and no sleep: 55P03 at once, nothing applied. Both
-- refusals begin "0175: " and end "run the release again at a quieter time"
-- (#306).
--
-- Release order: 0168 and 0174 first (L10 replaces 0168's list and Seen,
-- and 1 requires them). Three earlier files pin a body L9 replaces in
-- their preconditions (0144, 0148 and 0154 pin 0133's
-- identity.pharmacy_work_patient_allows): they apply before this file by
-- their numbers, so they still find 0133's; any file after this one that
-- pins either own-work test pins L9's. Two later files pin bodies this file
-- replaces:
-- Emergency's 0163 (release I, the ED board) pins decide_unknown_patient and
-- applies before this file by its number; ORD-11's order notices (Ola's lane,
-- #345, 0168 in release J) pins the gate (0104's md5) and applies before this
-- file by its number too. Their suites re-apply their own file in a
-- savepoint and need 0145's decide_unknown_patient body (0163's
-- ed-board-migrations) or 0104's gate (ORD-11's order-notices) put back there
-- first; and the order-notices suite's 18 drops 0168's functions by name and
-- runs 0168 again, which makes 0168's list and Seen as 0168 wrote them. Any
-- later file that pins either of L10's two pins this file's. This file is
-- inert by data: no row is 'merged' until approve runs,
-- so every read answers as before. identity-api keeps approve and undo at 503
-- MERGE_UNAVAILABLE until its setting is on (the note's step 6).
--
-- Old images on this schema: nothing calls the new functions; the gate answers
-- as 0104's while no link exists; an old ehr-api reads the notice columns it
-- names, so L10's new column is not read there.
--
-- Role bootstrap: this file grants its own EXECUTE. A role bootstrap run
-- after it must use the integration's runtime-grants.sql (with this file's
-- block), never an older file alone, which would leave the helper and the two
-- commands without their runtimes' EXECUTE.
--
-- Undo (not in the ledger; a migration only if the owner signs it, and only
-- while no row is 'merged'): restore 0104's gate, 0145's three, 0138's
-- access log and 0133's two own-work bodies; drop L10's list and Seen and
-- make them again from 0168's text, with their owner, comment and EXECUTE
-- to the EHR runtime and its login role; drop the five new functions, the
-- index and the two policies (lab.work_items, ehr.record_versions).
--
-- The whole file is one statement (do $id8b$), so whatever raises in it,
-- however the file is run, applies nothing:
-- 0. The locks (one attempt, made up to 50 times while a table is busy).
-- 1. Preconditions (55000, nothing applied): 0001-0154, 0168 and 0174
--    applied (markers of 0154, 0168, 0174 and of 0096, 0104, 0133, 0135,
--    0138, 0141, 0145, whose objects the functions read); "0175: already
--    applied" when the index, the five functions, the nine replaced bodies
--    and the two policies are all as this file leaves them; "0175: the
--    schema is not in the reviewed state" for any part of them, another
--    identity function named like patient_merge, or an option-A object; the
--    bodies it replaces or calls md5-pinned (0168's two with their owner,
--    attributes and result columns); the policies it reads through (0145's
--    lab-request and prescription marker reads, 0141's drafts owner read,
--    0096's two owner policies) exactly; the tables it reads or writes the
--    owner's, with row-level security as it relies on; the columns, by type;
--    the gate's and the two own-work tests' attributes, and one owner for
--    the seven bodies it replaces.
-- 2. L1-L10, the owners and EXECUTE.
-- 3. Post-checks: the index; the gate (owner, ACL, attributes, md5); the
--    helper and the two commands (owner, SECURITY DEFINER, search_path,
--    volatility, md5, EXECUTE to exactly their runtimes, none to PUBLIC); the
--    two readers (their tables' owners, EXECUTE to this file's owner only,
--    each owner admitted by its table's policy); the six other replaced
--    bodies (owner and ACL kept, md5; the own-work tests' attributes); the
--    two policies, exactly; L10's two (owner, ACL as before, attributes,
--    result columns, md5).

do $id8b$
declare
  v_attempt integer := 0;
  v_holding boolean := exists (
    select 1 from pg_locks held
      join pg_class relation on relation.oid = held.relation
      join pg_namespace namespace on namespace.oid = relation.relnamespace
     where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
       and held.database = (select database_row.oid from pg_database database_row
                             where database_row.datname = current_database())
       and held.mode in ('ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock')
       and namespace.nspname <> 'migration');
  v_mismatch text;
  v_present integer;
  v_owner name;
  v_owner_oid oid;
  v_holds_owner name;
  v_deletions_owner name;
  v_signature text;
  v_policy record;
  v_qual text;
  v_role text;
  v_acls jsonb;
  -- The seven bodies replaced: signature, the body 0001-0154 left, the body this file leaves.
  v_replaced constant text[][] := array[
    ['identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamp with time zone)',
     '732d11892dd4e27e1ff9093ae3b7de5a', 'e71c7b0e27a5ec62c308043ca6ee0f0b'],
    ['identity.list_unknown_patients(text,integer,timestamp with time zone,uuid)',
     '185f6979cc430e8ced7a5e26f8b0e8ee', 'fc0a68fd352feba70096ec45597ff3e7'],
    ['identity.identify_unknown_patient(uuid,bigint,text,text,date,text,text,bytea,bytea,text,text,text)',
     '8ad79060ddaceb0d44f372cba89c1370', '3f41dcbe07c6b45f0e7348d24320feca'],
    ['identity.decide_unknown_patient(uuid,text,bigint,text,text,text)',
     'd14aa8da8806da914c451ec3351d377c', '8ba852cb4ce7543fb83e5b2e3dd15a6f'],
    ['identity.patient_self_access_log(text,uuid,integer,timestamp with time zone,bigint)',
     '5c90ad906fc73ddf25a8eef4d1f19129', 'cf46afe30c2ec9dfc72c6f138c3fc65d'],
    ['identity.lab_work_patient_allows(uuid,uuid,uuid,text)',
     'ef568a87ef2d6d35004638e12796f969', '470e0ea4abc292065b1fc13dd55482cd'],
    ['identity.pharmacy_work_patient_allows(uuid,uuid,uuid,text)',
     'cfc636db0a3457b5661adde458d4d07a', 'd30cd1a52f0020355afe0a62dd7827e9']];
  -- L9: the two own-work tests (0133's row's halves, one text with the kind as a literal); items 6 and 7 above.
  v_own_work_kinds constant text[] := array['lab', 'pharmacy'];
  v_kind text;
  -- The five new functions.
  v_helper constant text := 'identity.patient_record_ids(uuid)';
  v_commands constant text[] := array[
    'identity.approve_patient_merge(uuid,bigint,text,text)',
    'identity.undo_patient_merge(uuid,bigint,text,text,text)'];
  v_held constant text := 'identity.record_merge_source_held(uuid)';
  v_deletion constant text := 'identity.record_merge_target_deletion_pending(uuid)';
  v_helper_roles constant text[] := array['hid_ehr_runtime', 'hid_lab_runtime', 'hid_pharmacy_runtime',
    'hid_identity_runtime', 'hid_schema_test_runtime'];
  v_index_def constant text := 'CREATE UNIQUE INDEX patient_merges_one_live_link_per_source_ux ON '
    || 'identity.patient_merges USING btree (source_patient_id) WHERE (status = ''merged''::text)';
  -- L8: the policy and its expression as pg_get_expr(expression, 0) prints it (whitespace folded).
  v_work_items_policy constant name := 'lab_work_items_cancel_check_read';
  v_work_items_expression constant text := '( SELECT CASE WHEN pg_has_role(( SELECT relation.relowner FROM pg_class '
    || 'relation WHERE (relation.oid = (''lab.work_items''::regclass)::oid)), ''USAGE''::text) THEN '
    || 'ehr.unknown_patient_cancel_scan_open() ELSE false END AS "case")';
  v_versions_policy constant name := 'record_versions_cancel_check_read';
  v_versions_expression constant text := '( SELECT CASE WHEN pg_has_role(( SELECT relation.relowner FROM pg_class '
    || 'relation WHERE (relation.oid = (''ehr.record_versions''::regclass)::oid)), ''USAGE''::text) THEN '
    || 'ehr.unknown_patient_cancel_scan_open() ELSE false END AS "case")';
  -- L10: 0168's list and Seen: signature, the body 0168 left, the body this file leaves, and 0168's result columns.
  v_notice_bodies constant text[][] := array[
    ['ehr.list_order_notices(text,integer,timestamp with time zone,uuid,integer)',
     '77acb39a9641a5cd47d61ec973834afa', '787eafe51bbe96db51c7efdc4b816528'],
    ['ehr.mark_order_notice_seen(uuid)',
     '5e2695adee178d8c35e4c608ac295b91', 'acb4c62e5048e9e91b92a30ad837b66d']];
  v_notice_columns constant text := 'notice_id uuid, kind text, order_kind text, order_id uuid, order_route_id uuid, '
    || 'encounter_id uuid, display text, event_count integer, first_event_at timestamp with time zone, '
    || 'last_event_at timestamp with time zone, read_at timestamp with time zone, needs_seen boolean, '
    || 'seen_at timestamp with time zone, version bigint, access_ended boolean, patient_id uuid, full_name text, '
    || 'sex text, date_of_birth date, health_id_last4 text';
  v_list_columns constant text := ', has_more boolean, resume_tier integer, resume_event_at timestamp with time zone, '
    || 'resume_notice_id uuid';
  v_notice_acls jsonb;
  v_grant record;
begin
  -- 0. The locks, NOWAIT (the tables are 0174's, 0003's, 0004's, 0018's and 0145's: without them, nothing to lock
  -- and 1 refuses).
  if to_regclass('identity.patient_merges') is null or to_regclass('identity.consent_grants') is null
     or to_regclass('auth.accounts') is null or to_regclass('identity.purpose_of_use_codes') is null
     or to_regclass('identity.consent_directives') is null or to_regclass('identity.consent_directive_versions') is null
     or to_regclass('identity.staff_facility_memberships') is null or to_regclass('identity.unknown_patients') is null
     or to_regclass('identity.own_work_patients') is null or to_regclass('identity.patients') is null
     or to_regclass('lab.work_items') is null or to_regclass('ehr.record_versions') is null then
    raise exception using errcode = '55000', message = '0175: 0001-0154, 0168 and 0174 must be applied first';
  end if;
  loop
  v_attempt := v_attempt + 1;
  begin
  lock table identity.patient_merges in share mode nowait;
  lock table lab.work_items, ehr.record_versions in access exclusive mode nowait;
  lock table identity.consent_grants, auth.accounts, identity.purpose_of_use_codes, identity.consent_directives,
    identity.consent_directive_versions, identity.staff_facility_memberships, identity.unknown_patients,
    identity.own_work_patients, identity.patients
    in access share mode nowait;
  exit;
  exception when lock_not_available then
    if v_holding then
      raise exception using errcode = '55P03',
        message = '0175: identity.patient_merges (the new index), lab.work_items or ehr.record_versions (their new '
          || 'policies), or a table the '
          || 'consent gate''s or the own-work tests'' bodies or a replaced %rowtype names (identity.consent_grants, '
          || 'auth.accounts, identity.purpose_of_use_codes, identity.consent_directives, '
          || 'identity.consent_directive_versions, identity.staff_facility_memberships, identity.unknown_patients, '
          || 'identity.own_work_patients, identity.patients), is busy, and this transaction already holds an earlier '
          || 'migration''s locks, so it does not wait; nothing applied; run the release again at a quieter time';
    end if;
    if v_attempt >= 50 then
      raise exception using errcode = '55P03',
        message = '0175: identity.patient_merges (the new index), lab.work_items or ehr.record_versions (their new '
          || 'policies), or a table the '
          || 'consent gate''s or the own-work tests'' bodies or a replaced %rowtype names (identity.consent_grants, '
          || 'auth.accounts, identity.purpose_of_use_codes, identity.consent_directives, '
          || 'identity.consent_directive_versions, identity.staff_facility_memberships, identity.unknown_patients, '
          || 'identity.own_work_patients, identity.patients), stayed busy for 5 seconds; nothing applied; run the '
          || 'release again at a quieter time';
    end if;
    perform pg_sleep(0.1);
  end;
  end loop;

  -- 1. Preconditions.
  -- 0001-0154, 0168 and 0174 applied: a marker of 0154, 0168 and 0174, and of every earlier file whose objects the
  -- functions read.
  if to_regclass('pharmacy.refill_scans') is null
     or to_regclass('ehr.order_notices') is null or to_regprocedure(v_notice_bodies[1][1]) is null
     or to_regprocedure(v_notice_bodies[2][1]) is null or to_regprocedure('ehr.order_notice_session()') is null
     or to_regprocedure('identity.request_patient_merge(uuid,text,text,text,text)') is null
     or to_regclass('platform.legal_holds') is null or to_regclass('identity.patient_account_deletion_requests') is null
     or to_regprocedure('identity.records_processing_direct_care_cover(uuid,text,uuid,uuid,text,timestamp with time zone)') is null
     or to_regclass('identity.own_work_patients') is null or to_regclass('pharmacy.prescription_item_claims') is null
     or to_regclass('pharmacy.own_prescription_sends') is null or to_regclass('ehr.visit_queue') is null
     or to_regclass('ehr.consultation_drafts') is null or to_regclass('identity.unknown_patients') is null
     or to_regclass('ehr.unknown_patient_cancel_scans') is null
     or to_regprocedure('identity.patient_self_access_log(text,uuid,integer,timestamp with time zone,bigint)') is null then
    raise exception using errcode = '55000', message = '0175: 0001-0154, 0168 and 0174 must be applied first';
  end if;

  -- Already applied (all of this file), or a half state (any part of it), or another design's object.
  select (select count(*) from pg_index index_row join pg_class index_class on index_class.oid = index_row.indexrelid
           where index_row.indrelid = 'identity.patient_merges'::regclass
             and index_class.relname = 'patient_merges_one_live_link_per_source_ux')
       + (select count(*) from unnest(array[v_helper, v_held, v_deletion] || v_commands) wanted(signature)
           where to_regprocedure(wanted.signature) is not null)
       + (select count(*) from generate_subscripts(v_replaced, 1) item
           where (select md5(proc.prosrc) from pg_proc proc where proc.oid = to_regprocedure(v_replaced[item][1]))
                 = v_replaced[item][3])
       + (select count(*) from generate_subscripts(v_notice_bodies, 1) item
           where (select md5(proc.prosrc) from pg_proc proc where proc.oid = to_regprocedure(v_notice_bodies[item][1]))
                 = v_notice_bodies[item][3])
       + (select count(*) from pg_policy policy_row
           where (policy_row.polrelid = 'lab.work_items'::regclass and policy_row.polname = v_work_items_policy)
              or (policy_row.polrelid = 'ehr.record_versions'::regclass and policy_row.polname = v_versions_policy))
    into v_present;
  if v_present = 17
     and (select count(*) from pg_proc proc join pg_namespace namespace on namespace.oid = proc.pronamespace
           where namespace.nspname = 'identity' and proc.proname like '%patient\_merge%') = 13 then
    raise exception using errcode = '55000', message = '0175: already applied';
  end if;
  if v_present <> 0
     or exists (select 1 from pg_proc proc join pg_namespace namespace on namespace.oid = proc.pronamespace
                 where namespace.nspname = 'identity'
                   and (proc.proname in ('approve_patient_merge', 'undo_patient_merge', 'patient_record_ids',
                                         'record_merge_source_held', 'record_merge_target_deletion_pending')
                        or (proc.proname like '%patient\_merge%'
                            and proc.proname not in ('request_patient_merge', 'list_patient_merges', 'read_patient_merge',
                              'refuse_patient_merge', 'cancel_patient_merge', 'patient_merge_actor', 'patient_merge_audit',
                              'patient_merge_source_state', 'patient_merge_target', 'patient_merge_items',
                              'patient_merge_refusal'))))
     or exists (select 1 from pg_class relation where relation.relname = 'patient_merges_one_live_link_per_source_ux')
     or to_regclass('identity.patient_merge_moves') is not null
     or exists (select 1 from pg_attribute attribute
                 where attribute.attrelid = 'identity.patients'::regclass
                   and attribute.attname = 'merged_into_patient_id' and not attribute.attisdropped) then
    raise exception using errcode = '55000',
      message = '0175: the schema is not in the reviewed state (part of 0175, or another merge design, is there); nothing applied';
  end if;

  -- The bodies this file replaces, as 0001-0154 left them, and the bodies its functions call, as 0001-0154 and 0174
  -- left them.
  select string_agg(expected.signature, ', ' order by expected.signature) into v_mismatch
    from (select v_replaced[item][1] as signature, v_replaced[item][2] as body_md5
            from generate_subscripts(v_replaced, 1) item
          union all
          values
            ('identity.patient_merge_actor()', '5b234e69e6fbeac4991f22fc9bbf0c06'),
            ('identity.patient_merge_audit(record,text,text,uuid,uuid,text,jsonb)', '343f7cfd4f1434ccc27267d8070dc561'),
            ('identity.patient_merge_source_state(uuid,uuid)', '39d217f1c84272984b52426f64b50e50'),
            ('identity.patient_merge_items(uuid[],uuid)', '7289f8ba68cbeff6429d6b386639491b'),
            ('identity.patient_merge_refusal(text,text,uuid,uuid,uuid)', '0c7f301a7ab6393c9a4a3da57d2a24a8'),
            ('identity.patient_record_kind(uuid)', '07ccb126d44545b992869cffbeac7d09'),
            ('identity.sealed_demo_facility(uuid)', 'd91d91c1d3e1a455e49c5960f313a6e7'),
            ('identity.sealed_qa_facility(uuid)', 'fe9846d94cd744bf37c3f72053d9931f'),
            ('identity.sealed_demo_patient(uuid)', '18fc6ced32fbc0803f56b4870b1de762'),
            ('identity.sealed_qa_patient(uuid)', '1728c2ed495d2255accfba6260571a97'),
            ('ehr.unknown_patient_cancel_scan_open()', '6d83ddb31d99b8b735ba8ff2699b034d'),
            ('identity.has_active_membership(text,uuid,uuid)', 'bb52953ef1cd08527db61230a671859e'),
            ('identity.records_processing_direct_care_cover(uuid,text,uuid,uuid,text,timestamp with time zone)',
             '6928763d3b69f0e4b4acf96a6a255736'),
            ('identity.unknown_patient_actor(text)', '610d227f47499709a390b1ec5705acf6'),
            ('identity.unknown_patient_audit(text,uuid,uuid,uuid,uuid,text,text,text,uuid,text,jsonb)',
             '93d4f64ab2aabd87ef99c55db69a72ec'),
            ('identity.unknown_patient_cards(uuid[])', '3efca86fb9e5d8190554733b017d0c18'),
            ('identity.unknown_patient_missing_reason(uuid,uuid)', '0d0662f653935f17840b5e9fb3314505'),
            ('identity.patient_self_session(text,uuid)', '378cd66a28347ef82a7faee8d2c65a15'),
            ('platform.current_actor_subject()', 'cf14c2d4a16d44a79ea9dbef9dc79c2b'),
            ('platform.current_membership_id()', '641989704fea95f885fbc38c6feb5aa5'),
            ('platform.current_facility_id()', 'c4a7c2989e83d9cedbf1f7b785a5aaed'),
            ('platform.current_purpose_of_use()', '74f7f2ea17dbbe825f7cfe543ad3e83f')
         ) expected(signature, body_md5)
   where to_regprocedure(expected.signature) is null
      or (select md5(proc.prosrc) from pg_proc proc where proc.oid = to_regprocedure(expected.signature))
         is distinct from expected.body_md5;
  if v_mismatch is not null then
    raise exception using errcode = '55000', message = '0175: these bodies are not as 0001-0154 and 0174 left them: ' || v_mismatch;
  end if;
  -- The gate's attributes (L2 keeps them), the two own-work tests' (L9 keeps 0133's: SQL, STABLE, STRICT, SECURITY
  -- DEFINER, search_path pg_catalog, pg_temp), and one owner for the seven replaced bodies (CREATE OR REPLACE keeps it).
  if not exists (select 1 from pg_proc proc
                  where proc.oid = to_regprocedure(v_replaced[1][1]) and proc.prosecdef and proc.provolatile = 's'
                    and proc.prolang = (select language.oid from pg_language language where language.lanname = 'sql')
                    and proc.proconfig = array['search_path=identity, auth, pg_temp'])
     or (select count(*) from generate_subscripts(v_replaced, 1) item
           join pg_proc proc on proc.oid = to_regprocedure(v_replaced[item][1])
          where item in (6, 7) and proc.prosecdef and proc.provolatile = 's' and proc.proisstrict
            and proc.prolang = (select language.oid from pg_language language where language.lanname = 'sql')
            and proc.proconfig = array['search_path=pg_catalog, pg_temp']) <> 2
     or (select count(distinct proc.proowner) from generate_subscripts(v_replaced, 1) item
           join pg_proc proc on proc.oid = to_regprocedure(v_replaced[item][1])) <> 1 then
    raise exception using errcode = '55000',
      message = '0175: the consent gate''s or the own-work tests'' attributes, or the owner of the bodies this file '
        || 'replaces, are not as 0001-0154 left them';
  end if;

  -- The owner: the consent gate's, which owns 0174's table and functions (0174 D1-D6) and the tables below.
  v_owner := (select pg_get_userbyid(proc.proowner) from pg_proc proc where proc.oid = to_regprocedure(v_replaced[1][1]));
  v_owner_oid := (select role_row.oid from pg_roles role_row where role_row.rolname = v_owner);
  v_holds_owner := (select pg_get_userbyid(relation.relowner) from pg_class relation
                     where relation.oid = 'platform.legal_holds'::regclass);
  v_deletions_owner := (select pg_get_userbyid(relation.relowner) from pg_class relation
                         where relation.oid = 'identity.patient_account_deletion_requests'::regclass);
  -- L10: 0168's list and Seen as 0168 left them (body, the gate's owner, plpgsql, VOLATILE, SECURITY DEFINER,
  -- search_path pg_catalog, pg_temp, result columns), and the two functions they call, by md5.
  select string_agg(expected.signature, ', ' order by expected.signature) into v_mismatch
    from (select v_notice_bodies[item][1] as signature, v_notice_bodies[item][2] as body_md5,
                 'TABLE(' || v_notice_columns || case when item = 1 then v_list_columns else '' end || ')' as result_type
            from generate_subscripts(v_notice_bodies, 1) item
          union all
          values ('ehr.order_notice_session()', '0210fa4a467418f4b0ca3958b72a3629', null::text),
                 ('ehr.context_allows(uuid,uuid,text)', '75016690184a80bd246c365b4d108082', null::text)
         ) expected(signature, body_md5, result_type)
   where not exists (select 1 from pg_proc proc
                      where proc.oid = to_regprocedure(expected.signature) and md5(proc.prosrc) = expected.body_md5
                        and (expected.result_type is null
                             or (pg_get_function_result(proc.oid) = expected.result_type
                                 and proc.proowner = v_owner_oid and proc.prosecdef and proc.provolatile = 'v'
                                 and proc.prolang = (select language.oid from pg_language language
                                                      where language.lanname = 'plpgsql')
                                 and proc.proconfig = array['search_path=pg_catalog, pg_temp'])));
  if v_mismatch is not null then
    raise exception using errcode = '55000', message = '0175: these bodies are not as 0168 left them: ' || v_mismatch;
  end if;
  -- The tables the new and replaced functions read or write directly are the owner's: row-level security not forced
  -- (the owner reads and writes them), except ehr.lab_requests, ehr.prescriptions and ehr.consultation_drafts, read
  -- through the policies pinned below, and lab.work_items and ehr.record_versions, read through L8's. 0174's helpers
  -- are the owner's.
  select string_agg(expected.table_name, ', ' order by expected.table_name) into v_mismatch
    from (values
      ('identity.patient_merges', false), ('identity.patients', false), ('identity.unknown_patients', false),
      ('identity.consent_grants', false), ('identity.access_requests', false), ('ehr.visit_queue', false),
      ('identity.own_work_patients', false), ('pharmacy.prescription_item_claims', false),
      ('pharmacy.own_prescription_sends', false), ('ehr.unknown_patient_cancel_scans', false),
      ('ehr.lab_requests', true), ('ehr.consultation_drafts', true), ('lab.work_items', true),
      ('ehr.prescriptions', true), ('ehr.record_versions', true)
    ) expected(table_name, forced)
   where not exists (select 1 from pg_class relation
                      where relation.oid = to_regclass(expected.table_name) and relation.relowner = v_owner_oid
                        and relation.relforcerowsecurity = expected.forced);
  if v_mismatch is not null
     or exists (select 1 from pg_proc proc join pg_namespace namespace on namespace.oid = proc.pronamespace
                 where namespace.nspname = 'identity' and proc.proname like '%patient\_merge%'
                   and proc.proowner <> v_owner_oid) then
    raise exception using errcode = '55000',
      message = '0175: these tables are not the consent gate owner''s as this file reads them: ' || coalesce(v_mismatch, '0174''s functions');
  end if;
  -- 0145's marker test is executable by PUBLIC (0145 D11): PostgreSQL checks EXECUTE on every function of a plan,
  -- so with L8 every reader of lab.work_items needs it.
  if not exists (select 1 from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                  where proc.oid = to_regprocedure('ehr.unknown_patient_cancel_scan_open()') and acl.grantee = 0
                    and acl.privilege_type = 'EXECUTE') then
    raise exception using errcode = '55000',
      message = '0175: ehr.unknown_patient_cancel_scan_open() is not executable by PUBLIC as 0145 left it';
  end if;
  -- No hid_ role but the owner is a member of the owner (0145 D11's premise, which the marker read relies on).
  if exists (select 1 from pg_roles role_row
              where role_row.rolname like 'hid\_%' and role_row.oid <> v_owner_oid
                and pg_has_role(role_row.oid, v_owner_oid, 'MEMBER')) then
    raise exception using errcode = '55000', message = '0175: a hid_ role is a member of the consent gate''s owner';
  end if;

  -- The policies read through, exactly (pg_get_expr(expression, 0): naming no relation, it opens none): 0145's
  -- marker reads of ehr.lab_requests and ehr.prescriptions, 0141's owner read of the drafts, and 0096's owner
  -- policies of the holds and the deletion requests (to PUBLIC, for all, CURRENT_USER the table's owner), unless
  -- that owner bypasses row-level security.
  v_mismatch := null;
  for v_policy in
    select expected.table_name, expected.policy_name, expected.command, expected.expression,
           policy_row.oid is not null as present, policy_row.polpermissive, policy_row.polcmd,
           policy_row.polroles::text as polroles, policy_row.polqual, policy_row.polwithcheck, relation.relowner,
           (select role_row.rolsuper or role_row.rolbypassrls from pg_roles role_row
             where role_row.oid = relation.relowner) as owner_bypasses
      from (values
        ('ehr.lab_requests', 'lab_requests_cancel_check_read', 'r',
         '( SELECT CASE WHEN pg_has_role(( SELECT relation.relowner FROM pg_class relation WHERE '
         || '(relation.oid = (''ehr.lab_requests''::regclass)::oid)), ''USAGE''::text) THEN ehr.unknown_patient_cancel_scan_open() '
         || 'ELSE false END AS "case")'),
        ('ehr.prescriptions', 'prescriptions_cancel_check_read', 'r',
         '( SELECT CASE WHEN pg_has_role(( SELECT relation.relowner FROM pg_class relation WHERE '
         || '(relation.oid = (''ehr.prescriptions''::regclass)::oid)), ''USAGE''::text) THEN ehr.unknown_patient_cancel_scan_open() '
         || 'ELSE false END AS "case")'),
        ('ehr.consultation_drafts', 'consultation_drafts_owner_read', 'r',
         'pg_has_role(( SELECT relowner FROM pg_class relation WHERE (oid = (''ehr.consultation_drafts''::regclass)::oid)), '
         || '''USAGE''::text)'),
        ('platform.legal_holds', 'legal_holds_owner', '*', null),
        ('identity.patient_account_deletion_requests', 'patient_account_deletion_requests_owner', '*', null)
      ) expected(table_name, policy_name, command, expression)
      left join pg_policy policy_row on policy_row.polrelid = to_regclass(expected.table_name)
                                    and policy_row.polname = expected.policy_name
      left join pg_class relation on relation.oid = to_regclass(expected.table_name)
     order by expected.table_name
  loop
    begin
      v_qual := regexp_replace(pg_get_expr(v_policy.polqual, 0), '\s+', ' ', 'g');
    exception when others then
      v_qual := null;
    end;
    if v_policy.expression is null and coalesce(v_policy.owner_bypasses, false) then
      continue;
    end if;
    if not coalesce(v_policy.present and v_policy.polpermissive and v_policy.polcmd = v_policy.command
          and v_policy.polroles = '{0}'
          and v_qual = coalesce(v_policy.expression, format('(CURRENT_USER = %L::name)', pg_get_userbyid(v_policy.relowner)))
          and (v_policy.command = '*' or v_policy.polwithcheck is null), false) then
      v_mismatch := concat_ws(', ', v_mismatch, v_policy.table_name || '.' || v_policy.policy_name);
    end if;
  end loop;
  if v_mismatch is not null then
    raise exception using errcode = '55000', message = '0175: these policies are not as 0001-0154 left them: ' || v_mismatch;
  end if;

  -- The columns the functions read or write, by type (the catalog only).
  select string_agg(expected.table_name || '.' || expected.column_name, ', ' order by expected.table_name, expected.column_name)
    into v_mismatch
    from (values
      ('identity.patient_merges', 'id', 'uuid'), ('identity.patient_merges', 'facility_id', 'uuid'),
      ('identity.patient_merges', 'source_patient_id', 'uuid'), ('identity.patient_merges', 'target_patient_id', 'uuid'),
      ('identity.patient_merges', 'requested_by_account_id', 'uuid'), ('identity.patient_merges', 'status', 'text'),
      ('identity.patient_merges', 'version', 'bigint'), ('identity.patient_merges', 'decided_by_account_id', 'uuid'),
      ('identity.patient_merges', 'decided_by_membership_id', 'uuid'),
      ('identity.patient_merges', 'decided_at', 'timestamp with time zone'),
      ('identity.patient_merges', 'decision_idempotency_key', 'text'),
      ('identity.patient_merges', 'decision_request_sha256', 'character(64)'),
      ('identity.patient_merges', 'merged_at', 'timestamp with time zone'),
      ('identity.patient_merges', 'undo_until', 'timestamp with time zone'),
      ('identity.patient_merges', 'undone_at', 'timestamp with time zone'),
      ('identity.patient_merges', 'undone_by_account_id', 'uuid'),
      ('identity.patient_merges', 'undone_by_membership_id', 'uuid'),
      ('identity.patient_merges', 'undo_reason', 'text'), ('identity.patient_merges', 'undo_idempotency_key', 'text'),
      ('identity.patient_merges', 'undo_request_sha256', 'character(64)'),
      ('identity.patient_merges', 'updated_at', 'timestamp with time zone'),
      ('identity.patients', 'id', 'uuid'), ('identity.patients', 'status', 'text'),
      ('identity.patients', 'row_version', 'bigint'), ('identity.patients', 'updated_at', 'timestamp with time zone'),
      ('identity.unknown_patients', 'patient_id', 'uuid'),
      ('identity.consent_grants', 'id', 'uuid'), ('identity.consent_grants', 'patient_id', 'uuid'),
      ('identity.consent_grants', 'facility_id', 'uuid'), ('identity.consent_grants', 'status', 'text'),
      ('identity.consent_grants', 'scope', 'text'), ('identity.consent_grants', 'break_glass', 'boolean'),
      ('identity.consent_grants', 'authorization_method', 'text'),
      ('identity.consent_grants', 'expires_at', 'timestamp with time zone'),
      ('identity.consent_grants', 'revoked_at', 'timestamp with time zone'),
      ('identity.consent_grants', 'revoked_by', 'uuid'), ('identity.consent_grants', 'revoked_reason', 'text'),
      ('identity.consent_grants', 'updated_at', 'timestamp with time zone'),
      ('identity.consent_grants', 'row_version', 'bigint'),
      ('identity.access_requests', 'id', 'uuid'), ('identity.access_requests', 'patient_id', 'uuid'),
      ('identity.access_requests', 'facility_id', 'uuid'), ('identity.access_requests', 'status', 'text'),
      ('identity.access_requests', 'scope', 'text'),
      ('identity.access_requests', 'updated_at', 'timestamp with time zone'),
      ('identity.access_requests', 'row_version', 'bigint'),
      ('ehr.visit_queue', 'patient_id', 'uuid'), ('ehr.visit_queue', 'closed_at', 'timestamp with time zone'),
      ('ehr.consultation_drafts', 'patient_id', 'uuid'),
      ('ehr.consultation_drafts', 'expires_at', 'timestamp with time zone'),
      ('ehr.lab_requests', 'id', 'uuid'), ('ehr.lab_requests', 'patient_id', 'uuid'),
      ('ehr.lab_requests', 'facility_id', 'uuid'), ('ehr.lab_requests', 'status', 'text'),
      ('lab.work_items', 'id', 'uuid'), ('lab.work_items', 'source_ehr_order_id', 'uuid'),
      ('lab.work_items', 'patient_id', 'uuid'), ('lab.work_items', 'facility_id', 'uuid'),
      ('lab.work_items', 'order_route_id', 'uuid'), ('lab.work_items', 'requested_by', 'uuid'),
      ('ehr.prescriptions', 'id', 'uuid'), ('ehr.prescriptions', 'created_by', 'uuid'),
      ('ehr.record_versions', 'id', 'bigint'), ('ehr.record_versions', 'resource_type', 'text'),
      ('ehr.record_versions', 'resource_id', 'text'), ('ehr.record_versions', 'version_no', 'bigint'),
      ('ehr.record_versions', 'operation', 'text'), ('ehr.record_versions', 'patient_id', 'uuid'),
      ('ehr.record_versions', 'facility_id', 'uuid'), ('ehr.record_versions', 'changed_by', 'uuid'),
      ('ehr.record_versions', 'changed_by_membership_id', 'uuid'), ('ehr.record_versions', 'prior_state', 'jsonb'),
      ('ehr.record_versions', 'resulting_state', 'jsonb'),
      ('ehr.record_versions', 'recorded_at', 'timestamp with time zone'),
      ('identity.own_work_patients', 'kind', 'text'), ('identity.own_work_patients', 'facility_id', 'uuid'),
      ('identity.own_work_patients', 'patient_id', 'uuid'), ('identity.own_work_patients', 'work_item_id', 'uuid'),
      ('pharmacy.prescription_item_claims', 'work_item_id', 'uuid'),
      ('pharmacy.prescription_item_claims', 'prescription_id', 'uuid'),
      ('pharmacy.prescription_item_claims', 'facility_id', 'uuid'),
      ('pharmacy.prescription_item_claims', 'order_route_id', 'uuid'),
      ('pharmacy.prescription_item_claims', 'dispensed_at', 'timestamp with time zone'),
      ('pharmacy.prescription_item_claims', 'released_at', 'timestamp with time zone'),
      ('pharmacy.own_prescription_sends', 'patient_id', 'uuid'), ('pharmacy.own_prescription_sends', 'state', 'text'),
      ('ehr.unknown_patient_cancel_scans', 'backend_pid', 'integer'),
      ('ehr.unknown_patient_cancel_scans', 'transaction_started_at', 'timestamp with time zone'),
      ('platform.legal_holds', 'subject_type', 'text'), ('platform.legal_holds', 'subject_id', 'uuid'),
      ('platform.legal_holds', 'released_at', 'timestamp with time zone'),
      ('identity.patient_account_deletion_requests', 'patient_id', 'uuid'),
      ('identity.patient_account_deletion_requests', 'state', 'text'),
      ('audit.events', 'details', 'jsonb'), ('audit.events', 'patient_id', 'uuid'), ('audit.events', 'action', 'text')
    ) expected(table_name, column_name, type_name)
   where not exists (select 1 from pg_attribute attribute
                      where attribute.attrelid = to_regclass(expected.table_name)
                        and attribute.attname = expected.column_name and not attribute.attisdropped
                        and format_type(attribute.atttypid, attribute.atttypmod) = expected.type_name);
  if v_mismatch is not null then
    raise exception using errcode = '55000', message = '0175: these columns are not as 0001-0154 and 0174 left them: ' || v_mismatch;
  end if;
  -- 0174's statuses (catalog: identity.patient_merges is locked already, so its CHECK may be named).
  if not exists (select 1 from pg_constraint constraint_row
                  where constraint_row.conrelid = 'identity.patient_merges'::regclass
                    and constraint_row.conname = 'patient_merges_status_check'
                    and pg_get_constraintdef(constraint_row.oid)
                        = 'CHECK ((status = ANY (ARRAY[''requested''::text, ''merged''::text, ''undone''::text, '
                          || '''refused''::text, ''cancelled''::text])))') then
    raise exception using errcode = '55000', message = '0175: identity.patient_merges'' statuses are not as 0174 left them';
  end if;
  -- The ACLs of the replaced bodies, kept by CREATE OR REPLACE (compared after), and of 0168's two, which L10 makes
  -- again with the same ACL.
  select jsonb_object_agg(v_replaced[item][1], (select proc.proacl::text from pg_proc proc
                                                 where proc.oid = to_regprocedure(v_replaced[item][1])))
    into v_acls from generate_subscripts(v_replaced, 1) item;
  select jsonb_object_agg(v_notice_bodies[item][1], (select proc.proacl::text from pg_proc proc
                                                      where proc.oid = to_regprocedure(v_notice_bodies[item][1])))
    into v_notice_acls from generate_subscripts(v_notice_bodies, 1) item;

  -- 2. L1. One live link per source.
  create unique index patient_merges_one_live_link_per_source_ux on identity.patient_merges (source_patient_id)
    where status = 'merged';

  -- L2. The consent gate: 0104's body, with the effective patient for read_records, and for write_records inside a
  -- named correction.
  create or replace function identity.has_active_consent_grant(request_patient_id uuid, request_subject text,
    request_membership_id uuid, request_facility_id uuid, request_action text, request_purpose text,
    at_time timestamp with time zone default current_timestamp)
  returns boolean
  language sql
  stable
  security definer
  set search_path = identity, auth, pg_temp
  as $fn$
  select
    at_time is not null
    and request_purpose is not null
    and length(btrim(request_purpose)) > 0
    and coalesce(request_action in ('read_records', 'write_records'), false)
    -- 0173 (ID-8b): write_records on a live source only inside a named
    -- correction, while this transaction's setting names that source.
    and (
      effective.patient_id is not distinct from request_patient_id
      or request_action = 'read_records'
      or coalesce(current_setting('app.merged_record_correction', true) = request_patient_id::text, false)
    )
    and exists (
      select 1
      from identity.purpose_of_use_codes purpose
      where purpose.code = request_purpose and purpose.active
    )
    and identity.has_active_membership(request_subject, request_membership_id, request_facility_id)
    and (
      (
        exists (
          select 1
          from identity.consent_grants grant_row
          join auth.accounts account_row on account_row.id = grant_row.account_id
          where grant_row.patient_id = effective.patient_id
            and grant_row.membership_id = request_membership_id
            and grant_row.facility_id = request_facility_id
            and grant_row.purpose_of_use = request_purpose
            and account_row.subject = request_subject
            and account_row.status = 'active'
            and (account_row.disabled_until is null or account_row.disabled_until <= at_time)
            and grant_row.status = 'active'
            and grant_row.migration_hold_reason is null
            and grant_row.starts_at <= at_time
            and grant_row.expires_at > at_time
            and grant_row.scope <> 'break_glass'
            and not grant_row.break_glass
            and (
              grant_row.scope = request_action
              or (request_action = 'read_records' and grant_row.scope = 'write_records')
            )
        )
        and not exists (
          select 1
          from identity.consent_directives directive
          join identity.consent_directive_versions directive_version
            on directive_version.directive_id = directive.id
           and directive_version.version_no = directive.current_version
          join identity.staff_facility_memberships membership
            on membership.id = request_membership_id
           and membership.facility_id = request_facility_id
          where directive.patient_id in (effective.patient_id, request_patient_id)
            and directive_version.status = 'active'
            and directive_version.provision_type = 'deny'
            and directive_version.starts_at <= at_time
            and (directive_version.expires_at is null or directive_version.expires_at > at_time)
            and (directive_version.facility_id is null or directive_version.facility_id = request_facility_id)
            and (cardinality(directive_version.actions) = 0 or request_action = any(directive_version.actions))
            and (cardinality(directive_version.purposes) = 0 or request_purpose = any(directive_version.purposes))
            and (
              directive_version.grantee_type = 'all'
              or (directive_version.grantee_type = 'facility' and directive_version.grantee_id = request_facility_id)
              or (directive_version.grantee_type = 'organization' and directive_version.grantee_id = membership.organization_id)
              or (directive_version.grantee_type = 'staff' and directive_version.grantee_id = membership.staff_id)
            )
        )
      )
      or (
        request_action = 'read_records'
        and request_purpose = 'emergency'
        and exists (
          select 1
          from identity.consent_grants emergency_grant
          join auth.accounts emergency_account on emergency_account.id = emergency_grant.account_id
          where emergency_grant.patient_id = effective.patient_id
            and emergency_grant.membership_id = request_membership_id
            and emergency_grant.facility_id = request_facility_id
            and emergency_grant.purpose_of_use = 'emergency'
            and emergency_account.subject = request_subject
            and emergency_account.status = 'active'
            and (emergency_account.disabled_until is null or emergency_account.disabled_until <= at_time)
            and emergency_grant.scope = 'break_glass'
            and emergency_grant.break_glass
            and emergency_grant.status = 'active'
            and emergency_grant.migration_hold_reason is null
            and length(btrim(emergency_grant.reason)) between 8 and 500
            and emergency_grant.starts_at <= at_time
            and emergency_grant.expires_at > at_time
        )
      )
      or (
        -- 0104 (decision 34(1)): records processing covered by the patient's
        -- approval of a direct-care access request or by the Access PIN.
        request_purpose = 'healthcare-operations'
        and exists (
          select 1
          from identity.records_processing_direct_care_cover(effective.patient_id, request_subject,
            request_membership_id, request_facility_id, request_action, at_time) cover
        )
        -- 0173 (ID-8b): the cover tests the kept record's deny directives; the
        -- source's apply too, read as the cover reads them.
        and (
          effective.patient_id = request_patient_id
          or not exists (
            select 1
            from identity.consent_directives source_directive
            join identity.consent_directive_versions source_version
              on source_version.directive_id = source_directive.id
             and source_version.version_no = source_directive.current_version
            join identity.staff_facility_memberships source_membership
              on source_membership.id = request_membership_id
             and source_membership.facility_id = request_facility_id
            where source_directive.patient_id = request_patient_id
              and source_version.status = 'active'
              and source_version.provision_type = 'deny'
              and source_version.starts_at <= at_time
              and (source_version.expires_at is null or source_version.expires_at > at_time)
              and (source_version.facility_id is null or source_version.facility_id = request_facility_id)
              and (cardinality(source_version.actions) = 0 or request_action = any(source_version.actions))
              and (cardinality(source_version.purposes) = 0
                   or source_version.purposes && array['healthcare-operations', 'direct-care']::text[])
              and (
                source_version.grantee_type = 'all'
                or (source_version.grantee_type = 'facility' and source_version.grantee_id = request_facility_id)
                or (source_version.grantee_type = 'organization'
                    and source_version.grantee_id = source_membership.organization_id)
                or (source_version.grantee_type = 'staff' and source_version.grantee_id = source_membership.staff_id)
              )
          )
        )
      )
    )
  -- 0173 (ID-8b): the effective patient, looked up inline. A record merged into another (a live link: its
  -- identity.patient_merges row with status merged) is read on the kept record's grants, break-glass (read only,
  -- as above) and records-processing cover, and written on them only while app.merged_record_correction names it
  -- (above); the deny directives of both records apply; a grant on the merged record itself opens nothing. The gate
  -- answers no other action (its first test). A record with no live link is the requested patient itself. Always
  -- one row.
  from (select coalesce(
          (select merge_row.target_patient_id
             from identity.patient_merges merge_row
            where merge_row.source_patient_id = request_patient_id
              and merge_row.status = 'merged'),
          request_patient_id) as patient_id) effective
$fn$;

  -- L3. The records of a chart: the patient and, when the session may read the patient's records, its live sources.
  create function identity.patient_record_ids(requested_patient_id uuid)
  returns uuid[]
  language sql
  stable
  strict
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  select case
    when identity.has_active_consent_grant(requested_patient_id, platform.current_actor_subject(),
           platform.current_membership_id(), platform.current_facility_id(), 'read_records',
           platform.current_purpose_of_use())
      then array[requested_patient_id] || array(
        select merge_row.source_patient_id
          from identity.patient_merges merge_row
         where merge_row.target_patient_id = requested_patient_id and merge_row.status = 'merged'
         order by merge_row.merged_at, merge_row.source_patient_id)
    else array[requested_patient_id] end
  $fn$;

  -- L4. 0145's three, guarding a live source.
  create or replace function identity.list_unknown_patients(requested_status text, requested_limit integer,
    requested_after_created_at timestamp with time zone, requested_after_patient_id uuid)
  returns table (patient_id uuid, record_kind text, label text, display_name text, sex text, date_of_birth date,
    dob_estimated boolean, health_id_last4 text, unknown_reason text, status text, created_at timestamp with time zone,
    row_version bigint, nin_verified boolean, has_more boolean)
  language plpgsql
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
#variable_conflict use_column
declare
  actor record;
  found_ids uuid[];
  more boolean;
  shown uuid;
begin
  select * into actor from identity.unknown_patient_actor('identity.registration.write');
  if requested_status is null or requested_status not in ('open', 'all')
     or requested_limit is null or requested_limit not between 1 and 100
     or (requested_after_created_at is null) <> (requested_after_patient_id is null) then
    raise exception using errcode = '22023', message = 'UNKNOWN_PATIENT_INVALID';
  end if;
  select array_agg(page.patient_id order by page.created_at desc, page.patient_id desc) into found_ids
    from (select unknown_record.patient_id, unknown_record.created_at
            from identity.unknown_patients unknown_record
           where unknown_record.facility_id = actor.actor_facility
             and (requested_status = 'all' or unknown_record.status in ('open', 'sent_for_review'))
             -- 0173 (ID-8b): a record merged into another (a live link) is not listed.
             and not exists (select 1 from identity.patient_merges merge_row
                              where merge_row.source_patient_id = unknown_record.patient_id
                                and merge_row.status = 'merged')
             and (requested_after_created_at is null
                  or (unknown_record.created_at, unknown_record.patient_id)
                     < (requested_after_created_at, requested_after_patient_id))
           order by unknown_record.created_at desc, unknown_record.patient_id desc
           limit requested_limit + 1) page;
  found_ids := coalesce(found_ids, array[]::uuid[]);
  more := cardinality(found_ids) > requested_limit;
  if more then
    found_ids := found_ids[1:requested_limit];
  end if;
  perform identity.unknown_patient_audit(actor.actor_subject, actor.actor_account, actor.actor_membership,
    actor.actor_facility, actor.actor_organization, actor.actor_correlation, 'identity.unknown-patient.list',
    'success', null, null,
    jsonb_build_object('status', requested_status, 'resultCount', cardinality(found_ids), 'hasMore', more,
      'patientIds', to_jsonb(found_ids)));
  foreach shown in array found_ids loop
    perform identity.unknown_patient_audit(actor.actor_subject, actor.actor_account, actor.actor_membership,
      actor.actor_facility, actor.actor_organization, actor.actor_correlation,
      'identity.unknown-patient.list.shown', 'success', shown, null, jsonb_build_object('status', requested_status));
  end loop;
  return query select card.patient_id, card.record_kind, card.label, card.display_name, card.sex,
      card.date_of_birth, card.dob_estimated, card.health_id_last4, card.unknown_reason, card.status,
      card.created_at, card.row_version, card.nin_verified, more
    from identity.unknown_patient_cards(found_ids) card
   order by card.ord;
end
$fn$;

  create or replace function identity.identify_unknown_patient(requested_patient_id uuid,
    requested_expected_version bigint, requested_first_name text, requested_last_name text, requested_dob date,
    requested_gender text, requested_phone_lookup_hmacs text, requested_phone_ciphertext bytea,
    requested_address_ciphertext bytea, requested_contact_key_version text, requested_idempotency_key text,
    requested_request_sha256 text)
  returns table (outcome text, patient_id uuid, record_kind text, label text, display_name text, sex text,
    date_of_birth date, dob_estimated boolean, status text, row_version bigint, candidate_count integer,
    replayed boolean)
  language plpgsql
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
#variable_conflict use_column
declare
  actor record;
  lagos_today date := (clock_timestamp() at time zone 'Africa/Lagos')::date;
  first_value text := btrim(coalesce(requested_first_name, ''));
  last_value text := btrim(coalesce(requested_last_name, ''));
  phone_hmacs character(64)[];
  has_contact boolean := requested_phone_ciphertext is not null;
  record_row identity.unknown_patients%rowtype;
  candidate_json jsonb;
  candidates_found integer;
  open_cases integer;
  kinds text[];
  qa_facility boolean;
  demo_facility boolean;
  identified boolean;
begin
  select * into actor from identity.unknown_patient_actor('identity.registration.write');
  if requested_expected_version is null
     or length(first_value) not between 1 and 100 or length(last_value) not between 1 and 100
     or requested_dob is null or requested_dob < date '1900-01-01' or requested_dob > lagos_today
     or (requested_gender is not null and requested_gender not in ('female', 'male', 'intersex', 'other', 'unknown'))
     or coalesce(requested_idempotency_key, '') !~ '^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$'
     or coalesce(requested_request_sha256, '') !~ '^[0-9a-f]{64}$'
     or (requested_phone_ciphertext is null) <> (requested_address_ciphertext is null)
     or (requested_phone_ciphertext is null) <> (requested_contact_key_version is null)
     or (requested_phone_ciphertext is null) <> (requested_phone_lookup_hmacs is null)
     or (requested_phone_lookup_hmacs is not null
         and requested_phone_lookup_hmacs !~ '^[0-9a-f]{64}(,[0-9a-f]{64})?$') then
    raise exception using errcode = '22023', message = 'UNKNOWN_PATIENT_INVALID';
  end if;
  -- As ID-2 (owner Q106): a phone and address, except for a child (under 18 on today's Lagos date).
  if not has_contact and requested_dob <= (lagos_today - interval '18 years')::date then
    raise exception using errcode = '22023', message = 'UNKNOWN_PATIENT_PHONE_REQUIRED';
  end if;
  if requested_phone_lookup_hmacs is not null then
    phone_hmacs := string_to_array(requested_phone_lookup_hmacs, ',')::character(64)[];
  end if;

  select unknown_record.* into record_row from identity.unknown_patients unknown_record
   where unknown_record.patient_id = requested_patient_id and unknown_record.facility_id = actor.actor_facility
   for update;
  -- 0173 (ID-8b): a record merged into another (a live link in identity.patient_merges) is not found here. Read
  -- after the row lock, which approve takes too, so a merge approved meanwhile is seen.
  if found and exists (select 1 from identity.patient_merges merge_row
                        where merge_row.source_patient_id = record_row.patient_id and merge_row.status = 'merged') then
    record_row := null;
  end if;
  if record_row.patient_id is null then
    perform identity.unknown_patient_audit(actor.actor_subject, actor.actor_account, actor.actor_membership,
      actor.actor_facility, actor.actor_organization, actor.actor_correlation, 'identity.unknown-patient.identify',
      'denied', null, null,
      jsonb_build_object('refusal', 'not_found',
        'notFoundReason', case when exists (select 1 from identity.patient_merges merge_row
                                             where merge_row.source_patient_id = requested_patient_id
                                               and merge_row.status = 'merged') then 'merged'
          else identity.unknown_patient_missing_reason(requested_patient_id, actor.actor_facility) end));
    return query select 'not_found'::text, null::uuid, null::text, null::text, null::text, null::text, null::date,
      null::boolean, null::text, null::bigint, null::integer, false;
    return;
  end if;
  if record_row.identify_idempotency_key = requested_idempotency_key then
    if record_row.identify_request_sha256 <> requested_request_sha256 then
      raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    -- A record cancelled since (from sent_for_review) is refused as a fresh
    -- identify is, never answered "identified" again.
    if record_row.status = 'cancelled' then
      raise exception using errcode = 'P0001', message = 'UNKNOWN_PATIENT_CANCELLED';
    end if;
    perform identity.unknown_patient_audit(actor.actor_subject, actor.actor_account, actor.actor_membership,
      actor.actor_facility, actor.actor_organization, actor.actor_correlation, 'identity.unknown-patient.identify',
      'success', record_row.patient_id, null, jsonb_build_object('replayed', true, 'status', record_row.status));
    return query select case when record_row.status = 'sent_for_review' then 'sent_for_review' else 'identified' end,
        card.patient_id, card.record_kind, card.label, card.display_name, card.sex, card.date_of_birth,
        card.dob_estimated, card.status, card.row_version, record_row.candidate_count, true
      from identity.unknown_patient_cards(array[record_row.patient_id]) card;
    return;
  end if;
  if record_row.status <> 'open' then
    raise exception using errcode = 'P0001',
      message = case when record_row.status = 'cancelled' then 'UNKNOWN_PATIENT_CANCELLED'
                     else 'UNKNOWN_PATIENT_ALREADY_IDENTIFIED' end;
  end if;
  if record_row.row_version <> requested_expected_version then
    raise exception using errcode = '40001', message = 'VERSION_CONFLICT';
  end if;

  -- 0130's rule, with the same lock on the date of birth, so a desk
  -- registration of the same person at the same moment sees this one.
  perform pg_advisory_xact_lock(hashtextextended('no-nin-registration-dob:' || requested_dob::text, 0));
  qa_facility := identity.sealed_qa_facility(actor.actor_facility);
  demo_facility := identity.sealed_demo_facility(actor.actor_facility);
  select coalesce(jsonb_agg(jsonb_build_object('patientId', ranked.patient_id, 'score', ranked.score,
           'reasons', to_jsonb(ranked.reasons)) order by ranked.score desc, ranked.patient_id), '[]'::jsonb)
    into candidate_json
    from (
      select hits.patient_id, max(hits.score) as score,
             array_agg(distinct hits.reason order by hits.reason) as reasons
        from (
          select patient.id as patient_id, 90 as score, unnest(case
                   when lower(patient.first_name) = lower(first_value)
                     then array['date_of_birth', 'first_name', 'last_name']
                   else array['date_of_birth', 'last_name'] end) as reason
            from identity.patients patient
           where patient.status = 'active' and patient.dob = requested_dob
             and lower(patient.last_name) = lower(last_value)
             and not exists (select 1 from identity.unknown_patients unknown_record
                                where unknown_record.patient_id = patient.id and unknown_record.status <> 'identified')
          union all
          select patient.id, 85, unnest(array['date_of_birth', 'first_name', 'last_name'])
            from identity.patients patient
           where patient.status = 'active' and patient.dob = requested_dob
             and lower(patient.last_name) = lower(first_value) and lower(patient.first_name) = lower(last_value)
             and not exists (select 1 from identity.unknown_patients unknown_record
                                where unknown_record.patient_id = patient.id and unknown_record.status <> 'identified')
          union all
          select patient.id, 80, 'phone'
            from identity.patients patient
           where phone_hmacs is not null and patient.status = 'active'
             and patient.phone_lookup_hmac = any (phone_hmacs)
             and not exists (select 1 from identity.unknown_patients unknown_record
                                where unknown_record.patient_id = patient.id and unknown_record.status <> 'identified')
          union all
          select lookup.patient_id, 80, 'phone'
            from identity.desk_registration_phone_lookups lookup
            join identity.patients patient on patient.id = lookup.patient_id and patient.status = 'active'
           where phone_hmacs is not null and lookup.phone_lookup_hmac = any (phone_hmacs)
             and not exists (select 1 from identity.unknown_patients unknown_record
                                where unknown_record.patient_id = patient.id and unknown_record.status <> 'identified')
          union all
          -- An identified record's phone given at identify, held on its row (D2).
          select other_record.patient_id, 80, 'phone'
            from identity.unknown_patients other_record
            join identity.patients patient on patient.id = other_record.patient_id and patient.status = 'active'
           where phone_hmacs is not null and other_record.status = 'identified'
             and other_record.contact_phone_lookup_hmac = any (phone_hmacs)
        ) hits
       where hits.patient_id <> record_row.patient_id
         and identity.sealed_demo_patient(hits.patient_id) = demo_facility
         and identity.sealed_qa_patient(hits.patient_id) = qa_facility
       group by hits.patient_id
       order by max(hits.score) desc, hits.patient_id
       limit 20
    ) ranked;
  candidates_found := jsonb_array_length(candidate_json);
  -- Open registrations without a NIN, and other unknown records in review,
  -- that look like the same person, at facilities of this facility's seal
  -- only (a QA record never sees, or is seen by, a real one).
  select (select count(*)::integer
            from identity.registration_cases registration
           where registration.identity_evidence = 'none' and registration.status = 'review_required'
             and identity.sealed_qa_facility(registration.facility_id) = qa_facility
             and identity.sealed_demo_facility(registration.facility_id) = demo_facility
             and ((registration.dob = requested_dob and lower(registration.last_name) = lower(last_value))
                  or (phone_hmacs is not null and exists (
                    select 1 from identity.desk_registration_phone_lookups lookup
                     where lookup.registration_case_id = registration.id
                       and lookup.phone_lookup_hmac = any (phone_hmacs)))))
       + (select count(*)::integer
            from identity.unknown_patients other_record
           where other_record.status = 'sent_for_review' and other_record.patient_id <> record_row.patient_id
             and identity.sealed_qa_facility(other_record.facility_id) = qa_facility
             and identity.sealed_demo_facility(other_record.facility_id) = demo_facility
             and ((other_record.proposed_dob = requested_dob
                   and lower(other_record.proposed_last_name) = lower(last_value))
                  or (phone_hmacs is not null and other_record.contact_phone_lookup_hmac = any (phone_hmacs))))
    into open_cases;
  kinds := array_remove(array[
    case when exists (select 1 from jsonb_array_elements(candidate_json) item where item -> 'reasons' ? 'date_of_birth')
      then 'name_and_date_of_birth' end,
    case when exists (select 1 from jsonb_array_elements(candidate_json) item where item -> 'reasons' ? 'phone')
      then 'phone' end,
    case when open_cases > 0 then 'open_registration' end], null);
  identified := candidates_found = 0 and open_cases = 0;

  if identified then
    update identity.patients patient
       set first_name = first_value, last_name = last_value, full_name = first_value || ' ' || last_value,
           dob = requested_dob, gender = coalesce(requested_gender, patient.gender),
           updated_at = clock_timestamp(), row_version = patient.row_version + 1
     where patient.id = record_row.patient_id;
  end if;
  update identity.unknown_patients unknown_record
     set status = case when identified then 'identified' else 'sent_for_review' end,
         identified_by_account_id = actor.actor_account, identified_by_membership_id = actor.actor_membership,
         identified_at = clock_timestamp(), identify_idempotency_key = requested_idempotency_key,
         identify_request_sha256 = requested_request_sha256,
         proposed_first_name = first_value, proposed_last_name = last_value, proposed_dob = requested_dob,
         proposed_gender = requested_gender, contact_phone_ciphertext = requested_phone_ciphertext,
         contact_address_ciphertext = requested_address_ciphertext,
         contact_key_version = requested_contact_key_version, contact_phone_lookup_hmac = phone_hmacs[1],
         candidate_count = candidates_found,
         candidates = candidate_json,
         open_registration_count = open_cases,
         updated_at = clock_timestamp(), row_version = unknown_record.row_version + 1
   where unknown_record.patient_id = record_row.patient_id;
  perform identity.unknown_patient_audit(actor.actor_subject, actor.actor_account, actor.actor_membership,
    actor.actor_facility, actor.actor_organization, actor.actor_correlation, 'identity.unknown-patient.identify',
    'success', record_row.patient_id, null,
    jsonb_build_object('outcome', case when identified then 'identified' else 'sent_for_review' end,
      'candidateCount', candidates_found,
      'candidatePatientIds', (select coalesce(jsonb_agg(item -> 'patientId'), '[]'::jsonb)
                                from jsonb_array_elements(candidate_json) item),
      'openRegistrationCount', open_cases, 'duplicateKinds', to_jsonb(kinds), 'contactRecorded', has_contact));
  return query select case when identified then 'identified' else 'sent_for_review' end,
      card.patient_id, card.record_kind, card.label, card.display_name, card.sex, card.date_of_birth,
      card.dob_estimated, card.status, card.row_version, candidates_found, false
    from identity.unknown_patient_cards(array[record_row.patient_id]) card;
end
$fn$;

  create or replace function identity.decide_unknown_patient(requested_patient_id uuid, requested_decision text,
    requested_expected_version bigint, requested_reason text, requested_idempotency_key text,
    requested_request_sha256 text)
  returns table (outcome text, patient_id uuid, record_kind text, label text, display_name text, sex text,
    date_of_birth date, dob_estimated boolean, status text, row_version bigint, replayed boolean)
  language plpgsql
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
#variable_conflict use_column
declare
  actor record;
  reason_value text := btrim(coalesce(requested_reason, ''));
  action_value text;
  record_row identity.unknown_patients%rowtype;
  queue_entry record;
  queue_closed integer := 0;
begin
  select * into actor from identity.unknown_patient_actor('identity.registration.approve');
  if requested_decision is null or requested_decision not in ('confirm_separate', 'cancel') then
    raise exception using errcode = '22023', message = 'UNKNOWN_PATIENT_INVALID';
  end if;
  action_value := case requested_decision when 'confirm_separate' then 'identity.unknown-patient.confirm-separate'
                  else 'identity.unknown-patient.cancel' end;
  if requested_expected_version is null or length(reason_value) not between 8 and 500
     or coalesce(requested_idempotency_key, '') !~ '^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$'
     or coalesce(requested_request_sha256, '') !~ '^[0-9a-f]{64}$' then
    raise exception using errcode = '22023', message = 'UNKNOWN_PATIENT_INVALID';
  end if;
  select unknown_record.* into record_row from identity.unknown_patients unknown_record
   where unknown_record.patient_id = requested_patient_id and unknown_record.facility_id = actor.actor_facility
   for update;
  -- 0173 (ID-8b): a record merged into another (a live link in identity.patient_merges) is not found here. Read
  -- after the row lock, which approve takes too, so a merge approved meanwhile is seen.
  if found and exists (select 1 from identity.patient_merges merge_row
                        where merge_row.source_patient_id = record_row.patient_id and merge_row.status = 'merged') then
    record_row := null;
  end if;
  if record_row.patient_id is null then
    perform identity.unknown_patient_audit(actor.actor_subject, actor.actor_account, actor.actor_membership,
      actor.actor_facility, actor.actor_organization, actor.actor_correlation, action_value, 'denied', null, null,
      jsonb_build_object('refusal', 'not_found',
        'notFoundReason', case when exists (select 1 from identity.patient_merges merge_row
                                             where merge_row.source_patient_id = requested_patient_id
                                               and merge_row.status = 'merged') then 'merged'
          else identity.unknown_patient_missing_reason(requested_patient_id, actor.actor_facility) end));
    return query select 'not_found'::text, null::uuid, null::text, null::text, null::text, null::text, null::date,
      null::boolean, null::text, null::bigint, false;
    return;
  end if;
  if record_row.decision_idempotency_key = requested_idempotency_key then
    if record_row.decision_request_sha256 <> requested_request_sha256
       or record_row.decision is distinct from
          (case requested_decision when 'confirm_separate' then 'confirmed_separate' else 'cancelled' end) then
      raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    perform identity.unknown_patient_audit(actor.actor_subject, actor.actor_account, actor.actor_membership,
      actor.actor_facility, actor.actor_organization, actor.actor_correlation, action_value, 'success',
      record_row.patient_id, null, jsonb_build_object('replayed', true, 'status', record_row.status));
    return query select case when requested_decision = 'cancel' then 'cancelled' else 'identified' end,
        card.patient_id, card.record_kind, card.label, card.display_name, card.sex, card.date_of_birth,
        card.dob_estimated, card.status, card.row_version, true
      from identity.unknown_patient_cards(array[record_row.patient_id]) card;
    return;
  end if;
  if requested_decision = 'confirm_separate' then
    if record_row.status <> 'sent_for_review' then
      raise exception using errcode = 'P0001',
        message = case when record_row.status = 'cancelled' then 'UNKNOWN_PATIENT_CANCELLED'
                       else 'UNKNOWN_PATIENT_NOT_IN_REVIEW' end;
    end if;
    if record_row.identified_by_account_id = actor.actor_account then
      raise exception using errcode = '42501', message = 'UNKNOWN_PATIENT_SECOND_PERSON_REQUIRED';
    end if;
  else
    if record_row.status not in ('open', 'sent_for_review') then
      raise exception using errcode = 'P0001',
        message = case when record_row.status = 'cancelled' then 'UNKNOWN_PATIENT_CANCELLED'
                       else 'UNKNOWN_PATIENT_ALREADY_IDENTIFIED' end;
    end if;
  end if;
  if record_row.row_version <> requested_expected_version then
    raise exception using errcode = '40001', message = 'VERSION_CONFLICT';
  end if;

  if requested_decision = 'confirm_separate' then
    update identity.patients patient
       set first_name = record_row.proposed_first_name, last_name = record_row.proposed_last_name,
           full_name = record_row.proposed_first_name || ' ' || record_row.proposed_last_name,
           dob = record_row.proposed_dob, gender = coalesce(record_row.proposed_gender, patient.gender),
           updated_at = clock_timestamp(), row_version = patient.row_version + 1
     where patient.id = record_row.patient_id;
  else
    -- Nothing clinical may be attached, at any facility (D9). Only this
    -- check runs with the marker (D11).
    insert into ehr.unknown_patient_cancel_scans (backend_pid, transaction_started_at)
    values (pg_backend_pid(), transaction_timestamp()) on conflict do nothing;
    if exists (select 1 from ehr.encounters encounter
                where encounter.patient_id = record_row.patient_id
                  and encounter.status not in ('cancelled', 'entered_in_error'))
       or exists (select 1 from ehr.clinical_notes note where note.patient_id = record_row.patient_id)
       or exists (select 1 from ehr.vitals vital where vital.patient_id = record_row.patient_id)
       or exists (select 1 from ehr.prescriptions prescription where prescription.patient_id = record_row.patient_id)
       or exists (select 1 from ehr.lab_requests request where request.patient_id = record_row.patient_id)
       or exists (select 1 from ehr.diagnoses diagnosis where diagnosis.patient_id = record_row.patient_id)
       or exists (select 1 from ehr.recorded_allergies allergy where allergy.patient_id = record_row.patient_id)
       or exists (select 1 from ehr.documents document where document.patient_id = record_row.patient_id) then
      raise exception using errcode = 'P0001', message = 'UNKNOWN_PATIENT_HAS_RECORDS';
    end if;
    delete from ehr.unknown_patient_cancel_scans scan
     where scan.backend_pid = pg_backend_pid() and scan.transaction_started_at = transaction_timestamp();
    update identity.patients patient
       set status = 'inactive', updated_at = clock_timestamp(), row_version = patient.row_version + 1
     where patient.id = record_row.patient_id;
    -- An open waiting-list entry (0135) would point at a chart nobody can
    -- open: it is closed as cancelled, with 0135's own audit action.
    for queue_entry in
      update ehr.visit_queue entry
         set stage = 'cancelled', stage_changed_at = clock_timestamp(), closed_at = clock_timestamp(),
             updated_by_membership_id = actor.actor_membership, updated_at = clock_timestamp(),
             row_version = entry.row_version + 1
       where entry.patient_id = record_row.patient_id and entry.closed_at is null
      returning entry.id, entry.facility_id, entry.stage
    loop
      queue_closed := queue_closed + 1;
      insert into audit.events (
        correlation_id, actor_type, actor_subject, actor_account_id, actor_membership_id,
        organization_id, facility_id, patient_id, action, outcome, resource_type, resource_id,
        purpose_of_use, provenance, source_system, details
      ) values (
        actor.actor_correlation, 'staff', actor.actor_subject, actor.actor_account, actor.actor_membership,
        actor.actor_organization, queue_entry.facility_id, record_row.patient_id, 'ehr.visit-queue.update',
        'success', 'visit-queue-entry', queue_entry.id::text, 'healthcare-operations', 'application',
        'identity-api', jsonb_build_object('outcome', 'updated', 'stage', 'cancelled',
          'closedBy', 'identity.unknown-patient.cancel'));
    end loop;
  end if;
  update identity.unknown_patients unknown_record
     set status = case when requested_decision = 'cancel' then 'cancelled' else 'identified' end,
         decision = case when requested_decision = 'cancel' then 'cancelled' else 'confirmed_separate' end,
         decided_by_account_id = actor.actor_account, decided_by_membership_id = actor.actor_membership,
         decided_at = clock_timestamp(), decision_reason = reason_value,
         decision_idempotency_key = requested_idempotency_key, decision_request_sha256 = requested_request_sha256,
         -- A cancelled record keeps no held details or contact (D9).
         proposed_first_name = case when requested_decision = 'cancel' then null else unknown_record.proposed_first_name end,
         proposed_last_name = case when requested_decision = 'cancel' then null else unknown_record.proposed_last_name end,
         proposed_dob = case when requested_decision = 'cancel' then null else unknown_record.proposed_dob end,
         proposed_gender = case when requested_decision = 'cancel' then null else unknown_record.proposed_gender end,
         contact_phone_ciphertext = case when requested_decision = 'cancel' then null
                                         else unknown_record.contact_phone_ciphertext end,
         contact_address_ciphertext = case when requested_decision = 'cancel' then null
                                           else unknown_record.contact_address_ciphertext end,
         contact_key_version = case when requested_decision = 'cancel' then null else unknown_record.contact_key_version end,
         contact_phone_lookup_hmac = case when requested_decision = 'cancel' then null
                                          else unknown_record.contact_phone_lookup_hmac end,
         updated_at = clock_timestamp(), row_version = unknown_record.row_version + 1
   where unknown_record.patient_id = record_row.patient_id;
  perform identity.unknown_patient_audit(actor.actor_subject, actor.actor_account, actor.actor_membership,
    actor.actor_facility, actor.actor_organization, actor.actor_correlation, action_value, 'success',
    record_row.patient_id, reason_value,
    jsonb_build_object('previousStatus', record_row.status,
      'outcome', case when requested_decision = 'cancel' then 'cancelled' else 'identified' end)
      || case when requested_decision = 'cancel' then jsonb_build_object('waitingListEntriesClosed', queue_closed)
              else '{}'::jsonb end);
  return query select case when requested_decision = 'cancel' then 'cancelled' else 'identified' end,
      card.patient_id, card.record_kind, card.label, card.display_name, card.sex, card.date_of_birth,
      card.dob_estimated, card.status, card.row_version, false
    from identity.unknown_patient_cards(array[record_row.patient_id]) card;
end
$fn$;

  -- L5. The owner readers (0141's form): each becomes its table's owner's below.
  create function identity.record_merge_source_held(requested_patient_id uuid)
  returns boolean
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  begin
    return exists (select 1 from platform.legal_holds hold
                    where hold.released_at is null and hold.subject_type = 'patient'
                      and hold.subject_id = requested_patient_id);
  end
  $fn$;

  create function identity.record_merge_target_deletion_pending(requested_patient_id uuid)
  returns boolean
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  begin
    return exists (select 1 from identity.patient_account_deletion_requests deletion
                    where deletion.patient_id = requested_patient_id
                      and deletion.state in ('awaiting_confirmation', 'pending'));
  end
  $fn$;

  -- L6. Approve (identity.registration.approve; never the member who asked).
  create function identity.approve_patient_merge(requested_merge_id uuid, requested_expected_version bigint,
    requested_idempotency_key text, requested_request_sha256 text)
  returns table (merge jsonb, replayed boolean)
  language plpgsql
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  #variable_conflict use_column
  declare
    actor record;
    merge_row identity.patient_merges%rowtype;
    answer jsonb;
    merged_time timestamptz;
    locked_patient uuid;
    open_items text[] := array[]::text[];
    marked boolean;
    closed record;
    grants_closed integer := 0;
    requests_closed integer := 0;
    orders_in_work jsonb;
    orders_in_work_listed jsonb;
    orders_in_work_count integer;
  begin
    select * into actor from identity.patient_merge_actor();
    if not actor.can_approve then
      raise exception using errcode = '42501', message = 'MERGE_DENIED';
    end if;
    if requested_merge_id is null or requested_expected_version is null or requested_expected_version < 1
       or coalesce(requested_idempotency_key, '') !~ '^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$'
       or coalesce(requested_request_sha256, '') !~ '^[0-9a-f]{64}$' then
      raise exception using errcode = '22023', message = 'MERGE_INVALID';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('patient-merge-approve:' || actor.actor_account::text || ':'
      || requested_idempotency_key, 208));
    select found_row.* into merge_row from identity.patient_merges found_row
     where found_row.id = requested_merge_id and found_row.facility_id = actor.actor_facility
     for update;
    if not found then
      perform identity.patient_merge_refusal('P0001', 'MERGE_NOT_FOUND', null, null, null);
    end if;

    -- The key, once per account: the same approve answers again while the link stands.
    if merge_row.decision_idempotency_key = requested_idempotency_key
       and merge_row.decided_by_account_id = actor.actor_account then
      if merge_row.decision_request_sha256 <> requested_request_sha256 or merge_row.status not in ('merged', 'undone') then
        raise exception using errcode = '23505', message = 'IDEMPOTENCY_KEY_REUSED';
      end if;
      -- Undone since: refused as a fresh approve is, never answered "merged" again.
      if merge_row.status <> 'merged' then
        perform identity.patient_merge_refusal('P0001', 'MERGE_ALREADY_DECIDED', merge_row.id,
          merge_row.source_patient_id, merge_row.target_patient_id);
      end if;
      select item.item into answer from identity.patient_merge_items(array[merge_row.id], actor.actor_account) item;
      select count(*)::integer into grants_closed from identity.consent_grants grant_row
       where grant_row.patient_id = merge_row.source_patient_id and grant_row.revoked_at = merge_row.merged_at
         and grant_row.revoked_reason = 'Record merged';
      select count(*)::integer into requests_closed from identity.access_requests request_row
       where request_row.patient_id = merge_row.source_patient_id and request_row.status = 'expired'
         and request_row.updated_at = merge_row.merged_at;
      -- The source's own orders that can still send a notice to the doctor who asked for them (read again, as
      -- they are now): every own lab item (a result can still be released or corrected) and every own pharmacy
      -- claim not released, each with the account a notice goes to. Read under the cancel check's marker, held
      -- only around this read.
      marked := null;
      insert into ehr.unknown_patient_cancel_scans (backend_pid, transaction_started_at)
      values (pg_backend_pid(), transaction_timestamp()) on conflict do nothing
      returning true into marked;
      select coalesce(jsonb_agg(work.item order by work.rank_no), '[]'::jsonb),
             coalesce(jsonb_agg(work.item order by work.rank_no) filter (where work.rank_no <= 100), '[]'::jsonb),
             count(*)::integer
        into orders_in_work, orders_in_work_listed, orders_in_work_count
        from (select listed_work.item,
                     row_number() over (order by listed_work.kind, listed_work.work_item_id) as rank_no
                from (select 'lab'::text as kind, item.id as work_item_id,
                             jsonb_build_object('kind', 'lab', 'orderId', item.source_ehr_order_id, 'workItemId', item.id,
                               'facilityId', item.facility_id, 'requestedByAccountId', item.requested_by) as item
                        from lab.work_items item
                       where item.patient_id = merge_row.source_patient_id and item.order_route_id is null
                      union all
                      select 'pharmacy'::text, claim.work_item_id,
                             jsonb_build_object('kind', 'pharmacy', 'orderId', claim.prescription_id,
                               'workItemId', claim.work_item_id, 'facilityId', claim.facility_id,
                               'requestedByAccountId', prescription.created_by)
                        from identity.own_work_patients listed
                        join pharmacy.prescription_item_claims claim on claim.work_item_id = listed.work_item_id
                        left join ehr.prescriptions prescription on prescription.id = claim.prescription_id
                       where listed.kind = 'pharmacy' and listed.patient_id = merge_row.source_patient_id
                         and claim.order_route_id is null and claim.released_at is null) listed_work) work;
      if marked then
        delete from ehr.unknown_patient_cancel_scans scan
         where scan.backend_pid = pg_backend_pid() and scan.transaction_started_at = transaction_timestamp();
      end if;
      answer := answer || jsonb_build_object('grantsClosed', grants_closed, 'requestsClosed', requests_closed,
        'ordersInWork', orders_in_work, 'ordersInWorkCount', orders_in_work_count);
      perform identity.patient_merge_audit(actor, 'identity.patient-merge.approve', 'success',
        merge_row.source_patient_id, merge_row.id, null,
        jsonb_build_object('mergeId', merge_row.id, 'record', 'source', 'targetPatientId', merge_row.target_patient_id,
          'moves', answer -> 'moves', 'outcome', 'merged', 'undoUntil', merge_row.undo_until,
          'grantsClosed', grants_closed, 'requestsClosed', requests_closed, 'ordersInWork', orders_in_work_listed,
          'ordersInWorkCount', orders_in_work_count, 'replayed', true));
      perform identity.patient_merge_audit(actor, 'identity.patient-merge.approve', 'success',
        merge_row.target_patient_id, merge_row.id, null,
        jsonb_build_object('mergeId', merge_row.id, 'record', 'target', 'sourcePatientId', merge_row.source_patient_id,
          'outcome', 'merged', 'replayed', true));
      return query select answer, true;
      return;
    end if;
    if exists (select 1 from identity.patient_merges other_row
                where other_row.decided_by_account_id = actor.actor_account
                  and other_row.decision_idempotency_key = requested_idempotency_key) then
      raise exception using errcode = '23505', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    if merge_row.requested_by_account_id = actor.actor_account then
      perform identity.patient_merge_refusal('42501', 'MERGE_SECOND_PERSON_REQUIRED', merge_row.id,
        merge_row.source_patient_id, merge_row.target_patient_id);
    end if;
    if merge_row.status <> 'requested' then
      perform identity.patient_merge_refusal('P0001', 'MERGE_ALREADY_DECIDED', merge_row.id,
        merge_row.source_patient_id, merge_row.target_patient_id);
    end if;
    if merge_row.version <> requested_expected_version then
      perform identity.patient_merge_refusal('40001', 'VERSION_CONFLICT', merge_row.id, merge_row.source_patient_id,
        merge_row.target_patient_id);
    end if;

    -- The locks, in this order: the source's unknown record (identify and decide lock it first too), the source's
    -- request key (the request's), both allergy keys in UUID order (ehr-api's check), and last both records in UUID order,
    -- the source FOR UPDATE and the target FOR NO KEY UPDATE. FOR UPDATE conflicts with the KEY SHARE that a foreign
    -- key check takes: a transaction that has already written a row naming the source (a waiting-list entry, a
    -- grant, an access request, a clinical row) commits before anything below is read, so the checks see its row
    -- and the closes end it; one that writes such a row after this waits until approve commits. KEY SHARE does not
    -- conflict with the target's NO KEY UPDATE, and every taker of both rows takes them last, in UUID order. Not
    -- deadlock-free: an ehr-api create on the source (an allergy, or a prescription through its allergy check)
    -- inserts its ehr.idempotency_keys row, whose foreign key takes KEY SHARE on the source's row, before it takes
    -- the allergy key; racing this, it waits for the allergy key held here while this waits for FOR UPDATE.
    -- PostgreSQL cancels one (40P01) and nothing is half-written: usually this approve, which starts waiting first
    -- and which identity-api retries; rarely the create, which answers an error.
    perform 1 from identity.unknown_patients unknown_record
     where unknown_record.patient_id = merge_row.source_patient_id
     for update;
    perform pg_advisory_xact_lock(hashtextextended('patient-merge-source:' || merge_row.source_patient_id::text, 207));
    perform pg_advisory_xact_lock(hashtext('ehr.allergy:' || patient_key.id::text))
       from (select unnest(array[merge_row.source_patient_id, merge_row.target_patient_id]) as id order by 1) patient_key;
    for locked_patient in
      select patient_key.id from unnest(array[merge_row.source_patient_id, merge_row.target_patient_id]) patient_key(id)
       order by patient_key.id
    loop
      if locked_patient = merge_row.source_patient_id then
        perform 1 from identity.patients patient where patient.id = locked_patient for update;
      else
        perform 1 from identity.patients patient where patient.id = locked_patient for no key update;
      end if;
    end loop;

    -- After the locks: the request's source and target rules again.
    if identity.patient_merge_source_state(merge_row.source_patient_id, merge_row.facility_id) <> 'allowed' then
      perform identity.patient_merge_refusal('P0001', 'MERGE_SOURCE_NOT_ALLOWED', merge_row.id,
        merge_row.source_patient_id, merge_row.target_patient_id);
    end if;
    if not exists (select 1 from identity.patients patient
                    where patient.id = merge_row.target_patient_id and patient.status = 'active')
       or identity.patient_record_kind(merge_row.target_patient_id) is distinct from 'standard'
       or identity.sealed_demo_patient(merge_row.target_patient_id)
          is distinct from identity.sealed_demo_patient(merge_row.source_patient_id)
       or identity.sealed_qa_patient(merge_row.target_patient_id)
          is distinct from identity.sealed_qa_patient(merge_row.source_patient_id)
       or identity.sealed_demo_facility(actor.actor_facility) is distinct from identity.sealed_demo_patient(merge_row.target_patient_id)
       or identity.sealed_qa_facility(actor.actor_facility) is distinct from identity.sealed_qa_patient(merge_row.target_patient_id) then
      perform identity.patient_merge_refusal('P0001', 'MERGE_TARGET_NOT_ALLOWED', merge_row.id,
        merge_row.source_patient_id, merge_row.target_patient_id);
    end if;
    -- One step deep: a source that is the kept record of a live link.
    if exists (select 1 from identity.patient_merges live_row
                where live_row.target_patient_id = merge_row.source_patient_id and live_row.status = 'merged') then
      perform identity.patient_merge_refusal('P0001', 'MERGE_CHAIN', merge_row.id, merge_row.source_patient_id,
        merge_row.target_patient_id);
    end if;
    if identity.record_merge_source_held(merge_row.source_patient_id) then
      perform identity.patient_merge_refusal('P0001', 'MERGE_SOURCE_HELD', merge_row.id, merge_row.source_patient_id,
        merge_row.target_patient_id);
    end if;
    if identity.record_merge_target_deletion_pending(merge_row.target_patient_id) then
      perform identity.patient_merge_refusal('P0001', 'MERGE_TARGET_DELETION_PENDING', merge_row.id,
        merge_row.source_patient_id, merge_row.target_patient_id);
    end if;

    -- Q4: the source still in care. Nothing is closed here (the emergency board's mirror would close an ED record).
    if exists (select 1 from ehr.visit_queue entry
                where entry.patient_id = merge_row.source_patient_id and entry.closed_at is null) then
      open_items := open_items || 'waiting_list'::text;
    end if;
    if to_regclass('ehr.ed_attendances') is not null then
      if (select relation.relforcerowsecurity or not pg_has_role(current_user, relation.relowner, 'USAGE')
            from pg_class relation where relation.oid = to_regclass('ehr.ed_attendances')) then
        raise exception using errcode = '55000', message = 'MERGE_CARE_CHECK_UNAVAILABLE',
          detail = 'ehr.ed_attendances is not readable as this function''s owner';
      end if;
      execute 'select exists (select 1 from ehr.ed_attendances attendance '
        || 'where attendance.patient_id = $1 and attendance.status <> ''closed'')'
        into marked using merge_row.source_patient_id;
      if marked then
        open_items := open_items || 'emergency_department'::text;
      end if;
    end if;
    if to_regclass('ehr.appointments') is not null then
      if (select relation.relforcerowsecurity or not pg_has_role(current_user, relation.relowner, 'USAGE')
            from pg_class relation where relation.oid = to_regclass('ehr.appointments')) then
        raise exception using errcode = '55000', message = 'MERGE_CARE_CHECK_UNAVAILABLE',
          detail = 'ehr.appointments is not readable as this function''s owner';
      end if;
      -- What the appointments' check-in would still take: booked on today's Lagos date or later (its day, appointment_day, is the
      -- Lagos date of starts_at, which check-in compares with today's), so a booking that started earlier today
      -- counts; or today's appointment marked no-show today, which check-in still accepts on the same Lagos day.
      execute 'select exists (select 1 from ehr.appointments appointment '
        || 'where appointment.patient_id = $1 and ((appointment.status = ''booked'' '
        || 'and (appointment.starts_at at time zone ''Africa/Lagos'')::date >= (clock_timestamp() at time zone ''Africa/Lagos'')::date) '
        || 'or (appointment.status = ''no_show'' '
        || 'and (appointment.starts_at at time zone ''Africa/Lagos'')::date = (clock_timestamp() at time zone ''Africa/Lagos'')::date '
        || 'and (appointment.status_changed_at at time zone ''Africa/Lagos'')::date = (clock_timestamp() at time zone ''Africa/Lagos'')::date)))'
        into marked using merge_row.source_patient_id;
      if marked then
        open_items := open_items || 'appointments'::text;
      end if;
    end if;
    -- Open own-facility lab work: an open (active, on hold) lab request of the source that a facility's own lab has
    -- taken in (an own work item, no route, for that request). A request no lab has taken in carries over: the kept
    -- record's chart may cancel it (Q1). The no-route test is defence: a source never has an order route (a route
    -- needs the patient's app account, and a request refuses a source with one). The requests and the items are
    -- read through the unknown-record cancel check's marker (and L8 for lab.work_items), held only around this read.
    marked := null;
    insert into ehr.unknown_patient_cancel_scans (backend_pid, transaction_started_at)
    values (pg_backend_pid(), transaction_timestamp()) on conflict do nothing
    returning true into marked;
    if exists (select 1 from ehr.lab_requests request
                join lab.work_items item
                  on item.source_ehr_order_id = request.id and item.patient_id = request.patient_id
                 and item.facility_id = request.facility_id
                where request.patient_id = merge_row.source_patient_id and request.status in ('active', 'on_hold')
                  and item.order_route_id is null) then
      open_items := open_items || 'lab_work'::text;
    end if;
    if marked then
      delete from ehr.unknown_patient_cancel_scans scan
       where scan.backend_pid = pg_backend_pid() and scan.transaction_started_at = transaction_timestamp();
    end if;
    -- Open own pharmacy work, each by its own item: a pending own send, or an own item's claim neither released nor
    -- dispensed.
    if exists (select 1 from pharmacy.own_prescription_sends send_row
                where send_row.patient_id = merge_row.source_patient_id and send_row.state = 'pending')
       or exists (select 1 from identity.own_work_patients listed
                    join pharmacy.prescription_item_claims claim on claim.work_item_id = listed.work_item_id
                   where listed.kind = 'pharmacy' and listed.patient_id = merge_row.source_patient_id
                     and claim.order_route_id is null and claim.released_at is null and claim.dispensed_at is null) then
      open_items := open_items || 'pharmacy_work'::text;
    end if;
    if exists (select 1 from ehr.consultation_drafts draft
                where draft.patient_id = merge_row.source_patient_id and draft.expires_at > clock_timestamp()) then
      open_items := open_items || 'consultation_draft'::text;
    end if;
    if cardinality(open_items) > 0 then
      raise exception using errcode = 'P0001', message = 'MERGE_SOURCE_IN_CARE',
        detail = jsonb_build_object('mergeId', merge_row.id, 'sourcePatientId', merge_row.source_patient_id,
          'targetPatientId', merge_row.target_patient_id, 'open', to_jsonb(open_items))::text;
    end if;

    -- The link.
    merged_time := clock_timestamp();
    update identity.patient_merges merge_update
       set status = 'merged', decided_by_account_id = actor.actor_account,
           decided_by_membership_id = actor.actor_membership, decided_at = merged_time,
           decision_idempotency_key = requested_idempotency_key, decision_request_sha256 = requested_request_sha256,
           merged_at = merged_time, undo_until = merged_time + interval '30 days',
           version = merge_update.version + 1, updated_at = merged_time
     where merge_update.id = merge_row.id;
    update identity.patients patient
       set status = 'merged', updated_at = merged_time, row_version = patient.row_version + 1
     where patient.id = merge_row.source_patient_id;
    -- Every active grant on the source, at any facility, ends; one close row each (at the merge's facility, the
    -- grant's facility in details).
    for closed in
      update identity.consent_grants grant_row
         set status = 'revoked', revoked_at = merged_time, revoked_by = actor.actor_account,
             revoked_reason = 'Record merged', updated_at = merged_time, row_version = grant_row.row_version + 1
       where grant_row.patient_id = merge_row.source_patient_id and grant_row.status = 'active'
         and grant_row.expires_at > merged_time
      returning grant_row.id, grant_row.facility_id, grant_row.scope, grant_row.break_glass,
        grant_row.authorization_method
    loop
      grants_closed := grants_closed + 1;
      perform identity.patient_merge_audit(actor, 'identity.consent-grant.close', 'success',
        merge_row.source_patient_id, merge_row.id, 'Record merged',
        jsonb_build_object('mergeId', merge_row.id, 'grantId', closed.id, 'grantFacilityId', closed.facility_id,
          'access', case when closed.break_glass or closed.scope = 'break_glass' then 'break_glass'
                         when closed.authorization_method = 'own_facility' then 'own_facility' else 'consent' end,
          'scope', closed.scope, 'cause', 'record-merged', 'existing_closure', false));
    end loop;
    -- Every pending access request of the source expires (Q5, as the other closes do); one close row each.
    for closed in
      update identity.access_requests request_row
         set status = 'expired', updated_at = merged_time, row_version = request_row.row_version + 1
       where request_row.patient_id = merge_row.source_patient_id and request_row.status = 'pending'
      returning request_row.id, request_row.facility_id, request_row.scope
    loop
      requests_closed := requests_closed + 1;
      perform identity.patient_merge_audit(actor, 'identity.access-request.close', 'success',
        merge_row.source_patient_id, merge_row.id, 'Record merged',
        jsonb_build_object('mergeId', merge_row.id, 'accessRequestId', closed.id, 'requestFacilityId', closed.facility_id,
          'status', 'expired', 'scope', closed.scope, 'cause', 'record-merged'));
    end loop;

    -- The source's own orders that can still send a notice to the doctor who asked for them (read again, as
    -- they are now): every own lab item (a result can still be released or corrected) and every own pharmacy
    -- claim not released, each with the account a notice goes to. Read under the cancel check's marker, held
    -- only around this read.
    marked := null;
    insert into ehr.unknown_patient_cancel_scans (backend_pid, transaction_started_at)
    values (pg_backend_pid(), transaction_timestamp()) on conflict do nothing
    returning true into marked;
    select coalesce(jsonb_agg(work.item order by work.rank_no), '[]'::jsonb),
           coalesce(jsonb_agg(work.item order by work.rank_no) filter (where work.rank_no <= 100), '[]'::jsonb),
           count(*)::integer
      into orders_in_work, orders_in_work_listed, orders_in_work_count
      from (select listed_work.item,
                   row_number() over (order by listed_work.kind, listed_work.work_item_id) as rank_no
              from (select 'lab'::text as kind, item.id as work_item_id,
                           jsonb_build_object('kind', 'lab', 'orderId', item.source_ehr_order_id, 'workItemId', item.id,
                             'facilityId', item.facility_id, 'requestedByAccountId', item.requested_by) as item
                      from lab.work_items item
                     where item.patient_id = merge_row.source_patient_id and item.order_route_id is null
                    union all
                    select 'pharmacy'::text, claim.work_item_id,
                           jsonb_build_object('kind', 'pharmacy', 'orderId', claim.prescription_id,
                             'workItemId', claim.work_item_id, 'facilityId', claim.facility_id,
                             'requestedByAccountId', prescription.created_by)
                      from identity.own_work_patients listed
                      join pharmacy.prescription_item_claims claim on claim.work_item_id = listed.work_item_id
                      left join ehr.prescriptions prescription on prescription.id = claim.prescription_id
                     where listed.kind = 'pharmacy' and listed.patient_id = merge_row.source_patient_id
                       and claim.order_route_id is null and claim.released_at is null) listed_work) work;
    if marked then
      delete from ehr.unknown_patient_cancel_scans scan
       where scan.backend_pid = pg_backend_pid() and scan.transaction_started_at = transaction_timestamp();
    end if;
    select item.item into answer from identity.patient_merge_items(array[merge_row.id], actor.actor_account) item;
    answer := answer || jsonb_build_object('grantsClosed', grants_closed, 'requestsClosed', requests_closed,
      'ordersInWork', orders_in_work, 'ordersInWorkCount', orders_in_work_count);
    perform identity.patient_merge_audit(actor, 'identity.patient-merge.approve', 'success',
      merge_row.source_patient_id, merge_row.id, null,
      jsonb_build_object('mergeId', merge_row.id, 'record', 'source', 'targetPatientId', merge_row.target_patient_id,
        'moves', answer -> 'moves', 'outcome', 'merged', 'previousStatus', merge_row.status,
        'undoUntil', merged_time + interval '30 days', 'grantsClosed', grants_closed,
        'requestsClosed', requests_closed, 'ordersInWork', orders_in_work_listed,
        'ordersInWorkCount', orders_in_work_count, 'replayed', false));
    perform identity.patient_merge_audit(actor, 'identity.patient-merge.approve', 'success',
      merge_row.target_patient_id, merge_row.id, null,
      jsonb_build_object('mergeId', merge_row.id, 'record', 'target', 'sourcePatientId', merge_row.source_patient_id,
        'outcome', 'merged', 'replayed', false));
    return query select answer, false;
  end
  $fn$;

  -- L6. Undo (any approver at the facility, within 30 days, with a typed reason): unlink.
  create function identity.undo_patient_merge(requested_merge_id uuid, requested_expected_version bigint,
    requested_reason text, requested_idempotency_key text, requested_request_sha256 text)
  returns table (merge jsonb, replayed boolean)
  language plpgsql
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  #variable_conflict use_column
  declare
    actor record;
    reason_value text := btrim(coalesce(requested_reason, ''));
    merge_row identity.patient_merges%rowtype;
    answer jsonb;
    undone_time timestamptz;
    locked_patient uuid;
    source_status text;
    closed record;
    grants_closed integer := 0;
    requests_closed integer := 0;
    marked boolean;
    report jsonb;
    report_listed jsonb;
    report_summary jsonb;
  begin
    select * into actor from identity.patient_merge_actor();
    if not actor.can_approve then
      raise exception using errcode = '42501', message = 'MERGE_DENIED';
    end if;
    if requested_merge_id is null or requested_expected_version is null or requested_expected_version < 1
       or length(reason_value) not between 8 and 500
       or coalesce(requested_idempotency_key, '') !~ '^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$'
       or coalesce(requested_request_sha256, '') !~ '^[0-9a-f]{64}$' then
      raise exception using errcode = '22023', message = 'MERGE_INVALID';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('patient-merge-undo:' || actor.actor_account::text || ':'
      || requested_idempotency_key, 208));
    select found_row.* into merge_row from identity.patient_merges found_row
     where found_row.id = requested_merge_id and found_row.facility_id = actor.actor_facility
     for update;
    if not found then
      perform identity.patient_merge_refusal('P0001', 'MERGE_NOT_FOUND', null, null, null);
    end if;
    if merge_row.undo_idempotency_key = requested_idempotency_key
       and merge_row.undone_by_account_id = actor.actor_account then
      if merge_row.undo_request_sha256 <> requested_request_sha256 or merge_row.status <> 'undone' then
        raise exception using errcode = '23505', message = 'IDEMPOTENCY_KEY_REUSED';
      end if;
      select item.item into answer from identity.patient_merge_items(array[merge_row.id], actor.actor_account) item;
      select count(*)::integer into grants_closed from identity.consent_grants grant_row
       where grant_row.patient_id = merge_row.source_patient_id and grant_row.revoked_at = merge_row.undone_at
         and grant_row.revoked_reason = 'Record merged';
      select count(*)::integer into requests_closed from identity.access_requests request_row
       where request_row.patient_id = merge_row.source_patient_id and request_row.status = 'expired'
         and request_row.updated_at = merge_row.undone_at;
      -- The same window again: version rows never change, so the report is the same.
      -- The undo report, for a clinician to review (nothing is reverted and nothing clinical is deleted): from the
      -- version rows over the link's life, each change of a source row then (the kept record's chart writes a source
      -- row only by the five named corrections) and each change of a kept record's row then (its own rows too), each
      -- sorted by the change, and each row created on the kept record then. Ids, kinds, statuses, times and who only.
      -- Read under the cancel check's marker, held only around this read.
      marked := null;
      insert into ehr.unknown_patient_cancel_scans (backend_pid, transaction_started_at)
      values (pg_backend_pid(), transaction_timestamp()) on conflict do nothing
      returning true into marked;
      with changed as (
        select version_row.id as seq, version_row.recorded_at as at, version_row.resource_type,
               version_row.resource_id, version_row.version_no, version_row.changed_by,
               version_row.changed_by_membership_id, version_row.facility_id,
               case when version_row.patient_id = merge_row.source_patient_id then 'correctionsDuringLink'
                    when version_row.operation = 'update' then 'keptRecordChanges'
                    else 'writtenOnKeptRecord' end as part,
               case when version_row.resource_type = 'diagnoses' then version_row.resulting_state ->> 'verification_status'
                    else version_row.resulting_state ->> 'status' end as status,
               case when version_row.resource_type = 'diagnoses' then version_row.prior_state ->> 'verification_status'
                    else version_row.prior_state ->> 'status' end as previous_status
          from ehr.record_versions version_row
         where version_row.patient_id in (merge_row.source_patient_id, merge_row.target_patient_id)
           and version_row.recorded_at >= merge_row.merged_at and version_row.recorded_at <= merge_row.undone_at
           and version_row.resource_type in ('recorded_allergies', 'prescriptions', 'diagnoses', 'lab_requests',
                                             'encounters')
           and (version_row.operation = 'update' or version_row.patient_id = merge_row.target_patient_id)),
      sorted as (
        select changed.*,
               case when changed.part = 'writtenOnKeptRecord'
                      then case changed.resource_type when 'recorded_allergies' then 'allergies'
                             when 'diagnoses' then 'diagnoses' when 'prescriptions' then 'prescriptions'
                             when 'lab_requests' then 'labRequests' else 'visits' end
                    when changed.status is not distinct from changed.previous_status then 'otherChanges'
                    when changed.resource_type = 'recorded_allergies' and changed.status = 'entered_in_error'
                      then 'allergiesEnteredInError'
                    when changed.resource_type = 'prescriptions' and changed.status in ('on_hold', 'cancelled')
                      then 'medicinesStoppedOrHeld'
                    when changed.resource_type = 'diagnoses' and changed.status = 'entered_in_error'
                      then 'diagnosesEnteredInError'
                    when changed.resource_type = 'lab_requests' and changed.status = 'cancelled'
                      then 'labRequestsCancelled'
                    when changed.resource_type = 'encounters' and changed.status in ('completed', 'cancelled')
                      then 'visitsEnded'
                    else 'otherChanges' end as list
          from changed),
      ranked as (
        select sorted.part, sorted.list, sorted.at, sorted.seq,
               jsonb_build_object('id', sorted.resource_id,
                 'kind', case sorted.resource_type when 'recorded_allergies' then 'allergy'
                           when 'prescriptions' then 'prescription' when 'diagnoses' then 'diagnosis'
                           when 'lab_requests' then 'labRequest' else 'visit' end,
                 'status', sorted.status, 'versionNo', sorted.version_no, 'at', sorted.at,
                 'byAccountId', sorted.changed_by, 'byMembershipId', sorted.changed_by_membership_id,
                 'facilityId', sorted.facility_id)
               || case when sorted.part <> 'writtenOnKeptRecord'
                         then jsonb_build_object('previousStatus', sorted.previous_status)
                       else '{}'::jsonb end as item,
               row_number() over (order by array_position(array['correctionsDuringLink', 'keptRecordChanges',
                 'writtenOnKeptRecord'], sorted.part), array_position(array['allergiesEnteredInError',
                 'medicinesStoppedOrHeld', 'diagnosesEnteredInError', 'labRequestsCancelled', 'visitsEnded',
                 'otherChanges', 'allergies', 'diagnoses', 'prescriptions', 'labRequests', 'visits'], sorted.list),
                 sorted.at, sorted.seq) as rank_no
          from sorted),
      grouped as (
        select ranked.part, ranked.list, count(*)::integer as entries,
               jsonb_agg(ranked.item order by ranked.at, ranked.seq) as items,
               coalesce(jsonb_agg(ranked.item order by ranked.at, ranked.seq) filter (where ranked.rank_no <= 100),
                 '[]'::jsonb) as listed_items
          from ranked
         group by ranked.part, ranked.list)
      select jsonb_build_object(
               'correctionsDuringLink', '{"allergiesEnteredInError": [], "medicinesStoppedOrHeld": [],
                 "diagnosesEnteredInError": [], "labRequestsCancelled": [], "visitsEnded": [], "otherChanges": []}'::jsonb
                 || coalesce(jsonb_object_agg(grouped.list, grouped.items)
                               filter (where grouped.part = 'correctionsDuringLink'), '{}'::jsonb),
               'keptRecordChanges', '{"allergiesEnteredInError": [], "medicinesStoppedOrHeld": [],
                 "diagnosesEnteredInError": [], "labRequestsCancelled": [], "visitsEnded": [], "otherChanges": []}'::jsonb
                 || coalesce(jsonb_object_agg(grouped.list, grouped.items)
                               filter (where grouped.part = 'keptRecordChanges'), '{}'::jsonb),
               'writtenOnKeptRecord', '{"allergies": [], "diagnoses": [], "prescriptions": [], "labRequests": [],
                 "visits": []}'::jsonb
                 || coalesce(jsonb_object_agg(grouped.list, grouped.items)
                               filter (where grouped.part = 'writtenOnKeptRecord'), '{}'::jsonb)),
             jsonb_build_object(
               'correctionsDuringLink', '{"allergiesEnteredInError": [], "medicinesStoppedOrHeld": [],
                 "diagnosesEnteredInError": [], "labRequestsCancelled": [], "visitsEnded": [], "otherChanges": []}'::jsonb
                 || coalesce(jsonb_object_agg(grouped.list, grouped.listed_items)
                               filter (where grouped.part = 'correctionsDuringLink'), '{}'::jsonb),
               'keptRecordChanges', '{"allergiesEnteredInError": [], "medicinesStoppedOrHeld": [],
                 "diagnosesEnteredInError": [], "labRequestsCancelled": [], "visitsEnded": [], "otherChanges": []}'::jsonb
                 || coalesce(jsonb_object_agg(grouped.list, grouped.listed_items)
                               filter (where grouped.part = 'keptRecordChanges'), '{}'::jsonb),
               'writtenOnKeptRecord', '{"allergies": [], "diagnoses": [], "prescriptions": [], "labRequests": [],
                 "visits": []}'::jsonb
                 || coalesce(jsonb_object_agg(grouped.list, grouped.listed_items)
                               filter (where grouped.part = 'writtenOnKeptRecord'), '{}'::jsonb)),
             jsonb_build_object('from', merge_row.merged_at, 'until', merge_row.undone_at,
               'counts', jsonb_build_object(
                 'correctionsDuringLink', '{"allergiesEnteredInError": 0, "medicinesStoppedOrHeld": 0,
                   "diagnosesEnteredInError": 0, "labRequestsCancelled": 0, "visitsEnded": 0, "otherChanges": 0}'::jsonb
                   || coalesce(jsonb_object_agg(grouped.list, grouped.entries)
                                 filter (where grouped.part = 'correctionsDuringLink'), '{}'::jsonb),
                 'keptRecordChanges', '{"allergiesEnteredInError": 0, "medicinesStoppedOrHeld": 0,
                   "diagnosesEnteredInError": 0, "labRequestsCancelled": 0, "visitsEnded": 0, "otherChanges": 0}'::jsonb
                   || coalesce(jsonb_object_agg(grouped.list, grouped.entries)
                                 filter (where grouped.part = 'keptRecordChanges'), '{}'::jsonb),
                 'writtenOnKeptRecord', '{"allergies": 0, "diagnoses": 0, "prescriptions": 0, "labRequests": 0,
                   "visits": 0}'::jsonb
                   || coalesce(jsonb_object_agg(grouped.list, grouped.entries)
                                 filter (where grouped.part = 'writtenOnKeptRecord'), '{}'::jsonb)),
               'reviewItems', coalesce(sum(grouped.entries), 0)::integer)
        into report, report_listed, report_summary
        from grouped;
      if marked then
        delete from ehr.unknown_patient_cancel_scans scan
         where scan.backend_pid = pg_backend_pid() and scan.transaction_started_at = transaction_timestamp();
      end if;
      answer := answer || jsonb_build_object('grantsClosed', grants_closed, 'requestsClosed', requests_closed,
        'undoReport', report_summary || report || jsonb_build_object('listed', report_summary -> 'reviewItems',
          'complete', true));
      perform identity.patient_merge_audit(actor, 'identity.patient-merge.undo', 'success', merge_row.source_patient_id,
        merge_row.id, merge_row.undo_reason,
        jsonb_build_object('mergeId', merge_row.id, 'record', 'source', 'targetPatientId', merge_row.target_patient_id,
          'outcome', 'undone', 'grantsClosed', grants_closed, 'requestsClosed', requests_closed,
          'undoReport', report_summary || report_listed || jsonb_build_object(
            'listed', least((report_summary ->> 'reviewItems')::integer, 100),
            'complete', (report_summary ->> 'reviewItems')::integer <= 100),
          'replayed', true));
      perform identity.patient_merge_audit(actor, 'identity.patient-merge.undo', 'success', merge_row.target_patient_id,
        merge_row.id, merge_row.undo_reason,
        jsonb_build_object('mergeId', merge_row.id, 'record', 'target', 'sourcePatientId', merge_row.source_patient_id,
          'outcome', 'undone', 'undoReport', report_summary, 'replayed', true));
      return query select answer, true;
      return;
    end if;
    if exists (select 1 from identity.patient_merges other_row
                where other_row.undone_by_account_id = actor.actor_account
                  and other_row.undo_idempotency_key = requested_idempotency_key) then
      raise exception using errcode = '23505', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    if merge_row.status <> 'merged' then
      perform identity.patient_merge_refusal('P0001', 'MERGE_NOT_MERGED', merge_row.id, merge_row.source_patient_id,
        merge_row.target_patient_id);
    end if;
    if clock_timestamp() >= merge_row.undo_until then
      perform identity.patient_merge_refusal('P0001', 'MERGE_UNDO_EXPIRED', merge_row.id, merge_row.source_patient_id,
        merge_row.target_patient_id);
    end if;
    if merge_row.version <> requested_expected_version then
      perform identity.patient_merge_refusal('40001', 'VERSION_CONFLICT', merge_row.id, merge_row.source_patient_id,
        merge_row.target_patient_id);
    end if;

    -- Approve's locks, in approve's order (the source's row FOR UPDATE, so a grant or request still being written on
    -- it commits before the sweep below reads). Not deadlock-free either (see approve's), but a create on a merged
    -- source is refused before it writes, so the cycle approve can meet needs a create here that cannot run.
    perform 1 from identity.unknown_patients unknown_record
     where unknown_record.patient_id = merge_row.source_patient_id
     for update;
    perform pg_advisory_xact_lock(hashtextextended('patient-merge-source:' || merge_row.source_patient_id::text, 207));
    perform pg_advisory_xact_lock(hashtext('ehr.allergy:' || patient_key.id::text))
       from (select unnest(array[merge_row.source_patient_id, merge_row.target_patient_id]) as id order by 1) patient_key;
    for locked_patient in
      select patient_key.id from unnest(array[merge_row.source_patient_id, merge_row.target_patient_id]) patient_key(id)
       order by patient_key.id
    loop
      if locked_patient = merge_row.source_patient_id then
        perform 1 from identity.patients patient where patient.id = locked_patient for update;
      else
        perform 1 from identity.patients patient where patient.id = locked_patient for no key update;
      end if;
    end loop;

    undone_time := clock_timestamp();
    update identity.patient_merges merge_update
       set status = 'undone', undone_at = undone_time, undone_by_account_id = actor.actor_account,
           undone_by_membership_id = actor.actor_membership, undo_reason = reason_value,
           undo_idempotency_key = requested_idempotency_key, undo_request_sha256 = requested_request_sha256,
           version = merge_update.version + 1, updated_at = undone_time
     where merge_update.id = merge_row.id;
    -- What a grant maker or an access request racing approve left on the source (they read its status as active
    -- before approve's locks and wrote after them; while the link stood nothing else could write them): every grant
    -- still active ends and every pending request expires, as at the merge, with one close row each. Before the
    -- source is a record of its own again, so none of them opens it afterwards.
    for closed in
      update identity.consent_grants grant_row
         set status = 'revoked', revoked_at = undone_time, revoked_by = actor.actor_account,
             revoked_reason = 'Record merged', updated_at = undone_time, row_version = grant_row.row_version + 1
       where grant_row.patient_id = merge_row.source_patient_id and grant_row.status = 'active'
         and grant_row.expires_at > undone_time
      returning grant_row.id, grant_row.facility_id, grant_row.scope, grant_row.break_glass,
        grant_row.authorization_method
    loop
      grants_closed := grants_closed + 1;
      perform identity.patient_merge_audit(actor, 'identity.consent-grant.close', 'success',
        merge_row.source_patient_id, merge_row.id, 'Record merged',
        jsonb_build_object('mergeId', merge_row.id, 'grantId', closed.id, 'grantFacilityId', closed.facility_id,
          'access', case when closed.break_glass or closed.scope = 'break_glass' then 'break_glass'
                         when closed.authorization_method = 'own_facility' then 'own_facility' else 'consent' end,
          'scope', closed.scope, 'cause', 'record-merged', 'existing_closure', false));
    end loop;
    for closed in
      update identity.access_requests request_row
         set status = 'expired', updated_at = undone_time, row_version = request_row.row_version + 1
       where request_row.patient_id = merge_row.source_patient_id and request_row.status = 'pending'
      returning request_row.id, request_row.facility_id, request_row.scope
    loop
      requests_closed := requests_closed + 1;
      perform identity.patient_merge_audit(actor, 'identity.access-request.close', 'success',
        merge_row.source_patient_id, merge_row.id, 'Record merged',
        jsonb_build_object('mergeId', merge_row.id, 'accessRequestId', closed.id, 'requestFacilityId', closed.facility_id,
          'status', 'expired', 'scope', closed.scope, 'cause', 'record-merged'));
    end loop;
    -- The source is a record of its own again (when nothing else changed its status meanwhile). Grants ended at the
    -- merge are not restored.
    update identity.patients patient
       set status = 'active', updated_at = undone_time, row_version = patient.row_version + 1
     where patient.id = merge_row.source_patient_id and patient.status = 'merged';
    select patient.status into source_status from identity.patients patient where patient.id = merge_row.source_patient_id;
    -- The undo report, for a clinician to review (nothing is reverted and nothing clinical is deleted): from the
    -- version rows over the link's life, each change of a source row then (the kept record's chart writes a source
    -- row only by the five named corrections) and each change of a kept record's row then (its own rows too), each
    -- sorted by the change, and each row created on the kept record then. Ids, kinds, statuses, times and who only.
    -- Read under the cancel check's marker, held only around this read.
    marked := null;
    insert into ehr.unknown_patient_cancel_scans (backend_pid, transaction_started_at)
    values (pg_backend_pid(), transaction_timestamp()) on conflict do nothing
    returning true into marked;
    with changed as (
      select version_row.id as seq, version_row.recorded_at as at, version_row.resource_type,
             version_row.resource_id, version_row.version_no, version_row.changed_by,
             version_row.changed_by_membership_id, version_row.facility_id,
             case when version_row.patient_id = merge_row.source_patient_id then 'correctionsDuringLink'
                  when version_row.operation = 'update' then 'keptRecordChanges'
                  else 'writtenOnKeptRecord' end as part,
             case when version_row.resource_type = 'diagnoses' then version_row.resulting_state ->> 'verification_status'
                  else version_row.resulting_state ->> 'status' end as status,
             case when version_row.resource_type = 'diagnoses' then version_row.prior_state ->> 'verification_status'
                  else version_row.prior_state ->> 'status' end as previous_status
        from ehr.record_versions version_row
       where version_row.patient_id in (merge_row.source_patient_id, merge_row.target_patient_id)
         and version_row.recorded_at >= merge_row.merged_at and version_row.recorded_at <= undone_time
         and version_row.resource_type in ('recorded_allergies', 'prescriptions', 'diagnoses', 'lab_requests',
                                           'encounters')
         and (version_row.operation = 'update' or version_row.patient_id = merge_row.target_patient_id)),
    sorted as (
      select changed.*,
             case when changed.part = 'writtenOnKeptRecord'
                    then case changed.resource_type when 'recorded_allergies' then 'allergies'
                           when 'diagnoses' then 'diagnoses' when 'prescriptions' then 'prescriptions'
                           when 'lab_requests' then 'labRequests' else 'visits' end
                  when changed.status is not distinct from changed.previous_status then 'otherChanges'
                  when changed.resource_type = 'recorded_allergies' and changed.status = 'entered_in_error'
                    then 'allergiesEnteredInError'
                  when changed.resource_type = 'prescriptions' and changed.status in ('on_hold', 'cancelled')
                    then 'medicinesStoppedOrHeld'
                  when changed.resource_type = 'diagnoses' and changed.status = 'entered_in_error'
                    then 'diagnosesEnteredInError'
                  when changed.resource_type = 'lab_requests' and changed.status = 'cancelled'
                    then 'labRequestsCancelled'
                  when changed.resource_type = 'encounters' and changed.status in ('completed', 'cancelled')
                    then 'visitsEnded'
                  else 'otherChanges' end as list
        from changed),
    ranked as (
      select sorted.part, sorted.list, sorted.at, sorted.seq,
             jsonb_build_object('id', sorted.resource_id,
               'kind', case sorted.resource_type when 'recorded_allergies' then 'allergy'
                         when 'prescriptions' then 'prescription' when 'diagnoses' then 'diagnosis'
                         when 'lab_requests' then 'labRequest' else 'visit' end,
               'status', sorted.status, 'versionNo', sorted.version_no, 'at', sorted.at,
               'byAccountId', sorted.changed_by, 'byMembershipId', sorted.changed_by_membership_id,
               'facilityId', sorted.facility_id)
             || case when sorted.part <> 'writtenOnKeptRecord'
                       then jsonb_build_object('previousStatus', sorted.previous_status)
                     else '{}'::jsonb end as item,
             row_number() over (order by array_position(array['correctionsDuringLink', 'keptRecordChanges',
               'writtenOnKeptRecord'], sorted.part), array_position(array['allergiesEnteredInError',
               'medicinesStoppedOrHeld', 'diagnosesEnteredInError', 'labRequestsCancelled', 'visitsEnded',
               'otherChanges', 'allergies', 'diagnoses', 'prescriptions', 'labRequests', 'visits'], sorted.list),
               sorted.at, sorted.seq) as rank_no
        from sorted),
    grouped as (
      select ranked.part, ranked.list, count(*)::integer as entries,
             jsonb_agg(ranked.item order by ranked.at, ranked.seq) as items,
             coalesce(jsonb_agg(ranked.item order by ranked.at, ranked.seq) filter (where ranked.rank_no <= 100),
               '[]'::jsonb) as listed_items
        from ranked
       group by ranked.part, ranked.list)
    select jsonb_build_object(
             'correctionsDuringLink', '{"allergiesEnteredInError": [], "medicinesStoppedOrHeld": [],
               "diagnosesEnteredInError": [], "labRequestsCancelled": [], "visitsEnded": [], "otherChanges": []}'::jsonb
               || coalesce(jsonb_object_agg(grouped.list, grouped.items)
                             filter (where grouped.part = 'correctionsDuringLink'), '{}'::jsonb),
             'keptRecordChanges', '{"allergiesEnteredInError": [], "medicinesStoppedOrHeld": [],
               "diagnosesEnteredInError": [], "labRequestsCancelled": [], "visitsEnded": [], "otherChanges": []}'::jsonb
               || coalesce(jsonb_object_agg(grouped.list, grouped.items)
                             filter (where grouped.part = 'keptRecordChanges'), '{}'::jsonb),
             'writtenOnKeptRecord', '{"allergies": [], "diagnoses": [], "prescriptions": [], "labRequests": [],
               "visits": []}'::jsonb
               || coalesce(jsonb_object_agg(grouped.list, grouped.items)
                             filter (where grouped.part = 'writtenOnKeptRecord'), '{}'::jsonb)),
           jsonb_build_object(
             'correctionsDuringLink', '{"allergiesEnteredInError": [], "medicinesStoppedOrHeld": [],
               "diagnosesEnteredInError": [], "labRequestsCancelled": [], "visitsEnded": [], "otherChanges": []}'::jsonb
               || coalesce(jsonb_object_agg(grouped.list, grouped.listed_items)
                             filter (where grouped.part = 'correctionsDuringLink'), '{}'::jsonb),
             'keptRecordChanges', '{"allergiesEnteredInError": [], "medicinesStoppedOrHeld": [],
               "diagnosesEnteredInError": [], "labRequestsCancelled": [], "visitsEnded": [], "otherChanges": []}'::jsonb
               || coalesce(jsonb_object_agg(grouped.list, grouped.listed_items)
                             filter (where grouped.part = 'keptRecordChanges'), '{}'::jsonb),
             'writtenOnKeptRecord', '{"allergies": [], "diagnoses": [], "prescriptions": [], "labRequests": [],
               "visits": []}'::jsonb
               || coalesce(jsonb_object_agg(grouped.list, grouped.listed_items)
                             filter (where grouped.part = 'writtenOnKeptRecord'), '{}'::jsonb)),
           jsonb_build_object('from', merge_row.merged_at, 'until', undone_time,
             'counts', jsonb_build_object(
               'correctionsDuringLink', '{"allergiesEnteredInError": 0, "medicinesStoppedOrHeld": 0,
                 "diagnosesEnteredInError": 0, "labRequestsCancelled": 0, "visitsEnded": 0, "otherChanges": 0}'::jsonb
                 || coalesce(jsonb_object_agg(grouped.list, grouped.entries)
                               filter (where grouped.part = 'correctionsDuringLink'), '{}'::jsonb),
               'keptRecordChanges', '{"allergiesEnteredInError": 0, "medicinesStoppedOrHeld": 0,
                 "diagnosesEnteredInError": 0, "labRequestsCancelled": 0, "visitsEnded": 0, "otherChanges": 0}'::jsonb
                 || coalesce(jsonb_object_agg(grouped.list, grouped.entries)
                               filter (where grouped.part = 'keptRecordChanges'), '{}'::jsonb),
               'writtenOnKeptRecord', '{"allergies": 0, "diagnoses": 0, "prescriptions": 0, "labRequests": 0,
                 "visits": 0}'::jsonb
                 || coalesce(jsonb_object_agg(grouped.list, grouped.entries)
                               filter (where grouped.part = 'writtenOnKeptRecord'), '{}'::jsonb)),
             'reviewItems', coalesce(sum(grouped.entries), 0)::integer)
      into report, report_listed, report_summary
      from grouped;
    if marked then
      delete from ehr.unknown_patient_cancel_scans scan
       where scan.backend_pid = pg_backend_pid() and scan.transaction_started_at = transaction_timestamp();
    end if;
    select item.item into answer from identity.patient_merge_items(array[merge_row.id], actor.actor_account) item;
    answer := answer || jsonb_build_object('grantsClosed', grants_closed, 'requestsClosed', requests_closed,
      'undoReport', report_summary || report || jsonb_build_object('listed', report_summary -> 'reviewItems',
        'complete', true));
    perform identity.patient_merge_audit(actor, 'identity.patient-merge.undo', 'success', merge_row.source_patient_id,
      merge_row.id, reason_value,
      jsonb_build_object('mergeId', merge_row.id, 'record', 'source', 'targetPatientId', merge_row.target_patient_id,
        'outcome', 'undone', 'previousStatus', merge_row.status, 'sourceStatus', source_status,
        'grantsClosed', grants_closed, 'requestsClosed', requests_closed,
        'undoReport', report_summary || report_listed || jsonb_build_object(
          'listed', least((report_summary ->> 'reviewItems')::integer, 100),
          'complete', (report_summary ->> 'reviewItems')::integer <= 100),
        'replayed', false));
    perform identity.patient_merge_audit(actor, 'identity.patient-merge.undo', 'success', merge_row.target_patient_id,
      merge_row.id, reason_value,
      jsonb_build_object('mergeId', merge_row.id, 'record', 'target', 'sourcePatientId', merge_row.source_patient_id,
        'outcome', 'undone', 'undoReport', report_summary, 'replayed', false));
    return query select answer, false;
  end
  $fn$;

  -- L7. The patient's access log: 0138's text and two kinds from the kept record's merge rows.
  create or replace function identity.patient_self_access_log(requested_subject text, requested_session uuid,
    requested_limit integer, before_occurred_at timestamp with time zone, before_sequence_id bigint)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
declare
  patient_id_value uuid := identity.patient_self_session(requested_subject, requested_session);
  bounded_limit integer := least(greatest(coalesce(requested_limit, 50), 1), 100);
  scan_cap constant integer := 2000;
  scanned integer;
  oldest_cursor text;
  all_islands jsonb;
  island_count integer;
  take_count integer;
  next_cursor jsonb;
  entries jsonb;
begin
  if patient_id_value is null then return null; end if;
  if (before_occurred_at is null) <> (before_sequence_id is null) then
    raise exception using errcode = '22023', message = 'ACCESS_LOG_CURSOR_INVALID';
  end if;
  with raw as materialized (
    select event.sequence_id, event.event_id, event.occurred_at, event.action, event.outcome,
           event.provenance, event.actor_type, event.actor_account_id, event.actor_membership_id,
           event.facility_id,
           -- 0138: a desk link's outcome (nin_linked, or already_linked).
           case when event.action = 'identity.patient.nin-link' then event.details ->> 'outcome' end as link_outcome,
           -- 0173 (ID-8b): which record a merge's or an undo's row is written for (source or target); a replay's
           -- row is not a second merge.
           case when event.action in ('identity.patient-merge.approve', 'identity.patient-merge.undo')
                 and event.details ->> 'replayed' = 'false'
             then event.details ->> 'record' end as merge_record
      from audit.events event
     where event.patient_id = patient_id_value
       and (before_occurred_at is null
         or (event.occurred_at, event.sequence_id) < (before_occurred_at, before_sequence_id))
     order by event.occurred_at desc, event.sequence_id desc
     limit scan_cap
  ), classified as materialized (
    -- Materialized, so that each row's kind is computed once.
    select raw.*, kinds.kind
      from raw
      cross join lateral (select case
        when raw.outcome <> 'success' or raw.provenance <> 'application' then null
        -- The interceptor's rows and the authorization checks, most of a
        -- chart's rows, without a regular expression.
        when raw.action like 'api.%' or raw.action like '%.request'
          or raw.action = 'identity.authorization.check' then null
        when raw.actor_type = 'staff' and raw.action = 'identity.break-glass.activate' then 'emergency_access'
        -- 0132 (owner Q104 of 18 November 2026): "Found in an emergency search at <facility>".
        when raw.actor_type = 'staff' and raw.action = 'identity.patient.emergency-search.shown'
          then 'found_in_emergency_search'
        -- 0138 (ID-6): "NIN added at <facility>", when a desk linked the NIN.
        when raw.actor_type = 'staff' and raw.action = 'identity.patient.nin-link'
          and raw.link_outcome = 'nin_linked' then 'nin_added'
        -- 0173 (ID-8b): "Records from another record were added to yours at <facility>", and the undo of that;
        -- the kept record's (target's) rows only.
        when raw.actor_type = 'staff' and raw.action = 'identity.patient-merge.approve'
          and raw.merge_record = 'target' then 'records_merged_in'
        when raw.actor_type = 'staff' and raw.action = 'identity.patient-merge.undo'
          and raw.merge_record = 'target' then 'records_merge_undone'
        when raw.actor_type = 'patient' and raw.action = 'identity.access-request.approve' then 'access_granted'
        when raw.actor_type = 'staff' and raw.action = 'identity.patient-access-pin.verify' then 'access_granted'
        when raw.actor_type = 'staff' and raw.action = 'identity.consent-grant.close' then 'access_ended'
        when raw.actor_type = 'patient' and raw.action = 'identity.consent-grant.patient-revoke' then 'access_ended'
        when raw.actor_type not in ('staff', 'system', 'workload') then null
        when raw.action ~ ('^(ehr\.((encounter|note|note-revision|vital|vital-correction|diagnosis|prescription'
            || '|lab-request)\.(create|update)|note\.import-ocr|document\.upload\.complete'
            || '|order-route\.(send|withdraw))'
            || '|lab\.(result\.(enter|correct|verify|release|revise-released|entered-in-error)'
            || '|specimen\.(collect|receive|reject)|accession\.create|execution\.(start|complete)'
            || '|import\.create|imported-evidence\.create|work-item\.accept'
            || '|order-route\.(cannot-complete|wrong-patient|wrong-patient-correction))'
            || '|pharmacy\.(dispensing\.(create|reverse)|import\.create|imported-medication-evidence\.create'
            || '|work-item\.accept|order-route\.(cannot-complete|wrong-patient|wrong-patient-correction)))$')
          then 'changed'
        when raw.action ~ ('^(ehr\.((encounter|note|note-revision|vital|vital-correction|diagnosis|prescription'
            || '|lab-request|document|order-route)\.(read|list)|document\.(download|ocr-source\.read)'
            || '|imported\.records\.read|emergency\.records\.read'
            || '|imported\.attachment\.download|staff\.chat\.evidence\.read|record\.read)'
            || '|identity\.(patient\.lookup|staff\.chat\.profile\.read)'
            || '|lab\.((work-item|accession|execution|import)\.(read|list)|result\.(history|released)\.read'
            || '|staff\.chat\.released-results\.read|order-route\.(read|accept))'
            || '|pharmacy\.((work-item|dispensing|import)\.(read|list)|order-route\.(read|accept))'
            || '|ocr\.(job\.read|(extraction|validation|publication)\.list))$')
          then 'viewed'
      end as kind) kinds
     where kinds.kind is not null
  ), flagged as (
    select classified.*,
      case when classified.kind in ('viewed', 'changed')
            and lag(classified.kind) over ordered = classified.kind
            and lag(classified.actor_type) over ordered = classified.actor_type
            and lag(classified.actor_account_id) over ordered is not distinct from classified.actor_account_id
            and lag(classified.facility_id) over ordered is not distinct from classified.facility_id
            and lag(classified.occurred_at) over ordered - classified.occurred_at < interval '10 minutes'
           then 0 else 1 end as starts_island
      from classified
    window ordered as (order by classified.occurred_at desc, classified.sequence_id desc)
  ), numbered as (
    select flagged.*,
      sum(flagged.starts_island) over (order by flagged.occurred_at desc, flagged.sequence_id desc
        rows unbounded preceding) as island
      from flagged
  ), islands as (
    select numbered.island,
      (array_agg(numbered.event_id order by numbered.occurred_at desc, numbered.sequence_id desc))[1] as event_id,
      max(numbered.occurred_at) as newest_at,
      (array_agg(numbered.occurred_at order by numbered.occurred_at, numbered.sequence_id))[1] as oldest_at,
      (array_agg(numbered.sequence_id order by numbered.occurred_at, numbered.sequence_id))[1] as oldest_sequence,
      (array_agg(numbered.kind order by numbered.occurred_at desc, numbered.sequence_id desc))[1] as kind,
      (array_agg(numbered.actor_type order by numbered.occurred_at desc, numbered.sequence_id desc))[1] as actor_type,
      (array_agg(numbered.actor_membership_id order by numbered.occurred_at desc, numbered.sequence_id desc))[1]
        as actor_membership_id,
      (array_agg(numbered.facility_id order by numbered.occurred_at desc, numbered.sequence_id desc))[1] as facility_id
      from numbered
     group by numbered.island
  )
  select (select count(*) from raw),
         (select to_char(raw.occurred_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"') || '|' || raw.sequence_id
            from raw order by raw.occurred_at, raw.sequence_id limit 1),
         coalesce((select jsonb_agg(jsonb_build_object(
              'id', islands.event_id::text,
              'at', to_char(islands.newest_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
              'action', islands.kind,
              'actorKind', case
                when islands.actor_type = 'patient' then 'patient'
                when islands.actor_type = 'staff' and islands.actor_membership_id is not null then 'clinician'
                when islands.actor_type = 'staff' then 'support'
                when islands.facility_id is not null then 'facility'
                else 'system' end,
              'membership', case when islands.actor_type = 'staff' then islands.actor_membership_id end,
              'facility', islands.facility_id,
              'cursor', to_char(islands.oldest_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
                || '|' || islands.oldest_sequence)
            order by islands.island) from islands), '[]'::jsonb)
    into scanned, oldest_cursor, all_islands;
  island_count := jsonb_array_length(all_islands);
  -- An entry is complete once an older entry follows it in the rows read,
  -- or once every row was read.
  if island_count > bounded_limit then
    take_count := bounded_limit;
    next_cursor := to_jsonb(all_islands -> (take_count - 1) ->> 'cursor');
  elsif scanned >= scan_cap then
    take_count := case when island_count > 1 then island_count - 1 else island_count end;
    next_cursor := case when take_count >= 1 and take_count < island_count
      then to_jsonb(all_islands -> (take_count - 1) ->> 'cursor') else to_jsonb(oldest_cursor) end;
  else
    take_count := island_count;
    next_cursor := null;
  end if;
  -- Names only for the entries returned: the clinician's (staff record of
  -- the membership the row names) and the facility's.
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', element.value->>'id', 'at', element.value->>'at', 'action', element.value->>'action',
      'actorKind', element.value->>'actorKind',
      'actorName', case when element.value->>'actorKind' = 'clinician' then (
        select staff_record.full_name
          from identity.staff_facility_memberships membership
          join identity.staff staff_record on staff_record.id = membership.staff_id
         where membership.id = (element.value->>'membership')::uuid) end,
      'facilityName', (select facility.name from identity.facilities facility
                        where facility.id = (element.value->>'facility')::uuid))
      order by element.ordinality), '[]'::jsonb) into entries
    from jsonb_array_elements(all_islands) with ordinality element(value, ordinality)
   where element.ordinality <= take_count;
  return jsonb_build_object('events', entries, 'next', case when next_cursor is null then null else
    jsonb_build_object('occurredAt', split_part(next_cursor #>> '{}', '|', 1),
                       'sequenceId', split_part(next_cursor #>> '{}', '|', 2)::bigint) end);
end
$fn$;

  -- L8. The owner's marker reads of lab.work_items and ehr.record_versions (0145 D11's form and name), for approve's
  -- care check and orders in work and undo's report. One scalar subquery with no outer reference: an InitPlan, so
  -- the test runs once per statement, never per row, for every role that reads the table; each name sorts before
  -- its table's other read policies, so while the marker is held the owner's read asks nothing else.
  create policy lab_work_items_cancel_check_read on lab.work_items for select
    using ((select case when pg_has_role((select relation.relowner from pg_class relation
                                          where relation.oid = 'lab.work_items'::regclass), 'USAGE')
                        then ehr.unknown_patient_cancel_scan_open() else false end));
  create policy record_versions_cancel_check_read on ehr.record_versions for select
    using ((select case when pg_has_role((select relation.relowner from pg_class relation
                                          where relation.oid = 'ehr.record_versions'::regclass), 'USAGE')
                        then ehr.unknown_patient_cancel_scan_open() else false end));

  -- L9. 0133's two own-work tests (the row's halves), from one text with the kind as a literal, as 0133 made them:
  -- 0133's text with a live merge source accepted where an active patient is (owner's decision Q10 A), and the deny
  -- directives of the kept record of the row's patient's live link applied too (both records', as the gate).
  foreach v_kind in array v_own_work_kinds loop
    execute format($create$create or replace function identity.%1$I(session_membership_id uuid, row_patient_id uuid,
  row_facility_id uuid, requested_action text)
returns boolean
language sql
stable
strict
security definer
set search_path = pg_catalog, pg_temp
as $body$
  select coalesce(requested_action in ('read_records', 'write_records')
    and session_membership_id = platform.current_membership_id()
    and row_facility_id = platform.current_facility_id()
    and platform.current_purpose_of_use() = 'direct-care'
    and exists (
      select 1
        from identity.staff_facility_memberships membership
        join auth.accounts account_row on account_row.id = membership.account_id
       where membership.id = session_membership_id
         and membership.facility_id = row_facility_id
         and membership.active
         and membership.migration_hold_reason is null
         and account_row.subject = platform.current_actor_subject()
         and account_row.status = 'active'
         and (account_row.disabled_until is null or account_row.disabled_until <= current_timestamp))
    and exists (select 1 from identity.own_work_patients listed
                 where listed.kind = %2$L and listed.facility_id = row_facility_id
                   and listed.patient_id = row_patient_id)
    and exists (select 1 from identity.patients patient
                 where patient.id = row_patient_id
                   and (patient.status = 'active'
                     -- 0173 (ID-8b, Q10 A): or merged into another record by a live link (its identity.patient_merges
                     -- row 'merged'): the facility's own lab or pharmacy keeps working on the items it already holds
                     -- for it.
                     or (patient.status = 'merged'
                         and exists (select 1 from identity.patient_merges merge_row
                                      where merge_row.source_patient_id = patient.id
                                        and merge_row.status = 'merged'))))
    and not exists (
      select 1
        from identity.consent_directives directive
        join identity.consent_directive_versions directive_version
          on directive_version.directive_id = directive.id
         and directive_version.version_no = directive.current_version
        join identity.staff_facility_memberships membership
          on membership.id = session_membership_id
         and membership.facility_id = row_facility_id
       where directive.patient_id in (row_patient_id,
               -- 0173 (ID-8b): and the kept record of a live link whose source is the row's patient (the deny
               -- directives of both records apply, as in the gate).
               (select merge_row.target_patient_id from identity.patient_merges merge_row
                 where merge_row.status = 'merged' and merge_row.source_patient_id = row_patient_id))
         and directive_version.status = 'active'
         and directive_version.provision_type = 'deny'
         and directive_version.starts_at <= clock_timestamp()
         and (directive_version.expires_at is null or directive_version.expires_at > clock_timestamp())
         and (directive_version.facility_id is null or directive_version.facility_id = row_facility_id)
         and (cardinality(directive_version.actions) = 0 or requested_action = any(directive_version.actions))
         and (cardinality(directive_version.purposes) = 0 or 'direct-care' = any(directive_version.purposes))
         and (directive_version.grantee_type = 'all'
           or (directive_version.grantee_type = 'facility' and directive_version.grantee_id = row_facility_id)
           or (directive_version.grantee_type = 'organization' and directive_version.grantee_id = membership.organization_id)
           or (directive_version.grantee_type = 'staff' and directive_version.grantee_id = membership.staff_id))), false)
$body$
$create$, v_kind || '_work_patient_allows', v_kind);
    execute format('comment on function identity.%I(uuid, uuid, uuid, text) is %L', v_kind || '_work_patient_allows',
      format('0133 D1, the row''s half for %1$s work, given the session''s half''s answer (STRICT): false unless that '
        || 'membership is still the session''s, at the row''s facility, active and not on hold, of an active account '
        || 'whose subject is the session''s actor; then the patient has own %1$s work at the row''s facility (D15''s list), '
        || 'is active or (0175 L9, owner''s decision Q10 A) merged into another record by a live link, so the facility '
        || 'keeps working on the items it already holds for it, and no deny directive of it, or (0175 L9) of the kept '
        || 'record of its live link, covers that member for the action. Read again on every row, so a statement that '
        || 'changes its settings after '
        || 'the session''s half ran sees nothing more. It does not ask the member''s roles, staff record, facility or '
        || 'organization: the session''s half asks those, once a statement (see 0133 D11 for what a direct call therefore '
        || 'answers). The %2$s runtime''s; identity.%3$s_work_patient_allows is the same text for %3$s work.',
        v_kind, case v_kind when 'lab' then 'Lab' else 'Pharmacy' end,
        case v_kind when 'lab' then 'pharmacy' else 'lab' end));
  end loop;

  -- L10. 0168's list and Seen (Q9): 0168's text with the kept record named for an order of a live link's source,
  -- one more column (from_merged_record) and the audit's viaMerge. A result column cannot be added in place, so each
  -- is dropped and made again; its owner, ACL and comment follow, and the post-check compares them.
  drop function ehr.list_order_notices(text, integer, timestamptz, uuid, integer);
  drop function ehr.mark_order_notice_seen(uuid);
create function ehr.list_order_notices(requested_state text, cursor_tier integer, cursor_event_at timestamptz,
  cursor_notice_id uuid, requested_limit integer)
returns table (notice_id uuid, kind text, order_kind text, order_id uuid, order_route_id uuid, encounter_id uuid,
  display text, event_count integer, first_event_at timestamptz, last_event_at timestamptz, read_at timestamptz,
  needs_seen boolean, seen_at timestamptz, version bigint, access_ended boolean, patient_id uuid, full_name text,
  sex text, date_of_birth date, health_id_last4 text, has_more boolean, resume_tier integer,
  resume_event_at timestamptz, resume_notice_id uuid, from_merged_record boolean)
language plpgsql
volatile
security definer
set search_path = pg_catalog, pg_temp
as $fn$
#variable_conflict use_column
declare
  actor record;
  page_limit integer;
  page_ids uuid[];
  page_order_kinds text[];
  page_order_ids uuid[];
  page_tiers integer[];
  page_times timestamptz[];
  more boolean := false;
  resume_tier_value integer;
  resume_at_value timestamptz;
  resume_id_value uuid;
  position_index integer;
  order_patient uuid;
  order_facility uuid;
  order_encounter uuid;
  order_display text;
  allowed boolean;
  checked jsonb := '{}'::jsonb;
  patient_key text;
  shown_patients uuid[] := array[]::uuid[];
  shown_encounters uuid[] := array[]::uuid[];
  shown_displays text[] := array[]::text[];
  first_shown uuid[];
  ended_count integer := 0;
  order_shown uuid;
  shown_merged boolean[] := array[]::boolean[];
  via_merge uuid[] := array[]::uuid[];
begin
  if requested_state is null or requested_state not in ('unread', 'all') then
    raise exception using errcode = '22023', message = 'ORDER_NOTICES_LIST_INVALID';
  end if;
  -- A cursor is a position, not a notice: all three parts or none, the tier
  -- 0 or 1. It need not name a notice that is still there.
  if num_nulls(cursor_tier, cursor_event_at, cursor_notice_id) not in (0, 3)
     or coalesce(cursor_tier, 0) not in (0, 1) then
    raise exception using errcode = '22023', message = 'ORDER_NOTICES_CURSOR_INVALID';
  end if;
  select * into actor from ehr.order_notice_session();
  page_limit := least(greatest(coalesce(requested_limit, 20), 1), 50);
  -- The page: one statement per state, so 'unread' reads the unread index.
  if requested_state = 'unread' then
    select coalesce(array_agg(page.id order by page.tier desc, page.last_event_at desc, page.id desc), array[]::uuid[]),
           coalesce(array_agg(page.order_kind order by page.tier desc, page.last_event_at desc, page.id desc),
             array[]::text[]),
           coalesce(array_agg(page.order_id order by page.tier desc, page.last_event_at desc, page.id desc),
             array[]::uuid[]),
           coalesce(array_agg(page.tier order by page.tier desc, page.last_event_at desc, page.id desc),
             array[]::integer[]),
           coalesce(array_agg(page.last_event_at order by page.tier desc, page.last_event_at desc, page.id desc),
             array[]::timestamptz[])
      into page_ids, page_order_kinds, page_order_ids, page_tiers, page_times
      from (select notice.id, notice.order_kind, notice.order_id, notice.last_event_at,
                   case when notice.needs_seen and notice.seen_at is null then 1 else 0 end as tier
              from ehr.order_notices notice
             where notice.ordering_facility_id = actor.actor_facility
               and notice.recipient_account_id = actor.actor_account
               and (notice.read_at is null or (notice.needs_seen and notice.seen_at is null))
               and ((notice.order_kind = 'lab_request' and actor.lab_allowed)
                 or (notice.order_kind = 'prescription' and actor.prescription_allowed))
               and (cursor_notice_id is null
                    or (case when notice.needs_seen and notice.seen_at is null then 1 else 0 end, notice.last_event_at,
                        notice.id) < (cursor_tier, cursor_event_at, cursor_notice_id))
             order by 5 desc, notice.last_event_at desc, notice.id desc
             limit page_limit + 1) page;
  else
    select coalesce(array_agg(page.id order by page.tier desc, page.last_event_at desc, page.id desc), array[]::uuid[]),
           coalesce(array_agg(page.order_kind order by page.tier desc, page.last_event_at desc, page.id desc),
             array[]::text[]),
           coalesce(array_agg(page.order_id order by page.tier desc, page.last_event_at desc, page.id desc),
             array[]::uuid[]),
           coalesce(array_agg(page.tier order by page.tier desc, page.last_event_at desc, page.id desc),
             array[]::integer[]),
           coalesce(array_agg(page.last_event_at order by page.tier desc, page.last_event_at desc, page.id desc),
             array[]::timestamptz[])
      into page_ids, page_order_kinds, page_order_ids, page_tiers, page_times
      from (select notice.id, notice.order_kind, notice.order_id, notice.last_event_at,
                   case when notice.needs_seen and notice.seen_at is null then 1 else 0 end as tier
              from ehr.order_notices notice
             where notice.ordering_facility_id = actor.actor_facility
               and notice.recipient_account_id = actor.actor_account
               and ((notice.order_kind = 'lab_request' and actor.lab_allowed)
                 or (notice.order_kind = 'prescription' and actor.prescription_allowed))
               and (cursor_notice_id is null
                    or (case when notice.needs_seen and notice.seen_at is null then 1 else 0 end, notice.last_event_at,
                        notice.id) < (cursor_tier, cursor_event_at, cursor_notice_id))
             order by 5 desc, notice.last_event_at desc, notice.id desc
             limit page_limit + 1) page;
  end if;
  if cardinality(page_ids) > page_limit then
    more := true;
    page_ids := page_ids[1:page_limit];
    page_order_kinds := page_order_kinds[1:page_limit];
    page_order_ids := page_order_ids[1:page_limit];
    resume_tier_value := page_tiers[page_limit];
    resume_at_value := page_times[page_limit];
    resume_id_value := page_ids[page_limit];
  end if;
  -- Each order, by id, as the session may read it now. Not readable: the
  -- row is access_ended, with no patient, visit or display.
  for position_index in 1 .. coalesce(cardinality(page_ids), 0) loop
    order_patient := null;
    order_facility := null;
    order_encounter := null;
    order_display := null;
    if page_order_kinds[position_index] = 'lab_request' then
      select lab_request.patient_id, lab_request.facility_id, lab_request.encounter_id, lab_request.test_display
        into order_patient, order_facility, order_encounter, order_display
        from ehr.lab_requests lab_request
       where lab_request.id = page_order_ids[position_index];
    else
      select prescription.patient_id, prescription.facility_id, prescription.encounter_id,
             prescription.medication_display
        into order_patient, order_facility, order_encounter, order_display
        from ehr.prescriptions prescription
       where prescription.id = page_order_ids[position_index];
    end if;
    allowed := false;
    if order_patient is not null and order_facility = actor.actor_facility then
      patient_key := order_patient::text;
      if not (checked ? patient_key) then
        checked := checked || jsonb_build_object(patient_key,
          coalesce(ehr.context_allows(order_patient, actor.actor_facility, 'read_records'), false));
      end if;
      allowed := (checked ->> patient_key)::boolean;
    end if;
    if allowed then
      -- An order of a record merged into another (a live link) is read
      -- through the kept record, which the card names (Q9).
      order_shown := coalesce((select merge_row.target_patient_id
                                 from identity.patient_merges merge_row
                                where merge_row.source_patient_id = order_patient
                                  and merge_row.status = 'merged'), order_patient);
      if order_shown <> order_patient and not (order_patient = any (via_merge)) then
        via_merge := via_merge || order_patient;
      end if;
      shown_patients := shown_patients || order_shown;
      shown_merged := shown_merged || (order_shown <> order_patient);
      shown_encounters := shown_encounters || order_encounter;
      shown_displays := shown_displays || order_display;
    else
      ended_count := ended_count + 1;
      shown_patients := shown_patients || null::uuid;
      shown_merged := shown_merged || false;
      shown_encounters := shown_encounters || null::uuid;
      shown_displays := shown_displays || null::text;
    end if;
  end loop;
  select coalesce(array_agg(first_seen.patient_id order by first_seen.first_position), array[]::uuid[])
    into first_shown
    from (select listed.patient_id, min(listed.position) as first_position
            from unnest(shown_patients) with ordinality listed(patient_id, position)
           where listed.patient_id is not null
           group by listed.patient_id) first_seen;
  insert into audit.events (
    correlation_id, actor_type, actor_subject, actor_account_id, actor_membership_id,
    organization_id, facility_id, patient_id, action, outcome, resource_type, resource_id,
    purpose_of_use, provenance, source_system, details
  ) values (
    actor.actor_correlation, 'staff', actor.actor_subject, actor.actor_account, actor.actor_membership,
    actor.actor_organization, actor.actor_facility, null, 'ehr.order-notice.list', 'success',
    'order-notice', null, actor.actor_purpose, 'application', 'ehr-api',
    jsonb_build_object('state', requested_state, 'paged', cursor_notice_id is not null,
      'resultCount', coalesce(cardinality(page_ids), 0), 'accessEndedCount', ended_count, 'hasMore', more,
      'patientIds', to_jsonb(first_shown))
    || case when cardinality(via_merge) > 0
            then jsonb_build_object('viaMerge', true, 'recordPatientIds', to_jsonb(via_merge)) else '{}'::jsonb end
  );
  insert into audit.events (
    correlation_id, actor_type, actor_subject, actor_account_id, actor_membership_id,
    organization_id, facility_id, patient_id, action, outcome, resource_type, resource_id,
    purpose_of_use, provenance, source_system, details
  )
  select actor.actor_correlation, 'staff', actor.actor_subject, actor.actor_account, actor.actor_membership,
         actor.actor_organization, actor.actor_facility, shown.patient_id, 'ehr.order-notice.list.shown', 'success',
         'order-notice', null, actor.actor_purpose, 'application', 'ehr-api', '{}'::jsonb
    from unnest(first_shown) with ordinality shown(patient_id, position)
   order by shown.position;
  return query
    select notice.id, notice.kind, notice.order_kind, notice.order_id, notice.order_route_id,
           listed.encounter_id, listed.display, notice.event_count, notice.first_event_at, notice.last_event_at,
           notice.read_at, notice.needs_seen, notice.seen_at, notice.row_version, listed.patient_id is null,
           listed.patient_id, patient.full_name, patient.gender, patient.dob, right(patient.hid_code, 4), more,
           resume_tier_value, resume_at_value, resume_id_value, coalesce(listed.from_merged, false)
      from unnest(page_ids, shown_patients, shown_encounters, shown_displays, shown_merged)
           with ordinality listed(id, patient_id, encounter_id, display, from_merged, position)
      join ehr.order_notices notice on notice.id = listed.id
      left join identity.patients patient on patient.id = listed.patient_id
     order by listed.position;
end
$fn$;

create function ehr.mark_order_notice_seen(requested_notice_id uuid)
returns table (notice_id uuid, kind text, order_kind text, order_id uuid, order_route_id uuid, encounter_id uuid,
  display text, event_count integer, first_event_at timestamptz, last_event_at timestamptz, read_at timestamptz,
  needs_seen boolean, seen_at timestamptz, version bigint, access_ended boolean, patient_id uuid, full_name text,
  sex text, date_of_birth date, health_id_last4 text, from_merged_record boolean)
language plpgsql
volatile
security definer
set search_path = pg_catalog, pg_temp
as $fn$
#variable_conflict use_column
declare
  actor record;
  found_order_kind text;
  found_order_id uuid;
  found_seen_at timestamptz;
  order_patient uuid;
  order_facility uuid;
  order_encounter uuid;
  order_display text;
  shown_patient uuid;
begin
  select * into actor from ehr.order_notice_session();
  select notice.order_kind, notice.order_id, notice.seen_at into found_order_kind, found_order_id, found_seen_at
    from ehr.order_notices notice
   where notice.id = requested_notice_id and notice.ordering_facility_id = actor.actor_facility
     and notice.recipient_account_id = actor.actor_account
     and ((notice.order_kind = 'lab_request' and actor.lab_allowed)
       or (notice.order_kind = 'prescription' and actor.prescription_allowed))
     for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'ORDER_NOTICE_NOT_FOUND';
  end if;
  if found_order_kind = 'lab_request' then
    select lab_request.patient_id, lab_request.facility_id, lab_request.encounter_id, lab_request.test_display
      into order_patient, order_facility, order_encounter, order_display
      from ehr.lab_requests lab_request
     where lab_request.id = found_order_id;
  else
    select prescription.patient_id, prescription.facility_id, prescription.encounter_id,
           prescription.medication_display
      into order_patient, order_facility, order_encounter, order_display
      from ehr.prescriptions prescription
     where prescription.id = found_order_id;
  end if;
  if order_patient is null or order_facility is distinct from actor.actor_facility
     or not coalesce(ehr.context_allows(order_patient, actor.actor_facility, 'read_records'), false) then
    raise exception using errcode = '42501', message = 'ORDER_NOTICE_CONSENT_REQUIRED';
  end if;
  -- An order of a record merged into another (a live link) is read through
  -- the kept record, which the answer and the audit row name (Q9), with the
  -- order's own record in the row's details.
  shown_patient := coalesce((select merge_row.target_patient_id from identity.patient_merges merge_row
                              where merge_row.source_patient_id = order_patient and merge_row.status = 'merged'),
                            order_patient);
  -- A critical notice never merges, so it is marked read too. An ordinary
  -- one may have merged an event since the list showed it, so only mark
  -- read, with the version shown, reads it.
  if found_seen_at is null then
    update ehr.order_notices notice
       set seen_at = clock_timestamp(), seen_by_account_id = actor.actor_account,
           seen_by_membership_id = actor.actor_membership,
           read_at = case when notice.needs_seen then coalesce(notice.read_at, clock_timestamp()) else notice.read_at end,
           row_version = notice.row_version + 1
     where notice.id = requested_notice_id;
  end if;
  insert into audit.events (
    correlation_id, actor_type, actor_subject, actor_account_id, actor_membership_id,
    organization_id, facility_id, patient_id, action, outcome, resource_type, resource_id,
    purpose_of_use, provenance, source_system, details
  ) values (
    actor.actor_correlation, 'staff', actor.actor_subject, actor.actor_account, actor.actor_membership,
    actor.actor_organization, actor.actor_facility, shown_patient, 'ehr.order-notice.seen', 'success',
    'order-notice', requested_notice_id::text, actor.actor_purpose, 'application', 'ehr-api',
    jsonb_build_object('alreadySeen', found_seen_at is not null)
    || case when shown_patient <> order_patient
            then jsonb_build_object('viaMerge', true, 'recordPatientId', order_patient) else '{}'::jsonb end
  );
  return query
    select notice.id, notice.kind, notice.order_kind, notice.order_id, notice.order_route_id, order_encounter,
           order_display, notice.event_count, notice.first_event_at, notice.last_event_at, notice.read_at,
           notice.needs_seen, notice.seen_at, notice.row_version, false, shown_patient, patient.full_name,
           patient.gender, patient.dob, right(patient.hid_code, 4), shown_patient <> order_patient
      from ehr.order_notices notice
      join identity.patients patient on patient.id = shown_patient
     where notice.id = requested_notice_id;
end
$fn$;

  foreach v_signature in array array[v_notice_bodies[1][1], v_notice_bodies[2][1]] loop
    if v_owner <> current_user then
      execute format('alter function %s owner to %I', v_signature, v_owner);
    end if;
    execute format('revoke all on function %s from public', v_signature);
    for v_grant in
      select acl.grantee, acl.privilege_type, acl.is_grantable
        from aclexplode((v_notice_acls ->> v_signature)::aclitem[]) acl
       where acl.grantee <> v_owner_oid
    loop
      execute format('grant %s on function %s to %s%s', v_grant.privilege_type, v_signature,
        case when v_grant.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(v_grant.grantee)) end,
        case when v_grant.is_grantable then ' with grant option' else '' end);
    end loop;
  end loop;
  comment on function ehr.list_order_notices(text, integer, timestamptz, uuid, integer) is
    '0168 ORD-11: the session''s notices at the session facility (state unread or all), critical not Seen first, then newest; 1-50 a page. The next page starts after the position (tier, last event, id) the page before was cut at, which each row of a page that has more answers as resume_*. The patient card, visit and display come from the order, read now under its row-level security and ehr.context_allows; when the session may not read it, access_ended and no patient. Audited: ehr.order-notice.list and one .list.shown row per patient shown. 0175 (ID-8b, Q9): for an order of a record merged into another by a live link, the card names the kept record and from_merged_record is true; the list''s audit row adds viaMerge and recordPatientIds.';
  comment on function ehr.mark_order_notice_seen(uuid) is
    '0168 ORD-11: marks one of the session''s notices Seen (final; a critical notice is marked read too, an ordinary one only by mark read), only while the session may read the order now (42501 ORDER_NOTICE_CONSENT_REQUIRED). P0002 ORDER_NOTICE_NOT_FOUND for a notice that is not the session''s. Audited: ehr.order-notice.seen naming the patient. 0175 (ID-8b, Q9): for an order of a record merged into another by a live link, the answer and the audit row name the kept record, from_merged_record is true, and the row''s details add viaMerge and recordPatientId.';

  comment on index identity.patient_merges_one_live_link_per_source_ux is
    '0175 (ID-8b): at most one live link (status merged) per source record.';
  comment on function identity.patient_record_ids(uuid) is
    '0175 (ID-8b): the records of a chart, for the services'' reads (patient_id = any(...), once per statement): the patient, then its live merged sources (by merged_at, source id) when the session may read the patient''s records (the consent gate, read_records); the patient alone otherwise. Row-level security still filters every row.';
  comment on function identity.approve_patient_merge(uuid, bigint, text, text) is
    '0175 (ID-8b, owner Q127 A): an approver (identity.registration.approve), never the member who asked, links the source to the kept record: the source''s status becomes merged, its grants end and its pending access requests expire. Refused while the source is still in care (MERGE_SOURCE_IN_CARE), held, a live target, or the target has an account deletion open. Nothing moves. The answer lists the source''s own orders that can still send a notice (ordersInWork), each with the account it goes to, so the desk can arrange that doctor a basis on the kept record. Idempotent by the caller''s key.';
  comment on function identity.undo_patient_merge(uuid, bigint, text, text, text) is
    '0175 (ID-8b): an approver at the merge''s facility unlinks a merge within 30 days, with a typed reason: the source is active again; grants ended at the merge are not restored, and a grant or pending access request written on the source while approve ran ends now. Nothing clinical is reverted or deleted: the answer''s undo report lists, for a clinician to review, the corrections made through the link, the changes made then to the kept record''s rows, and the rows written on the kept record while it stood (from ehr.record_versions). Idempotent by the caller''s key.';
  comment on policy lab_work_items_cancel_check_read on lab.work_items is
    '0175 (ID-8b): the table''s owner reads it only while this backend transaction holds 0145''s marker (ehr.unknown_patient_cancel_scans), which approve_patient_merge holds around its care check (an open lab request taken in by a facility''s own lab) and its list of the source''s orders in work.';
  comment on policy record_versions_cancel_check_read on ehr.record_versions is
    '0175 (ID-8b): the table''s owner reads it only while this backend transaction holds 0145''s marker (ehr.unknown_patient_cancel_scans), which undo_patient_merge holds around its undo report (the version rows of the link''s life).';
  comment on function identity.record_merge_source_held(uuid) is
    '0175 (ID-8b): whether an unreleased legal hold (0096) names this patient. Owned by platform.legal_holds'' owner, whose policy alone reads the holds; executed by approve only.';
  comment on function identity.record_merge_target_deletion_pending(uuid) is
    '0175 (ID-8b): whether this patient has an account deletion awaiting confirmation or pending (0096). Owned by the deletion requests'' owner, whose policy alone reads them; executed by approve only.';

  -- Owners and EXECUTE: the helper and the commands are the gate owner's; each reader its table owner's, executable by
  -- the gate's owner alone. The replaced bodies keep their owners and ACLs.
  if v_owner <> current_user then
    foreach v_signature in array array[v_helper] || v_commands loop
      execute format('alter function %s owner to %I', v_signature, v_owner);
    end loop;
  end if;
  foreach v_signature in array array[v_helper, v_held, v_deletion] || v_commands loop
    execute format('revoke all on function %s from public', v_signature);
  end loop;
  if v_holds_owner <> current_user then
    execute format('alter function %s owner to %I', v_held, v_holds_owner);
  end if;
  if v_deletions_owner <> current_user then
    execute format('alter function %s owner to %I', v_deletion, v_deletions_owner);
  end if;
  if v_holds_owner <> v_owner then
    execute format('grant execute on function %s to %I', v_held, v_owner);
  end if;
  if v_deletions_owner <> v_owner then
    execute format('grant execute on function %s to %I', v_deletion, v_owner);
  end if;
  foreach v_role in array v_helper_roles loop
    if exists (select 1 from pg_roles where rolname = v_role) then
      execute format('grant execute on function %s to %I', v_helper, v_role);
    end if;
  end loop;
  if exists (select 1 from pg_roles where rolname = 'hid_identity_runtime') then
    foreach v_signature in array v_commands loop
      execute format('grant execute on function %s to hid_identity_runtime', v_signature);
    end loop;
  end if;

  -- 3. Post-checks.
  -- L1: the index, exactly, and 0174's five partial unique indexes beside it.
  if (select pg_get_indexdef(index_row.indexrelid) from pg_index index_row
        join pg_class index_class on index_class.oid = index_row.indexrelid
       where index_row.indrelid = 'identity.patient_merges'::regclass
         and index_class.relname = 'patient_merges_one_live_link_per_source_ux' and index_row.indisunique
         and index_row.indisvalid) is distinct from v_index_def
     or (select count(*) from pg_index index_row
          where index_row.indrelid = 'identity.patient_merges'::regclass and index_row.indisunique
            and index_row.indpred is not null) <> 5 then
    raise exception using errcode = '55000', message = '0175: post-check failed (the live-link index)';
  end if;
  -- The replaced bodies: as written here, their owners and ACLs kept; the gate's and the own-work tests' attributes
  -- kept (SQL and STABLE; the own-work tests STRICT, as 0133 made them, and the gate not).
  select string_agg(v_replaced[item][1], ', ' order by v_replaced[item][1]) into v_mismatch
    from generate_subscripts(v_replaced, 1) item
   where not exists (select 1 from pg_proc proc
                      where proc.oid = to_regprocedure(v_replaced[item][1]) and proc.proowner = v_owner_oid
                        and proc.prosecdef and md5(proc.prosrc) = v_replaced[item][3]
                        and proc.proacl::text is not distinct from v_acls ->> v_replaced[item][1]
                        and proc.proconfig = case when item = 1 then array['search_path=identity, auth, pg_temp']
                                                  else array['search_path=pg_catalog, pg_temp'] end
                        and (item not in (1, 6, 7)
                             or (proc.provolatile = 's' and proc.proisstrict = (item <> 1)
                                 and proc.prolang = (select language.oid from pg_language language
                                                      where language.lanname = 'sql'))));
  if v_mismatch is not null then
    raise exception using errcode = '55000',
      message = '0175: post-check failed (a replaced body, its owner, ACL or attributes): ' || v_mismatch;
  end if;
  -- The new functions: owner, SECURITY DEFINER, the fixed search_path, volatility, strictness, md5.
  select string_agg(expected.signature, ', ' order by expected.signature) into v_mismatch
    from (values
      (v_helper, v_owner_oid, 's', true, 'sql', 'ccbd1e254140bbf5726d8dbdc4d94828'),
      (v_commands[1], v_owner_oid, 'v', false, 'plpgsql', 'f8a6d1510794775ca8d78ef48924b216'),
      (v_commands[2], v_owner_oid, 'v', false, 'plpgsql', '02607fe602fdaadf6d46c3e9ec3ebf82'),
      (v_held, (select role_row.oid from pg_roles role_row where role_row.rolname = v_holds_owner), 's', false,
       'plpgsql', '40234d12d6bae58d57c767d7abb053e9'),
      (v_deletion, (select role_row.oid from pg_roles role_row where role_row.rolname = v_deletions_owner), 's', false,
       'plpgsql', '74ba1b59d5ccaa0eb6ebb2d8719f850a')
    ) expected(signature, owner_oid, volatility, strict, language_name, body_md5)
   where not exists (select 1 from pg_proc proc
                      where proc.oid = to_regprocedure(expected.signature) and proc.proowner = expected.owner_oid
                        and proc.prosecdef and proc.provolatile = expected.volatility
                        and proc.proisstrict = expected.strict
                        and proc.prolang = (select language.oid from pg_language language
                                             where language.lanname = expected.language_name)
                        and proc.proconfig = array['search_path=pg_catalog, pg_temp']
                        and md5(proc.prosrc) = expected.body_md5);
  if v_mismatch is not null
     or (select count(*) from pg_proc proc join pg_namespace namespace on namespace.oid = proc.pronamespace
          where namespace.nspname = 'identity' and proc.proname like '%patient\_merge%') <> 13 then
    raise exception using errcode = '55000',
      message = '0175: post-check failed (a new function''s owner, security, search_path or body): ' || coalesce(v_mismatch, 'count');
  end if;
  -- EXECUTE: the helper to exactly the five runtimes that exist, the commands to hid_identity_runtime alone (where
  -- it exists), each reader to the gate's owner alone (when it is another role); never PUBLIC, never with grant
  -- option.
  if exists (select 1 from unnest(array[v_helper, v_held, v_deletion] || v_commands) wanted(signature)
               join pg_proc proc on proc.oid = to_regprocedure(wanted.signature),
               lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
              where acl.grantee <> proc.proowner
                and (acl.grantee = 0 or acl.privilege_type <> 'EXECUTE' or acl.is_grantable
                     or not case when wanted.signature = v_helper then pg_get_userbyid(acl.grantee) = any (v_helper_roles)
                                 when wanted.signature = any (v_commands) then pg_get_userbyid(acl.grantee) = 'hid_identity_runtime'
                                 else acl.grantee = v_owner_oid end))
     -- The roles are joined to pg_roles and named by oid, so a role that does not exist (a cluster before the
     -- bootstrap) is never asked about: a guard in the same WHERE may be evaluated after has_function_privilege.
     or exists (select 1 from unnest(v_helper_roles) wanted(role_name)
                  join pg_roles role_row on role_row.rolname = wanted.role_name
                 where not has_function_privilege(role_row.oid, v_helper, 'EXECUTE'))
     or exists (select 1 from unnest(v_commands) wanted(signature)
                  join pg_roles role_row on role_row.rolname = 'hid_identity_runtime'
                 where not has_function_privilege(role_row.oid, wanted.signature, 'EXECUTE'))
     or not has_function_privilege(v_owner, v_held, 'EXECUTE')
     or not has_function_privilege(v_owner, v_deletion, 'EXECUTE') then
    raise exception using errcode = '55000', message = '0175: post-check failed (the functions'' grants)';
  end if;
  -- Each reader's owner is admitted by its table's policy (pinned in 1), or bypasses row-level security.
  if not exists (select 1 from pg_class relation
                  where relation.oid = 'platform.legal_holds'::regclass
                    and relation.relowner = (select proc.proowner from pg_proc proc where proc.oid = to_regprocedure(v_held)))
     or not exists (select 1 from pg_class relation
                     where relation.oid = 'identity.patient_account_deletion_requests'::regclass
                       and relation.relowner = (select proc.proowner from pg_proc proc
                                                 where proc.oid = to_regprocedure(v_deletion))) then
    raise exception using errcode = '55000', message = '0175: post-check failed (a reader is not its table owner''s)';
  end if;
  -- L8: each policy exactly (permissive, for SELECT, to PUBLIC, no WITH CHECK, the marker test), the only one of its
  -- name on its table, and the table's owner still the consent gate's.
  for v_policy in
    select expected.table_name, expected.policy_name, expected.expression
      from (values ('lab.work_items', v_work_items_policy, v_work_items_expression),
                   ('ehr.record_versions', v_versions_policy, v_versions_expression))
           expected(table_name, policy_name, expression)
  loop
    begin
      v_qual := (select regexp_replace(pg_get_expr(policy_row.polqual, 0), '\s+', ' ', 'g') from pg_policy policy_row
                  where policy_row.polrelid = v_policy.table_name::regclass and policy_row.polname = v_policy.policy_name);
    exception when others then
      v_qual := null;
    end;
    if not exists (select 1 from pg_policy policy_row join pg_class relation on relation.oid = policy_row.polrelid
                    where policy_row.polrelid = v_policy.table_name::regclass
                      and policy_row.polname = v_policy.policy_name
                      and policy_row.polpermissive and policy_row.polcmd = 'r' and policy_row.polroles = '{0}'
                      and policy_row.polwithcheck is null and relation.relowner = v_owner_oid
                      and relation.relforcerowsecurity)
       or v_qual is distinct from v_policy.expression then
      raise exception using errcode = '55000',
        message = '0175: post-check failed (the marker read of ' || v_policy.table_name || ')';
    end if;
  end loop;
  -- L10: 0168's list and Seen as written here: the gate's owner, their ACLs as before, plpgsql, VOLATILE, SECURITY
  -- DEFINER, the fixed search_path, 0168's result columns and from_merged_record, the md5.
  select string_agg(v_notice_bodies[item][1], ', ' order by v_notice_bodies[item][1]) into v_mismatch
    from generate_subscripts(v_notice_bodies, 1) item
   where not exists (select 1 from pg_proc proc
                      where proc.oid = to_regprocedure(v_notice_bodies[item][1]) and proc.proowner = v_owner_oid
                        and proc.prosecdef and proc.provolatile = 'v' and md5(proc.prosrc) = v_notice_bodies[item][3]
                        and proc.proacl::text is not distinct from v_notice_acls ->> v_notice_bodies[item][1]
                        and proc.proconfig = array['search_path=pg_catalog, pg_temp']
                        and proc.prolang = (select language.oid from pg_language language
                                             where language.lanname = 'plpgsql')
                        and pg_get_function_result(proc.oid) = 'TABLE(' || v_notice_columns
                            || case when item = 1 then v_list_columns else '' end || ', from_merged_record boolean)');
  if v_mismatch is not null then
    raise exception using errcode = '55000',
      message = '0175: post-check failed (0168''s list or Seen, its owner, ACL, attributes or columns): ' || v_mismatch;
  end if;

  raise notice '0175: merge by link installed (the live-link index, the gate, identity.patient_record_ids, approve and undo, the marker reads of lab.work_items and ehr.record_versions, the own-work tests, the notice list and Seen); inert until a merge is approved.';
end
$id8b$;
