-- 0182 "Discussed with the patient", and Lab results in the patient chat
-- only from finished visits (patient chat part 2; Q24, Q28, Q31; lane D).
-- The clinical owner's design note on hid-system#258 (27 November 2026,
-- 09:31 UTC, comment 7214807340), section "0182: Discussed with the
-- patient", revised after the backend reviews 7168032363 and 7168041037, and
-- its addendum (1 December 2026, 12:37 UTC, comment 7311399070), taking the
-- backend review of the revised note (7223557280) and its one
-- should-fix: who wrote an event row. A port of #177's
-- 0107_lab_result_discussions.sql (f11044c6; "#177's 0107" below, not
-- staging's 0107), changed as the note and the addendum say (CHANGES,
-- below).
-- The number: this file was booked as 0179, took 0180 on 28 December 2026,
-- when it was joined with the one-person lab check on release 3's files
-- (0173-0176), and 0182 on 30 December 2026, when the outreach volunteers'
-- 0178 and 0179 were live and 0180 had gone to a registration fix; the check
-- is 0181. Notes and reviews before those days (#258, #404) name it 0179, then
-- 0180; 0166's and 0169's headers name it 0179, and their 0180 is ORD-8, which
-- has no number now. No migration number appears
-- inside a function body, a policy, a trigger or a CHECK, so renumbering left
-- every md5 of this file's; the messages, comments, the busy refusals, the
-- audit rows and the undo carry it and were renamed with the file
-- (RENUMBERING, below). It requires 0001-0154, 0166 (#346, names only) and
-- 0175 (ID-8b, #361: a merge links two records), whose consent gate section 0
-- c pins; D-C says what the commands do under that gate. It was built and
-- first measured on #346's head ab3c698e over staging 75fbc62a (Release G:
-- 0001-0154, and names-only there as 0156), and measured again on 0001-0179
-- (below). In the database 0181 and this file need nothing from each other.
-- The two ship together (RELEASE, below), and one declaration names both; the
-- owner signs it separately.
--
-- The owner's decisions (in chat): Q24, 4 November 2026, "yes":
-- build patient chat part 2 now: (a) Lab results reach the PATIENT chat only
-- from finished visits (results from cancelled, wrong-patient or still-open
-- visits never reach it; the staff chat keeps full access); (b) the server
-- side of the "Discussed with the patient" mark for sensitive and critical
-- results: a clinician with care access to the patient marks a released
-- result as discussed, and once marked that result may appear in the
-- patient chat with the server-added talk-to-your-doctor line; the mark can
-- be withdrawn with a reason; every mark is audited; (c) this migration.
-- Q28, "keep" (the sensitive lists stay as decided; 0165 holds the current
-- list). Q31: TB results stay visible and off the sensitive list. The
-- design's decisions, which the owner confirms when signing:
--   D-A permission lab.result.discuss, for roles doctor and clinician (not
--       nurse: owner question 3, below); the list uses
--       lab.result.released.read.
--   D-B a version of a result is held when it is sensitive (the services'
--       list, D-G: the test's name or code, or the version's own text: its
--       text value, unit, reference range and specimen) or critical
--       (abnormal_flag critical_candidate). A result is gated when its last
--       released version or any version released before it was held, for any
--       of these reasons; a gated result reaches the patient chat only while
--       a mark on its last released version is active. So a corrected result
--       keeps its hold, even when the correction is itself neither sensitive
--       nor critical: it changes a result that needed a talk first, so it
--       needs one too. A version that was never
--       released does not count; a released one entered in error since does.
--       The two services judge it alike: lab-api's patient query reads each
--       earlier released version in the patient's own session, by the
--       result's key (the patient-self policies of lab.result_releases and
--       lab.result_revisions ask for the patient only, not for the current
--       version), and its clinicians' list offers such a correction, or
--       nobody could mark it, and says so (gate.earlierVersion). There an
--       earlier version's flag comes from lab.list_result_discussions
--       (earlier_flags). The text of this facility's own result, at every
--       version, comes from lab-api's own statement. The text of a result
--       reported back through a route comes from that function (S3): the
--       performing facility's rows are closed to this facility, the reports
--       sent to it are not. lab-api judges both with the patient query's
--       words and answers the gate only, never the text.
--   D-C marking and withdrawing need an active direct-care write_records
--       grant (identity.has_active_consent_grant, which never counts
--       break-glass); listing needs read_records. Withdrawing needs the
--       write grant too (owner question 4, below).
--       Joined records (0175, ID-8b: a merge links a record to the one
--       kept; while the link is live, its identity.patient_merges row
--       'merged', the gate answers the merged record on the kept record's
--       grants with the deny directives of both records, a grant on the
--       merged record itself opens nothing, and write_records on it holds
--       only while app.merged_record_correction names it). Release 6, 28
--       December 2026; it replaces the call of 5 December 2026 on the
--       backend review of #404 (M1, 7427580230), under which nobody could
--       mark a merged record's result and the kept record's list left it out:
--       - the kept record's list also shows this facility's own results on
--         each record merged into it that the session may read, each row with
--         the record it is on (record_patient_id). A merged record has no
--         order route (0174 refuses a source with an account, and a route
--         needs one), so there is nothing routed to add;
--       - mark and withdraw, asked by the kept record's id, find such a
--         result too (lab.result_discussion_target). They ask
--         the kept record's write grant as always and then, in
--         lab.result_discussion_link_check, hold the link live (FOR SHARE)
--         and ask the gate for the merged record as well, named in
--         app.merged_record_correction for that one question and put back
--         after it: the kept record's write grant and both records' deny
--         directives, the basis of 0175's five named corrections. The event
--         stays on the result's own record (patient_id) and names the link
--         (merge_id);
--       - asked by the merged record's own id, the list answers as every read
--         of a merged record, and mark and withdraw answer
--         PATIENT_ACCESS_DENIED, whoever holds a grant (lab-api never sets
--         app.merged_record_correction; a session that named the merged
--         record there would be answered on the kept record's write grant,
--         and its event would name the link too);
--       - no patient sees more. A merged record has no login; the kept
--         record's own session reads its own results only (ID-8b's Q3: the
--         portal shows no linked rows; lab.patient_self_context is
--         unchanged), so a merged record's result, held or not, marked or
--         not, stays out of the kept record's chat; and a mark made through a
--         link never counts in lab.patient_self_result_gates, which is the
--         second lock on the same door;
--       - 0175's undo of the merge separates the two records again. A mark
--         made through the link was talked over on the kept record's chart, so
--         the trigger patient_merges_withdraw_lab_marks withdraws each one
--         still active, in the undo's own transaction: a system row
--         (CHANGES 9), "Withdrawn by Health ID: the two joined patient
--         records were separated again", and an ids-only audit row. A mark in
--         flight holds the link, so the undo waits for it and then withdraws
--         it. A mark made on the merged record's own chart before the merge
--         stays, and so does a mark on the kept record's own result: each was
--         made for a result of that record. A withdrawal made through the link
--         stays (the safe direction). After the undo the kept record's doctors
--         no longer see, mark or withdraw the other record's results, and its
--         own doctors do, on its own grants.
--       If the owner lets the portal show linked rows, the patient gate
--       follows the link in a file of its own. The suite's section E runs all
--       this, with 0175's own undo command.
--   D-D a withdrawal names a reason code (marked_in_error,
--       not_yet_discussed, wrong_patient, other) and a reason of 8-500
--       characters. A clinician's reason text is stored only in
--       lab.result_discussion_events; it never goes into audit.events, a log
--       or a response; only the code does. (A system row's reason is Health
--       ID's own words, which the list shows for that row; CHANGES 9.)
--   D-E a mark binds one result version, the last released one; a released
--       correction of a gated result needs a new mark, whatever the
--       correction itself says (D-B): the mark on the version before it does
--       not carry over. Withdrawing needs no currency check (the safe
--       direction). It ends that version's mark only: a later version's own
--       mark stays, and the patient's chat keeps that version.
--   D-F a result is from a finished visit (for the patient only) when its
--       work item's encounter is completed and is not an Imported paper
--       records visit (0113; every one is left out, signed or not: the
--       note's decision 4), its lab request is active, on hold or completed,
--       and the route it came through (if any) did not end wrong_patient or
--       entered_in_error. A result from an unfinished visit may be marked,
--       but it stays out of the patient chat. The patient gate always knows
--       the visit. The commands and the list know it for an order of the
--       session's facility, routed or not. The facility that performed a
--       routed test does not: the lab request is the ordering facility's row,
--       closed to it. There finished_visit is null, "not known here", never
--       a false read off a row it cannot see: a mark made there counts, so
--       the patient's chat may use the result. The route is the one thing
--       known at both: ended wrong_patient or entered_in_error, its results
--       never reach the patient chat, and finished_visit is false there too.
--       No route runs within one facility (0086's
--       order_routes_distinct_facilities_ck) and a work item without a route
--       is its own facility's order (0169), so null is exactly the performing
--       facility's own result of a routed order whose route has not ended so.
--       A merged record never has one (0175's L2).
--   D-G the sensitive-test list stays in the services' code (0165's list, as
--       0165 leaves it; this file changes no list, and #177's Q28 list
--       additions are not ported); this database stores only the marks. A
--       mark changes only whether a gated result is read, never which
--       results are gated. So nothing in this database says that a result
--       was held: earlier_flags are the flags, and the reported texts the
--       texts, as the laboratory wrote them (S3).
--   D-H two trails: the append-only event table is the clinical record of
--       every mark; lab-api also writes an ids-only audit.events row for
--       every call that reaches the database, success or refusal (in the
--       call's transaction, or after its rollback), and its request
--       interceptor one for every call that passes its guard; the guard's
--       own refusals (not signed in, no membership at the facility, no
--       permission) come first and write the row every lab-api guard
--       refusal writes (the live contract's Audit). A lab-api row names the
--       patient only when the path's id is one (the backend review of #404,
--       S2): a refusal for an id that is no patient (audit.events refuses
--       it, 23503) is written with no patient and the id in
--       details.requestedPatientId, and the interceptor's row leaves out a
--       path id that is not a UUID; so an unknown id answers 403
--       PATIENT_ACCESS_DENIED and a malformed one 400 BAD_REQUEST, each with
--       its rows, as any refusal does, and the answer does not say whether a
--       patient exists. A row of the event table
--       names the clinician who wrote it, or, written by the undo of a
--       merge (D-C) or the owner-signed undo, no member (CHANGES 9).
--
-- CHANGES FROM #177's 0107 (the note's items 1-8, the addendum's 9, and 10,
-- the speed change of 29 December 2026, which also rewrites two live access
-- checks of 0086):
-- 1. The number and the marker. "0182: " in every message and comment, the
--    header, and the temporary function pg_temp.result_discussions_0182_holds.
--    The marker is 0166's: its two pair CHECKs on the code pairs this file
--    reads (work_item_requested_tests_code_pair_ck and
--    order_route_result_reports_test_code_pair_ck), in section 0 by name,
--    kind, columns and validated, and in section 1b by their printed
--    definitions. #177's 0105 marker is gone. The ten md5 pins were measured
--    again on ab3c698e (0001-0154 and 0166, superuser and NOSUPERUSER
--    NOBYPASSRLS builds alike): all ten hold, unchanged. On 0001-0179 the
--    consent gate's is 0175's, and an eleventh pins 0175's undo command.
-- 2. Column pins on 0166. The code columns of lab.work_item_requested_tests
--    (code_system, code) and lab.order_route_result_reports
--    (test_code_system, test_code) are pinned nullable, as 0166 leaves them,
--    and 0166's both-or-neither CHECKs by definition (above). Every other
--    pin of #177's 0107 was measured on this tree and holds; the tables it
--    reads gained, since 0105, 0113's encounter column, check, index,
--    triggers and patient-self policy, 0131's encounters_owner_read, 0133's
--    lab.work_items staff_own_work_read and own-work trigger, 0143's
--    lab_requests index and lab_requests_scan_my_orders and 0145's
--    lab_requests_cancel_check_read; none of these is a column or policy
--    this file pins, and none changes what it relies on (D-F below says why
--    the owner policies do not matter to the gate).
-- 3. A name-only result (0166). lab.list_result_discussions returns its
--    two codes null. Both services gate a result of a test with no code
--    whatever its name (#426), so a name-only result is read only while it
--    is marked. The suite shows a name-only "Retroviral screening" result
--    listed with both codes null and its name, with a gate row like any
--    other's, marked and withdrawn; and a name-only "Full blood count" from
--    a finished visit. With a code, "R.V.S." and other dotted initials are
--    gated by name: 0165's list is in this tree (lab-api's
--    discussion-suite-fixtures.spec.ts checks both).
--    LAB_REQUEST_NAME_ONLY_ENABLED stays off until the clinical lead's
--    conditions on #258 are met.
-- 4. D-F decided (the note's item 3, decision 4): the completed-visit test
--    is encounter.status = 'completed' and not
--    encounter.imported_paper_records, with that column pinned boolean NOT
--    NULL. Since 0131 the owner sees every encounter (0131:227-230); 0113
--    forces an Imported paper records visit to completed (0113:521-526) and
--    hides it from the patient only through its patient-self policy
--    (0113:712-715). So row-level security no longer keeps such a visit out:
--    the predicate does. Nothing keeps a lab result off such a visit
--    (ehr-api's visit-guard.ts:28-43), and no proof that one was signed is
--    possible, so every one is left out; hiding too much is harmless, and no
--    pin on ehr.imported_paper_records_signed is needed. On ehr.lab_requests
--    0143's and 0145's owner policies are both marker-gated; only 0131's, on
--    ehr.encounters, widens the owner's view.
-- 5. S2 re-proof (below): every owner-run function and trigger that reads
--    lab.work_items on this tree, listed, a suite case for each: none lets
--    a patient-self session read or write anything new. Three BEFORE INSERT
--    triggers do run there, and the insert is refused all the same (S2).
-- 6. Role rows as 0150's, with a tolerant check: literal pairs (#177's
--    "in (...)" form fails the role-matrix and product-gate specs), SHARE
--    ROW EXCLUSIVE on auth.role_permissions, a plain insert for
--    lab.result.discuss (#177's upsert would reactivate a deactivated code;
--    any existing row of that code refuses, 55000); before, both roles'
--    codes as 0001-0153 leave them, written out with their md5 (0150's
--    form) and required as a subset, as 0155 does (0155, 0157 and 0164 add
--    doctor and clinician codes, 0171 clinician codes, and a later file's
--    would be accepted too); after, each role's codes
--    are its codes before plus lab.result.discuss, and every other row of
--    the role table is as before;
--    three audit rows, one auth.permission.add and one
--    auth.role-permission.add per role, as 0157's.
-- 7. The foreign key to identity.patients stays (decision 3; THE PATIENT
--    KEY, below).
-- 8. Post-checks in the 0147-0153 form: the trigger in 0152's form; the
--    three policies by name, command, roles, permissive flag, and USING and
--    WITH CHECK apart; the eight functions with their bodies' md5; the new
--    table's columns, constraints and indexes, and the trigger on
--    identity.patient_merges, by their printed definitions.
-- 9. Who wrote an event row (the addendum 7311399070, taking the
--    should-fix in 7223557280). In #177's 0107 the three actor columns are
--    NOT NULL and keyed to a membership (0107.sql:453-455, :468-469), so the
--    note's undo had to write each withdrawal in the name of the clinician
--    who marked, in a table that is append-only and can never be
--    corrected. Here the table gets actor_kind
--    text not null default 'staff' and the CHECK
--    result_discussion_events_actor_ck: a staff row names all three actor
--    columns; a system row names none, is a withdrawal, and has reason code
--    other. The three NOT NULLs go; nothing else in the table changes (the
--    composite foreign key to the membership is not checked when its
--    columns are null, and every staff row sets all three, so it is checked
--    for every staff row; result_discussion_events_event_uq still allows
--    one event per number; the key's unique index, on the actor's facility
--    and account, does not bind a system row, whose key the undo makes from
--    the mark's id). Who writes which: the two commands write staff
--    rows only, with actor_kind 'staff' written out in each insert beside
--    the session's three ids (a null id is refused by the CHECK, never
--    stored as a system row); a system row is written by the
--    owner-signed undo (UNDO, step 1), naming no member, never the mark's
--    actor ids. Release 6 adds one more writer of system rows: 0175's undo
--    of a merge, through the trigger function lab.withdraw_marks_on_merge_undo
--    (D-C), which withdraws the marks made through that merge's link and
--    nothing else. No runtime path can write any other system row: no role
--    but the owner holds any privilege on the table and no runtime role is a
--    member of the owner, with or without INHERIT (a member may SET ROLE to
--    it; both post-checked, section 7), the two commands and that trigger
--    function are the only function bodies on this tree that write the
--    table, the commands writing 'staff' and the trigger function withdrawals
--    by 'system' only (the suite reads every function body in the database,
--    and dry-run-attempts.test.mjs every insert in this file). The list
--    returns a system row's words in discussion_by_system (its reason:
--    "Withdrawn by Health ID: the two joined patient records were separated
--    again", or "Withdrawn by the owner-signed undo of 0182"; no number is in
--    a function's body), with no membership; a clinician's reason text is
--    never returned (D-D). On both, the screen says "Mark withdrawn on
--    (date) by Health ID, not by a clinician."
--    Suite cases: the undo's rows name no member, and the gate
--    then hides the result; a staff row with a null actor is refused; a
--    system row that is a mark, or has another reason code, is refused.
-- 10. Speed (29 December 2026; the backend review of #466, point 3). Section
--    3b writes lab.context_allows and lab.work_item_allows (0086), which the
--    Lab tables' policies ask for each row, in PL/pgSQL with the same
--    expression: PostgreSQL then plans the consent gate once in a transaction,
--    not again for each row. The plan is kept, never an answer: a grant or a
--    membership ended by another session in the middle of a READ COMMITTED
--    transaction closes the next statement, as before; a REPEATABLE READ or
--    SERIALIZABLE transaction keeps the snapshot of its first statement to its
--    end, as before. lab.patient_self_result_gates takes a third argument, the
--    ids lab-api holds back, and answers no row for one of them without an
--    active mark, so its visit is not read. lab-api reads the list without
--    JIT, as it reads the patient's page.
-- And, from the shared sections: a NOWAIT lock step at the start (Locks),
-- the print of order_routes_command_read moved under it (section 1b), a
-- one-transaction guard (as 0166), and the undo the note and the addendum
-- decide (UNDO).
--
-- WHAT IT DOES
-- S1 lab.result_discussion_events: append-only, one row per mark or
--    withdrawal of one released result version, strictly alternating
--    (event_no 1, 3, 5... discussed; 2, 4, 6... withdrawn). The current
--    state of a (result, version) is the kind of its highest event_no; no
--    row means not discussed. Row-level security enabled and forced; one
--    SELECT and one INSERT policy (true, for PUBLIC), as 0086's command
--    tables; no UPDATE or DELETE policy; a trigger refuses UPDATE and DELETE
--    (platform.reject_mutation); no privilege for any role, PUBLIC
--    included: only the commands below, running as the owner, read or
--    write it. Each row says who wrote it (actor_kind, CHANGES 9): staff,
--    a clinician through the commands, named by account, membership and
--    facility; or system, a withdrawal by the undo of a merge or by the
--    owner-signed undo, naming no member. patient_id is always the result's
--    own record; merge_id is the live link (0175) an event was written
--    through, else null (D-C).
-- S2 lab_work_items_patient_result_gate: a permissive SELECT policy on
--    lab.work_items in 0145's owner-relative form (0145:1636): for PUBLIC,
--    USING (select case when pg_has_role(<the owner of lab.work_items, read
--    from pg_class when the statement runs>, 'USAGE') then
--    lab.patient_self_context(patient_id) else false end). Under an owner
--    that is neither a superuser nor BYPASSRLS (production's), FORCE
--    row-level security binds the owner too, and no other policy lets a
--    patient-self session see a work item, so the patient gate (S3) could
--    not reach the visit. Runtime roles are not the owner and no runtime
--    role is a member of it, with or without INHERIT (checked before and
--    after), so for them the policy is false and they gain nothing; the
--    patient-self session itself still reads no work item. The policy admits
--    rows only to code running as the owner in a patient-self session for
--    that patient. An ownership transfer needs no step: the policy names no
--    role and asks who owns the table at each statement, so after ALTER ...
--    OWNER TO it admits the new owner and no longer the old one (the suite
--    moves the tables and functions to a fresh NOSUPERUSER NOBYPASSRLS
--    owner, section 9, and the gate answers as before; the rehearsal's
--    non-superuser ownership check makes such a transfer). Each statement
--    that reads lab.work_items now evaluates the owner test once per row
--    (a scalar subquery, under a microsecond), and, being for PUBLIC, the
--    policy needs EXECUTE on lab.patient_self_context from every role that
--    reads lab.work_items: the Lab and schema test runtimes and the owner
--    have it, as for 0067's lab_patient_self_read on lab.results, which is
--    for PUBLIC too. On
--    0001-0154 and 0166 these owner-run functions read lab.work_items:
--    - the triggers lab.validate_work_item_child() (on
--      lab.work_item_requested_tests and lab.work_item_events),
--      lab.validate_accession_insert() (lab.accessions),
--      lab.validate_outbox_aggregate_reference() (lab.outbox_events),
--      lab.return_order_route_result() (lab.result_releases) and 0133's
--      identity.list_own_work_patient() (lab.work_items; 0133:1175,
--      :1197-1202): each fires on a write that a patient-self session
--      cannot make (no insert policy admits it, and the Lab runtime may not
--      update lab.work_items). The AFTER triggers (the route return, the
--      own-work list) never run there: the insert is refused first. But
--      PostgreSQL runs BEFORE ROW triggers before it checks an insert's
--      row-level security, so under a NOSUPERUSER NOBYPASSRLS owner three
--      run when the Lab runtime tries such an insert in the patient's own
--      session (lab.validate_work_item_child() on a requested test or a work
--      item event, lab.validate_outbox_aggregate_reference() on an outbox
--      event), and with the policy they find that patient's own work item.
--      The insert is still refused (by row-level security, 42501, or by the
--      trigger's own check, 23514) and nothing is written; only the
--      refusal's words change (without the policy, 23514 or 23503 "does not
--      match its parent" or "does not exist"), and they tell only whether
--      an id is that patient's own work item, which lab-api never asks. The
--      accession, release and work item validators refuse with the same
--      words with or without the policy (their own checks come first);
--    - the Lab runtime's lab.work_item_patient_cards(uuid[]) (0124:328),
--      lab.own_work_item_bases(uuid[]), lab.own_work_access_for(text, uuid,
--      text), lab.order_route_access_for(text, uuid, text),
--      lab.order_route_cards(uuid[]) (through ehr.receiving_order_route_cards)
--      and lab.accept_order_route (through
--      ehr.accept_receiving_order_route), and the EHR runtime's
--      ehr.send_order_route, ehr.list_order_routes_for_order and
--      ehr.order_route_summaries (through ehr.order_route_resend_allowed):
--      each needs a staff session (a facility, a membership and a
--      permission) to answer anything, and answers a patient-self session
--      with the same refusal or no row with or without the policy;
--    - identity.demo_story_install(text) (and identity.demo_story_lab_result
--      it calls): no runtime may execute it.
--    The suite runs each of them in a patient-self session for a patient
--    with work items, as the runtime that may call it, with and without the
--    policy: a refusal or no row either way, nothing written, and the same
--    answer but for the three BEFORE INSERT triggers above. Since then three
--    more owner-run functions read lab.work_items, each with a suite case:
--    ORD-11's two notice triggers, ehr.order_notice_from_release() (AFTER
--    INSERT on lab.result_releases) and ehr.order_notice_from_invalidation()
--    (AFTER INSERT on lab.result_invalidations; 0168), each after a write a
--    patient-self session cannot make, as the triggers above; and
--    identity.approve_patient_merge (0175), which a patient-self session is
--    refused before it reads anything (MERGE_DENIED). 0169's replaced
--    lab.validate_work_item() reads its own new row, never the table. Two
--    AFTER triggers on lab.work_items itself, Billing's
--    zz_billing_lab_work_item (0162:620-621, commercial.hook_lab_work_item)
--    and 0133's own-work list, fire on the insert S2-6 makes, which is
--    refused before any AFTER trigger runs.
-- S3 Functions, all owned by the tables' owner, search_path pg_catalog,
--    pg_temp, every name schema-qualified, no EXECUTE for PUBLIC:
--    lab.result_visit_finished(encounter, lab request, route) (sql, stable,
--      SECURITY DEFINER, no EXECUTE for any role): D-F. The predicate keeps
--      the patient safe, not row-level security (CHANGES 4); a row it
--      cannot see (the route included) reads as not finished.
--    lab.result_discussion_target(patient, result) (plpgsql, stable,
--      invoker, no EXECUTE for any role): the result as the session's
--      facility sees it, its own result (the local path; also on a record
--      merged into this one that the session may read, D-C) or one reported
--      back through a route it ordered (the routed path), with its current
--      version, performing facility, visit, record and that record's live
--      link. Called only by the two commands.
--    lab.result_discussion_link_check(link, record) (plpgsql, volatile,
--      invoker, no EXECUTE for any role): for a merged record's result,
--      holds the link live and asks the gate for that record (D-C). Called
--      only by the two commands.
--    lab.withdraw_marks_on_merge_undo() (trigger, plpgsql, SECURITY DEFINER,
--      no EXECUTE for any role) and its trigger
--      patient_merges_withdraw_lab_marks on identity.patient_merges (after an
--      update of status from 'merged' to 'undone'): D-C's withdrawals.
--    lab.patient_self_result_gates(patient, result ids, held ids) (sql, stable,
--      SECURITY DEFINER, EXECUTE for hid_lab_runtime and
--      hid_schema_test_runtime): in a patient-self session for that patient
--      only (else no row), one row per released result of the patient among
--      the ids given: result_id, released_version (its last released
--      version), finished_visit, discussed (the latest event on that version
--      is a mark, not made through a merge's link). IDs and booleans only. Its work is bounded by the ids:
--      lab-api passes its page's (a SECURITY DEFINER function is never
--      inlined, so a gate over every result of the patient ran in full on
--      every page). For any set of ids it answers exactly the rows the gate
--      over every result answered for those ids (the suite compares the
--      two), but for the held ids without an active mark, which get no row
--      (CHANGES 10): lab-api would not show them whatever their visit.
--    lab.record_result_discussion(patient, result, version, idempotency
--      key, request sha256) and lab.withdraw_result_discussion(patient,
--      result, version, reason code, reason, idempotency key, request
--      sha256) (plpgsql, volatile, SECURITY DEFINER, #variable_conflict
--      use_column; EXECUTE for hid_lab_runtime and hid_schema_test_runtime):
--      42501 LAB_CONTEXT_REQUIRED (no correlation ID of 8-128 characters),
--      42501 PURPOSE_OF_USE_REQUIRED (purpose not direct-care), 22023
--      RESULT_DISCUSSION_INVALID, 42501 PERMISSION_DENIED (no
--      lab.result.discuss), 42501 PATIENT_ACCESS_DENIED (no direct-care
--      write_records grant), P0001 IDEMPOTENCY_KEY_REUSED, P0002
--      RESULT_NOT_FOUND, P0001 RESULT_VERSION_CHANGED, RESULT_NOT_RELEASED,
--      RESULT_ENTERED_IN_ERROR (record), RESULT_NOT_DISCUSSED (withdraw) and
--      RESULT_DISCUSSION_CHANGED (a repeated request whose event is no
--      longer the version's current state, or, for a mark, whose version a
--      later released version has replaced: D-E). One test, before the
--      version is compared, gives RESULT_ENTERED_IN_ERROR to a first mark and
--      to a repeated one alike, once this version or a later one is entered in
--      error (on the routed path, reported back so); a repeated withdrawal
--      still answers its event then, which stays true: that version is
--      withdrawn, and hidden. Both answer finished_visit, null where the
--      visit is another facility's and the route has not ended wrong_patient
--      or entered_in_error (D-F). The record command checks the local path's
--      version against the result's last released version (the one the list
--      and the patient gate use), not lab.results.current_version, which
--      moves to a correction before it is released; the routed path against
--      the last version reported back.
--      On both paths an older version answers RESULT_VERSION_CHANGED and a
--      newer one RESULT_NOT_RELEASED. The withdraw command answers a version
--      that was never released (or reported back) RESULT_NOT_FOUND (404 from
--      lab-api), not RESULT_NOT_RELEASED: no mark can be on it. A repeated
--      key with the same request, or a mark of a version already discussed,
--      answers the existing event with replayed true. Serialized per
--      (result, version) by a transaction advisory lock, not FOR UPDATE:
--      under FORCE row-level security a locking read must also pass the
--      UPDATE policies. The key is looked up again after the lock, so a
--      duplicate sent while the first is in flight is a replay too; the same
--      key raced for another (result, version) hits the key's unique index
--      and answers IDEMPOTENCY_KEY_REUSED. Each writes a staff row only
--      (actor_kind 'staff', the session's account, membership and facility;
--      CHANGES 9), never a system row.
--    lab.list_result_discussions(patient, cursor, limit) (plpgsql, stable,
--      SECURITY DEFINER, EXECUTE for hid_lab_runtime and
--      hid_schema_test_runtime): with lab.result.released.read and a
--      direct-care read_records grant, the results of the patient this
--      facility can see (local and routed, and local on each record merged
--      into it, D-C, with record_patient_id, and on_merged_record, true
--      also when the list is asked for by a merged record's own id) at
--      their last released, not
--      invalidated version, with test (a name-only test with both codes
--      null), flag, release time, finished_visit (null for this facility's
--      own result of an order another facility routed to it, false once that
--      route ended wrong_patient or entered_in_error, D-F) and the
--      latest event on that version (state, number, time, the clinician's
--      membership or, for a system row, no membership and its words in
--      discussion_by_system, and the withdrawal reason code; never a
--      clinician's reason text), and release_id, the release (for a routed
--      row, the released report) the row shows, and
--      earlier_flags, the flag of each version released before it (for a
--      routed row, of each earlier released report; D-B), and, for a routed
--      row only, the result's own text as it was reported back: value text,
--      unit and reference range of the version shown (reported_text,
--      reported_unit, reported_range) and of each earlier released report
--      (earlier_texts, earlier_units, earlier_ranges, in earlier_flags'
--      order). A local row has null in the first three and empty arrays in
--      the others: lab-api reads its text itself. The text is for lab-api's
--      gate alone: it is in no answer, log or audit row;
--      newest first (release time, then result id), one page: at most limit
--      rows after the cursor's key. The cursor is the release_id of the
--      last row of the page before, as lab-api returns it in nextCursor;
--      null, the first page; one that is not a release of this patient, or
--      of a record merged into this patient's that is listed, at this
--      facility, or a released report of a route it ordered for this
--      patient, ends the list. It pages on a key that never changes, as
--      lab-api's lab-import list pages on received_at (the re-review of 4
--      December found that a cursor looked up by result id in the list
--      itself gave an empty page once a routed cursor row was reported
--      entered in error, and repeated rows once the cursor row's
--      correction was released): a release or report is never changed, so
--      the page goes on from where the page before ended whatever happened
--      to that result since. A correction released while a clinician pages
--      moves its row to the top, where the next load shows it (as a new
--      import is on the next load of the lab-import list): no row is
--      repeated, none after the cursor is skipped. Limit is 1-201, what
--      lab-api asks for (a call of 4 December 2026), else 22023
--      RESULT_DISCUSSION_INVALID; lab-api reads 200 rows a page,
--      RESULT_DISCUSSION_PAGE_READ, asking for 201 to know whether the list
--      goes on, and returns the gated ones among them, at most its own
--      limit of 1-100, 50 by default. It finds each result's last release
--      first, then reads the test, flags, reported text, visit and event
--      for the page's rows only. Paged through, it gives every row in the
--      same order as #177's whole list (the suite walks it in pages of 1, 3
--      and 200 against a copy of that list). The sensitive and critical gate
--      stays lab-api's (D-G), over the pages.
-- S3b lab.context_allows and lab.work_item_allows, in PL/pgSQL (CHANGES 10):
--    the same arguments, answer, attributes, owner and grants. The undo and
--    the removal below leave them so.
-- S4 Permission lab.result.discuss (D-A), a plain insert, active, for roles
--    doctor and clinician (CHANGES 6), with three system audit rows
--    (correlation id 0182-lab-result-discussions, source system hid-0182).
-- S5 Post-checks (CHANGES 8), and the S2 premise again. The role
--    bootstrap's assertions (services/ehr-api/database/tests/
--    runtime-roles.integration.sql) ask the grants again once 0182 is
--    applied: EXECUTE on the four commands for the Lab and schema test
--    runtimes only, none on the three helpers and the trigger function, none
--    for PUBLIC, and no privilege on the event table or its columns. So this
--    release's bootstrap run with a grants file that lacks 0182's block
--    fails, and its --verify-only shows the loss where such a file ran after
--    0182, naming the first function whose grant is missing (the backend
--    review of #404, S3). The older release's own bootstrap does not fail: it
--    runs that release's suite, which does not know 0182, and reports
--    "provisioned and verified" while the four commands' EXECUTE is gone and
--    the patient's laboratory page fails (42501). So after 0181 or 0182 the
--    role bootstrap of an older release is never run; to repair, run this
--    release's own, which gives the grants again
--    (docs/MIGRATION_RUNBOOK.md, "Before 0181", Grants).
--
-- THE PATIENT KEY (decision 3). lab.result_discussion_events keeps its
-- foreign key to identity.patients. ID-8b finds clinical tables by their
-- foreign keys to identity.patients, and every one must be on its "moved" or
-- its "kept" list (the planned contract, ID-8b); this table is on "kept":
-- the events never move. ID-8b as built (0175, #361: the owner's
-- decision of 1 December 2026, a link) moves nothing: results and marks
-- stay on the record they were written on, and the merge is a link the
-- consent gate reads (D-C says what the commands do with it; merge_id's
-- foreign key to identity.patient_merges names it). Had a merge
-- rewritten the results' patient, the gate's patient join
-- (event.patient_id = result.patient_id) would have dropped the mark, the
-- safe direction. ORD-11 keeps its foreign key too (0168), and these marks
-- stay "kept", as decided on review.
--
-- Old services on this schema: today's lab-api never calls the new
-- functions; its staff and patient Lab queries read exactly as before (the
-- S2 policy admits the owner only). Today's ehr-api is unaffected.
--
-- Locks. Section 1, one DO block, each attempt in its own subtransaction, in
-- 0148's form: ACCESS SHARE NOWAIT on lab.results, lab.test_executions,
-- lab.work_item_requested_tests, lab.accessions, ehr.encounters,
-- ehr.lab_requests and ehr.order_routes (creating the two SQL functions
-- checks their bodies, which opens these tables; for a NOSUPERUSER owner the
-- check also expands 0133's policies, which open lab.accessions, the note's
-- item 2) and on lab.order_route_result_reports (section 1b prints its pair
-- CHECK, and printing opens the table); then each of their indexes, by
-- planning a query on each table under a 10 ms lock_timeout and with JIT off
-- (the runner's settings restored after; 0148:581-593. The tables' row
-- policies are in those plans, whose estimated cost passes jit_above_cost at
-- one or two thousand results, by the tables' statistics, and compiling them
-- on every attempt took a busy refusal from 5 seconds to more than 10); ROW
-- SHARE NOWAIT on auth.roles,
-- auth.accounts and identity.organizations (the foreign key checks of the
-- role rows and the audit rows: as 0150 says, the foreign key checks of an
-- audit row open every table it references at ROW SHARE, even for a null
-- key, and audit.events references auth.accounts, identity.organizations,
-- identity.facilities, identity.staff_facility_memberships and
-- identity.patients); ROW EXCLUSIVE NOWAIT on auth.permissions and
-- audit.events (the new rows); SHARE ROW EXCLUSIVE NOWAIT on
-- auth.role_permissions (as 0150, so the role table cannot change between
-- section 1b and the post-checks), lab.result_releases,
-- identity.facilities, identity.staff_facility_memberships,
-- identity.patients and identity.patient_merges (the new table's foreign
-- keys, and on the last the trigger); and last ACCESS EXCLUSIVE NOWAIT on
-- lab.work_items (CREATE POLICY), held to commit for the whole file, so an attempt that waits never holds it. That list is every
-- existing table pg_locks shows before commit, at the strongest mode held,
-- identical with a superuser applier and a NOSUPERUSER NOBYPASSRLS one (the
-- suite compares pg_locks with this paragraph). Without the lock step the
-- audit rows' checks would open identity.organizations and give it back
-- before commit, so pg_locks at commit does not show it; a session holding
-- it would still make them wait, and the suite holds it from another
-- session to show the lock step's busy refusal instead.
-- Besides those, the new table, its indexes and its TOAST table (ACCESS
-- EXCLUSIVE); indexes at ACCESS SHARE or ROW SHARE (planning, the key
-- checks) and the new rows' index entries; audit.events' identity sequence
-- (ROW EXCLUSIVE); the catalog, at ACCESS SHARE or ROW EXCLUSIVE. Section 0
-- reads the catalog only and opens no table (it prints nothing; section 1b
-- prints, under the locks). A busy table or index fails the attempt at once
-- and its subtransaction gives back what it took; the attempt is made again
-- every 100 ms for at most 5 seconds (50 attempts), then 55P03 "0182: ...
-- stayed busy for 5 seconds; nothing applied; run the release again at a
-- quieter time". When this transaction already holds an earlier
-- migration's locks that stop other sessions (the runner's dry run of
-- several files; its own ledger table aside), one attempt and no sleep:
-- 55P03 "0182: ... so it does not wait; nothing applied; ..." at once. Both
-- are the runner's busy refusal (dry-run-attempts.mjs), so a dry run rolls
-- back and tries again. Both first say what a release that stops here needs:
-- the apply commits each file on its own, so 0181 can be in when this file
-- refuses, and the one declaration, which names both files, no longer fits
-- what is left. "if 0181 is already applied, a new declaration naming 0182
-- and runtime-grants.sql must be signed before the release is run again". Other waits are not NOWAIT, and the runner's
-- lock_timeout ends each after 5 seconds (not a busy refusal, so not
-- retried; nothing applied): a row of auth.roles, auth.accounts or a
-- referenced table that another session holds FOR UPDATE, an index or the
-- catalog under maintenance.
-- What waits, from section 1 to commit:
-- | Held to commit             | What waits                                  |
-- | lab.work_items (ACCESS     | every statement on a lab table whose        |
-- | EXCLUSIVE)                 | row-level security joins it (0133's         |
-- |                            | staff_own_work_*): all Lab work from        |
-- |                            | acceptance to release, released results for |
-- |                            | an order, ORD-3 progress, both chats' lab   |
-- |                            | queries                                     |
-- | lab.result_releases        | releases                                    |
-- | identity.patients,         | every write: registration, patient edits,   |
-- | identity.facilities,       | NIN link, unknown-patient resolution,       |
-- | identity.staff_facility_   | invitations, membership changes             |
-- | memberships (SHARE ROW EX) |                                             |
-- | identity.patient_merges    | record merges: ask, approve, refuse,        |
-- | (SHARE ROW EXCLUSIVE)      | cancel, undo                                |
-- | auth.role_permissions      | role changes (permission checks go on)      |
-- The ACCESS SHARE, ROW SHARE and ROW EXCLUSIVE locks stop no reader or
-- writer (only DDL, VACUUM FULL and the like). In the dry run the locks last
-- until the dry run ends; this file is the last of its release (RELEASE,
-- below), so that hold is its own.
-- THE HOLD (decision 5). The backend review measured #177's unchanged 0107
-- at 45-88 ms.
-- The bound: under load, with lab.accessions in the block, under 500 ms at
-- p95, and the release plan quotes the dry-run hold. Measured after this
-- file's lock changes (identity.organizations in the lock step), through
-- the runner on fresh copies of its builds of ab3c698e (no lab rows: the
-- file scans no table and reads only the role table, the permission and its
-- own audit rows), as the window in which lab.work_items is held at ACCESS
-- EXCLUSIVE, seen from another session polling pg_locks every millisecond;
-- ten runs each, the apply (to its commit) and the dry run (to its
-- rollback), p50 / p95 / max in ms:
-- | Applier                 | Run     | No load            | Under load         |
-- | superuser               | apply   | 19.6 / 28.3 / 28.3 | 18.9 / 31.3 / 31.3 |
-- | superuser               | dry run | 17.4 / 19.5 / 19.5 | 17.1 / 28.2 / 28.2 |
-- | NOSUPERUSER NOBYPASSRLS | apply   | 17.5 / 20.1 / 20.1 | 19.0 / 24.2 / 24.2 |
-- | NOSUPERUSER NOBYPASSRLS | dry run | 17.5 / 19.9 / 19.9 | 17.6 / 24.0 / 24.0 |
-- The load: four sessions reading lab.work_items, the requested tests,
-- executions, results, encounters and accessions, and two writing
-- audit.events and taking a write lock on identity.facilities, over and
-- over, each with a 2 s lock_timeout; and two Lab API readers
-- (hid_lab_runtime, lab.results through row-level security, every 20 ms),
-- whose longest statement was 40 ms (superuser applier) and 30 ms
-- (NOSUPERUSER), p95. Under load the whole file took up to 1.8 s (the
-- ledger's execution_ms): its NOWAIT attempt met the sessions' locks and
-- tried again (each 100 ms), which is the wait the lock step is for;
-- nothing queued behind 0182 while it waited. The release plan quotes the
-- dry run's hold at release.
-- LAB-API'S PAGES (call S2), beside the hold. lab-api's patient page runs the
-- gate for its own candidates only: each statement takes the next batch of
-- results after the cursor (225 first, then sized by what the last batch let
-- through, 32-1,608), gates those ids once and keeps what it lets through,
-- until the page has its 201 rows or the results run out (readPatientLabPage).
-- The clinician's list reads 200 rows a page and returns the gated ones.
-- Measured on 29 December 2026 with CHANGES 10, through lab-api's own code
-- signed in as hid_lab_api_runtime, on a database owned by a NOSUPERUSER
-- NOBYPASSRLS owner, analysed, beside the live page (staging 8bdcbf4b on
-- 0001-0177) on a database of its own with the same fictional patients, in
-- alternating rounds on the same machine: one patient for each case, with 215,
-- 615 and 2,015 released results, 1 in 10 of them corrected, or 9 in 10 (four
-- corrections each) in the last two; "held" is the share of unmarked "HIV 1
-- RNA viral load" results. Page 1, the patient chat's whole read (up to 10
-- pages) and the list's first page; the median of three rounds, in ms; no
-- HTTP, identity-api or ehr-api time:
-- |                    | Page 1          | Chat's read           | List  |
-- | Results, held      | this / live     | this / live           | this  |
-- | 215, 5%            | 1,050 / 2,447   | 1,146 (2) / 3,549     | 2,262 |
-- | 215, 50%           | 699 / 1,767     | 705 (1) / 1,777       | 2,093 |
-- | 215, 90%           | 358 / 1,117     | 357 (1) / 1,120       | 1,902 |
-- | 615, 5%            | 1,125 / 6,470   | 3,232 (3) / 15,644    | 2,525 |
-- | 615, 50%           | 1,520 / 4,449   | 2,225 (2) / 7,621     | 2,292 |
-- | 615, 90%           | 977 / 2,591     | 963 (1) / 2,601       | 2,150 |
-- | 2,015, 5%          | 1,271 / >15,000 | 12,147 (10) / >15,000 | 3,475 |
-- | 2,015, 50%         | 1,689 / 14,247  | 8,892 (6) / 66,355    | 3,226 |
-- | 2,015, 90%         | 3,132 / 8,187   | 3,500 (2) / 14,866    | 3,056 |
-- | 615, 5%, 9 in 10   | 1,220 / 7,348   | 3,476 (3) / 17,285    | 3,254 |
-- | 2,015, 5%, 9 in 10 | 1,365 / >15,000 | 12,846 (10) / >15,000 | 4,789 |
-- (The chat's pages of this file are in brackets.) Where live says >15,000 it
-- reached lab-api's 15 s statement timeout and gave no page at all. In the
-- other cases page 1 takes 2.3 to 8.4 times as long on the live page as here.
-- The longest page 1 in any round here took 3.3 s, the longest first page of
-- the list 4.8 s.
-- Every page gives exactly the rows of a reference statement that gates every
-- result of the patient at once, compared page by page at each size, analysed
-- and never analysed, with marks and withdrawals (December 2026). And CHANGES
-- 10 changed no row that is shown or offered: compared with this file before
-- it on 1,651 fictional results in 1,244 mixes (29 kinds of hold, each with 7
-- mark states, joined and separated records, routed results), under a
-- superuser and a NOSUPERUSER NOBYPASSRLS owner.
-- STATED LIMITS.
-- - The patient's page costs about 1.5 to 6 ms for each result it gates (least
--   for a held one, most for a shown one), so its time follows the results
--   read, not only those shown: 0.4 to 1.1 s for page 1 at 215 results, 1.0 to
--   1.5 s at 615 and 1.3 to 3.1 s at 2,015 (LAB-API'S PAGES, above). No case
--   measured comes near ehr-api's 10 s for a page.
-- - Where a page did take longer than ehr-api's 10 s Lab timeout
--   (integrations/lab-api.service.ts:11; each page has its own 10 s), or Lab
--   is down, ehr-api treats Lab as unavailable and leaves out every Lab
--   result, the marked ones too (patient-evidence.service.ts:79-91). That is
--   more than "no Lab result" (the backend review of #404, S4):
--   - PatientChatHistoryService.readCurrent throws 503
--     CHAT_HISTORY_SOURCE_UNAVAILABLE if any of the last 10 exchanges of the
--     past 30 days is bound to a lab_result
--     (patient-chat-history.service.ts:135-141). Every chat turn reads its
--     history first (patient-chat.service.ts:86-87, context(), :150-160), and
--     the history view reads it too (read(), :93-100;
--     patient-records.controller.ts:30). So every chat question and the
--     history view fail for that patient until those exchanges age out (30
--     days, or 10 newer exchanges: prune(), :34-38), the patient clears the
--     chat (clear(), :172-177) or Lab answers again;
--   - without Lab-bound history, each turn still answers without Lab results,
--     after waiting up to 10 s on each evidence read that asks Lab: the
--     history read (:153), the record answer's (patient-chat.service.ts:176)
--     and the save (:57);
--   - a lab-api image running ahead of 0182 (its patient query calls
--     lab.patient_self_result_gates, not yet there) has the same effect.
--   It fails safe: nothing is shown too early. ehr-api is not changed here;
--   that the patient path hide Lab-bound exchanges while Lab is unavailable,
--   rather than refuse, is a lane D follow-up.
-- - The precomputed visibility marker per result that was booked as a
--   follow-up on 4 December is not needed at these times, and is not planned:
--   a marker that is not kept up on one path would show a result too early.
-- - The clinician's list: 1.9 to 2.3 s for its first page at 215 results and
--   3.1 to 4.8 s at 2,015. A page that took longer than lab-api's 15 s
--   statement timeout would answer 503 LAB_SERVICE_UNAVAILABLE. No case
--   measured comes near it. The screen then has to say that it can't show the
--   results right now, never that there are none.
-- - "Critical" means the flag the laboratory person picked when they recorded
--   the result (abnormal_flag critical_candidate): nothing compares the value
--   with a limit, so a critical value recorded with another flag is not held
--   for being critical, and no version of it holds a later one.
-- - What a route reports back does not say the specimen's type. So a routed
--   result held by its specimen alone (a dried blood spot), and each
--   correction of it, is held from the patient and offered to nobody: the
--   ordering facility's list cannot tell. The one exception is a member of
--   the performing facility with a direct-care read grant for the patient,
--   for whom it is a local result (its visit not known there, D-F). The
--   ordering doctor still sees the result on the order's screen and can speak
--   with the patient about it from there, but no screen leads to the mark, so
--   it stays out of the patient's chat.
--   Everything else that can hold a routed result (its test, its flag, its
--   value text, unit and reference range, at any released version) is read
--   at the ordering facility, and the result is offered there.
-- - A route reports a version entered in error only if it reported that
--   version released (0086's lab.return_order_route_invalidation). So when a
--   routed result's correction is entered in error before it is released, the
--   ordering facility is not told: its list and its marks still say discussed
--   and finished_visit true, while the patient's chat no longer uses the
--   result. The performing facility knows (RESULT_ENTERED_IN_ERROR, and no
--   row in its list), and the patient is shown nothing more. The
--   wrong-patient commands (0088, 0090) void an unreleased version too, but
--   report every released version of the route in error themselves. No other
--   command enters one in error today, only the Lab runtime's insert right on
--   lab.result_invalidations allows it: a later command that does must report
--   it back through the route.
-- - A corrected result whose earlier released version was held stays held
--   until the correction is marked (D-B), even when it was the earlier
--   version's flag or text that was wrong: a clinician decides, nothing here
--   does.
--
-- ONE TRANSACTION. The file is run only inside one transaction: the
-- runner's (plan, dry run and apply each run a file in one), the
-- rehearsal's, the suites' (psql inside BEGIN), or psql --single-transaction
-- (-1) with ON_ERROR_STOP. Section 0 sets a mark for its transaction only
-- (hid.m0182_section0). Any refusal or error inside one transaction applies
-- nothing: there is no partial state. Where each statement is a transaction
-- of its own (psql -f without -1) the mark is gone by section 1, which
-- refuses before any lock or change (55000 "0182: runs only inside one
-- transaction ...; nothing applied"). That stops psql only with
-- ON_ERROR_STOP. Without it psql goes on after the refusal and commits what
-- follows, statement by statement: the permission, its role rows, their three
-- audit rows (audit.events is append-only: they can't be removed), the table,
-- the functions (the two rewritten checks of 0086 too) and the policy are in,
-- unchecked, no ledger row is written, psql still ends with exit code 0, and
-- the runner's next run stops on section 0's "already applied". Section 7 says
-- so (55000 "0182: section 0's mark is gone, ..."), which undoes nothing. So
-- the file is never run with plain psql -f.
--
-- RELEASE. After 0178 and 0179 (applied on 30 December 2026) and 0180,
-- with the one-person lab check (0181) in one release, 0181 first; both
-- follow ID-8b (0175) and this file depends on its gate (D-C; section 0 c).
-- 0181 and 0182, then lab-api
-- (its patient query calls lab.patient_self_result_gates; before 0182 that
-- query fails and the patient chat treats Lab as unavailable; lab-api's
-- routes list, mark and withdraw, and 0181's lab check), then ehr-api (it
-- lets "_discussed" results through), then identity-api (0181's admin
-- switch), then the health website (health#366, after health#157). That is
-- how they depend on each other: the release starts all of the services'
-- rollouts together, and after a failed release the old images come back
-- while both files stay (docs/MIGRATION_RUNBOOK.md, "Before 0182"). The two
-- files need nothing from each other. The release plan quotes the dry-run
-- hold: lab.work_items stays locked from this file's lock step to the dry
-- run's end, and this file is the last of its release, so that hold is its
-- own. The release declaration carries the patient page's numbers and its
-- limit, as STATED LIMITS (above) gives them, in the words
-- docs/MIGRATION_RUNBOOK.md ("Before 0182") sets out for it.
-- Before signing (the pre-sign query, docs/MIGRATION_RUNBOOK.md, "Before
-- 0182"): the real-facility doctors and clinicians who gain
-- lab.result.discuss, counted on production, a widening for the owner to
-- sign. The QA tenant (0123: QA Hospital, QA Laboratory, QA Pharmacy) is a
-- real facility (the owner rule of 2 December 2026, #258 7348046670:
-- acceptance happens there, with the QA logins): its doctors and clinicians
-- are counted, and only the sealed demo tenant is left out. Nothing in this
-- file or in the services skips or degrades at QA: the suite's section D
-- shows QA Hospital's doctor, through QA Patient One's own share, listing,
-- marking and withdrawing a sensitive result, and QA Patient One's gate
-- reading it discussed only while it is marked. The owner also asks
-- production there, read only, whether section 1b's check of the two roles
-- would pass. ORD-8, when it ships, pins
-- both roles' codes, this file's row included.
-- RENUMBERING (the backend review of #404, minor: one checklist of the
-- places the number appears, so a number is given in one pass; done from
-- 0179 to 0180 on 28 December 2026 and from 0180 to 0182 on 30 December
-- 2026; a search of the whole repository for the old number ends it). No number is in any of the eight bodies,
-- the policy or the CHECKs, so every md5 stays; the file's sha256 changes.
-- Rename together:
-- - the file name's number only: the name keeps its ending
--   _lab_result_discussions.sql, by which 0166's undo step 0a finds it;
-- - in this file: "0182: " at the start of every message (sections 0, 1, 1b
--   and 7, the busy refusals among them), the comments, the table's,
--   functions' and policy's comments, pg_temp.result_discussions_0182_holds,
--   the settings hid.m0182_section0, hid.m0182_roles_before and
--   hid.m0182_codes_before, and the audit rows' correlation id
--   0182-lab-result-discussions, source system hid-0182 and details
--   'migration', '0182';
-- - in the header's undo and removal: source system hid-0182-undo, the
--   correlation ids undo-0182-lab-result-discussions and
--   remove-0182-lab-result-discussions, the idempotency key and digest
--   'undo-0182:' || the mark's id, details 'migration', '0182', the reasons
--   "Owner-signed undo of 0182" and "Owner-signed removal of 0182 before
--   0166's undo", the refusals "undo 0182: ..." and "remove 0182: ...", the
--   tags $undo0182$ and $remove0182$, and the stored words "Withdrawn by the
--   owner-signed undo of 0182", quoted also in both contracts, the runbook,
--   @hid/api-client's lab.ts, lab-api's result-discussions.service.spec.ts,
--   ehr-api's scripts/test-patient-evidence-runtime.mjs and the suite;
-- - the ledger and its pins: release/config/components.json (name and
--   sha256), scripts/verify-migration-ledger.mjs and
--   release/test/staging-migration-ledger.test.mjs (the last file);
-- - scripts/tuf-staging-migration-rehearsal.mjs: its audit row counts and its
--   query by correlation id 0182-lab-result-discussions;
-- - runtime-grants.sql's 0182 block comment and runtime-roles.integration.sql's
--   0182 block;
-- - the suites: lab-result-discussions (its \ir path and every expected text
--   that names 0182; its q180 variables keep their name, as the q179 ones of
--   lab-one-person-check do), order-routes-privileges, patient-merge-link,
--   patient-merge-requests-migration, own-facility-pharmacy-lab-work,
--   doctors-start-readings and role-permission-changes (comments and case
--   names), and services/ehr-api/scripts/dry-run-attempts.test.mjs (the file
--   name and the "0182: " refusals); name-only-codes' B8e and B8e2 rows test
--   the booked number on purpose and stay;
-- - the comments that name it in lab-api, ehr-api, @hid/api-client,
--   scripts/production-backend-build.mjs and services/ehr-api/scripts'
--   verify-order-routes-runtime.mjs, verify-own-facility-work-runtime.mjs,
--   lab-result-hold-runtime-checks.mjs and
--   lab-result-discussion-race-checks.mjs, 0181's header, and the docs:
--   the live contract's section "0182.", the planned contract, the runbook's
--   "Before 0182" and the DPIA.
-- Then measure the pins again, run the suites, and the owner signs the new
-- sha256.
-- Open for the owner (the note's owner questions): 3, should nurses mark
-- results as discussed (not in this file); 4, is own-facility write access
-- enough to mark and withdraw (today withdrawing needs a write grant, so a
-- clinician who marked in error cannot withdraw once a 24-hour grant lapses
-- without opening the patient again). Question 6 is about the release, not
-- this file; it is with the owner.
--
-- UNDO (by hand only, owner-signed; one transaction; no new code). Run as
-- the role that owns the tables (the migration role), with psql and
-- ON_ERROR_STOP. Amazon RDS has no superuser and no BYPASSRLS role, and none
-- is needed: the owner reads every event through the SELECT policy (true).
-- 1. Every active mark withdrawn first (the clinical owner's choice): for
--    each (result, version) whose latest event is a mark, under its advisory
--    lock, the next event as a system row (actor_kind system, naming no
--    member: the three actor columns null, as the table's actor CHECK
--    requires; never the marking clinician's ids, which would say the
--    clinician withdrew it, in an append-only table that can never be
--    corrected; the addendum 7311399070, taking the should-fix
--    7223557280), withdrawn, reason code other, the reason "Withdrawn by the
--    owner-signed undo of 0182" (the words the list shows for the row), and
--    an idempotency key and request digest made from the mark's id; one
--    system audit row per withdrawal (lab.result.discussion.withdraw, source
--    system hid-0182-undo, no account) says the undo wrote it, with ids and
--    the reason code only, as lab-api's own rows, under the facility whose
--    mark it withdrew (as lab-api's row for that facility's withdrawal).
-- 2. Then the two role rows out, each with its audit row
--    (auth.role-permission.remove; 0150's form). Removing them first would
--    block the withdrawals too (the commands ask lab.result.discuss).
-- 3. The events table and the functions stay, and so does the ledger row.
-- If a later file gives lab.result.discuss to a third role, both blocks
-- fail closed, nothing changed: the undo at its last check (a role row is
-- left), the removal at its delete of the permission (that role's row still
-- names it). That file's undo runs first (the backend review of #404, nit).
--    lab-api and ehr-api can stay: with no active mark, every sensitive or
--    critical result is hidden, and the finished-visit gate holds.
-- The block locks, NOWAIT and before any change, the event table (SHARE
-- ROW EXCLUSIVE: reads go on, no event is written meanwhile), the role
-- table, audit.events, and at ROW SHARE every table its rows' foreign key
-- checks open (even for a null key): lab.result_releases, identity.patients,
-- identity.facilities, identity.staff_facility_memberships and
-- identity.patient_merges for the withdrawals (lab.result_releases kept
-- there by a call of 4 December 2026: a system row's foreign key check
-- opens it), and identity.organizations and auth.accounts for the audit rows; it takes
-- each version's advisory lock without waiting. So no
-- statement after the first waits for a lock; busy, it refuses (55P03,
-- nothing changed): run it again. A mark command that passed its permission
-- check before the block committed may still write its mark after it, so
-- the step after it looks for an active mark once more; if one is there,
-- run the block again (it withdraws it; the role rows are gone already).
--   do $undo0182$
--   declare
--     mark record;
--     withdrawal uuid;
--     undo_reason constant text := 'Withdrawn by the owner-signed undo of 0182';
--     correlation constant text := 'undo-0182-lab-result-discussions';
--   begin
--     lock table lab.result_discussion_events, auth.role_permissions in share row exclusive mode nowait;
--     lock table audit.events in row exclusive mode nowait;
--     lock table lab.result_releases, identity.patients, identity.facilities, identity.staff_facility_memberships,
--       identity.patient_merges, identity.organizations, auth.accounts in row share mode nowait;
--     for mark in
--       select latest.* from (select distinct on (event.result_id, event.result_version) event.*
--                               from lab.result_discussion_events event
--                              order by event.result_id, event.result_version, event.event_no desc) latest
--        where latest.kind = 'discussed'
--        order by latest.result_id, latest.result_version
--     loop
--       if not pg_try_advisory_xact_lock(hashtextextended('lab.result_discussion:' || mark.result_id::text || ':'
--                                          || mark.result_version::text, 0)) then
--         raise exception using errcode = '55P03',
--           message = 'undo 0182: a mark or withdrawal is in flight; nothing changed; run the undo again';
--       end if;
--       insert into lab.result_discussion_events (result_id, result_version, patient_id, merge_id,
--         result_facility_id, event_no, kind, reason_code, reason, actor_kind, idempotency_key, request_sha256,
--         correlation_id)
--       values (mark.result_id, mark.result_version, mark.patient_id, mark.merge_id, mark.result_facility_id,
--         mark.event_no + 1, 'withdrawn', 'other', undo_reason, 'system', 'undo-0182:' || mark.id::text,
--         encode(sha256(convert_to('undo-0182:' || mark.id::text, 'UTF8')), 'hex'), correlation)
--       returning id into withdrawal;
--       insert into audit.events (correlation_id, actor_type, facility_id, patient_id, action, outcome,
--         resource_type, resource_id, purpose_of_use, reason, provenance, source_system, details)
--       values (correlation, 'system', mark.actor_facility_id, mark.patient_id, 'lab.result.discussion.withdraw',
--         'success', 'lab-result', mark.result_id::text, 'healthcare-operations', 'Owner-signed undo of 0182',
--         'migration', 'hid-0182-undo',
--         jsonb_build_object('resultVersion', mark.result_version, 'reasonCode', 'other', 'eventId', withdrawal,
--           'markEventId', mark.id, 'migration', '0182', 'undo', true));
--     end loop;
--     insert into audit.events (correlation_id, actor_type, action, outcome, resource_type, resource_id,
--       purpose_of_use, reason, provenance, source_system, details)
--     select correlation, 'system', 'auth.role-permission.remove', 'success', 'role-permission',
--            grant_row.role_code || '/' || grant_row.permission_code, 'healthcare-operations',
--            'Owner-signed undo of 0182', 'migration', 'hid-0182-undo',
--            jsonb_build_object('roleCode', grant_row.role_code, 'permissionCode', grant_row.permission_code,
--              'migration', '0182', 'undo', true)
--       from auth.role_permissions grant_row
--      where grant_row.permission_code = 'lab.result.discuss'
--      order by grant_row.role_code collate "C";
--     delete from auth.role_permissions where (role_code, permission_code) in (('clinician', 'lab.result.discuss'),
--       ('doctor', 'lab.result.discuss'));
--     if exists (select 1 from auth.role_permissions grant_row
--                 where grant_row.permission_code = 'lab.result.discuss')
--        or exists (select 1 from (select distinct on (event.result_id, event.result_version) event.kind
--                                    from lab.result_discussion_events event
--                                   order by event.result_id, event.result_version, event.event_no desc) latest
--                    where latest.kind = 'discussed') then
--       raise exception using errcode = '55000',
--         message = 'undo 0182: a role row or an active mark is left; nothing changed';
--     end if;
--   end
--   $undo0182$;
-- After it commits (a mark in flight above), the active marks, none:
--   select count(*) from (select distinct on (event.result_id, event.result_version) event.kind
--                           from lab.result_discussion_events event
--                          order by event.result_id, event.result_version, event.event_no desc) latest
--    where latest.kind = 'discussed';
-- A lab-api rollback is not this undo: do not roll lab-api back past this
-- release; ask the owner first.
-- Not built: the review's other way, a lab-api setting that reads discussed as
-- false and keeps the finished-visit gate.
-- ORDER WITH 0166's UNDO. 0166's undo runs only while 0166 is the newest
-- applied file that needs it, and its step 0a refuses while 0182's ledger
-- row is there, with no "unless undone" as for 0169: it finds this file by
-- how its name ends, _lab_result_discussions.sql, at any number (#346's
-- a3d55351; the backend review of #404, S1), so the name keeps that ending
-- whatever number the file is given. So
-- 0182 is undone before 0166's undo, and for that the undo above is not
-- enough: it keeps 0182's table, functions and ledger row by design. Before
-- 0166's undo, and only then, 0182 is taken out whole, by the block below,
-- in one transaction as the owner, and only while no mark or withdrawal was
-- ever recorded: the events are clinical records (D-H) and are never
-- dropped. With any event, 0182 stays, and 0166 is not undone (0166's
-- header: "or do not undo 0166"). The block drops the S2 policy, the
-- trigger on identity.patient_merges, the eight functions and the table,
-- deletes the role rows and the permission (each with its audit row) and 0182's ledger row, so 0166's step 0a no longer
-- stops on 0182. Then 0182's block out of runtime-grants.sql before the next
-- role bootstrap (the GRANT has no guard, so with the functions dropped the
-- bootstrap fails with 42883 until it goes), and then 0166's undo. After
-- 0166 applies again, 0182 applies again as written (section 0 finds
-- nothing of it). 0174's undo drops identity.patient_merges, which merge_id's
-- foreign key names, so 0182 goes out first there too, by the same block and
-- on the same condition.
-- Its locks, all NOWAIT and all before any change. First, ACCESS EXCLUSIVE
-- on lab.work_items (DROP POLICY), the event table, and the five tables the
-- event table references: lab.result_releases, identity.facilities,
-- identity.staff_facility_memberships, identity.patients and
-- identity.patient_merges (the trigger's table too; dropping the
-- table drops its foreign keys, and with them their triggers on those
-- tables, which takes ACCESS EXCLUSIVE on each). Then SHARE ROW EXCLUSIVE on
-- auth.role_permissions and auth.permissions (the rows it deletes), ROW
-- SHARE on auth.accounts and identity.organizations (the audit rows'
-- foreign key checks open them, even for a null key), and ROW EXCLUSIVE on
-- audit.events (the audit rows) and on the runner's ledger,
-- migration.schema_migrations (0182's row; a runner plan or dry run holds
-- the ledger at ACCESS EXCLUSIVE for its whole transaction, as its bootstrap
-- ALTER takes it even when the column is there, so without this lock the
-- block's last statement would wait there while it holds the tables above).
-- If any of them is busy, the block refuses at once (55P03 "could not
-- obtain lock", nothing changed): run it again at a quiet time, with no
-- runner plan, dry run or apply in flight. Until it commits, every statement
-- that reads or writes patients, facilities, staff memberships, result
-- releases or work items waits for it: registration, every staff request
-- that checks a membership, every patient session, all Lab work and both
-- chats; so does every change to roles or permissions, every runner run,
-- and DDL on auth.accounts or identity.organizations.
--   do $remove0182$
--   begin
--     lock table lab.work_items, lab.result_discussion_events, lab.result_releases, identity.facilities,
--       identity.staff_facility_memberships, identity.patients, identity.patient_merges in access exclusive mode nowait;
--     lock table auth.role_permissions, auth.permissions in share row exclusive mode nowait;
--     lock table auth.accounts, identity.organizations in row share mode nowait;
--     lock table audit.events, migration.schema_migrations in row exclusive mode nowait;
--     if exists (select 1 from lab.result_discussion_events) then
--       raise exception using errcode = '55000',
--         message = 'remove 0182: a mark or withdrawal is recorded, and the events are never dropped; 0182 stays, '
--           || 'and 0166 is not undone';
--     end if;
--     insert into audit.events (correlation_id, actor_type, action, outcome, resource_type, resource_id,
--       purpose_of_use, reason, provenance, source_system, details)
--     select 'remove-0182-lab-result-discussions', 'system', 'auth.role-permission.remove', 'success',
--            'role-permission', grant_row.role_code || '/' || grant_row.permission_code, 'healthcare-operations',
--            'Owner-signed removal of 0182 before 0166''s undo', 'migration', 'hid-0182-undo',
--            jsonb_build_object('roleCode', grant_row.role_code, 'permissionCode', grant_row.permission_code,
--              'migration', '0182', 'undo', true)
--       from auth.role_permissions grant_row
--      where grant_row.permission_code = 'lab.result.discuss'
--      order by grant_row.role_code collate "C";
--     delete from auth.role_permissions where (role_code, permission_code) in (('clinician', 'lab.result.discuss'),
--       ('doctor', 'lab.result.discuss'));
--     drop policy lab_work_items_patient_result_gate on lab.work_items;
--     drop trigger patient_merges_withdraw_lab_marks on identity.patient_merges;
--     drop function lab.list_result_discussions(uuid, uuid, integer), lab.withdraw_result_discussion(uuid, uuid,
--       bigint, text, text, text, text), lab.record_result_discussion(uuid, uuid, bigint, text, text),
--       lab.patient_self_result_gates(uuid, uuid[], uuid[]), lab.result_discussion_target(uuid, uuid),
--       lab.result_visit_finished(uuid, uuid, uuid), lab.result_discussion_link_check(uuid, uuid),
--       lab.withdraw_marks_on_merge_undo();
--     drop table lab.result_discussion_events;
--     insert into audit.events (correlation_id, actor_type, action, outcome, resource_type, resource_id,
--       purpose_of_use, reason, provenance, source_system, details)
--     values ('remove-0182-lab-result-discussions', 'system', 'auth.permission.remove', 'success', 'permission',
--       'lab.result.discuss', 'healthcare-operations', 'Owner-signed removal of 0182 before 0166''s undo',
--       'migration', 'hid-0182-undo',
--       jsonb_build_object('permissionCode', 'lab.result.discuss', 'migration', '0182', 'undo', true));
--     delete from auth.permissions where code = 'lab.result.discuss';
--     delete from migration.schema_migrations where version = '0182_lab_result_discussions.sql';
--   end
--   $remove0182$;
-- The suite services/ehr-api/database/tests/lab-result-discussions runs both
-- blocks as written here (a test compares them word for word), and then
-- 0166's step 0a.
--
-- Measured on throwaway PostgreSQL 16 databases built by the runner from
-- ab3c698e (0001-0154 and 0166), with a superuser applier and with a
-- NOSUPERUSER NOBYPASSRLS applier that owns the tables (3 December 2026):
-- - the ten md5 pins, the column pins (with 0166's nullable pairs and the
--   encounter's imported_paper_records), and the policy pins hold on both;
-- - pg_locks before commit: exactly the Locks paragraph's tables and modes,
--   the same with both appliers (the suite's A3); without the lock step the
--   NOSUPERUSER applier takes ACCESS SHARE on lab.accessions on its own (the
--   SQL bodies' check expands 0133's policies) and the superuser does not;
-- - the plan, the dry run, the apply, the role bootstrap and its
--   verification, a fresh install and an upgrade from ab3c698e, 0 pending
--   after, and "0182: already applied" on a second run;
-- - the post-checks: a copy of this file with a new object changed (an
--   event-table policy restrictive or for all commands, a WHEN on the
--   trigger, the actor CHECK letting a system row be a mark, actor_kind's
--   default system, the record command writing 'system', the list
--   returning every reason) is refused, nothing applied, with both
--   appliers; each copy without section 7 applies;
-- - after an ownership transfer of the tables and the functions to a
--   NOLOGIN NOSUPERUSER NOBYPASSRLS owner, with no step for the policy, the
--   new owner reads the patient's work items through it, no runtime role
--   gets a row, and the gate and the list answer as before (the suite's
--   section 9, with both appliers); with f44e264a's policy (TO the owner of
--   the day) and no ALTER POLICY, the same cases got no gate row;
-- - the header's two blocks while another session holds a table they need
--   (each with a 4 s lock_timeout): the removal, a reader on
--   identity.patients, refuses at once (f44e264a's waited at its DROP TABLE
--   for the 4 s); the removal, the runner's ledger held (a runner plan or
--   dry run holds it to its end), refuses at once (cd709525's waited at its
--   ledger DELETE, holding lab.work_items and the five other tables at
--   ACCESS EXCLUSIVE, until the case's 5 s lock_timeout; the suite's A2d);
--   the undo, identity.patients or identity.organizations held, refuses at
--   once (f44e264a's waited at its first row's check);
--   0182 itself, identity.organizations held, gives its busy refusal from
--   the lock step (f44e264a's waited at its audit rows, holding
--   lab.work_items);
-- - the hold (THE HOLD, above);
-- - the gate and the list, before CHANGES 10,
--   as a NOSUPERUSER owner (every joined table's
--   policies run per row), for one patient with 215, 615 and 2,015 released
--   results (211, 611 and 2,011 of them seen by the facility), tables
--   analysed: the gate for a page's 201 ids 0.62-0.65 s at each size (#177's
--   gate over every result 0.81, 2.23 and 7.67 s); the list's first page of
--   101 rows 1.13, 1.55 and 2.86 s, and of 500 rows 2.10, 5.10 and 6.21 s
--   (the limit was then 1-501; #177's whole list 1.89, 5.46 and 16.9 s).
--   Never analysed (the suite's tables): the gate for 201 ids 0.79 s (215)
--   and 0.99 s (615), the list's page of 101 rows 1.11 and 1.54 s; each
--   step from a release to its visit is a lookup by its key (limit 1), so
--   the plan does not turn on the statistics (#177's list took 41 s for 111
--   results and 152 s for 211 there). lab-api's patient page and list, with
--   lab-api's own code, are under LAB-API'S PAGES, above. A superuser owner
--   runs no policy.
-- Checked again on the merge with #346's release J head 7434da01 (staging
-- f1c068f9: 0001-0164 and 0166; 4 December 2026), with both appliers: the
-- ten md5 pins, the column pins and the policy pins hold unchanged; the
-- plan, the dry run, the apply, the role bootstrap and its verification
-- pass, 0 pending after; the suite passes, pg_locks (A3) included. Its role
-- counts leave out the seven codes releases H and I give each of the two
-- roles (0155's two, 0157's one, 0164's four), as role-permission-changes
-- does. Releases H and I change no policy and add no trigger on the tables
-- this file reads but Billing's zz_billing_lab_work_item on lab.work_items
-- (S2). The hold and the page measurements above are ab3c698e's, not
-- measured again on the merge.
-- Checked on release J's order (5 December 2026; the backend review of
-- #404, M1), with the numbers of that day (this file booked as 0179, ID-8b
-- as 0173): staging ed7cbf7b, each release J file at its PR's head, then
-- this file, with both appliers: the plan, the dry run, the apply, the role
-- bootstrap and its verification pass, 0 pending after, and the suite
-- passes, pg_locks (A3), S2 (section 10) and ID-8b's cases (section E)
-- included. Inpatient (#343) is not in that order: its files are refreshed
-- there against the gate 0175 replaces.
-- Measured on 0001-0176 (Release 3's head f62bb88f, then 0181 and this file;
-- 28 December 2026), with both appliers, through the runner: of the ten pins
-- above nine hold unchanged and the consent gate's is 0175's body
-- (e71c7b0e); the eleventh, 0175's undo of a merge, was measured there. The
-- apply, the role bootstrap and its verification pass, and the suite passes
-- with both, section E (joined records) included. In two sessions, with
-- both: a mark through a link in flight holds 0175's undo until it commits,
-- and the undo then withdraws it; an undo in flight holds a mark, which
-- answers RESULT_NOT_FOUND once the undo commits. The list for a patient
-- with 600 released results, a page of 201 rows, as a NOSUPERUSER owner:
-- 3.5-4.5 s, and as it was before joined records 3.8-4.2 s in the same runs
-- (the machine shared, so only the comparison counts); with 600 more on a
-- merged record 5.1 s.
-- Checked on 0001-0177 (release 4's head ed891335, then 0181 and this file;
-- 28 December 2026), with both appliers, through the runner: all eleven pins,
-- the column pins and the policy pins hold unchanged, and the suite passes.
-- 0177 (a second approver for a registration under review) replaces the
-- trigger function of identity.registration_cases and one insert policy each
-- on identity.patients, identity.patient_identifiers and
-- identity.registration_case_candidates: this file pins, reads and replaces
-- none of them, and its lock on identity.patients (SHARE ROW EXCLUSIVE) is as
-- before.
-- Checked on 0001-0179 (0de6a367, then 0181 and this file; 30 December 2026),
-- with both appliers, through the runner: every pin above holds unchanged and
-- the suite passes. 0178 and 0179 (an outreach group's volunteers join its
-- campaigns, and an organiser ends a volunteer's access) make or replace
-- functions and one trigger and one policy of the outreach tables, none of
-- which this file pins, reads or replaces. 0179's command writes
-- identity.staff_facility_memberships when it is called, so it waits for this
-- file's lock like any other write there. 0178 also adds campaign places with
-- their audit rows once; this file reads neither. 0180 was not in that tree.
--
-- 0. Preconditions (catalog reads only, no table opened; 55000, or 42501
--    for privileges; nothing applied): first, the applier is the owner of
--    schema lab or may act as it; a. 0001-0154, 0166 (its two pair
--    CHECKs) and 0175 (its one-live-link index), else "0182: 0001-0154,
--    0166 and 0175 must be applied first";
--    b. not applied yet (the table, a function of any signature with one of
--    the eight names, the policy or the trigger, else "0182: already
--    applied"); c. the eleven bodies relied on, by md5, and the two access
--    checks section 3b replaces (0086's, or this file's own); d. the columns
--    read, with their types and NOT NULLs, the three unique keys the new foreign keys use, the
--    patient-self policies of 0030, 0067 and 0113 by name, 0086's
--    order_routes_command_read by name, command and roles, and
--    lab.work_items' forced row-level security; e. one owner of the twelve
--    tables, an applier that is it or inherits it and may SET ROLE to it,
--    no runtime role a member of it (with or without INHERIT), and that
--    owner's privileges; f. the one-transaction mark.
-- 1. The locks.   1b. Under the locks: order_routes_command_read and 0166's
--    two pair CHECKs by their printed definitions; the roles and
--    lab.result.released.read active; no row of lab.result.discuss; both
--    roles' codes as 0001-0153 leave them, as a subset; the role table kept
--    for the post-checks.
-- 2. The table (S1).   3. The functions, and the trigger on
--    identity.patient_merges (S3).   3b. The two access checks as PL/pgSQL.
-- 4. The permission, its role rows and audit rows (S4).
-- 5. Owners and grants (here and in runtime-grants.sql).
-- 6. The policy (S2), on lab.work_items, held since section 1.
-- 7. Post-checks (S5).

-- 0. Preconditions (catalog reads only: no table is opened; each failure
-- raises 55000, or 42501 for privileges, and nothing is applied). Whether
-- holder holds a privilege on an object by ownership, membership (direct or
-- through other roles) or grant (also to PUBLIC), ignoring a superuser's
-- bypass.
create function pg_temp.result_discussions_0182_holds(holder oid, object_owner oid, object_acl aclitem[],
  object_type "char", wanted text)
returns boolean
language sql stable
set search_path = pg_catalog, pg_temp
as $$
  with recursive held(role_id) as (
    select holder
    union
    select membership.roleid from pg_catalog.pg_auth_members membership join held on membership.member = held.role_id
  )
  select object_owner in (select held.role_id from held)
    or exists (select 1 from pg_catalog.aclexplode(coalesce(object_acl, pg_catalog.acldefault(object_type, object_owner))) acl
                where acl.privilege_type = wanted
                  and (acl.grantee = 0 or acl.grantee in (select held.role_id from held)))
$$;

do $$
declare
  mismatch text;
  applier oid := (select oid from pg_roles where rolname = current_user);
  table_owner oid;
begin
  -- The applier first: whoever is not the owner of schema lab, and may not act as it, may not read what a to e look
  -- up by name (a bare "permission denied for schema ..."); section e then checks the tables' one owner the same way.
  if to_regnamespace('lab') is null then
    raise exception using errcode = '55000', message = '0182: 0001-0154, 0166 and 0175 must be applied first';
  end if;
  table_owner := (select namespace.nspowner from pg_namespace namespace where namespace.nspname = 'lab');
  if applier <> table_owner
     and not (pg_has_role(applier, table_owner, 'USAGE') and pg_has_role(applier, table_owner, 'SET')) then
    raise exception using errcode = '42501',
      message = format('0182: %s is not %s and may not act as it (INHERIT and SET)', current_user,
        pg_get_userbyid(table_owner));
  end if;
  -- a. 0001-0154, 0166 and 0175: the tables read; 0166's marker, its pair CHECKs on the two code pairs this file
  -- reads (by name, kind, the columns they read and validated; their printed definitions in section 1b); and 0175's,
  -- its index of the live links, one per merged record (by name, table and column, unique, valid and partial).
  if to_regclass('lab.results') is null
     or to_regclass('lab.result_revisions') is null
     or to_regclass('lab.result_releases') is null
     or to_regclass('lab.result_invalidations') is null
     or to_regclass('lab.test_executions') is null
     or to_regclass('lab.work_item_requested_tests') is null
     or to_regclass('lab.work_items') is null
     or to_regclass('lab.accessions') is null
     or to_regclass('lab.order_route_result_reports') is null
     or to_regclass('ehr.encounters') is null
     or to_regclass('ehr.lab_requests') is null
     or to_regclass('ehr.order_routes') is null
     or to_regclass('identity.staff_facility_memberships') is null
     or to_regclass('auth.permissions') is null
     or to_regclass('auth.role_permissions') is null
     or to_regclass('auth.roles') is null
     or to_regclass('audit.events') is null
     or (select count(*) from pg_constraint constraint_row
          where constraint_row.contype = 'c' and constraint_row.convalidated
            and (constraint_row.conrelid, constraint_row.conname,
                 (select string_agg(attribute_row.attname, ',' order by attribute_row.attname)
                    from pg_attribute attribute_row
                   where attribute_row.attrelid = constraint_row.conrelid
                     and attribute_row.attnum = any(constraint_row.conkey))) in (
                  ('lab.work_item_requested_tests'::regclass, 'work_item_requested_tests_code_pair_ck',
                   'code,code_system'),
                  ('lab.order_route_result_reports'::regclass, 'order_route_result_reports_test_code_pair_ck',
                   'test_code,test_code_system'))) <> 2
     or not exists (select 1 from pg_index index_row
                     where index_row.indexrelid = to_regclass('identity.patient_merges_one_live_link_per_source_ux')
                       and index_row.indrelid = to_regclass('identity.patient_merges') and index_row.indisunique
                       and index_row.indisvalid and index_row.indpred is not null
                       and index_row.indkey::text = (select attribute_row.attnum::text from pg_attribute attribute_row
                                                      where attribute_row.attrelid = to_regclass('identity.patient_merges')
                                                        and attribute_row.attname = 'source_patient_id')) then
    raise exception using errcode = '55000', message = '0182: 0001-0154, 0166 and 0175 must be applied first';
  end if;
  -- b. Not applied yet.
  if to_regclass('lab.result_discussion_events') is not null
     or exists (select 1 from pg_proc proc
                 where proc.pronamespace = 'lab'::regnamespace
                   and proc.proname in ('result_visit_finished', 'result_discussion_target', 'patient_self_result_gates',
                                        'record_result_discussion', 'withdraw_result_discussion',
                                        'list_result_discussions', 'result_discussion_link_check',
                                        'withdraw_marks_on_merge_undo'))
     or exists (select 1 from pg_trigger trigger_row
                 where trigger_row.tgrelid = to_regclass('identity.patient_merges')
                   and trigger_row.tgname = 'patient_merges_withdraw_lab_marks')
     or exists (select 1 from pg_policy policy_row
                 where policy_row.polrelid = 'lab.work_items'::regclass
                   and policy_row.polname = 'lab_work_items_patient_result_gate') then
    raise exception using errcode = '55000', message = '0182: already applied';
  end if;
  -- c. The bodies relied on, as the migrations before this one leave them (md5 of pg_proc.prosrc). The consent gate is ID-8b's (0175; its
  -- comments keep that file's earlier number, 0173), not 0104's: a merged record opens on the kept record's grants
  -- (D-C). 0175's undo of a merge takes the link's row FOR UPDATE before anything else and sets it 'undone' with an
  -- UPDATE of its status (section 3's link check and trigger rely on both). The other nine are as 0001-0154 left them.
  select string_agg(format('%s md5 %s', expected.proc, coalesce(md5(proc.prosrc), 'none (missing)')), '; ')
    into mismatch
    from (values
      ('lab.patient_self_context(uuid)', '39aeca12d2c59b69877800a9a3a7c50b'),
      ('ehr.patient_self_context(uuid)', '9878cfbd3dec68263d2e4bffc7cd9975'),
      ('identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamptz)',
        'e71c7b0e27a5ec62c308043ca6ee0f0b'),
      ('identity.undo_patient_merge(uuid,bigint,text,text,text)', '02607fe602fdaadf6d46c3e9ec3ebf82'),
      ('auth.membership_has_permission(text,uuid,uuid,text)', '65e3eaff93fe729fd5c5b986b80c9dd6'),
      ('platform.current_actor_subject()', 'cf14c2d4a16d44a79ea9dbef9dc79c2b'),
      ('platform.current_membership_id()', '641989704fea95f885fbc38c6feb5aa5'),
      ('platform.current_facility_id()', 'c4a7c2989e83d9cedbf1f7b785a5aaed'),
      ('platform.current_purpose_of_use()', '74f7f2ea17dbbe825f7cfe543ad3e83f'),
      ('platform.current_correlation_id()', '48d3bf187101d33bfda51dac829aa223'),
      ('platform.reject_mutation()', '398738f39f6eebed2c54da5009495def'))
         expected(proc, digest)
    left join pg_proc proc on proc.oid = to_regprocedure(expected.proc)
   where proc.oid is null or md5(proc.prosrc) <> expected.digest;
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = format('0182: a function this migration relies on differs from the migrations before it: %s', mismatch);
  end if;
  -- The two access checks section 3b replaces: 0086's bodies, or this file's own (the header's removal
  -- leaves them in place).
  select string_agg(format('%s md5 %s', expected.proc, coalesce(md5(proc.prosrc), 'none (missing)')), '; ')
    into mismatch
    from (values
      ('lab.context_allows(uuid,uuid,text)', '57e689661a6227e34d3bde9562468951', 'ca64d102ef04bcd23f06bea04f9e8f9c'),
      ('lab.work_item_allows(uuid,uuid,uuid,text)', 'b710e0c6b66ce87c8c4a059ad435b774', 'b837ba2e33d3e515a44453282400a284'))
         expected(proc, digest, own_digest)
    left join pg_proc proc on proc.oid = to_regprocedure(expected.proc)
   where proc.oid is null or md5(proc.prosrc) not in (expected.digest, expected.own_digest);
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = format('0182: an access check this migration replaces differs from the migrations before it: %s', mismatch);
  end if;
  -- d. The columns read, with their types and NOT NULLs: the two code pairs nullable (0166), and the encounter's
  -- imported_paper_records boolean NOT NULL (0113), which D-F reads.
  select string_agg(format('%s.%s', expected.relation_name, expected.column_name), '; ') into mismatch
    from (values
      ('lab.results', 'id', 'uuid', true),
      ('lab.results', 'execution_id', 'uuid', true),
      ('lab.results', 'patient_id', 'uuid', true),
      ('lab.results', 'facility_id', 'uuid', true),
      ('lab.results', 'current_version', 'bigint', true),
      ('lab.result_revisions', 'result_id', 'uuid', true),
      ('lab.result_revisions', 'version', 'bigint', true),
      ('lab.result_revisions', 'abnormal_flag', 'text', true),
      ('lab.result_releases', 'result_id', 'uuid', true),
      ('lab.result_releases', 'patient_id', 'uuid', true),
      ('lab.result_releases', 'result_version', 'bigint', true),
      ('lab.result_releases', 'released_at', 'timestamp with time zone', true),
      ('lab.result_invalidations', 'result_id', 'uuid', true),
      ('lab.result_invalidations', 'result_version', 'bigint', true),
      ('lab.test_executions', 'id', 'uuid', true),
      ('lab.test_executions', 'requested_test_id', 'uuid', true),
      ('lab.test_executions', 'patient_id', 'uuid', true),
      ('lab.work_item_requested_tests', 'id', 'uuid', true),
      ('lab.work_item_requested_tests', 'work_item_id', 'uuid', true),
      ('lab.work_item_requested_tests', 'patient_id', 'uuid', true),
      ('lab.work_item_requested_tests', 'code_system', 'text', false),
      ('lab.work_item_requested_tests', 'code', 'text', false),
      ('lab.work_item_requested_tests', 'name', 'text', true),
      ('lab.work_items', 'id', 'uuid', true),
      ('lab.work_items', 'patient_id', 'uuid', true),
      ('lab.work_items', 'order_route_id', 'uuid', false),
      ('lab.work_items', 'source_encounter_id', 'uuid', true),
      ('lab.work_items', 'source_ehr_order_id', 'uuid', true),
      ('lab.work_items', 'ordering_facility_id', 'uuid', true),
      ('ehr.order_routes', 'id', 'uuid', true),
      ('ehr.order_routes', 'kind', 'text', true),
      ('ehr.order_routes', 'patient_id', 'uuid', true),
      ('ehr.order_routes', 'ordering_facility_id', 'uuid', true),
      ('ehr.order_routes', 'source_encounter_id', 'uuid', true),
      ('ehr.order_routes', 'source_lab_request_id', 'uuid', false),
      ('ehr.order_routes', 'ended_kind', 'text', false),
      ('lab.order_route_result_reports', 'id', 'uuid', true),
      ('lab.order_route_result_reports', 'route_id', 'uuid', true),
      ('lab.order_route_result_reports', 'result_id', 'uuid', true),
      ('lab.order_route_result_reports', 'result_version', 'bigint', true),
      ('lab.order_route_result_reports', 'kind', 'text', true),
      ('lab.order_route_result_reports', 'performing_facility_id', 'uuid', true),
      ('lab.order_route_result_reports', 'test_code_system', 'text', false),
      ('lab.order_route_result_reports', 'test_code', 'text', false),
      ('lab.order_route_result_reports', 'test_name', 'text', true),
      ('lab.order_route_result_reports', 'abnormal_flag', 'text', false),
      ('lab.order_route_result_reports', 'text_value', 'text', false),
      ('lab.order_route_result_reports', 'unit', 'text', false),
      ('lab.order_route_result_reports', 'reference_range', 'text', false),
      ('lab.order_route_result_reports', 'occurred_at', 'timestamp with time zone', true),
      ('ehr.encounters', 'id', 'uuid', true),
      ('ehr.encounters', 'status', 'text', true),
      ('ehr.encounters', 'imported_paper_records', 'boolean', true),
      ('ehr.lab_requests', 'id', 'uuid', true),
      ('ehr.lab_requests', 'status', 'text', true),
      ('identity.staff_facility_memberships', 'id', 'uuid', true),
      ('identity.staff_facility_memberships', 'facility_id', 'uuid', false),
      ('identity.staff_facility_memberships', 'account_id', 'uuid', true),
      ('identity.patient_merges', 'id', 'uuid', true),
      ('identity.patient_merges', 'source_patient_id', 'uuid', true),
      ('identity.patient_merges', 'target_patient_id', 'uuid', true),
      ('identity.patient_merges', 'status', 'text', true),
      ('auth.permissions', 'code', 'text', true),
      ('auth.permissions', 'description', 'text', true),
      ('auth.permissions', 'active', 'boolean', true),
      ('auth.role_permissions', 'role_code', 'text', true),
      ('auth.role_permissions', 'permission_code', 'text', true),
      ('auth.role_permissions', 'granted_at', 'timestamp with time zone', true))
         expected(relation_name, column_name, type_name, not_null)
   where not exists (select 1 from pg_attribute attribute_row
                      where attribute_row.attrelid = expected.relation_name::regclass
                        and attribute_row.attname = expected.column_name and not attribute_row.attisdropped
                        and format_type(attribute_row.atttypid, attribute_row.atttypmod) = expected.type_name
                        and attribute_row.attnotnull = expected.not_null);
  if mismatch is null then
    select string_agg(format('the unique key %s on %s', wanted.columns, wanted.relation_name), '; ') into mismatch
      from (values ('lab.result_releases', array['result_id', 'result_version']),
                   ('identity.patient_merges', array['id']),
                   ('identity.staff_facility_memberships', array['id', 'facility_id', 'account_id']))
             wanted(relation_name, columns)
     where not exists (
       select 1 from pg_index index_row
        where index_row.indrelid = wanted.relation_name::regclass and index_row.indisunique
          and index_row.indisvalid and index_row.indpred is null and index_row.indexprs is null
          and index_row.indkey::text = (select string_agg(attribute_row.attnum::text, ' ' order by column_name.position)
                                          from unnest(wanted.columns) with ordinality column_name(name, position)
                                          join pg_attribute attribute_row
                                            on attribute_row.attrelid = wanted.relation_name::regclass
                                           and attribute_row.attname = column_name.name));
  end if;
  -- The patient-self policies of 0030, 0067 and 0113 (the gate reads through them), by name, command and
  -- permissive flag only: printing one opens its table (section 1b prints under the locks).
  if mismatch is null then
    select string_agg(format('policy %s on %s', wanted.policy_name, wanted.relation_name), '; ') into mismatch
      from (values ('lab.results', 'lab_patient_self_read'), ('lab.result_revisions', 'lab_patient_self_read'),
                   ('lab.result_verifications', 'lab_patient_self_read'),
                   ('lab.result_releases', 'lab_patient_self_read'),
                   ('lab.result_invalidations', 'lab_patient_self_read'),
                   ('lab.test_executions', 'lab_patient_self_read'),
                   ('lab.work_item_requested_tests', 'lab_patient_self_read'),
                   ('lab.specimens', 'lab_patient_self_read'),
                   ('ehr.encounters', 'encounters_patient_self_read'),
                   ('ehr.lab_requests', 'investigations_patient_self_read')) wanted(relation_name, policy_name)
     where not exists (select 1 from pg_policy policy_row
                        where policy_row.polrelid = wanted.relation_name::regclass
                          and policy_row.polname = wanted.policy_name and policy_row.polcmd = 'r'
                          and policy_row.polpermissive);
  end if;
  if mismatch is null and not exists (select 1 from pg_policy policy_row
                                       where policy_row.polrelid = 'ehr.order_routes'::regclass
                                         and policy_row.polname = 'order_routes_command_read'
                                         and policy_row.polcmd = 'r' and policy_row.polpermissive
                                         and policy_row.polroles = array[0::oid]) then
    mismatch := 'policy order_routes_command_read on ehr.order_routes (SELECT, for PUBLIC)';
  end if;
  if mismatch is null and not exists (select 1 from pg_class relation
                                       where relation.oid = 'lab.work_items'::regclass
                                         and relation.relrowsecurity and relation.relforcerowsecurity) then
    mismatch := 'lab.work_items row-level security';
  end if;
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = format('0182: an object this migration relies on differs from the migrations before it: %s', mismatch);
  end if;
  -- e. One owner, an applier that may act as it, no runtime role a member of it (MEMBER: with or without INHERIT,
  -- since a member may SET ROLE to it), and that owner's privileges, never through a superuser's bypass (production's
  -- migrator has none).
  table_owner := (select relation.relowner from pg_class relation where relation.oid = 'lab.results'::regclass);
  select string_agg(missing.what, '; ') into mismatch
    from (
      select format('%s is not owned by %s', relation.oid::regclass, pg_get_userbyid(table_owner)) as what
        from pg_class relation
       where relation.oid in ('lab.result_revisions'::regclass, 'lab.result_releases'::regclass,
                              'lab.result_invalidations'::regclass, 'lab.test_executions'::regclass,
                              'lab.work_item_requested_tests'::regclass, 'lab.work_items'::regclass,
                              'lab.order_route_result_reports'::regclass, 'ehr.encounters'::regclass,
                              'ehr.lab_requests'::regclass, 'ehr.order_routes'::regclass,
                              'identity.patient_merges'::regclass)
         and relation.relowner <> table_owner
      union all
      select format('%s is not %s and may not act as it (INHERIT and SET)', current_user, pg_get_userbyid(table_owner))
       where applier <> table_owner
         and not (pg_has_role(applier, table_owner, 'USAGE') and pg_has_role(applier, table_owner, 'SET'))
      union all
      select format('runtime role %s is a member of %s', role_row.rolname, pg_get_userbyid(table_owner))
        from pg_roles role_row
       where role_row.oid <> table_owner
         and (role_row.rolname like 'hid\_%\_runtime' or role_row.rolname in ('hid_schema_test_runtime',
                'hid_document_scanner', 'hid_ocr_worker', 'hid_audit_writer', 'hid_event_dispatcher',
                'hid_event_delivery_commands', 'hid_notification_worker'))
         and pg_has_role(role_row.oid, table_owner, 'MEMBER')
      union all
      select format('%s lacks %s on schema %s', pg_get_userbyid(table_owner), wanted.privilege, namespace.nspname)
        from (values ('lab', 'CREATE'), ('lab', 'USAGE'), ('ehr', 'USAGE'), ('identity', 'USAGE'),
                     ('auth', 'USAGE'), ('platform', 'USAGE'), ('audit', 'USAGE')) wanted(schema_name, privilege)
        join pg_namespace namespace on namespace.nspname = wanted.schema_name
       where not pg_temp.result_discussions_0182_holds(table_owner, namespace.nspowner, namespace.nspacl, 'n',
               wanted.privilege)
      union all
      select format('%s lacks %s on %s', pg_get_userbyid(table_owner), wanted.privilege, relation.oid::regclass)
        from (values ('auth.permissions', 'INSERT'), ('auth.permissions', 'SELECT'),
                     ('auth.role_permissions', 'INSERT'), ('auth.role_permissions', 'SELECT'),
                     ('auth.roles', 'SELECT'), ('audit.events', 'INSERT'), ('identity.patients', 'REFERENCES'),
                     ('identity.facilities', 'REFERENCES'), ('identity.staff_facility_memberships', 'REFERENCES'),
                     ('identity.staff_facility_memberships', 'SELECT'), ('identity.patient_merges', 'SELECT'),
                     ('identity.patient_merges', 'UPDATE'), ('identity.patient_merges', 'REFERENCES'),
                     ('identity.patient_merges', 'TRIGGER')) wanted(relation_name, privilege)
        join pg_class relation on relation.oid = wanted.relation_name::regclass
       where not pg_temp.result_discussions_0182_holds(table_owner, relation.relowner, relation.relacl, 'r',
               wanted.privilege)
      union all
      select format('%s lacks EXECUTE on %s', pg_get_userbyid(table_owner), proc.oid::regprocedure)
        from (values ('lab.patient_self_context(uuid)'), ('ehr.patient_self_context(uuid)'),
                     ('identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamptz)'),
                     ('auth.membership_has_permission(text,uuid,uuid,text)'), ('platform.current_actor_subject()'),
                     ('platform.current_membership_id()'), ('platform.current_facility_id()'),
                     ('platform.current_purpose_of_use()'), ('platform.current_correlation_id()'),
                     ('platform.reject_mutation()')) wanted(proc_name)
        join pg_proc proc on proc.oid = wanted.proc_name::regprocedure
       where not pg_temp.result_discussions_0182_holds(table_owner, proc.proowner, proc.proacl, 'f', 'EXECUTE')) missing;
  if mismatch is not null then
    raise exception using errcode = '42501', message = format('0182: missing privileges: %s', mismatch);
  end if;
  -- f. The mark for sections 1 and 7: set for this transaction only, it is gone in a later statement that runs in a
  -- transaction of its own (plain psql -f), which section 1 then refuses; only ON_ERROR_STOP makes psql stop there
  -- (see the header, "One transaction").
  perform set_config('hid.m0182_section0', 'checked', true);
  raise notice '0182: preconditions checked; lab.results owner %, applier %', pg_get_userbyid(table_owner), current_user;
end
$$;

-- 1. The locks (see the header's Locks), NOWAIT, at most 5 s. A failed
-- attempt's subtransaction gives back what it took. The tables only read
-- first, then their indexes (each may wait 10 ms), then the tables written
-- or referenced, and ACCESS EXCLUSIVE on lab.work_items last, so an attempt
-- that waits never holds it. When this transaction already holds a lock
-- that stops other sessions' reads or writes of a table (an earlier
-- migration in the same transaction, as in the runner's dry run of every
-- pending file; the runner's own ledger table aside), one attempt only and
-- no sleep. JIT is off for the attempts and the runner's setting is back
-- after them; a refusal takes the change with it (the setting is the
-- transaction's own).
do $locks$
declare
  attempt integer := 0;
  runner_lock_timeout text := current_setting('lock_timeout');
  runner_jit text := current_setting('jit');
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
  if coalesce(current_setting('hid.m0182_section0', true), '') = '' then
    raise exception using errcode = '55000',
      message = '0182: runs only inside one transaction (the runner, or psql --single-transaction with ON_ERROR_STOP); '
        || 'nothing applied';
  end if;
  -- Compiling the index step's plans would cost more than the 5 seconds the attempts may take (see Locks).
  perform set_config('jit', 'off', true);
  loop
    attempt := attempt + 1;
    begin
      lock table lab.results, lab.test_executions, lab.work_item_requested_tests, lab.accessions,
        lab.order_route_result_reports, ehr.encounters, ehr.lab_requests, ehr.order_routes
        in access share mode nowait;
      perform set_config('lock_timeout', '10ms', true);
      execute 'select 1 from lab.results where false';
      execute 'select 1 from lab.test_executions where false';
      execute 'select 1 from lab.work_item_requested_tests where false';
      execute 'select 1 from lab.accessions where false';
      execute 'select 1 from lab.order_route_result_reports where false';
      execute 'select 1 from ehr.encounters where false';
      execute 'select 1 from ehr.lab_requests where false';
      execute 'select 1 from ehr.order_routes where false';
      perform set_config('lock_timeout', runner_lock_timeout, true);
      lock table auth.roles, auth.accounts, identity.organizations in row share mode nowait;
      lock table auth.permissions, audit.events in row exclusive mode nowait;
      lock table auth.role_permissions, lab.result_releases, identity.facilities, identity.staff_facility_memberships,
        identity.patients, identity.patient_merges in share row exclusive mode nowait;
      lock table lab.work_items in access exclusive mode nowait;
      exit;
    exception when lock_not_available then
      -- Both endings are the runner's busy refusal (dry-run-attempts.mjs), so a dry run tries again. The release's
      -- one declaration names 0181 and this file, so once 0181 is in, a run with it is refused: both say what to sign.
      if holding then
        raise exception using errcode = '55P03',
          message = '0182: if 0181 is already applied, a new declaration naming 0182 and runtime-grants.sql must be '
            || 'signed before the release is run again; lab.work_items or a table 0182 locks (its Lab, EHR, identity, '
            || 'role and audit tables, or their indexes) is busy, and this transaction already holds an earlier '
            || 'migration''s locks, so it does not wait; nothing applied; run the release again at a quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0182: if 0181 is already applied, a new declaration naming 0182 and runtime-grants.sql must be '
            || 'signed before the release is run again; lab.work_items or a table 0182 locks (its Lab, EHR, identity, '
            || 'role and audit tables, or their indexes) stayed busy for 5 seconds; nothing applied; run the release '
            || 'again at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
  perform set_config('jit', runner_jit, true);
end
$locks$;

-- 1b. Under section 1's locks: what prints a policy or a CHECK
-- (pg_get_expr and pg_get_constraintdef open the table they print for, and
-- each one printed here is held by section 1), and the role rows (held at
-- SHARE ROW EXCLUSIVE from here to commit). Each failure raises 55000 and
-- nothing is applied.
do $$
declare
  mismatch text;
begin
  -- 0086's command read of the routes, through which the owner sees a result's route in a patient-self session.
  if not exists (select 1 from pg_policy policy_row
                  where policy_row.polrelid = 'ehr.order_routes'::regclass
                    and policy_row.polname = 'order_routes_command_read'
                    and policy_row.polcmd = 'r' and policy_row.polpermissive
                    and policy_row.polroles = array[0::oid]
                    and pg_get_expr(policy_row.polqual, policy_row.polrelid) = 'true'
                    and policy_row.polwithcheck is null) then
    raise exception using errcode = '55000',
      message = '0182: policy order_routes_command_read on ehr.order_routes is not 0086''s (SELECT, USING true, for PUBLIC)';
  end if;
  -- 0166's two pair CHECKs on the code pairs this file reads, by their printed definitions. Only these two rows
  -- are printed (OFFSET 0 keeps the filter first).
  if (select count(*) from (select constraint_row.oid, constraint_row.conrelid, constraint_row.conname
                              from pg_constraint constraint_row
                             where constraint_row.contype = 'c' and constraint_row.convalidated
                               and (constraint_row.conrelid, constraint_row.conname) in (
                                     ('lab.work_item_requested_tests'::regclass, 'work_item_requested_tests_code_pair_ck'),
                                     ('lab.order_route_result_reports'::regclass,
                                      'order_route_result_reports_test_code_pair_ck'))
                            offset 0) pair
       where pg_get_constraintdef(pair.oid)
             = case pair.conname when 'work_item_requested_tests_code_pair_ck'
                                 then 'CHECK (((code_system IS NULL) = (code IS NULL)))'
                                 else 'CHECK (((test_code_system IS NULL) = (test_code IS NULL)))' end) <> 2 then
    raise exception using errcode = '55000',
      message = '0182: 0166''s pair CHECKs on lab.work_item_requested_tests and lab.order_route_result_reports are not '
        || 'as 0166 made them';
  end if;
  -- The roles: doctor and clinician active, lab.result.released.read active (the list asks it).
  select string_agg(wanted.code, ', ' order by wanted.code) into mismatch
    from (values ('doctor'), ('clinician')) wanted(code)
   where not exists (select 1 from auth.roles role_row where role_row.code = wanted.code and role_row.active);
  if mismatch is not null then
    raise exception using errcode = '55000', message = '0182: role missing or inactive: ' || mismatch;
  end if;
  if not exists (select 1 from auth.permissions permission_row
                  where permission_row.code = 'lab.result.released.read' and permission_row.active) then
    raise exception using errcode = '55000', message = '0182: permission missing or inactive: lab.result.released.read';
  end if;
  -- A plain insert (S4): any row of lab.result.discuss already there, active or not, refuses; this file never
  -- reactivates a code someone switched off.
  if exists (select 1 from auth.permissions permission_row where permission_row.code = 'lab.result.discuss')
     or exists (select 1 from auth.role_permissions grant_row where grant_row.permission_code = 'lab.result.discuss') then
    raise exception using errcode = '55000',
      message = '0182: the permission lab.result.discuss is already there (a row of auth.permissions or '
        || 'auth.role_permissions); nothing applied';
  end if;
  -- Each role's codes as 0001-0153 leave them (0154 and 0166 add none), in byte order, each list's md5 joined by ','
  -- (0150's form). Every code must still be held; codes a later file adds (0155, 0157 and 0164 add doctor and
  -- clinician codes, 0171 clinician codes) are accepted, as 0155 does.
  select string_agg(wanted.role_code, ', ' order by wanted.role_code) into mismatch
    from (values
      ('doctor', '9da3f7c9be69ae834e9f7a7555eb3e07',
        array['ehr.diagnosis.read', 'ehr.diagnosis.write', 'ehr.document.read', 'ehr.document.write',
          'ehr.encounter.read', 'ehr.encounter.write', 'ehr.lab-request.read', 'ehr.lab-request.write', 'ehr.note.read',
          'ehr.note.write', 'ehr.order-route.send', 'ehr.prescription.read', 'ehr.prescription.write', 'ehr.vital.read',
          'ehr.vital.write', 'identity.authorization.check', 'identity.break-glass.write', 'identity.consent.read',
          'identity.consent.write', 'identity.patient-access-pin.verify', 'identity.patient.open-own-facility',
          'identity.patient.read', 'identity.registration.write', 'lab.import.read', 'lab.import.write',
          'lab.result.released.read', 'lab.work-item.accept', 'ocr.job.read', 'ocr.job.start', 'ocr.job.write',
          'ocr.patient.confirm', 'ocr.publication.write', 'ocr.validation.write', 'pharmacy.dispensing.read',
          'pharmacy.import.read', 'pharmacy.import.write']),
      ('clinician', 'b42ca0335673e504cb40113a8e33ca55',
        array['ehr.diagnosis.read', 'ehr.diagnosis.write', 'ehr.document.read', 'ehr.document.write',
          'ehr.encounter.read', 'ehr.encounter.write', 'ehr.lab-request.read', 'ehr.lab-request.write', 'ehr.note.read',
          'ehr.note.write', 'ehr.order-route.send', 'ehr.prescription.read', 'ehr.prescription.write', 'ehr.vital.read',
          'ehr.vital.write', 'identity.authorization.check', 'identity.break-glass.write', 'identity.consent.read',
          'identity.consent.write', 'identity.patient-access-pin.verify', 'identity.patient.open-own-facility',
          'identity.patient.read', 'identity.registration.write', 'lab.import.read', 'lab.import.write',
          'lab.result.released.read', 'lab.work-item.accept', 'lab.work-item.read', 'ocr.job.read', 'ocr.job.start',
          'ocr.job.write', 'ocr.patient.confirm', 'ocr.publication.write', 'ocr.validation.write',
          'outreach.campaign.read', 'outreach.campaign.write', 'outreach.registration.read',
          'outreach.registration.write', 'pharmacy.dispensing.read', 'pharmacy.import.read', 'pharmacy.import.write',
          'pharmacy.work-item.read'])
    ) wanted(role_code, codes_md5, codes)
   where md5(array_to_string(wanted.codes, ',')) is distinct from wanted.codes_md5
      or not (wanted.codes <@ coalesce((select array_agg(grant_row.permission_code) from auth.role_permissions grant_row
                                         where grant_row.role_code = wanted.role_code), array[]::text[]));
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = '0182: the role table is not in the reviewed state (' || mismatch || ' lacks a code 0001-0153 give '
        || 'it); nothing applied';
  end if;
  -- The whole role table as it is now (md5, rows in byte order), and each role's codes, for section 7.
  perform set_config('hid.m0182_roles_before',
    (select md5(coalesce(string_agg(grant_row.role_code || ' ' || grant_row.permission_code || ' '
                                     || grant_row.granted_at::text, ','
                                     order by grant_row.role_code collate "C", grant_row.permission_code collate "C"), ''))
       from auth.role_permissions grant_row), true);
  perform set_config('hid.m0182_codes_before',
    (select jsonb_object_agg(wanted.role_code,
              coalesce((select jsonb_agg(grant_row.permission_code order by grant_row.permission_code collate "C")
                          from auth.role_permissions grant_row where grant_row.role_code = wanted.role_code),
                       '[]'::jsonb))::text
       from (values ('doctor'), ('clinician')) wanted(role_code)), true);
end
$$;

-- 2. The table (S1).
create table lab.result_discussion_events (
  id uuid primary key default gen_random_uuid(),
  result_id uuid not null,
  result_version bigint not null check (result_version > 0),
  patient_id uuid not null references identity.patients(id) on delete restrict,
  -- The live link (0175) of the result's record when the event was written, which only a merged record has: the kept
  -- record's id asked for it, or the undo of that link wrote it. Null for an event on the result's own chart.
  -- patient_id is always the result's own record.
  merge_id uuid,
  result_facility_id uuid not null references identity.facilities(id) on delete restrict,
  event_no integer not null check (event_no > 0),
  kind text not null check (kind in ('discussed', 'withdrawn')),
  reason_code text,
  reason text,
  actor_kind text not null default 'staff',
  actor_account_id uuid,
  actor_membership_id uuid,
  actor_facility_id uuid,
  occurred_at timestamptz not null default clock_timestamp(),
  idempotency_key text not null check (idempotency_key ~ '^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$'),
  request_sha256 char(64) not null check (request_sha256 ~ '^[0-9a-f]{64}$'),
  correlation_id text not null check (length(correlation_id) between 8 and 128),
  constraint result_discussion_events_alternation_ck check ((kind = 'discussed') = (event_no % 2 = 1)),
  constraint result_discussion_events_reason_ck check (coalesce(
    (kind = 'discussed' and reason_code is null and reason is null)
    or (kind = 'withdrawn' and reason_code is not null and reason is not null
        and reason_code in ('marked_in_error', 'not_yet_discussed', 'wrong_patient', 'other')
        and reason = btrim(reason) and length(reason) between 8 and 500), false)),
  -- Who wrote the row (CHANGES 9): a clinician (staff), named by all three actor columns, or Health ID itself
  -- (system: the undo of a merge, or the owner-signed undo of this file), naming no member, and then only a
  -- withdrawal with reason code other.
  constraint result_discussion_events_actor_ck check (coalesce(
    (actor_kind = 'staff' and actor_account_id is not null and actor_membership_id is not null
     and actor_facility_id is not null)
    or (actor_kind = 'system' and actor_account_id is null and actor_membership_id is null
        and actor_facility_id is null and kind = 'withdrawn' and reason_code = 'other'), false)),
  constraint result_discussion_events_release_fk foreign key (result_id, result_version)
    references lab.result_releases(result_id, result_version) on delete restrict,
  constraint result_discussion_events_merge_fk foreign key (merge_id)
    references identity.patient_merges(id) on delete restrict,
  constraint result_discussion_events_actor_fk foreign key (actor_membership_id, actor_facility_id, actor_account_id)
    references identity.staff_facility_memberships(id, facility_id, account_id) on delete restrict,
  constraint result_discussion_events_event_uq unique (result_id, result_version, event_no),
  constraint result_discussion_events_idempotency_uq unique (actor_facility_id, actor_account_id, idempotency_key)
);
create index result_discussion_events_patient_idx
  on lab.result_discussion_events (patient_id, result_id, result_version, event_no desc);
alter table lab.result_discussion_events enable row level security;
alter table lab.result_discussion_events force row level security;
create policy result_discussion_events_command_read on lab.result_discussion_events for select using (true);
create policy result_discussion_events_command_insert on lab.result_discussion_events for insert with check (true);
create trigger result_discussion_events_no_mutation
  before update or delete on lab.result_discussion_events
  for each row execute function platform.reject_mutation();
comment on table lab.result_discussion_events is
  '0182: clinicians'' "Discussed with the patient" marks and their withdrawals, one released result version each, append-only and strictly alternating (odd event_no discussed, even withdrawn); the current state is the kind of the highest event_no. Each row names who wrote it (actor_kind): a clinician''s (staff) names the member in all three actor columns, and is written only by lab.record_result_discussion and lab.withdraw_result_discussion; system rows, which name no member and are withdrawals with reason code other, are written only by lab.withdraw_marks_on_merge_undo (0175''s undo of a merge) and the owner-signed undo in 0182''s header. patient_id is the result''s own record; merge_id names the live link (0175) the result''s record had when the event was written: an event on a merged record''s result, asked for by the kept record''s id, or written by the undo of that link. A clinician''s withdrawal reason text stays here: it never goes to audit.events, a log or a response. Its foreign key to identity.patients is on ID-8b''s "kept" list: the events never move.';

-- 3. The functions (S3).
create function lab.result_visit_finished(p_encounter_id uuid, p_lab_request_id uuid, p_route_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
  select coalesce(
    exists (select 1 from ehr.encounters encounter
             where encounter.id = p_encounter_id and encounter.status = 'completed'
               and not encounter.imported_paper_records)
    and exists (select 1 from ehr.lab_requests request
                 where request.id = p_lab_request_id and request.status in ('active', 'on_hold', 'completed'))
    and (p_route_id is null
         or exists (select 1 from ehr.order_routes route
                     where route.id = p_route_id
                       and (route.ended_kind is null or route.ended_kind not in ('wrong_patient', 'entered_in_error')))),
    false)
$$;
comment on function lab.result_visit_finished(uuid, uuid, uuid) is
  '0182 (D-F): whether a Lab result''s visit is finished: its encounter completed and not an Imported paper records visit (signed or not), its lab request active, on hold or completed, and its route (if any) seen and not ended wrong_patient or entered_in_error. This predicate keeps the patient safe, not row-level security: since 0131 the owner sees every encounter. A row it cannot see (the route included) reads as not finished. Owner only.';

create function lab.result_discussion_target(p_patient_id uuid, p_result_id uuid)
returns table (
  routed boolean,
  current_version bigint,
  result_facility_id uuid,
  encounter_id uuid,
  lab_request_id uuid,
  route_id uuid,
  record_patient_id uuid,
  merge_id uuid
)
language plpgsql
stable
set search_path = pg_catalog, pg_temp
as $$
#variable_conflict use_column
begin
  -- The local path: the session facility's own result, on this patient's
  -- record or on one merged into it by a live link (0175) when the session may
  -- read that one (the consent gate: the kept record's grants, both records'
  -- deny directives). The link is named whenever the result's record has one.
  return query
    select false, result_row.current_version, result_row.facility_id, work_item.source_encounter_id,
           work_item.source_ehr_order_id, work_item.order_route_id, result_row.patient_id, link.id
      from lab.results result_row
      left join identity.patient_merges link
        on link.source_patient_id = result_row.patient_id and link.status = 'merged'
      join lab.test_executions execution
        on execution.id = result_row.execution_id and execution.patient_id = result_row.patient_id
      join lab.work_item_requested_tests requested
        on requested.id = execution.requested_test_id and requested.patient_id = result_row.patient_id
      join lab.work_items work_item
        on work_item.id = requested.work_item_id and work_item.patient_id = result_row.patient_id
     where result_row.id = p_result_id and result_row.facility_id = platform.current_facility_id()
       and (result_row.patient_id = p_patient_id
            or (link.target_patient_id = p_patient_id
                and identity.has_active_consent_grant(result_row.patient_id, platform.current_actor_subject(),
                      platform.current_membership_id(), platform.current_facility_id(), 'read_records', 'direct-care')))
     limit 1;
  if found then
    return;
  end if;
  -- The routed path: a result reported back through a route this facility
  -- ordered for this patient (a merged record has no order route).
  return query
    select true, report.result_version, report.performing_facility_id, route.source_encounter_id,
           route.source_lab_request_id, route.id, route.patient_id, null::uuid
      from ehr.order_routes route
      join lateral (
        select released.result_version, released.performing_facility_id
          from lab.order_route_result_reports released
         where released.route_id = route.id and released.result_id = p_result_id and released.kind = 'released'
         order by released.result_version desc
         limit 1) report on true
     where route.patient_id = p_patient_id and route.kind = 'lab_request'
       and route.ordering_facility_id = platform.current_facility_id()
     limit 1;
end
$$;
comment on function lab.result_discussion_target(uuid, uuid) is
  '0182: the result as the session facility sees it (its own result, on this patient''s record or on one merged into it by a live link, 0175, that the session may read; else one reported back through a route it ordered for this patient): current or last reported version, performing facility, visit, the record the result is on and that record''s live link, if it has one. Called by the discussion commands as their owner; no EXECUTE for any role.';

create function lab.result_discussion_link_check(p_merge_id uuid, p_record_patient_id uuid)
returns void
language plpgsql
volatile
set search_path = pg_catalog, pg_temp
as $$
declare
  v_named text := current_setting('app.merged_record_correction', true);
  v_allowed boolean;
begin
  -- The link stays live to the end of this command: an undo of the merge
  -- takes this row FOR UPDATE before anything else, so it waits for the
  -- command and then withdraws its mark; undone first, there is no such
  -- result any more.
  perform 1 from identity.patient_merges link where link.id = p_merge_id and link.status = 'merged' for share;
  if not found then
    raise exception using errcode = 'P0002', message = 'RESULT_NOT_FOUND';
  end if;
  -- The consent gate answers write_records on a merged record only while the
  -- transaction names it (0175): named for this one question, then put back.
  perform set_config('app.merged_record_correction', p_record_patient_id::text, true);
  v_allowed := identity.has_active_consent_grant(p_record_patient_id, platform.current_actor_subject(),
    platform.current_membership_id(), platform.current_facility_id(), 'write_records', 'direct-care');
  perform set_config('app.merged_record_correction', coalesce(v_named, ''), true);
  if not coalesce(v_allowed, false) then
    raise exception using errcode = '42501', message = 'PATIENT_ACCESS_DENIED';
  end if;
end
$$;
comment on function lab.result_discussion_link_check(uuid, uuid) is
  '0182 (D-C): before a mark or a withdrawal on a result of a merged record: holds the live link (identity.patient_merges, FOR SHARE) to the end of the transaction, else P0002 RESULT_NOT_FOUND, and asks the consent gate for the merged record with app.merged_record_correction naming it for that one question (the kept record''s write grant, both records'' deny directives), else 42501 PATIENT_ACCESS_DENIED. Owner only.';

create function lab.patient_self_result_gates(p_patient_id uuid, p_result_ids uuid[], p_held_ids uuid[] default '{}')
returns table (result_id uuid, released_version bigint, finished_visit boolean, discussed boolean)
language sql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
  -- The last release of each result and its mark first, two lookups by key.
  with latest as materialized (
    select release.result_id, release.result_version, release.execution_id, release.patient_id,
           -- A mark made through a merge's link (merge_id) was talked over on the
           -- kept record's chart: it never opens the result in a patient's session.
           coalesce((select event.kind = 'discussed' and event.merge_id is null
                       from lab.result_discussion_events event
                      where event.result_id = release.result_id and event.result_version = release.result_version
                        and event.patient_id = release.patient_id
                      order by event.event_no desc
                      limit 1), false) as discussed
      from (select distinct wanted.result_id from unnest(p_result_ids) wanted(result_id)) wanted
      join lateral (select released.result_id, released.result_version, released.execution_id, released.patient_id
                      from lab.result_releases released
                     where released.result_id = wanted.result_id and released.patient_id = p_patient_id
                     order by released.result_version desc
                     limit 1) release on true
     where lab.patient_self_context(p_patient_id)
  )
  select latest.result_id, latest.result_version,
         lab.result_visit_finished(work_item.source_encounter_id, work_item.source_ehr_order_id,
           work_item.order_route_id),
         latest.discussed
    from latest
    -- Then the chain to the visit, each step a lookup by its key (limit 1: a
    -- key has one row), so the plan follows the chain whatever the statistics.
    join lateral (select execution.requested_test_id
                    from lab.test_executions execution
                   where execution.id = latest.execution_id and execution.patient_id = latest.patient_id
                   limit 1) execution on true
    join lateral (select requested.work_item_id
                    from lab.work_item_requested_tests requested
                   where requested.id = execution.requested_test_id and requested.patient_id = latest.patient_id
                   limit 1) requested on true
    join lateral (select work_item.source_encounter_id, work_item.source_ehr_order_id, work_item.order_route_id
                    from lab.work_items work_item
                   where work_item.id = requested.work_item_id and work_item.patient_id = latest.patient_id
                   limit 1) work_item on true
   -- A held result without an active mark is not shown whatever its visit, so its visit is not read.
   where latest.discussed or latest.result_id <> all(p_held_ids)
$$;
comment on function lab.patient_self_result_gates(uuid, uuid[], uuid[]) is
  '0182: in a patient-self session for this patient only (else no row), one row per released Lab result of the patient among the ids given (the caller''s page; an id that is not such a result gives no row): its last released version, whether its visit is finished (D-F) and whether a clinician''s mark on that version is active (D-B, D-E; a mark made on the kept record''s chart through a merge''s link, 0175, never counts). IDs and booleans only. p_held_ids names the ids the caller holds back until they are marked: one of them without an active mark gives no row, so its visit is not read. An id left out of it only costs that read: the caller still holds the result, as discussed is false. Its work is bounded by the ids given.';
create function lab.record_result_discussion(p_patient_id uuid, p_result_id uuid, p_result_version bigint,
  p_idempotency_key text, p_request_sha256 text)
returns table (event_id uuid, event_no integer, state text, occurred_at timestamptz, finished_visit boolean,
  replayed boolean, record_patient_id uuid)
language plpgsql
volatile
security definer
set search_path = pg_catalog, pg_temp
as $$
#variable_conflict use_column
declare
  v_correlation text := platform.current_correlation_id();
  v_subject text;
  v_membership uuid;
  v_facility uuid;
  v_account uuid;
  v_prior lab.result_discussion_events%rowtype;
  v_latest lab.result_discussion_events%rowtype;
  v_target record;
  v_finished boolean;
  v_released bigint;
  v_constraint text;
  v_id uuid;
  v_no integer;
  v_at timestamptz;
begin
  -- 1. Context.
  if v_correlation is null or length(v_correlation) not between 8 and 128 then
    raise exception using errcode = '42501', message = 'LAB_CONTEXT_REQUIRED';
  end if;
  if platform.current_purpose_of_use() is distinct from 'direct-care' then
    raise exception using errcode = '42501', message = 'PURPOSE_OF_USE_REQUIRED';
  end if;
  -- 2. Arguments.
  if p_patient_id is null or p_result_id is null or p_result_version is null or p_result_version <= 0
     or p_idempotency_key is null or p_idempotency_key !~ '^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$'
     or p_request_sha256 is null or p_request_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception using errcode = '22023', message = 'RESULT_DISCUSSION_INVALID';
  end if;
  v_subject := platform.current_actor_subject();
  v_membership := platform.current_membership_id();
  v_facility := platform.current_facility_id();
  -- 3. Permission. 4. Care access (D-C).
  if not coalesce(auth.membership_has_permission(v_subject, v_membership, v_facility, 'lab.result.discuss'), false) then
    raise exception using errcode = '42501', message = 'PERMISSION_DENIED';
  end if;
  if not coalesce(identity.has_active_consent_grant(p_patient_id, v_subject, v_membership, v_facility,
                    'write_records', 'direct-care'), false) then
    raise exception using errcode = '42501', message = 'PATIENT_ACCESS_DENIED';
  end if;
  select membership.account_id into v_account
    from identity.staff_facility_memberships membership
   where membership.id = v_membership and membership.facility_id = v_facility;
  -- 5. Idempotency. An event written through a merge's link is on the merged
  -- record, and the kept record's id asks for it.
  select * into v_prior
    from lab.result_discussion_events prior_event
   where prior_event.actor_facility_id = v_facility and prior_event.actor_account_id = v_account
     and prior_event.idempotency_key = p_idempotency_key;
  if v_prior.id is not null
     and (v_prior.request_sha256 <> p_request_sha256 or v_prior.kind <> 'discussed'
          or v_prior.result_id <> p_result_id or v_prior.result_version <> p_result_version
          or (v_prior.patient_id <> p_patient_id
              and not exists (select 1 from identity.patient_merges link
                               where link.id = v_prior.merge_id and link.target_patient_id = p_patient_id))) then
    raise exception using errcode = 'P0001', message = 'IDEMPOTENCY_KEY_REUSED';
  end if;
  -- 6. The result as this facility sees it.
  select * into v_target from lab.result_discussion_target(p_patient_id, p_result_id) target;
  if v_target.current_version is null then
    raise exception using errcode = 'P0002', message = 'RESULT_NOT_FOUND';
  end if;
  -- A merged record's result: the link held live, and the gate asked for that
  -- record too (D-C).
  if v_target.merge_id is not null then
    perform lab.result_discussion_link_check(v_target.merge_id, v_target.record_patient_id);
  end if;
  -- The visit, unless another facility holds it: this facility's own result of
  -- a routed order has its request at the ordering facility (never this one,
  -- 0086), which row-level security shows to that facility alone. Not known
  -- here, so null, never false: the patient gate can see that visit. But the
  -- route is known here: ended wrong patient or entered in error, the gate
  -- never lets its results through (lab.result_visit_finished), so false.
  if v_target.routed or v_target.route_id is null then
    v_finished := lab.result_visit_finished(v_target.encounter_id, v_target.lab_request_id, v_target.route_id);
  elsif exists (select 1 from ehr.order_routes route
                 where route.id = v_target.route_id
                   and route.ended_kind in ('wrong_patient', 'entered_in_error')) then
    v_finished := false;
  end if;
  -- 7. One writer per (result, version).
  perform pg_advisory_xact_lock(hashtextextended('lab.result_discussion:' || p_result_id::text || ':'
    || p_result_version::text, 0));
  select * into v_latest
    from lab.result_discussion_events latest_event
   where latest_event.result_id = p_result_id and latest_event.result_version = p_result_version
   order by latest_event.event_no desc
   limit 1;
  -- 8. A repeated request, looked up again under the lock (a duplicate sent
  -- while the first was in flight finds it now).
  if v_prior.id is null then
    select * into v_prior
      from lab.result_discussion_events prior_event
     where prior_event.actor_facility_id = v_facility and prior_event.actor_account_id = v_account
       and prior_event.idempotency_key = p_idempotency_key;
    if v_prior.id is not null
       and (v_prior.request_sha256 <> p_request_sha256 or v_prior.kind <> 'discussed'
            or v_prior.result_id <> p_result_id or v_prior.result_version <> p_result_version
            or (v_prior.patient_id <> p_patient_id
                and not exists (select 1 from identity.patient_merges link
                                 where link.id = v_prior.merge_id and link.target_patient_id = p_patient_id))) then
      raise exception using errcode = 'P0001', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
  end if;
  -- 9. Not entered in error, this version or a later one (D-E): one test for a
  -- first mark and for a repeat, before the version is compared, so the two
  -- cannot differ. The patient chat never shows such a version's value (while a
  -- newer correction waits for release, only that the lab is correcting the
  -- result), and the list has no row for it.
  if (not v_target.routed
      and exists (select 1 from lab.result_invalidations invalidation
                   where invalidation.result_id = p_result_id and invalidation.result_version >= p_result_version))
     or (v_target.routed
         and exists (select 1 from lab.order_route_result_reports report
                      where report.route_id = v_target.route_id and report.result_id = p_result_id
                        and report.kind = 'entered_in_error' and report.result_version >= p_result_version)) then
    raise exception using errcode = 'P0001', message = 'RESULT_ENTERED_IN_ERROR';
  end if;
  -- 10. The version of a first mark (a repeat is judged below): the last
  -- released one (D-E). On the local path that is the newest release, not
  -- lab.results.current_version, which moves to a correction before it is
  -- released (the list and the patient gate show the released version); on
  -- the routed path, the last reported one. On both paths an older version
  -- answers RESULT_VERSION_CHANGED and a newer one RESULT_NOT_RELEASED.
  if v_prior.id is null then
    if not v_target.routed then
      select max(released.result_version) into v_released
        from lab.result_releases released
       where released.result_id = p_result_id;
      if v_released is null or p_result_version > v_released then
        raise exception using errcode = 'P0001', message = 'RESULT_NOT_RELEASED';
      end if;
      if p_result_version < v_released then
        raise exception using errcode = 'P0001', message = 'RESULT_VERSION_CHANGED';
      end if;
    elsif p_result_version > v_target.current_version then
      raise exception using errcode = 'P0001', message = 'RESULT_NOT_RELEASED';
    elsif p_result_version < v_target.current_version then
      raise exception using errcode = 'P0001', message = 'RESULT_VERSION_CHANGED';
    end if;
  end if;
  -- 11. The repeat's event, while that is still the version's state and the
  -- version is still the last released one (on the routed path, the last
  -- reported back); after a later withdrawal, or once a later version is
  -- released, the replay would claim a mark the patient chat no longer honours
  -- (D-E).
  if v_prior.id is not null then
    if v_latest.kind is distinct from 'discussed'
       or (not v_target.routed and exists (select 1 from lab.result_releases released
                                            where released.result_id = p_result_id
                                              and released.result_version > p_result_version))
       or (v_target.routed and v_target.current_version > p_result_version) then
      raise exception using errcode = 'P0001', message = 'RESULT_DISCUSSION_CHANGED';
    end if;
    return query select v_prior.id, v_prior.event_no, 'discussed'::text, v_prior.occurred_at, v_finished, true,
      v_prior.patient_id;
    return;
  end if;
  -- 12. Already discussed: the existing mark.
  if v_latest.kind = 'discussed' then
    return query select v_latest.id, v_latest.event_no, 'discussed'::text, v_latest.occurred_at, v_finished, true,
      v_latest.patient_id;
    return;
  end if;
  -- 13. The mark. The key raced for another (result, version) (another
  -- advisory lock) meets the key's unique index: a reused key.
  begin
    insert into lab.result_discussion_events as new_event (result_id, result_version, patient_id, merge_id,
      result_facility_id, event_no, kind, actor_kind, actor_account_id, actor_membership_id, actor_facility_id,
      idempotency_key, request_sha256, correlation_id)
    values (p_result_id, p_result_version, v_target.record_patient_id, v_target.merge_id, v_target.result_facility_id,
      coalesce(v_latest.event_no, 0) + 1, 'discussed', 'staff', v_account, v_membership, v_facility,
      p_idempotency_key, p_request_sha256, v_correlation)
    returning new_event.id, new_event.event_no, new_event.occurred_at into v_id, v_no, v_at;
  exception when unique_violation then
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint = 'result_discussion_events_idempotency_uq' then
      raise exception using errcode = 'P0001', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    raise;
  end;
  return query select v_id, v_no, 'discussed'::text, v_at, v_finished, false, v_target.record_patient_id;
end
$$;
comment on function lab.record_result_discussion(uuid, uuid, bigint, text, text) is
  '0182: marks one released Lab result version (the last released one) as discussed with the patient (D-A to D-F). 42501 LAB_CONTEXT_REQUIRED, PURPOSE_OF_USE_REQUIRED, PERMISSION_DENIED (lab.result.discuss), PATIENT_ACCESS_DENIED (direct-care write_records); 22023 RESULT_DISCUSSION_INVALID; P0001 IDEMPOTENCY_KEY_REUSED, RESULT_VERSION_CHANGED, RESULT_NOT_RELEASED, RESULT_ENTERED_IN_ERROR (this version or a later one, a repeated request too; asked before the version is compared), RESULT_DISCUSSION_CHANGED (a repeated request whose mark was withdrawn, or whose version a later released version replaced, since); P0002 RESULT_NOT_FOUND. A repeated request or a version already discussed answers the existing mark with replayed true. finished_visit is null for this facility''s own result of an order another facility routed to it: that visit is not known here. Once that route ended wrong patient or entered in error it is false. A result of a record merged into p_patient_id by a live link (0175) is marked by the kept record''s id, on the kept record''s write grant and both records'' deny directives; the event stays on the result''s own record (record_patient_id, returned) and names the link. A merged record''s own id answers PATIENT_ACCESS_DENIED.';

create function lab.withdraw_result_discussion(p_patient_id uuid, p_result_id uuid, p_result_version bigint,
  p_reason_code text, p_reason text, p_idempotency_key text, p_request_sha256 text)
returns table (event_id uuid, event_no integer, state text, occurred_at timestamptz, finished_visit boolean,
  replayed boolean, record_patient_id uuid)
language plpgsql
volatile
security definer
set search_path = pg_catalog, pg_temp
as $$
#variable_conflict use_column
declare
  v_correlation text := platform.current_correlation_id();
  v_subject text;
  v_membership uuid;
  v_facility uuid;
  v_account uuid;
  v_prior lab.result_discussion_events%rowtype;
  v_latest lab.result_discussion_events%rowtype;
  v_target record;
  v_finished boolean;
  v_constraint text;
  v_id uuid;
  v_no integer;
  v_at timestamptz;
begin
  -- 1. Context.
  if v_correlation is null or length(v_correlation) not between 8 and 128 then
    raise exception using errcode = '42501', message = 'LAB_CONTEXT_REQUIRED';
  end if;
  if platform.current_purpose_of_use() is distinct from 'direct-care' then
    raise exception using errcode = '42501', message = 'PURPOSE_OF_USE_REQUIRED';
  end if;
  -- 2. Arguments (D-D), the table's rules.
  if p_patient_id is null or p_result_id is null or p_result_version is null or p_result_version <= 0
     or p_idempotency_key is null or p_idempotency_key !~ '^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$'
     or p_request_sha256 is null or p_request_sha256 !~ '^[0-9a-f]{64}$'
     or p_reason_code is null
     or p_reason_code not in ('marked_in_error', 'not_yet_discussed', 'wrong_patient', 'other')
     or p_reason is null or p_reason <> btrim(p_reason) or length(p_reason) not between 8 and 500 then
    raise exception using errcode = '22023', message = 'RESULT_DISCUSSION_INVALID';
  end if;
  v_subject := platform.current_actor_subject();
  v_membership := platform.current_membership_id();
  v_facility := platform.current_facility_id();
  -- 3. Permission. 4. Care access (D-C).
  if not coalesce(auth.membership_has_permission(v_subject, v_membership, v_facility, 'lab.result.discuss'), false) then
    raise exception using errcode = '42501', message = 'PERMISSION_DENIED';
  end if;
  if not coalesce(identity.has_active_consent_grant(p_patient_id, v_subject, v_membership, v_facility,
                    'write_records', 'direct-care'), false) then
    raise exception using errcode = '42501', message = 'PATIENT_ACCESS_DENIED';
  end if;
  select membership.account_id into v_account
    from identity.staff_facility_memberships membership
   where membership.id = v_membership and membership.facility_id = v_facility;
  -- 5. Idempotency. An event written through a merge's link is on the merged
  -- record, and the kept record's id asks for it.
  select * into v_prior
    from lab.result_discussion_events prior_event
   where prior_event.actor_facility_id = v_facility and prior_event.actor_account_id = v_account
     and prior_event.idempotency_key = p_idempotency_key;
  if v_prior.id is not null
     and (v_prior.request_sha256 <> p_request_sha256 or v_prior.kind <> 'withdrawn'
          or v_prior.result_id <> p_result_id or v_prior.result_version <> p_result_version
          or (v_prior.patient_id <> p_patient_id
              and not exists (select 1 from identity.patient_merges link
                               where link.id = v_prior.merge_id and link.target_patient_id = p_patient_id))) then
    raise exception using errcode = 'P0001', message = 'IDEMPOTENCY_KEY_REUSED';
  end if;
  -- 6. The result as this facility sees it.
  select * into v_target from lab.result_discussion_target(p_patient_id, p_result_id) target;
  if v_target.current_version is null then
    raise exception using errcode = 'P0002', message = 'RESULT_NOT_FOUND';
  end if;
  -- A merged record's result: the link held live, and the gate asked for that
  -- record too (D-C).
  if v_target.merge_id is not null then
    perform lab.result_discussion_link_check(v_target.merge_id, v_target.record_patient_id);
  end if;
  -- The visit, unless another facility holds it: this facility's own result of
  -- a routed order has its request at the ordering facility (never this one,
  -- 0086), which row-level security shows to that facility alone. Not known
  -- here, so null, never false: the patient gate can see that visit. But the
  -- route is known here: ended wrong patient or entered in error, the gate
  -- never lets its results through (lab.result_visit_finished), so false.
  if v_target.routed or v_target.route_id is null then
    v_finished := lab.result_visit_finished(v_target.encounter_id, v_target.lab_request_id, v_target.route_id);
  elsif exists (select 1 from ehr.order_routes route
                 where route.id = v_target.route_id
                   and route.ended_kind in ('wrong_patient', 'entered_in_error')) then
    v_finished := false;
  end if;
  -- 7. The version was released (no currency check: withdrawing is the safe
  -- direction, D-E). A replay skips this (step 9). A version never released
  -- (or never reported back) answers RESULT_NOT_FOUND, not
  -- RESULT_NOT_RELEASED: there is no mark on it to withdraw.
  if v_prior.id is null
     and ((not v_target.routed and not exists (
            select 1 from lab.result_releases released
             where released.result_id = p_result_id and released.result_version = p_result_version))
          or (v_target.routed and not exists (
            select 1 from lab.order_route_result_reports report
             where report.route_id = v_target.route_id and report.result_id = p_result_id
               and report.result_version = p_result_version and report.kind = 'released'))) then
    raise exception using errcode = 'P0002', message = 'RESULT_NOT_FOUND';
  end if;
  -- 8. One writer per (result, version).
  perform pg_advisory_xact_lock(hashtextextended('lab.result_discussion:' || p_result_id::text || ':'
    || p_result_version::text, 0));
  select * into v_latest
    from lab.result_discussion_events latest_event
   where latest_event.result_id = p_result_id and latest_event.result_version = p_result_version
   order by latest_event.event_no desc
   limit 1;
  -- 9. A repeated request, looked up again under the lock (a duplicate sent
  -- while the first was in flight finds it now): its event, while that is still
  -- the version's state; after a later mark the replay would tell the
  -- clinician the result is hidden while the patient chat shows it. A version
  -- entered in error since keeps this answer: it is withdrawn and hidden, as
  -- the event says, and a withdrawal asks no currency (step 7).
  if v_prior.id is null then
    select * into v_prior
      from lab.result_discussion_events prior_event
     where prior_event.actor_facility_id = v_facility and prior_event.actor_account_id = v_account
       and prior_event.idempotency_key = p_idempotency_key;
    if v_prior.id is not null
       and (v_prior.request_sha256 <> p_request_sha256 or v_prior.kind <> 'withdrawn'
            or v_prior.result_id <> p_result_id or v_prior.result_version <> p_result_version
            or (v_prior.patient_id <> p_patient_id
                and not exists (select 1 from identity.patient_merges link
                                 where link.id = v_prior.merge_id and link.target_patient_id = p_patient_id))) then
      raise exception using errcode = 'P0001', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
  end if;
  if v_prior.id is not null then
    if v_latest.kind is distinct from 'withdrawn' then
      raise exception using errcode = 'P0001', message = 'RESULT_DISCUSSION_CHANGED';
    end if;
    return query select v_prior.id, v_prior.event_no, 'withdrawn'::text, v_prior.occurred_at, v_finished, true,
      v_prior.patient_id;
    return;
  end if;
  -- 10. The withdrawal of the active mark. The key raced for another
  -- (result, version) meets the key's unique index: a reused key.
  if v_latest.id is null or v_latest.kind <> 'discussed' then
    raise exception using errcode = 'P0001', message = 'RESULT_NOT_DISCUSSED';
  end if;
  begin
    insert into lab.result_discussion_events as new_event (result_id, result_version, patient_id, merge_id,
      result_facility_id, event_no, kind, reason_code, reason, actor_kind, actor_account_id, actor_membership_id,
      actor_facility_id, idempotency_key, request_sha256, correlation_id)
    values (p_result_id, p_result_version, v_target.record_patient_id, v_target.merge_id,
      v_target.result_facility_id, v_latest.event_no + 1,
      'withdrawn', p_reason_code, p_reason, 'staff', v_account, v_membership, v_facility, p_idempotency_key,
      p_request_sha256, v_correlation)
    returning new_event.id, new_event.event_no, new_event.occurred_at into v_id, v_no, v_at;
  exception when unique_violation then
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint = 'result_discussion_events_idempotency_uq' then
      raise exception using errcode = 'P0001', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    raise;
  end;
  return query select v_id, v_no, 'withdrawn'::text, v_at, v_finished, false, v_target.record_patient_id;
end
$$;
comment on function lab.withdraw_result_discussion(uuid, uuid, bigint, text, text, text, text) is
  '0182: withdraws the active "Discussed with the patient" mark of one released Lab result version, with a reason code and a reason of 8-500 characters (D-D; the reason is stored only in lab.result_discussion_events). Refusals as lab.record_result_discussion (RESULT_DISCUSSION_CHANGED: a repeated request whose result was marked again since), and P0001 RESULT_NOT_DISCUSSED; no currency check, so never RESULT_ENTERED_IN_ERROR: a repeated withdrawal of a version entered in error since still answers its event (that version is withdrawn and hidden, as it says). Only that version''s mark ends: a later version''s own mark stays. finished_visit and a merged record''s result as there.';

-- 0175's undo of a merge separates the two records again. A mark made through
-- the link was talked over on the kept record's chart, so in the undo's own
-- transaction each one still active is withdrawn by the system.
create function lab.withdraw_marks_on_merge_undo()
returns trigger
language plpgsql
volatile
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  mark record;
  v_withdrawal uuid;
  v_correlation text := platform.current_correlation_id();
begin
  if v_correlation is null or v_correlation !~ '^[A-Za-z0-9][A-Za-z0-9._:-]{7,127}$' then
    v_correlation := 'merge-undone-' || new.id::text;
  end if;
  for mark in
    select latest.* from (select distinct on (event.result_id, event.result_version) event.*
                            from lab.result_discussion_events event
                           where event.patient_id = new.source_patient_id
                           order by event.result_id, event.result_version, event.event_no desc) latest
     where latest.kind = 'discussed' and latest.merge_id = new.id
     order by latest.result_id, latest.result_version
  loop
    perform pg_advisory_xact_lock(hashtextextended('lab.result_discussion:' || mark.result_id::text || ':'
      || mark.result_version::text, 0));
    insert into lab.result_discussion_events (result_id, result_version, patient_id, merge_id, result_facility_id,
      event_no, kind, reason_code, reason, actor_kind, idempotency_key, request_sha256, correlation_id)
    values (mark.result_id, mark.result_version, mark.patient_id, new.id, mark.result_facility_id, mark.event_no + 1,
      'withdrawn', 'other', 'Withdrawn by Health ID: the two joined patient records were separated again', 'system',
      'merge-undone:' || mark.id::text, encode(sha256(convert_to('merge-undone:' || mark.id::text, 'UTF8')), 'hex'),
      v_correlation)
    returning id into v_withdrawal;
    insert into audit.events (correlation_id, actor_type, facility_id, patient_id, action, outcome, resource_type,
      resource_id, purpose_of_use, reason, provenance, source_system, details)
    values (v_correlation, 'system', mark.actor_facility_id, mark.patient_id, 'lab.result.discussion.withdraw',
      'success', 'lab-result', mark.result_id::text, 'healthcare-operations', 'Patient record merge undone', 'system',
      'identity-api', jsonb_build_object('resultVersion', mark.result_version, 'reasonCode', 'other',
        'eventId', v_withdrawal, 'markEventId', mark.id, 'mergeId', new.id));
  end loop;
  return null;
end
$$;
comment on function lab.withdraw_marks_on_merge_undo() is
  '0182 (D-C): when 0175''s undo sets a merge''s link undone, withdraws, in the undo''s own transaction, every mark still active that was made through that link: the next event as a system row (naming no member, reason code other, its words shown by the list), with one ids-only system audit row each. A mark made on the merged record''s own chart before the merge, and a mark on the kept record''s own result, stay. Trigger function; no EXECUTE for any role.';
create trigger patient_merges_withdraw_lab_marks
  after update of status on identity.patient_merges
  for each row when (old.status = 'merged' and new.status = 'undone')
  execute function lab.withdraw_marks_on_merge_undo();
comment on trigger patient_merges_withdraw_lab_marks on identity.patient_merges is
  '0182: undoing a merge withdraws the "Discussed with the patient" marks made through its link (lab.withdraw_marks_on_merge_undo).';

create function lab.list_result_discussions(p_patient_id uuid, p_cursor uuid, p_limit integer)
returns table (
  result_id uuid,
  result_version bigint,
  test_code_system text,
  test_code text,
  test_name text,
  abnormal_flag text,
  released_at timestamptz,
  finished_visit boolean,
  discussion_state text,
  discussion_event_no integer,
  discussion_at timestamptz,
  discussion_by_membership_id uuid,
  discussion_by_system text,
  withdrawal_reason_code text,
  release_id uuid,
  record_patient_id uuid,
  on_merged_record boolean,
  earlier_flags text[],
  reported_text text,
  reported_unit text,
  reported_range text,
  earlier_texts text[],
  earlier_units text[],
  earlier_ranges text[]
)
language plpgsql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
#variable_conflict use_column
declare
  v_correlation text := platform.current_correlation_id();
  v_subject text;
  v_membership uuid;
  v_facility uuid;
  v_records uuid[];
  v_asked_merged boolean;
begin
  if v_correlation is null or length(v_correlation) not between 8 and 128 then
    raise exception using errcode = '42501', message = 'LAB_CONTEXT_REQUIRED';
  end if;
  if platform.current_purpose_of_use() is distinct from 'direct-care' then
    raise exception using errcode = '42501', message = 'PURPOSE_OF_USE_REQUIRED';
  end if;
  if p_patient_id is null or p_limit is null or p_limit not between 1 and 201 then
    raise exception using errcode = '22023', message = 'RESULT_DISCUSSION_INVALID';
  end if;
  v_subject := platform.current_actor_subject();
  v_membership := platform.current_membership_id();
  v_facility := platform.current_facility_id();
  if not coalesce(auth.membership_has_permission(v_subject, v_membership, v_facility, 'lab.result.released.read'),
                  false) then
    raise exception using errcode = '42501', message = 'PERMISSION_DENIED';
  end if;
  if not coalesce(identity.has_active_consent_grant(p_patient_id, v_subject, v_membership, v_facility,
                    'read_records', 'direct-care'), false) then
    raise exception using errcode = '42501', message = 'PATIENT_ACCESS_DENIED';
  end if;
  -- The patient's record and each record merged into it by a live link (0175)
  -- that this session may read: the gate is asked for each (the kept record's
  -- grants, both records' deny directives).
  v_records := array[p_patient_id] || array(
    select link.source_patient_id
      from identity.patient_merges link
     where link.target_patient_id = p_patient_id and link.status = 'merged'
       and identity.has_active_consent_grant(link.source_patient_id, v_subject, v_membership, v_facility,
             'read_records', 'direct-care')
     order by link.source_patient_id);
  -- Asked for by a merged record's own id, its rows are on a merged record too: no patient's session reads them.
  v_asked_merged := exists (select 1 from identity.patient_merges link
                             where link.source_patient_id = p_patient_id and link.status = 'merged');
  return query
    with listed as materialized (
      -- The local path's keys: the last release of each of this facility's
      -- results on those records (a release carries its result's patient and
      -- facility, by its foreign key to lab.results).
      select false as routed, release.patient_id, release.id as release_id, release.result_id, release.result_version,
             release.released_at, null::uuid as encounter_id, null::uuid as lab_request_id, null::uuid as route_id,
             null::text as test_code_system, null::text as test_code, null::text as test_name,
             null::text as abnormal_flag
        from (select distinct on (released.result_id) released.id, released.patient_id, released.result_id,
                     released.result_version, released.released_at
                from lab.result_releases released
               where released.patient_id = any(v_records) and released.facility_id = v_facility
               order by released.result_id, released.result_version desc) release
      union all
      -- The routed path: results reported back through routes this facility
      -- ordered for this patient, the last released report of each (a merged
      -- record has no order route).
      select true, route.patient_id, report.id, report.result_id, report.result_version, report.occurred_at,
             route.source_encounter_id, route.source_lab_request_id, route.id, report.test_code_system,
             report.test_code, report.test_name, report.abnormal_flag
        from ehr.order_routes route
        join lateral (select distinct on (released.result_id) released.*
                        from lab.order_route_result_reports released
                       where released.route_id = route.id and released.kind = 'released'
                       order by released.result_id, released.result_version desc) report on true
       where route.patient_id = p_patient_id and route.kind = 'lab_request'
         and route.ordering_facility_id = v_facility
         and not exists (select 1 from lab.order_route_result_reports in_error
                          where in_error.route_id = route.id and in_error.result_id = report.result_id
                            and in_error.kind = 'entered_in_error'
                            and in_error.result_version >= report.result_version)
    ),
    -- The cursor: the release (for a routed row, the released report) whose
    -- key the last row of the page before showed, as lab-api returns it. A
    -- release or report is never changed, so the page goes on from that key,
    -- (release time, result id), whatever happened to its result since: a
    -- correction released since moves the row to the top of the list and an
    -- entered-in-error report drops it, and neither moves the cursor, so no
    -- row is repeated and none after it is skipped. A cursor that is not a
    -- release of those records at this facility, or a report of a route this
    -- facility ordered for this patient, ends the list.
    after_key as materialized (
      select released.released_at, released.result_id
        from lab.result_releases released
       where released.id = p_cursor and released.patient_id = any(v_records) and released.facility_id = v_facility
      union all
      select report.occurred_at, report.result_id
        from lab.order_route_result_reports report
        join ehr.order_routes route on route.id = report.route_id
       where report.id = p_cursor and report.kind = 'released' and route.patient_id = p_patient_id
         and route.kind = 'lab_request' and route.ordering_facility_id = v_facility
    )
    select page.result_id, page.result_version, detail.test_code_system, detail.test_code, detail.test_name,
           detail.abnormal_flag, page.released_at, detail.finished_visit, latest.kind, latest.event_no,
           latest.occurred_at, latest.actor_membership_id,
           case when latest.actor_kind = 'system' then latest.reason end, latest.reason_code, page.release_id,
           page.patient_id, v_asked_merged or page.patient_id <> p_patient_id, detail.earlier_flags,
           detail.reported_text, detail.reported_unit, detail.reported_range, detail.earlier_texts,
           detail.earlier_units, detail.earlier_ranges
      from (select listed.*
              from listed
             where p_cursor is null
                or exists (select 1 from after_key
                            where listed.released_at < after_key.released_at
                               or (listed.released_at = after_key.released_at
                                   and listed.result_id > after_key.result_id))
             order by listed.released_at desc, listed.result_id) page
      -- Each row's test, flag and visit, read for the page only. A local row
      -- whose result, test or revision this facility cannot read, or whose
      -- version was entered in error, is left out here, before the limit. A
      -- local row of a routed order has its visit at the ordering facility, not
      -- known here: finished_visit null, or false once the route ended wrong
      -- patient or entered in error, as the commands answer it.
      -- Each step a lookup by its key (limit 1: a key has one row), so the plan
      -- follows the chain whatever the statistics. earlier_flags: the flag of
      -- each version released before the one shown (a routed row: reported back
      -- before it), entered in error since or not, by the result's key. A
      -- version never released has no release and is not among them; a release
      -- whose revision this facility could not read gives a null. A routed row
      -- also gives the result's own text as it was reported back, at the
      -- version shown and at each earlier one (in the order of earlier_flags),
      -- for lab-api to judge; a local row gives none (null, and empty arrays).
      join lateral (
        select requested.code_system as test_code_system, requested.code as test_code,
               requested.name as test_name, revision.abnormal_flag,
               case when work_item.order_route_id is null then
                 lab.result_visit_finished(work_item.source_encounter_id, work_item.source_ehr_order_id, null)
                    when exists (select 1 from ehr.order_routes route
                                  where route.id = work_item.order_route_id
                                    and route.ended_kind in ('wrong_patient', 'entered_in_error')) then false
               end as finished_visit,
               array(select version.abnormal_flag
                       from lab.result_releases earlier
                       left join lateral (select revision.abnormal_flag
                                            from lab.result_revisions revision
                                           where revision.result_id = earlier.result_id
                                             and revision.version = earlier.result_version
                                           limit 1) version on true
                      where earlier.result_id = result_row.id and earlier.result_version < page.result_version
                      order by earlier.result_version) as earlier_flags,
               null::text as reported_text, null::text as reported_unit, null::text as reported_range,
               '{}'::text[] as earlier_texts, '{}'::text[] as earlier_units, '{}'::text[] as earlier_ranges
          from (select result_row.id, result_row.execution_id, result_row.patient_id
                  from lab.results result_row
                 where not page.routed and result_row.id = page.result_id and result_row.patient_id = page.patient_id
                   and result_row.facility_id = v_facility
                 limit 1) result_row
          join lateral (select execution.requested_test_id
                          from lab.test_executions execution
                         where execution.id = result_row.execution_id and execution.patient_id = result_row.patient_id
                         limit 1) execution on true
          join lateral (select requested.work_item_id, requested.code_system, requested.code, requested.name
                          from lab.work_item_requested_tests requested
                         where requested.id = execution.requested_test_id
                           and requested.patient_id = result_row.patient_id
                         limit 1) requested on true
          join lateral (select work_item.source_encounter_id, work_item.source_ehr_order_id, work_item.order_route_id
                          from lab.work_items work_item
                         where work_item.id = requested.work_item_id and work_item.patient_id = result_row.patient_id
                         limit 1) work_item on true
          join lateral (select revision.abnormal_flag
                          from lab.result_revisions revision
                         where revision.result_id = result_row.id and revision.version = page.result_version
                         limit 1) revision on true
         where not exists (select 1 from lab.result_invalidations invalidation
                            where invalidation.result_id = result_row.id
                              and invalidation.result_version >= page.result_version)
        union all
        select page.test_code_system, page.test_code, page.test_name, page.abnormal_flag,
               lab.result_visit_finished(page.encounter_id, page.lab_request_id, page.route_id),
               prior.flags, shown.text_value, shown.unit, shown.reference_range, prior.texts, prior.units,
               prior.ranges
          from (select report.text_value, report.unit, report.reference_range
                  from lab.order_route_result_reports report
                 where page.routed and report.id = page.release_id
                 limit 1) shown
          cross join lateral (
                select coalesce(array_agg(earlier.abnormal_flag order by earlier.result_version), '{}') as flags,
                       coalesce(array_agg(earlier.text_value order by earlier.result_version), '{}') as texts,
                       coalesce(array_agg(earlier.unit order by earlier.result_version), '{}') as units,
                       coalesce(array_agg(earlier.reference_range order by earlier.result_version), '{}') as ranges
                  from lab.order_route_result_reports earlier
                 where earlier.result_id = page.result_id and earlier.route_id = page.route_id
                   and earlier.kind = 'released' and earlier.result_version < page.result_version) prior
      ) detail on true
      left join lateral (select event.kind, event.event_no, event.occurred_at, event.actor_kind,
                                event.actor_membership_id, event.reason_code, event.reason
                           from lab.result_discussion_events event
                          where event.result_id = page.result_id and event.result_version = page.result_version
                            and event.patient_id = page.patient_id
                          order by event.event_no desc
                          limit 1) latest on true
     order by page.released_at desc, page.result_id
     limit p_limit;
end
$$;
comment on function lab.list_result_discussions(uuid, uuid, integer) is
  '0182: with lab.result.released.read and a direct-care read_records grant, one page of the results of the patient this facility can see (its own, those reported back through routes it ordered, and its own on each record merged into this patient''s by a live link, 0175, that the session may read) at its last released, not invalidated version: test (a name-only test, 0166, with its two codes null), flag, release time, finished visit (D-F; null for this facility''s own result of an order another facility routed to it: that visit is not known here; false once that route ended wrong patient or entered in error), the latest discussion event on that version (state, number, time, the clinician''s membership or, for a system row, the words it was written with, and the withdrawal reason code; never a clinician''s reason text), release_id, the release (for a routed row, the released report) the row shows, which is the cursor for the page after it, record_patient_id, the record the result is on, and on_merged_record, whether that record is merged into another by a live link (also when the list is asked for by the merged record''s own id): the patient''s session reads no result of one; and earlier_flags, the flag of each version released before the one shown, oldest first (for a routed row, of each earlier released report), entered in error since or not: empty when there is none, a null in it for a version this facility could not read. For a routed row only, also the result''s own text as reported back: reported_text, reported_unit and reported_range (value text, unit and reference range) of the version shown, and earlier_texts, earlier_units and earlier_ranges, one entry for each of earlier_flags; null and empty for a local row, whose text lab-api reads itself. The text is there for lab-api to judge the gate; lab-api answers the gate and never the text. Newest first (release time, then result id); at most p_limit rows (1-201: lab-api asks for 201, its read of 200 and the one more row that says the list goes on) after the key (release time, result id) of the release or report p_cursor names (null: the first page; one that is not on those records at this facility: no row). Releases and reports never change, so a correction or an entered-in-error report since the page before neither repeats a row nor skips one; a correction released while a clinician pages is at the top of the next first page. Each row''s test, flags, reported text, visit and event are read for the page only. lab-api applies the sensitive and critical gate (D-G), at the version shown and at the ones released before it (D-B).';

-- 3b. The two access checks the Lab tables' row-level policies ask for each row
-- (0086's lab.context_allows and lab.work_item_allows), as PL/pgSQL. Each
-- returns the same expression as before, with the same arguments, attributes,
-- owner and grants. An SQL function starts anew at every call, and PostgreSQL
-- then plans the consent gate (identity.has_active_consent_grant) again for
-- each row: most of the time of the patient's page and of the clinician's
-- list. PL/pgSQL keeps that plan to the end of the transaction. The plan is
-- kept, never an answer: each call reads the grants, the membership and the
-- session settings again. ehr.context_allows has the same cost and stays as it
-- is: 0168 and 0175 pin its text, and are run again by their suites.
-- For a later migration: don't read a Lab table through these policies and
-- then, in the same transaction, change an index, a column type or a policy of
-- a table that the consent gate reads.
create or replace function lab.context_allows(row_patient_id uuid, row_facility_id uuid, requested_action text)
returns boolean
language plpgsql
stable
security definer
set search_path = lab, identity, platform, pg_temp
as $$
begin
  return row_facility_id = platform.current_facility_id()
    and (identity.has_active_consent_grant(row_patient_id, platform.current_actor_subject(),
          platform.current_membership_id(), row_facility_id, requested_action, platform.current_purpose_of_use())
      or ehr.order_route_access_allows('lab_request', row_patient_id, row_facility_id, requested_action));
end
$$;
create or replace function lab.work_item_allows(row_patient_id uuid, row_facility_id uuid, row_route_id uuid,
  requested_action text)
returns boolean
language plpgsql
stable
security definer
set search_path = lab, identity, platform, pg_temp
as $$
begin
  return row_facility_id = platform.current_facility_id()
    and (identity.has_active_consent_grant(row_patient_id, platform.current_actor_subject(),
          platform.current_membership_id(), row_facility_id, requested_action, platform.current_purpose_of_use())
      or (row_route_id is not null and ehr.order_route_allows(row_route_id, row_facility_id, requested_action)));
end
$$;

-- 4. The permission and its two role rows (S4, D-A), with their audit rows.
-- A plain insert: section 1b refused any row of the code already there.
do $$
declare
  correlation constant text := '0182-lab-result-discussions';
  reason_text constant text := 'Owner decision Q24 (4 November 2026), D-A: doctors and clinicians mark a released Lab '
    || 'result as discussed with the patient, and withdraw the mark';
begin
  insert into auth.permissions (code, description) values
    ('lab.result.discuss', 'Mark a released Lab result as discussed with the patient, or withdraw the mark');
  insert into auth.role_permissions (role_code, permission_code) values
    ('clinician', 'lab.result.discuss'), ('doctor', 'lab.result.discuss');
  insert into audit.events (correlation_id, actor_type, action, outcome, resource_type, resource_id, purpose_of_use,
    reason, provenance, source_system, details)
  values (correlation, 'system', 'auth.permission.add', 'success', 'permission', 'lab.result.discuss',
    'healthcare-operations', reason_text, 'migration', 'hid-0182',
    jsonb_build_object('permissionCode', 'lab.result.discuss', 'migration', '0182', 'decision', 'Q24 D-A'));
  insert into audit.events (correlation_id, actor_type, action, outcome, resource_type, resource_id, purpose_of_use,
    reason, provenance, source_system, details)
  select correlation, 'system', 'auth.role-permission.add', 'success', 'role-permission',
         added.role_code || '/lab.result.discuss', 'healthcare-operations', reason_text, 'migration', 'hid-0182',
         jsonb_build_object('roleCode', added.role_code, 'permissionCode', 'lab.result.discuss', 'migration', '0182',
           'decision', 'Q24 D-A')
    from (values ('clinician'), ('doctor')) added(role_code);
end
$$;

-- 5. Owners and grants (here and in runtime-grants.sql). The tables' owner
-- owns the new table and the eight functions (a no-op when the applier is
-- that owner).
do $$
declare
  table_owner oid := (select relation.relowner from pg_class relation where relation.oid = 'lab.results'::regclass);
  signature text;
begin
  if (select relation.relowner from pg_class relation
       where relation.oid = 'lab.result_discussion_events'::regclass) <> table_owner then
    execute format('alter table lab.result_discussion_events owner to %I', pg_get_userbyid(table_owner));
  end if;
  foreach signature in array array['lab.result_visit_finished(uuid,uuid,uuid)',
                                   'lab.result_discussion_target(uuid,uuid)',
                                   'lab.patient_self_result_gates(uuid,uuid[],uuid[])',
                                   'lab.record_result_discussion(uuid,uuid,bigint,text,text)',
                                   'lab.withdraw_result_discussion(uuid,uuid,bigint,text,text,text,text)',
                                   'lab.list_result_discussions(uuid,uuid,integer)',
                                   'lab.result_discussion_link_check(uuid,uuid)',
                                   'lab.withdraw_marks_on_merge_undo()'] loop
    if (select proc.proowner from pg_proc proc where proc.oid = signature::regprocedure) <> table_owner then
      execute format('alter function %s owner to %I', signature, pg_get_userbyid(table_owner));
    end if;
  end loop;
end
$$;
revoke all on lab.result_discussion_events from public;
revoke all on function lab.result_visit_finished(uuid, uuid, uuid), lab.result_discussion_target(uuid, uuid),
  lab.patient_self_result_gates(uuid, uuid[], uuid[]), lab.record_result_discussion(uuid, uuid, bigint, text, text),
  lab.withdraw_result_discussion(uuid, uuid, bigint, text, text, text, text),
  lab.list_result_discussions(uuid, uuid, integer), lab.result_discussion_link_check(uuid, uuid),
  lab.withdraw_marks_on_merge_undo() from public;
do $$
declare
  grantee text;
begin
  foreach grantee in array array['hid_lab_runtime', 'hid_schema_test_runtime'] loop
    if exists (select 1 from pg_roles where rolname = grantee) then
      execute format('grant execute on function lab.patient_self_result_gates(uuid, uuid[], uuid[]), '
        || 'lab.record_result_discussion(uuid, uuid, bigint, text, text), '
        || 'lab.withdraw_result_discussion(uuid, uuid, bigint, text, text, text, text), '
        || 'lab.list_result_discussions(uuid, uuid, integer) to %I', grantee);
    end if;
  end loop;
end
$$;

-- 6. The policy (S2), on lab.work_items (held at ACCESS EXCLUSIVE since
-- section 1), in 0145's owner-relative form: for PUBLIC, admitting a row only
-- to a role that has the privileges of whoever owns lab.work_items when the
-- statement runs, so it follows the table through an ownership transfer.
create policy lab_work_items_patient_result_gate on lab.work_items for select
  using ((select case when pg_has_role((select relation.relowner from pg_class relation
                                         where relation.oid = 'lab.work_items'::regclass), 'USAGE')
                      then lab.patient_self_context(patient_id) else false end));
comment on policy lab_work_items_patient_result_gate on lab.work_items is
  '0182: lets the table owner (only: whoever owns lab.work_items when the statement runs, 0145''s form) see a patient''s work items in that patient''s own patient-self session, so lab.patient_self_result_gates can reach the visit under FORCE row-level security. No runtime role is the owner or a member of it; no other owner-run function or trigger that reads lab.work_items runs in a patient-self session (0182''s header, S2).';

-- 7. Post-checks (55000), after the grants, so the ACLs are the final ones.
-- Catalog reads, and the rows of the role table, the permission and this
-- file's audit rows. Printing a policy or a constraint opens its table:
-- only the new table and lab.work_items (both held since section 1 or made
-- here) are printed.
do $$
declare
  mismatch text;
  table_owner oid := (select relation.relowner from pg_class relation where relation.oid = 'lab.results'::regclass);
  -- After its transaction a setting reads '' (not null), which is no jsonb: null here, so the refusal below is reached.
  codes_before jsonb := nullif(current_setting('hid.m0182_codes_before', true), '')::jsonb;
begin
  if coalesce(current_setting('hid.m0182_section0', true), '') = '' or codes_before is null then
    raise exception using errcode = '55000',
      message = '0182: section 0''s mark is gone, so this file did not run inside one transaction; what ran before '
        || 'this check is committed and no ledger row is written (see the header, "One transaction")';
  end if;
  -- a. The eight functions exactly: owner, definer, volatility, language, strictness, search_path, result, body.
  select string_agg(format('%s', proc.oid::regprocedure), '; ')
    into mismatch
    from (values
      ('lab.result_visit_finished(uuid,uuid,uuid)', true, 's', 'sql', 'boolean', '03589489a026af5dfe0f9ce38b15bed0'),
      ('lab.result_discussion_target(uuid,uuid)', false, 's', 'plpgsql',
        'TABLE(routed boolean, current_version bigint, result_facility_id uuid, encounter_id uuid, '
        || 'lab_request_id uuid, route_id uuid, record_patient_id uuid, merge_id uuid)', 'e76dd92486ac155703110cbe84140d0b'),
      ('lab.result_discussion_link_check(uuid,uuid)', false, 'v', 'plpgsql', 'void', '5135e6427260dfe3a90cfdc1b493ca15'),
      ('lab.withdraw_marks_on_merge_undo()', true, 'v', 'plpgsql', 'trigger', 'e19ced7b760a8ab925b30e1df0f962ca'),
      ('lab.patient_self_result_gates(uuid,uuid[],uuid[])', true, 's', 'sql',
        'TABLE(result_id uuid, released_version bigint, finished_visit boolean, discussed boolean)', '67f622f5e34e5d6904dd23112a57ac8a'),
      ('lab.record_result_discussion(uuid,uuid,bigint,text,text)', true, 'v', 'plpgsql',
        'TABLE(event_id uuid, event_no integer, state text, occurred_at timestamp with time zone, '
        || 'finished_visit boolean, replayed boolean, record_patient_id uuid)', '90a7021a99961315db8d187af84fbbb6'),
      ('lab.withdraw_result_discussion(uuid,uuid,bigint,text,text,text,text)', true, 'v', 'plpgsql',
        'TABLE(event_id uuid, event_no integer, state text, occurred_at timestamp with time zone, '
        || 'finished_visit boolean, replayed boolean, record_patient_id uuid)', 'ee9c3dbf60a4dcc48c7c670aaeadf272'),
      ('lab.list_result_discussions(uuid,uuid,integer)', true, 's', 'plpgsql',
        'TABLE(result_id uuid, result_version bigint, test_code_system text, test_code text, test_name text, '
        || 'abnormal_flag text, released_at timestamp with time zone, finished_visit boolean, '
        || 'discussion_state text, discussion_event_no integer, discussion_at timestamp with time zone, '
        || 'discussion_by_membership_id uuid, discussion_by_system text, withdrawal_reason_code text, release_id uuid, '
        || 'record_patient_id uuid, on_merged_record boolean, earlier_flags text[], reported_text text, '
        || 'reported_unit text, reported_range text, earlier_texts text[], earlier_units text[], earlier_ranges text[])',
        'c6e467b671760088ea7796250399686b'))
         expected(signature, definer, volatility, language_name, result, body_md5)
    join pg_proc proc on proc.oid = expected.signature::regprocedure
    join pg_language language_row on language_row.oid = proc.prolang
   where proc.proowner <> table_owner
      or proc.prosecdef <> expected.definer or proc.provolatile <> expected.volatility
      or language_row.lanname <> expected.language_name or proc.proisstrict
      or proc.proconfig is distinct from array['search_path=pg_catalog, pg_temp']
      or pg_get_function_result(proc.oid) is distinct from expected.result
      or md5(proc.prosrc) <> expected.body_md5;
  if mismatch is null
     and (select count(*) from pg_proc proc
           where proc.pronamespace = 'lab'::regnamespace
             and proc.proname in ('result_visit_finished', 'result_discussion_target', 'patient_self_result_gates',
                                  'record_result_discussion', 'withdraw_result_discussion',
                                  'list_result_discussions', 'result_discussion_link_check',
                                  'withdraw_marks_on_merge_undo')) <> 8 then
    mismatch := 'function count';
  end if;
  if mismatch is not null then
    raise exception using errcode = '55000', message = '0182: not as this file makes it: ' || mismatch;
  end if;
  -- The two access checks of section 3b: owner, language, definer, volatility, strictness, search_path, result, body.
  select string_agg(expected.signature, '; ') into mismatch
    from (values
      ('lab.context_allows(uuid,uuid,text)', 'lab, identity, platform, pg_temp', 'ca64d102ef04bcd23f06bea04f9e8f9c'),
      ('lab.work_item_allows(uuid,uuid,uuid,text)', 'lab, identity, platform, pg_temp', 'b837ba2e33d3e515a44453282400a284'))
         expected(signature, search_path, body_md5)
    join pg_proc proc on proc.oid = expected.signature::regprocedure
   where proc.proowner <> table_owner or not proc.prosecdef or proc.provolatile <> 's' or proc.proisstrict
      or proc.prolang <> (select language_row.oid from pg_language language_row where language_row.lanname = 'plpgsql')
      or proc.proconfig is distinct from array['search_path=' || expected.search_path]
      or proc.prorettype <> 'boolean'::regtype or md5(proc.prosrc) <> expected.body_md5;
  if mismatch is not null then
    raise exception using errcode = '55000', message = '0182: not as this file makes it: ' || mismatch;
  end if;
  -- b. The table: its owner, row-level security enabled and forced, no privilege for anyone (on the table, or on a
  -- column: attacl null, as 0154 requires), its columns (name, type, NOT NULL, default: actor_kind text not null
  -- default 'staff' and the three actor ids nullable among them), constraints and indexes by their printed
  -- definitions.
  if not exists (select 1 from pg_class relation
                  where relation.oid = 'lab.result_discussion_events'::regclass and relation.relowner = table_owner
                    and relation.relrowsecurity and relation.relforcerowsecurity
                    and not exists (select 1 from aclexplode(coalesce(relation.relacl, acldefault('r', relation.relowner))) acl
                                     where acl.grantee <> relation.relowner)
                    and not exists (select 1 from pg_attribute attribute_row
                                     where attribute_row.attrelid = relation.oid and attribute_row.attnum > 0
                                       and attribute_row.attacl is not null))
     or (select md5(string_agg(format('%s %s %s %s', attribute_row.attname,
                                      format_type(attribute_row.atttypid, attribute_row.atttypmod),
                                      attribute_row.attnotnull, coalesce(pg_get_expr(default_row.adbin, default_row.adrelid), '-')),
                               ',' order by attribute_row.attnum))
           from pg_attribute attribute_row
           left join pg_attrdef default_row
             on default_row.adrelid = attribute_row.attrelid and default_row.adnum = attribute_row.attnum
          where attribute_row.attrelid = 'lab.result_discussion_events'::regclass and attribute_row.attnum > 0
            and not attribute_row.attisdropped)
        is distinct from '9dd41af5dc9bcb063f37c3bad5030613'
     or (select md5(string_agg(constraint_row.conname || ' ' || pg_get_constraintdef(constraint_row.oid), ','
                               order by constraint_row.conname collate "C"))
           from pg_constraint constraint_row where constraint_row.conrelid = 'lab.result_discussion_events'::regclass)
        is distinct from '3c2eb96d851fc7e464b7bfdb16ed7423'
     or (select md5(string_agg(pg_get_indexdef(index_row.indexrelid), ',' order by index_row.indexrelid::regclass::text))
           from pg_index index_row where index_row.indrelid = 'lab.result_discussion_events'::regclass)
        is distinct from '29e09e17d1e5321da99b48ec4991ee44' then
    raise exception using errcode = '55000',
      message = '0182: not as this file makes it: lab.result_discussion_events (owner, row-level security, ACL, '
        || 'columns, constraints or indexes)';
  end if;
  -- c. Its one trigger, in 0152's form (pg_trigger.tgtype: 1 for each row, 2 before, 8 delete, 16 update; 27 before
  -- update or delete for each row), with no WHEN condition (tgqual), no column list (tgattr) and no arguments, which
  -- leave tgtype as it is; no other trigger on the table.
  if (select count(*) from pg_trigger trigger_row
       where not trigger_row.tgisinternal and trigger_row.tgrelid = 'lab.result_discussion_events'::regclass) <> 1
     or not exists (select 1 from pg_trigger trigger_row
                     where not trigger_row.tgisinternal and trigger_row.tgenabled = 'O'
                       and trigger_row.tgrelid = 'lab.result_discussion_events'::regclass
                       and trigger_row.tgname = 'result_discussion_events_no_mutation' and trigger_row.tgtype = 27
                       and trigger_row.tgfoid = 'platform.reject_mutation()'::regprocedure
                       and trigger_row.tgqual is null and trigger_row.tgattr = ''::int2vector
                       and trigger_row.tgnargs = 0) then
    raise exception using errcode = '55000', message = '0182: not as this file makes it: the append-only trigger';
  end if;
  -- And the one on 0174's merges (held since section 1), by its printed definition, enabled: after an update of the
  -- status, for each row, from 'merged' to 'undone' only.
  if not exists (select 1 from pg_trigger trigger_row
                  where trigger_row.tgrelid = 'identity.patient_merges'::regclass and trigger_row.tgenabled = 'O'
                    and trigger_row.tgname = 'patient_merges_withdraw_lab_marks'
                    and pg_get_triggerdef(trigger_row.oid)
                        = 'CREATE TRIGGER patient_merges_withdraw_lab_marks AFTER UPDATE OF status ON '
                          || 'identity.patient_merges FOR EACH ROW WHEN (((old.status = ''merged''::text) AND '
                          || '(new.status = ''undone''::text))) EXECUTE FUNCTION lab.withdraw_marks_on_merge_undo()') then
    raise exception using errcode = '55000',
      message = '0182: not as this file makes it: the trigger on identity.patient_merges';
  end if;
  -- d. The three policies by name, command, roles, permissive flag, and USING and WITH CHECK apart.
  if (select string_agg(format('%s:%s:%s:%s:%s:%s', policy_row.polname, policy_row.polcmd, policy_row.polroles,
                               policy_row.polpermissive, coalesce(pg_get_expr(policy_row.polqual, policy_row.polrelid), '-'),
                               coalesce(pg_get_expr(policy_row.polwithcheck, policy_row.polrelid), '-')), ','
                        order by policy_row.polname collate "C")
        from pg_policy policy_row where policy_row.polrelid = 'lab.result_discussion_events'::regclass)
     is distinct from 'result_discussion_events_command_insert:a:{0}:t:-:true,'
                      || 'result_discussion_events_command_read:r:{0}:t:true:-' then
    raise exception using errcode = '55000', message = '0182: not as this file makes it: the event table''s policies';
  end if;
  if (select count(*) from pg_policy policy_row
       where policy_row.polrelid = 'lab.work_items'::regclass
         and policy_row.polname = 'lab_work_items_patient_result_gate'
         and policy_row.polcmd = 'r' and policy_row.polpermissive
         and policy_row.polroles = array[0::oid]
         and regexp_replace(pg_get_expr(policy_row.polqual, policy_row.polrelid), '\s+', ' ', 'g')
             = '( SELECT CASE WHEN pg_has_role(( SELECT relation.relowner FROM pg_class relation WHERE (relation.oid = '
               || '(''lab.work_items''::regclass)::oid)), ''USAGE''::text) THEN '
               || 'lab.patient_self_context(work_items.patient_id) ELSE false END AS "case")'
         and policy_row.polwithcheck is null) <> 1
     or not exists (select 1 from pg_class relation where relation.oid = 'lab.work_items'::regclass
                     and relation.relrowsecurity and relation.relforcerowsecurity
                     and relation.relowner = table_owner) then
    raise exception using errcode = '55000',
      message = '0182: not as this file makes it: the policy lab_work_items_patient_result_gate';
  end if;
  -- e. The permission, active, and its two role rows; each role's codes are its codes before plus
  -- lab.result.discuss; every other row of the role table as before; three audit rows of this file.
  if not exists (select 1 from auth.permissions permission_row
                  where permission_row.code = 'lab.result.discuss' and permission_row.active
                    and permission_row.description
                        = 'Mark a released Lab result as discussed with the patient, or withdraw the mark')
     or (select string_agg(grant_row.role_code, ',' order by grant_row.role_code collate "C")
           from auth.role_permissions grant_row where grant_row.permission_code = 'lab.result.discuss')
        is distinct from 'clinician,doctor'
     or (select jsonb_object_agg(wanted.role_code,
                  (select jsonb_agg(grant_row.permission_code order by grant_row.permission_code collate "C")
                     from auth.role_permissions grant_row
                    where grant_row.role_code = wanted.role_code and grant_row.permission_code <> 'lab.result.discuss'))
           from (values ('doctor'), ('clinician')) wanted(role_code))
        is distinct from codes_before
     or (select md5(coalesce(string_agg(grant_row.role_code || ' ' || grant_row.permission_code || ' '
                                        || grant_row.granted_at::text, ','
                                        order by grant_row.role_code collate "C", grant_row.permission_code collate "C"), ''))
           from auth.role_permissions grant_row where grant_row.permission_code <> 'lab.result.discuss')
        is distinct from current_setting('hid.m0182_roles_before', true)
     -- This transaction's audit rows only (occurred_at is clock_timestamp(), never before the transaction's start):
     -- after the header's removal, 0182 applies again beside its earlier rows, which audit.events keeps for good.
     or (select count(*) from audit.events event_row
          where event_row.correlation_id = '0182-lab-result-discussions' and event_row.occurred_at >= now()) <> 3 then
    raise exception using errcode = '55000',
      message = '0182: not as this file makes it: the permission lab.result.discuss, its role rows or its audit rows';
  end if;
  -- f. EXECUTE: the four runtime commands to hid_lab_runtime and hid_schema_test_runtime (where they exist) only,
  -- never with grant option (as 0148's EXECUTE post-check: a grantee holding it could grant the commands on); the
  -- three helpers and the trigger function to none; nothing to PUBLIC.
  select string_agg(granted.what, '; ') into mismatch
    from (
      select proc.oid::regprocedure || ' ' || case when acl.grantee = 0 then 'public' else pg_get_userbyid(acl.grantee)::text end
             || ' ' || acl.privilege_type as what
        from pg_proc proc, aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
       where proc.pronamespace = 'lab'::regnamespace
         and proc.proname in ('result_visit_finished', 'result_discussion_target', 'patient_self_result_gates',
                              'record_result_discussion', 'withdraw_result_discussion', 'list_result_discussions',
                              'result_discussion_link_check', 'withdraw_marks_on_merge_undo')
         and acl.grantee <> proc.proowner
         and (acl.grantee = 0 or proc.proname in ('result_visit_finished', 'result_discussion_target',
                                                  'result_discussion_link_check', 'withdraw_marks_on_merge_undo')
              or pg_get_userbyid(acl.grantee) not in ('hid_lab_runtime', 'hid_schema_test_runtime')
              or acl.privilege_type <> 'EXECUTE' or acl.is_grantable)
      union all
      select 'missing ' || role_row.rolname || ' EXECUTE on ' || proc.oid::regprocedure
        from pg_roles role_row, pg_proc proc
       where role_row.rolname in ('hid_lab_runtime', 'hid_schema_test_runtime')
         and proc.pronamespace = 'lab'::regnamespace
         and proc.proname in ('patient_self_result_gates', 'record_result_discussion', 'withdraw_result_discussion',
                              'list_result_discussions')
         and not exists (select 1 from aclexplode(proc.proacl) acl
                          where acl.grantee = role_row.oid and acl.privilege_type = 'EXECUTE')) granted;
  if mismatch is not null then
    raise exception using errcode = '55000', message = format('0182: an ACL is not this file''s: %s', mismatch);
  end if;
  -- g. The S2 premise: no runtime role is a member of the owner (MEMBER: a membership without INHERIT still lets a
  -- role SET ROLE to the owner), so the policy admits the owner alone.
  select string_agg(role_row.rolname, ', ' order by role_row.rolname) into mismatch
    from pg_roles role_row
   where role_row.oid <> table_owner
     and (role_row.rolname like 'hid\_%\_runtime' or role_row.rolname in ('hid_schema_test_runtime',
            'hid_document_scanner', 'hid_ocr_worker', 'hid_audit_writer', 'hid_event_dispatcher',
            'hid_event_delivery_commands', 'hid_notification_worker'))
     and pg_has_role(role_row.oid, table_owner, 'MEMBER');
  if mismatch is not null then
    raise exception using errcode = '55000', message = '0182: a runtime role is a member of the owner: ' || mismatch;
  end if;
  raise notice '0182: applied: lab.result_discussion_events, eight functions, the trigger on identity.patient_merges, lab.result.discuss for doctor and clinician (three audit rows), the owner''s policy on lab.work_items.';
end
$$;
