-- 0174 OCR reading corrections (safe reader, step 2). Owner decision of
-- 2026-12-26 ("approved, start step 2; keep 7-day deletion, no images,
-- extend #383"): every correction a reviewer makes to a reading item, except
-- a note, is kept beside the reading and goes with it, so the reader can be
-- measured later. "With the reading" is not always 7 days: the content goes
-- in the first worker round after the 7 days (later if the deletion is held
-- up), and a document on legal hold keeps its content, and so these rows.
-- Sooner, on legal hold too, when the document is found sensitive (section 3):
-- its reading stays as it is, these rows go. Collection stays switched off in ocr-api
-- (OCR_CORRECTION_CAPTURE, off by default) until the owner confirms written
-- permission. It needs 0172 and 0173. The declaration is signed separately
-- (reviewed_by is empty until the owner signs).
--
-- What it adds.
-- 1. ocr.reading_corrections: one row per corrected field of a reviewed
--    reading item, of any kind but note (a note's text is free writing about
--    the patient, so it is never recorded, and the table refuses the kind).
--    PATIENT DATA: value_read and value_saved are words from the paper and
--    from the reviewer, not masked; they can hold a patient's details. No
--    runtime role has any privilege on it;
--    row-level security is on and forced with one policy for the OCR
--    functions' owner (as 0172). Columns: id; facility_id, document_id,
--    job_id, extraction_id, validation_id (ids only, no foreign key: rows are
--    made only by the record function below, from existing rows); item_id
--    (the reading's item id); item_kind (the reading's kinds but note); page;
--    field (the website's correction fields: medicationText, strengthText,
--    doseText, frequencyText for a medicine, test and result for a lab
--    result, reading for any item); value_read (the reader's own value for
--    that field, from the stored reading, never from the browser: the
--    medicine's name, the amount written (which may be a strength or a dose:
--    the reader keeps both in one field, so it is the value read for
--    strengthText, and doseText has none) or its frequency; the lab
--    result's test, or its value and unit joined by a space; for reading, the
--    item's plain reading, else its words as written; NULL where the reader
--    read none) and value_saved (the review's accepted value for that field
--    of that item, from ocr.validations.accepted_fields: medications,
--    observations or items by itemId, and saved_value_checked is then true;
--    where accepted_fields has none, as for a medicine's fields in an EHR
--    note, the correction's own new value, and saved_value_checked is
--    false); each at most 500 characters, longer values cut to 500;
--    change_reason (misread | clinical_update | NULL; the reviewer's choice
--    as the website sent it, on the item's first correction only, applied to
--    each of its fields). accepted_fields, the new value and the reason all
--    come from the reviewer's request; only the value read, and what follows
--    here, come from the reading. A correction whose saved value is the value
--    read, but for case, white space (not between two digits) and a full stop
--    or comma at the end (ocr.learning_plain_value, 0172), is no correction
--    and is not recorded. respelled is ocr-api's word that the value saved only
--    writes the value read another way ("bd" as "twice daily", "5mg" as
--    "5 milligrams", the reader's own guess mark taken off): one reason
--    stands for the whole item, so such a field says nothing about the
--    reader. misread (made from change_reason and respelled, never written)
--    is true only where the reviewer said the reading was wrong and the value
--    is another one: the one
--    column a count of the reader's mistakes may use. A row with
--    clinical_update is kept, as every corrected field is, but says the paper
--    was out of date, not that it was misread; a row with no reason says
--    neither (review of 2026-12-28).
--    item_box
--    and line_boxes (page-fraction boxes copied from the reading: the item's
--    box and the boxes of the lines it cites, in citation order, at most 50;
--    numbers between 0 and 1 only); source_handwritten (any cited line read
--    as handwritten; NULL when no cited line is found); reading_confidence
--    (clear | check_carefully), check_reasons (the item's reason codes, at
--    most 30), read_by (first_pass | reread), hard_page (the item's page is
--    one of the extraction's hard pages; NULL when the extraction does not
--    say), all from the reading; reader_versions (version codes from the
--    extraction provenance: processingContract, promptVersion, listVersion,
--    schemaVersion, firstPassModel, rereadModel, imagePromptVersion,
--    hardPagePromptVersion; codes only); created_at (the validation's
--    created_at). No reviewer or staff id and no image or crop: only
--    page-fraction coordinates. Unique (validation_id, item_id, field), so a
--    replay adds nothing.
--    Append-only: triggers refuse every UPDATE and TRUNCATE, and every
--    DELETE except one made by the OCR functions' owner (so only inside its
--    SECURITY DEFINER functions) of rows whose extraction's content is
--    already deleted (structured_payload '{}', which only the 0112 purge
--    writes) or whose document is sensitive (section 3), as 0013/0112 do
--    for the OCR evidence tables.
-- 2. ocr.correction_observations (0172) gains five content-free columns, NULL
--    for rows written before and by ocr-api images that do not send them:
--    source_handwritten, reading_confidence (clear | check_carefully),
--    dose_specific_flag (the item had a strength, dose or frequency check
--    reason), read_by (first_pass | reread) and hard_page. No text, value or
--    id beyond what 0172 already keyed.
-- 3. Functions (SECURITY DEFINER, search_path pinned, owned by the OCR
--    functions' owner, EXECUTE revoked from PUBLIC):
--    - ocr.learning_review_check(validation, clean) -> boolean, for ocr-api
--      (hid_ocr_runtime), which calls it first for every review it might
--      record from, an accepted or a rejected one: 0172's session checks and
--      the caller's own review of the last 10 minutes (else 42501 or P0002).
--      clean is ocr-api's own finding (NULL counts as false): its check also
--      looks names up on its lists and finds one a letter out, which the one
--      here cannot. Under the document's lock (0172) it answers true, and
--      marks the review as checked, only when ocr-api found it clean, the
--      reading's content is still there, no reading or review of the document
--      is sensitive (ocr.reading_document_sensitive), every other review of
--      the document has its mark, and so has a review of every other reading
--      of it that still has content (ocr.learning_reading_unchecked): this
--      check knows the words but not the misspellings and the lists, and
--      ocr-api sees only the reading reviewed (review of 2026-12-28). Otherwise it answers false and, in the
--      same call, deletes everything the document's reviews recorded
--      (ocr.learning_forget_document). ocr-api records nothing of a review
--      without a true answer, and the three record commands refuse a review
--      without a mark (55000), so a sensitive document can neither store a
--      row nor reach the rules.
--    - ocr.learning_forget_document(document) -> void (SECURITY INVOKER,
--      granted to no role): deletes the document's ocr.reading_corrections,
--      the ocr.correction_observations and ocr.learning_rule_showings of its
--      reviews and their marks, then judges again (ocr.learning_rejudge,
--      0173) every active rule that lost a showing, or a correction of its
--      own value made by the day it switched on. The session must name the
--      document's facility. Locks, in this order: the document's, each
--      rule's, each key's.
--    - ocr.purge_unchecked_learning(limit 1-1000, after) -> (documents,
--      pending, last_document), for the OCR worker (an account holding
--      ocr_worker), with every round of its sweep: finishes what a check
--      could not do. A document with a mark and a review of more than 10
--      minutes ago without one was not looked at in full (ocr-api stopped or
--      was too busy, the database refused or timed out, the switch was turned
--      off, the review was too large), nor was one with a reading that has
--      content and no marked review (it was read again since), so what it has
--      is deleted as above, without asking the word list. A patient
--      confirmation is saved after the review and its check, so of a document
--      with one newer than its marks (or up to 10 minutes older: saved while
--      the check ran) it asks ocr.reading_document_sensitive: a sensitive one
--      loses what it has, as above, and the marks of a clean one take the time
--      of this check, so it is not asked again until the next confirmation
--      (one of the last 10 minutes is, in each round until they are over). A
--      call looks at one page of the marked documents, those after the one named (NULL: from
--      the start) in the order of their ids, and stops early after 20 busy
--      ones or 10 seconds (looked at between documents, never within a word
--      check); the worker calls it again, each time in a
--      transaction of its own, until last_document is NULL. documents is how
--      many were deleted from; pending how many could not be (busy, or an
--      error): they are tried again in a later round, and in every one until
--      it is done. It waits at most half a second for a lock. It needs no
--      content, so it also works after the 7-day deletion, which flags the
--      marks (0172's reading_unchecked) of a document that had such a
--      reading, or a confirmation the sweep had still to ask about: what that
--      document has goes too, as nobody can look any more.
--    - ocr.learning_reading_unchecked(document, except) -> boolean (SECURITY
--      INVOKER, granted to no role): whether the document has a reading with
--      content, but for the one named, that no marked review was made of.
--    - ocr.record_reading_corrections(validation, respelled) -> integer (rows added),
--      for ocr-api (hid_ocr_runtime): 0172's session and validation checks (a
--      session naming a facility and an active membership there holding
--      ocr.validation.write; an accepted validation of that facility, made by
--      that membership and account in the last 10 minutes; else 42501 or
--      P0002) and its mark (else 55000). It reads the validation's
--      corrections and the linked
--      extraction's structured_payload and provenance itself and matches each
--      correction to a reading item by itemId; the value read, box, flags,
--      handwriting and versions come from the reading, never from the
--      caller. A correction whose itemId is not in the reading, whose item is
--      a note, whose field is not one of the list above or does not fit the
--      item's kind, or that changed nothing, is ignored. It records nothing
--      (0) when the reading holds no item (also once its content was
--      deleted). respelled is a JSON array of at most 1000 {itemId, field}
--      (else 22023): the corrected fields that only write the value read
--      another way, which ocr-api knows from its lists; they are kept, marked.
--      Idempotent per validation, item
--      and field; the first correction of each item and field counts, and at
--      most 1000 of them are read. Where its owner does not
--      bypass ehr.documents' row-level security the 7-day deletion cannot find
--      a document, so it refuses (55000) rather than save what nothing would
--      delete.
--    - ocr.purge_deleted_reading_corrections(limit 1-100000) -> integer, for
--      the OCR worker (an account holding ocr_worker), which calls it with
--      its 7-day source sweep: deletes up to that many rows whose
--      extraction's content is already deleted. The purge below deletes a
--      document's rows with its content; this keeps any other row from
--      outliving it. Rows left when its owner does not bypass ehr.documents'
--      row-level security (an owner changed since) are refused loudly
--      (55000) once nothing more can be deleted, never left without a word.
--    - ocr.correction_capture_test_facility() -> boolean, for ocr-api
--      (hid_ocr_runtime): whether the session's facility is in the sealed
--      demo tenant (0098) or the sealed QA tenant (0123), the facilities that
--      hold fictional records only. ocr-api asks it before recording anything
--      when OCR_CORRECTION_CAPTURE is test_facilities, so a facility listed
--      there that is not one of these records nothing.
--    - ocr.reading_box(jsonb) -> jsonb (immutable SQL, SECURITY INVOKER,
--      granted to no role): a box of exactly left, top, width, height, each a
--      number between 0 and 1, rounded to 6 places; else NULL.
--    - ocr.reading_document_sensitive(document) -> boolean (SECURITY
--      INVOKER, granted to no role; its owner reads the session facility's
--      rows): whether any of the document's readings (items, page lines and
--      each page's lines in one run) or reviews (accepted, rejected and
--      corrected values with the names of their fields, the payload validated
--      and the reason), a laboratory test in one run with its result (as read
--      or saved), a patient confirmation (its reason and evidence reference)
--      or the name its file was uploaded under holds a sensitive value by
--      ocr.learning_value_sensitive (0172); true too for a document its owner
--      cannot see.
--    - ocr.reading_corrections_append_only() and
--      ocr.reading_corrections_delete_check() (the trigger functions,
--      SECURITY INVOKER, granted to no role).
--    Replaced (same signature, owner, ACL and attributes):
--    - ocr.record_correction_observations(validation, observations) (0172):
--      each observation is exactly 0172's five keys, or those and the five
--      new ones (sourceHandwritten and doseSpecificFlag and hardPage boolean
--      or null, readingConfidence clear | check_carefully | null, readBy
--      first_pass | reread | null), stored in the new columns; every other
--      rule as 0172.
--    - ocr.purge_worker_source_document(document, versions, correlation id)
--      (0112): also deletes the document's ocr.reading_corrections rows in the
--      same transaction, after blanking its extractions, and the marks of a
--      document all of whose reviews, readings and confirmations were looked at (those of any other document
--      stay, flagged where it was a reading or a confirmation, until ocr.purge_unchecked_learning has dealt with it), and adds
--      readingCorrectionsDeleted (a count) to its audit row
--      ocr.source.deleted_after_7d, which it now also writes when that count
--      alone is above 0. A document it cannot see because its owner does not
--      bypass row-level security is refused with 55000 and that reason, where
--      0112 answered "not found" (P0002, now only for a document that does
--      not exist). Return columns, outcomes and every other step as 0112. A
--      document on legal hold is never claimed, so its rows stay while its
--      content does, unless it is found sensitive: a check or the sweep then
--      deletes them, on legal hold too.
--
-- The owner. 0112's 7-day deletion, and with it these rows' deletion, works
-- only where the OCR functions' owner is a superuser or bypasses row-level
-- security. Production's owner is expected to (section 41 of the interface
-- contract) but that is not verified: the query there settles it, and this
-- file's first notice prints it at every dry run and apply.
--
-- 0. Preconditions (catalog reads only; each failure raises 55000 or 42501
--    and nothing is applied): not applied yet (asked first, so a second run
--    says so); 0172 and 0173 applied; the two replaced bodies by md5 (0172's
--    record command, 0112's purge); md5 of
--    the session helpers, auth.membership_has_permission,
--    auth.account_id_for_subject and auth.account_has_active_role (as 0172),
--    and identity.sealed_demo_facility and identity.sealed_qa_facility, which
--    the OCR functions' owner may execute;
--    the permission ocr.validation.write and the role ocr_worker; the runtime
--    roles hid_ocr_runtime, hid_ocr_api_runtime (a member of it) and
--    hid_ocr_worker, where they exist, neither superuser nor BYPASSRLS;
--    ocr.jobs, ocr.validations, ocr.extractions and the 0172 table share one
--    owner, which may create in schema ocr; the applier is it or a member
--    that inherits it and may SET ROLE to it.
-- 0b. The lock (NOWAIT, at most 5 seconds; one attempt when this transaction
--    already holds an earlier migration's locks, as in a dry run): ACCESS
--    EXCLUSIVE on ocr.correction_observations, for the new columns.
-- 4. Owners, policy, REVOKE FROM PUBLIC and grants (here when the roles
--    exist, and in runtime-grants.sql, which gains the same 0174 block).
-- 5. Post-checks: attributes, owners, ACLs, row-level security, trigger.
--
-- Locks: beyond ACCESS SHARE, the new table and its indexes, and section
-- 0b's on 0172's table, which only the learning functions use, held to the
-- end of this migration's transaction; CREATE OR REPLACE FUNCTION takes no
-- table lock; no row of an existing table is read or written. While another
-- session keeps that table busy the file refuses with 55P03 and one of the
-- two endings the dry run retries, with nothing applied.
--
-- Old services on this schema: today's ocr-api images never call these
-- functions, and today's ocr-worker calls the purge as before (same columns)
-- and never calls the new sweep function. Applied migrations are immutable.

do $$
declare
  mismatch text;
  applier oid := (select oid from pg_roles where rolname = current_user);
  ocr_owner oid;
begin
  -- a. Not applied yet (nor partly present); asked before the bodies below.
  if to_regclass('ocr.reading_corrections') is not null
     or to_regprocedure('ocr.record_reading_corrections(uuid,jsonb)') is not null
     or to_regprocedure('ocr.learning_review_check(uuid,boolean)') is not null
     or to_regprocedure('ocr.learning_forget_document(uuid)') is not null
     or to_regprocedure('ocr.purge_unchecked_learning(integer,uuid)') is not null
     or to_regprocedure('ocr.purge_deleted_reading_corrections(integer)') is not null
     or to_regprocedure('ocr.reading_box(jsonb)') is not null
     or to_regprocedure('ocr.reading_document_sensitive(uuid)') is not null
     or to_regprocedure('ocr.learning_reading_unchecked(uuid,uuid)') is not null
     or to_regprocedure('ocr.correction_capture_test_facility()') is not null
     or to_regprocedure('ocr.reading_corrections_append_only()') is not null
     or to_regprocedure('ocr.reading_corrections_delete_check()') is not null
     or exists (select 1 from pg_attribute
                 where attrelid = to_regclass('ocr.correction_observations') and not attisdropped
                   and attname in ('source_handwritten', 'reading_confidence', 'dose_specific_flag', 'read_by',
                     'hard_page')) then
    raise exception using errcode = '55000', message = '0174: already applied';
  end if;
  -- b. 0172 and 0173 applied; the two bodies this migration replaces are as
  -- 0172 and 0112 left them.
  if to_regclass('ocr.correction_observations') is null
     or to_regprocedure('ocr.learning_value_sensitive(text)') is null
     or to_regclass('ocr.learning_checked_reviews') is null
     or to_regprocedure('ocr.learning_after_validation(uuid,jsonb)') is null
     or to_regclass('ocr.extractions') is null or to_regclass('ehr.documents') is null
     or to_regclass('audit.events') is null then
    raise exception using errcode = '55000', message = '0174: 0172 and 0173 must be applied first';
  end if;
  select string_agg(format('%s md5 %s', expected.proc, coalesce(md5(proc.prosrc), 'none (missing)')), '; ')
    into mismatch
    from (values
      ('ocr.record_correction_observations(uuid,jsonb)', '6e8a1d048b4c8ca6afb687bc9e696e60'),
      ('ocr.purge_worker_source_document(uuid,integer,text)', 'b72d21e81fa6f443294720ba896c6ec4'),
      ('ocr.learning_value_sensitive(text)', 'c0caf733afe8d5a84ce33f7119fa911b'),
      ('ocr.learning_plain_value(text)', 'baa4043dc12d783c978c1972caeeac2b'),
      ('ocr.learning_item_teaches(uuid,text,text)', '80f5de37ae4fc7350ba3cfdda94ace41'),
      ('ocr.learning_review_document(uuid)', '29e6213b68ff8f182edeccdde76b358f'),
      ('ocr.learning_rejudge(uuid,boolean)', 'a56705d68063d6313bd2a3dbe81b198c'),
      ('platform.current_account_id()', 'b715ffe72856836d13ab16656fa6e94a'),
      ('platform.current_actor_subject()', 'cf14c2d4a16d44a79ea9dbef9dc79c2b'),
      ('platform.current_facility_id()', 'c4a7c2989e83d9cedbf1f7b785a5aaed'),
      ('platform.current_membership_id()', '641989704fea95f885fbc38c6feb5aa5'),
      ('auth.membership_has_permission(text,uuid,uuid,text)', '65e3eaff93fe729fd5c5b986b80c9dd6'),
      ('auth.account_id_for_subject(text)', '4678770cf6a210034740f09422fdfbaa'),
      ('auth.account_has_active_role(uuid,text)', 'a3310b48da6ff8bcd3ecb9d7dbef900a'),
      ('identity.sealed_demo_facility(uuid)', 'd91d91c1d3e1a455e49c5960f313a6e7'),
      ('identity.sealed_qa_facility(uuid)', 'fe9846d94cd744bf37c3f72053d9931f'))
         expected(proc, digest)
    left join pg_proc proc on proc.oid = to_regprocedure(expected.proc)
   where md5(proc.prosrc) is distinct from expected.digest;
  if mismatch is null and (not exists (select 1 from auth.permissions where code = 'ocr.validation.write')
       or not exists (select 1 from auth.roles where code = 'ocr_worker')) then
    mismatch := 'the permission ocr.validation.write or the role ocr_worker';
  end if;
  if mismatch is null then
    select string_agg(role_row.rolname, ', ') into mismatch
      from pg_roles role_row
     where role_row.rolname in ('hid_ocr_worker', 'hid_ocr_runtime', 'hid_ocr_api_runtime')
       and (role_row.rolsuper or role_row.rolbypassrls);
    if mismatch is not null then mismatch := 'the runtime roles (superuser or BYPASSRLS) ' || mismatch; end if;
  end if;
  if mismatch is null
     and exists (select 1 from pg_roles where rolname = 'hid_ocr_api_runtime')
     and exists (select 1 from pg_roles where rolname = 'hid_ocr_runtime')
     and not pg_has_role('hid_ocr_api_runtime', 'hid_ocr_runtime', 'USAGE') then
    mismatch := 'hid_ocr_api_runtime must inherit hid_ocr_runtime';
  end if;
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = format('0174: an object this migration relies on differs from what it expects: %s', mismatch);
  end if;
  -- c. One owner for the OCR tables and functions this relies on; it may
  -- create in schema ocr; the applier is it, or a member that inherits it and
  -- may SET ROLE to it.
  ocr_owner := (select relowner from pg_class where oid = 'ocr.jobs'::regclass);
  if exists (select 1 from pg_class where oid in ('ocr.validations'::regclass, 'ocr.extractions'::regclass,
               'ocr.correction_observations'::regclass, 'ocr.learning_checked_reviews'::regclass,
               'ocr.learning_rules'::regclass, 'ocr.learning_rule_showings'::regclass) and relowner <> ocr_owner)
     or exists (select 1 from pg_proc where oid in ('ocr.record_correction_observations(uuid,jsonb)'::regprocedure,
               'ocr.purge_worker_source_document(uuid,integer,text)'::regprocedure,
               'ocr.learning_value_sensitive(text)'::regprocedure) and proowner <> ocr_owner) then
    raise exception using errcode = '55000',
      message = '0174: ocr.jobs, ocr.validations, ocr.extractions, the 0172 and 0173 tables and the replaced functions must share one owner';
  end if;
  if not has_schema_privilege(ocr_owner, 'ocr', 'CREATE') then
    raise exception using errcode = '55000',
      message = format('0174: %s may not create in schema ocr', pg_get_userbyid(ocr_owner));
  end if;
  if not has_function_privilege(ocr_owner, 'identity.sealed_demo_facility(uuid)', 'EXECUTE')
     or not has_function_privilege(ocr_owner, 'identity.sealed_qa_facility(uuid)', 'EXECUTE') then
    raise exception using errcode = '55000',
      message = format('0174: %s may not execute identity.sealed_demo_facility and identity.sealed_qa_facility',
        pg_get_userbyid(ocr_owner));
  end if;
  if applier <> ocr_owner
     and not (pg_has_role(applier, ocr_owner, 'USAGE') and pg_has_role(applier, ocr_owner, 'SET')) then
    raise exception using errcode = '42501',
      message = format('0174: %s is not %s and may not act as it (INHERIT and SET)', current_user,
        pg_get_userbyid(ocr_owner));
  end if;
  raise notice '0174: owners checked: ocr.jobs=%, applier=%; the owner bypasses row-level security: % (where it does not, the 7-day deletion finds no document and no reading correction is saved)',
    pg_get_userbyid(ocr_owner), current_user,
    (select case when rolsuper or rolbypassrls then 'yes' else 'NO' end from pg_roles where oid = ocr_owner);
end;
$$;

-- 0b. The lock.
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
  loop
    attempt := attempt + 1;
    begin
      lock table ocr.correction_observations in access exclusive mode nowait;
      exit;
    exception when lock_not_available then
      -- Both endings are the runner's busy refusal (dry-run-attempts.mjs), so a dry run tries again.
      if holding then
        raise exception using errcode = '55P03',
          message = '0174: ocr.correction_observations is busy, and this transaction '
            || 'already holds an earlier migration''s locks, so it does not wait; nothing applied; run the release '
            || 'again at a quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0174: ocr.correction_observations stayed busy for 5 seconds; '
            || 'nothing applied; run the release again at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
end
$locks$;

-- 1. The corrections table.
create table ocr.reading_corrections (
  id uuid primary key default gen_random_uuid(),
  facility_id uuid not null,
  document_id uuid not null,
  job_id uuid not null,
  extraction_id uuid not null,
  validation_id uuid not null,
  item_id text not null check (item_id ~ '^it-[0-9a-f]{16}(-[2-9]|-[1-9][0-9]+)?$'),
  item_kind text not null check (item_kind in ('medicine', 'diagnosis', 'allergy', 'lab_result', 'vital')),
  page integer check (page is null or page between 1 and 10000),
  field text not null check (field in ('medicationText', 'strengthText', 'doseText', 'frequencyText', 'test',
    'result', 'reading')),
  value_read text check (value_read is null or length(value_read) <= 500),
  value_saved text check (value_saved is null or length(value_saved) <= 500),
  saved_value_checked boolean not null,
  change_reason text check (change_reason is null or change_reason in ('misread', 'clinical_update')),
  respelled boolean not null default false,
  misread boolean not null
    generated always as (change_reason is not null and change_reason = 'misread' and not respelled) stored,
  item_box jsonb check (item_box is null or jsonb_typeof(item_box) = 'object'),
  line_boxes jsonb not null default '[]'::jsonb
    check (jsonb_typeof(line_boxes) = 'array' and jsonb_array_length(line_boxes) <= 50),
  source_handwritten boolean,
  reading_confidence text check (reading_confidence is null or reading_confidence in ('clear', 'check_carefully')),
  check_reasons text[] not null default '{}'::text[] check (cardinality(check_reasons) <= 30),
  read_by text check (read_by is null or read_by in ('first_pass', 'reread')),
  hard_page boolean,
  reader_versions jsonb not null default '{}'::jsonb check (jsonb_typeof(reader_versions) = 'object'),
  created_at timestamptz not null,
  unique (validation_id, item_id, field)
);
create index ocr_reading_corrections_document_idx on ocr.reading_corrections (document_id);
create index ocr_reading_corrections_extraction_idx on ocr.reading_corrections (facility_id, extraction_id);

alter table ocr.reading_corrections enable row level security;
alter table ocr.reading_corrections force row level security;
revoke all on ocr.reading_corrections from public;

comment on table ocr.reading_corrections is
  '0174: one corrected field of a reviewed OCR reading item (never a note): the reader''s own value for the field (from the reading) and the value the review saved, with the item''s page-fraction boxes, flags and reader versions copied from the reading. PATIENT DATA: value_read and value_saved are not masked and can hold a patient''s details. No staff id, no image. Kept as long as the reading content, which the 0112 purge deletes in its first round after 7 days, and not while the document is on legal hold; the rows are deleted with it, or sooner, on legal hold too, when the document is found sensitive. Only the 0174 SECURITY DEFINER functions touch it.';
comment on column ocr.reading_corrections.saved_value_checked is
  '0174: true where value_saved is the review''s accepted value for the item (ocr.validations.accepted_fields); false where only the correction''s own new value was there.';

comment on column ocr.reading_corrections.respelled is
  '0174: ocr-api''s word that the value saved only writes the value read another way (bd as twice daily, 5mg as 5 milligrams, the reader''s own guess mark taken off).';
comment on column ocr.reading_corrections.misread is
  '0174: true only where the reviewer said the reading was wrong and the value saved is another one (not respelled). Count the reader''s mistakes by this alone: a clinical_update is a paper out of date, and no reason says nothing.';

-- 2. The 0172 observations' content-free columns.
alter table ocr.correction_observations
  add column source_handwritten boolean,
  add column reading_confidence text
    check (reading_confidence is null or reading_confidence in ('clear', 'check_carefully')),
  add column dose_specific_flag boolean,
  add column read_by text check (read_by is null or read_by in ('first_pass', 'reread')),
  add column hard_page boolean;

-- 3. Functions.
-- A page-fraction box as the reading holds it, or NULL. Granted to no role.
create function ocr.reading_box(requested_box jsonb)
returns jsonb
language sql immutable
set search_path = pg_catalog, pg_temp
as $$
  select case when jsonb_typeof(requested_box) = 'object' then
    case when (select count(*) from jsonb_object_keys(requested_box)) = 4
           and (select bool_and(jsonb_typeof(requested_box -> side) = 'number')
                  from unnest(array['left', 'top', 'width', 'height']) side) then
      case when (select bool_and((requested_box ->> side)::numeric between 0 and 1)
                   from unnest(array['left', 'top', 'width', 'height']) side) then
        jsonb_build_object('left', round((requested_box ->> 'left')::numeric, 6),
          'top', round((requested_box ->> 'top')::numeric, 6),
          'width', round((requested_box ->> 'width')::numeric, 6),
          'height', round((requested_box ->> 'height')::numeric, 6))
      end
    end
  end
$$;

-- Whether a document has a reading, but for the one named, that still has
-- content and that no review marked as checked was made of: nobody looked at
-- it with ocr-api's lists, which find what the word list here cannot.
-- Extractions are reached through the document's jobs, which have an index.
-- Granted to no role.
create function ocr.learning_reading_unchecked(requested_document_id uuid, requested_except uuid)
returns boolean
language sql stable
set search_path = pg_catalog, ocr, pg_temp
as $$
  select exists (
    select 1
      from ocr.jobs job
      join ocr.extractions extraction on extraction.job_id = job.id
     where job.document_id = requested_document_id and extraction.id is distinct from requested_except
       and (extraction.structured_payload <> '{}'::jsonb or extraction.raw_text is not null)
       and not exists (select 1 from ocr.validations validation
                         join ocr.learning_checked_reviews mark on mark.validation_id = validation.id
                        where validation.job_id = job.id and validation.extraction_id = extraction.id))
$$;

-- Whether any reading, review or confirmation of a document, or its file's
-- name, touches a sensitive class. Each different text is looked at once
-- (union, materialized), however many reviews repeat their reading: ocr-api
-- allows the statement 3 seconds. The OCR functions' owner reads the session
-- facility's rows. Granted to no role.
create function ocr.reading_document_sensitive(requested_document_id uuid)
returns boolean
language sql stable
set search_path = pg_catalog, ocr, pg_temp
as $$
  with texts as materialized (
    select read_text.value
      from ocr.jobs job
      join ocr.extractions extraction on extraction.job_id = job.id
      cross join lateral (
        select texts.value
          from jsonb_array_elements(case when jsonb_typeof(extraction.structured_payload -> 'items') = 'array'
                 then extraction.structured_payload -> 'items' else '[]'::jsonb end) item
          cross join lateral (
            select item ->> 'asWritten' union all select item ->> 'plain'
            union all select field.value
              from jsonb_each_text(case when jsonb_typeof(item -> 'fields') = 'object'
                then item -> 'fields' else '{}'::jsonb end) field) texts(value)
        union all
        select texts.value
          from jsonb_array_elements(case when jsonb_typeof(extraction.structured_payload -> 'pages') = 'array'
                 then extraction.structured_payload -> 'pages' else '[]'::jsonb end) page
          cross join lateral (
            select page ->> 'text'
            union all select line ->> 'text'
              from jsonb_array_elements(case when jsonb_typeof(page -> 'lines') = 'array'
                then page -> 'lines' else '[]'::jsonb end) line
            -- And all of them in one run: a phrase may go on in the next line.
            union all select string_agg(line.value ->> 'text', ' ' order by line.ordinal)
              from jsonb_array_elements(case when jsonb_typeof(page -> 'lines') = 'array'
                then page -> 'lines' else '[]'::jsonb end) with ordinality line(value, ordinal)) texts(value)) read_text(value)
     where job.document_id = requested_document_id
    union
    select held.value
      from ocr.validations validation
      join ocr.jobs job on job.id = validation.job_id
      cross join lateral jsonb_path_query(jsonb_build_array(validation.accepted_fields, validation.rejected_fields,
        validation.corrections, validation.reason, validation.validated_payload), 'strict $.**') entry
      -- Every text, and the names of the fields, which a request may choose for itself ("hiv_status", "hivStatus").
      cross join lateral (
        select entry #>> '{}' where jsonb_typeof(entry) = 'string'
        union all select regexp_replace(field.name, '([a-z0-9])([A-Z])', '\1 \2', 'g')
          from jsonb_object_keys(case when jsonb_typeof(entry) = 'object' then entry else '{}'::jsonb end) field(name)) held(value)
     where job.document_id = requested_document_id
    union
    -- Each laboratory line in one run, as read and as saved: a test and its
    -- result may say nothing apart ("PT", "Positive").
    select line.value
      from ocr.jobs job
      cross join lateral (
        select extraction.structured_payload from ocr.extractions extraction where extraction.job_id = job.id
        union all select saved.value from ocr.validations validation
          cross join lateral (values (validation.accepted_fields), (validation.validated_payload)) saved(value)
         where validation.job_id = job.id) held(value)
      cross join lateral (
        select concat_ws(' ', item -> 'fields' ->> 'test', item -> 'fields' ->> 'value', item -> 'fields' ->> 'unit')
          from jsonb_array_elements(case when jsonb_typeof(held.value -> 'items') = 'array'
            then held.value -> 'items' else '[]'::jsonb end) item
        union all select concat_ws(' ', saved ->> 'testName', result.value)
          from jsonb_array_elements(case when jsonb_typeof(held.value -> 'observations') = 'array'
            then held.value -> 'observations' else '[]'::jsonb end) saved
          cross join lateral (values (saved ->> 'valueText'),
            (concat_ws(' ', saved ->> 'value', saved ->> 'unit'))) result(value)) line(value)
     where job.document_id = requested_document_id
    union
    select noted.value
      from ocr.patient_confirmations confirmation
      join ocr.jobs job on job.id = confirmation.job_id
      cross join lateral (values (confirmation.reason), (confirmation.evidence_reference)) noted(value)
     where job.document_id = requested_document_id)
  select exists (select 1 from texts where ocr.learning_value_sensitive(texts.value))
  -- The name the file was uploaded under. A document that cannot be seen here is not known to be clean.
  or not exists (
    select 1 from ehr.documents document
     where document.id = requested_document_id and not ocr.learning_value_sensitive(document.original_file_name))
$$;

-- Append-only, as the OCR evidence tables: no UPDATE or TRUNCATE, and a
-- DELETE only by the OCR functions' owner, of rows whose extraction's content
-- is already deleted or whose document is sensitive (by the check above, or
-- as the record command names it for its own delete in
-- app.ocr_sensitive_document). The check above is slow, so it is asked once
-- for each document, and only of one with a reading that still has content.
create function ocr.reading_corrections_append_only()
returns trigger
language plpgsql
set search_path = pg_catalog, ocr, pg_temp
as $$
begin
  raise exception using errcode = '55000', message = 'OCR reading corrections are append-only';
end
$$;
create function ocr.reading_corrections_delete_check()
returns trigger
language plpgsql
set search_path = pg_catalog, ocr, pg_temp
as $$
begin
  if exists (select 1 from removed_rows)
     and (current_user <> (select pg_get_userbyid(relation.relowner) from pg_class relation
                            where relation.oid = 'ocr.reading_corrections'::regclass)
       or exists (
         select 1 from (
           -- offset 0: the planner may not move the slow check in here, where it would run for every row.
           select reading.document_id, bool_and(exists (select 1 from ocr.extractions extraction
                                                         where extraction.id = reading.extraction_id
                                                           and extraction.structured_payload = '{}'::jsonb)) as blanked
             from (select distinct removed_rows.document_id, removed_rows.extraction_id from removed_rows) reading
            group by reading.document_id offset 0) removed
          where case when removed.blanked
                       or removed.document_id::text = current_setting('app.ocr_sensitive_document', true) then false
                     else not ocr.reading_document_sensitive(removed.document_id) end)) then
    raise exception using errcode = '55000', message = 'OCR reading corrections are append-only';
  end if;
  return null;
end
$$;
create trigger ocr_reading_corrections_append_only before update on ocr.reading_corrections
  for each row execute function ocr.reading_corrections_append_only();
create trigger ocr_reading_corrections_no_truncate before truncate on ocr.reading_corrections
  for each statement execute function ocr.reading_corrections_append_only();
create trigger ocr_reading_corrections_delete_check after delete on ocr.reading_corrections
  referencing old table as removed_rows
  for each statement execute function ocr.reading_corrections_delete_check();

-- Everything a document's reviews recorded, deleted, and the rules they
-- helped judged again. The session names the document's facility. Granted to
-- no role.
create function ocr.learning_forget_document(requested_document_id uuid)
returns void
language plpgsql volatile
set search_path = pg_catalog, ocr, pg_temp
as $$
declare
  learning_key bytea := (select key_row.key from ocr.learning_key key_row where key_row.id = 1);
  review_keys bytea[];
  judged record;
begin
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('hid.ocr.learning.document:' || requested_document_id, 0));
  select coalesce(array_agg(public.hmac(convert_to(validation.id::text, 'UTF8'), learning_key, 'sha256')),
         '{}'::bytea[]) into review_keys
    from ocr.validations validation
    join ocr.jobs job on job.id = validation.job_id
   where job.document_id = requested_document_id;
  -- The rules it touched, then the keys it observed, each in one order for
  -- everybody (as ocr.learning_after_validation), before anything is deleted.
  for judged in
    select rule.id from ocr.learning_rules rule
     where rule.id in (select showing.rule_id from ocr.learning_rule_showings showing
                        where showing.validation_key = any(review_keys))
        or (rule.status = 'active' and exists (
             select 1 from ocr.correction_observations observation
              where observation.validation_key = any(review_keys) and observation.field_class = rule.field_class
                and observation.read_digest = rule.read_digest))
     order by rule.id
  loop
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hid.ocr.learning.rule:' || judged.id, 0));
  end loop;
  for judged in
    select distinct observation.field_class, observation.read_digest from ocr.correction_observations observation
     where observation.validation_key = any(review_keys)
     order by observation.field_class, observation.read_digest
  loop
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
      'hid.ocr.learning:' || judged.field_class || ':' || encode(judged.read_digest, 'hex'), 0));
  end loop;
  perform set_config('app.ocr_sensitive_document', requested_document_id::text, true);
  delete from ocr.reading_corrections earlier where earlier.document_id = requested_document_id;
  perform set_config('app.ocr_sensitive_document', '', true);
  delete from ocr.learning_checked_reviews mark where mark.document_id = requested_document_id;
  for judged in
    with showings as (
      delete from ocr.learning_rule_showings showing where showing.validation_key = any(review_keys)
      returning showing.rule_id
    ), observations as (
      delete from ocr.correction_observations observation where observation.validation_key = any(review_keys)
      returning observation.facility_id, observation.field_class, observation.read_digest,
        observation.suggest_value, observation.observed_on
    )
    select rule.id, exists (
             select 1 from observations
              where observations.field_class = rule.field_class and observations.read_digest = rule.read_digest
                and observations.suggest_value = rule.suggest_value
                and observations.observed_on <= rule.activated_on
                and (rule.scope = 'platform' or rule.facility_id = observations.facility_id)) as helped,
           rule.id in (select showings.rule_id from showings) as shown
      from ocr.learning_rules rule where rule.status = 'active'
     order by rule.id
  loop
    if judged.helped or judged.shown then
      perform ocr.learning_rejudge(judged.id, judged.helped);
    end if;
  end loop;
end
$$;

create function ocr.learning_review_check(requested_validation_id uuid, requested_clean boolean)
returns boolean
language plpgsql volatile security definer
set search_path = pg_catalog, ocr, auth, platform, pg_temp
as $$
declare
  actor_subject text := platform.current_actor_subject();
  actor_account uuid := platform.current_account_id();
  session_facility uuid := platform.current_facility_id();
  session_membership uuid := platform.current_membership_id();
  review_row record;
begin
  if requested_validation_id is null or actor_account is null or session_facility is null
     or session_membership is null
     or not coalesce(auth.membership_has_permission(actor_subject, session_membership, session_facility,
       'ocr.validation.write'), false) then
    raise exception using errcode = '42501', message = 'OCR validation access is required';
  end if;
  select validation.id, job.document_id, validation.extraction_id,
         coalesce(jsonb_typeof(extraction.structured_payload -> 'items') = 'array', false) as readable
    into review_row
    from ocr.validations validation
    join ocr.jobs job on job.id = validation.job_id and job.facility_id = validation.facility_id
    left join ocr.extractions extraction on extraction.id = validation.extraction_id
     and extraction.job_id = validation.job_id and extraction.facility_id = validation.facility_id
   where validation.id = requested_validation_id and validation.facility_id = session_facility
     and validation.validated_by_membership_id = session_membership
     and validation.validated_by = actor_account
     and validation.created_at > clock_timestamp() - interval '10 minutes';
  if review_row.id is null then
    raise exception using errcode = 'P0002', message = 'Validation not found';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('hid.ocr.learning.document:' || review_row.document_id, 0));
  if not coalesce(requested_clean, false) or not review_row.readable
     or exists (select 1 from ocr.validations other
                  join ocr.jobs job on job.id = other.job_id
                 where job.document_id = review_row.document_id and other.id <> review_row.id
                   and not exists (select 1 from ocr.learning_checked_reviews mark
                                    where mark.validation_id = other.id))
     or ocr.learning_reading_unchecked(review_row.document_id, review_row.extraction_id)
     or ocr.reading_document_sensitive(review_row.document_id) then
    perform ocr.learning_forget_document(review_row.document_id);
    return false;
  end if;
  insert into ocr.learning_checked_reviews (validation_id, facility_id, document_id)
  values (review_row.id, session_facility, review_row.document_id)
  on conflict (validation_id) do update set checked_at = clock_timestamp();
  return true;
end
$$;

create function ocr.record_reading_corrections(requested_validation_id uuid, requested_respelled jsonb)
returns integer
language plpgsql volatile security definer
set search_path = pg_catalog, ocr, auth, platform, pg_temp
as $$
declare
  actor_subject text := platform.current_actor_subject();
  actor_account uuid := platform.current_account_id();
  session_facility uuid := platform.current_facility_id();
  session_membership uuid := platform.current_membership_id();
  validation_row record;
  reading jsonb;
  reading_provenance jsonb;
  items jsonb;
  pages jsonb;
  corrections jsonb;
  versions jsonb;
  hard_pages jsonb;
  correction jsonb;
  item jsonb;
  item_reason text;
  item_texts jsonb;
  read_value text;
  saved_value text;
  saved_checked boolean;
  accepted jsonb;
  accepted_entry jsonb;
  handwritten boolean;
  boxes jsonb;
  added integer := 0;
  inserted integer;
begin
  if requested_validation_id is null or actor_account is null or session_facility is null
     or session_membership is null
     or not coalesce(auth.membership_has_permission(actor_subject, session_membership, session_facility,
       'ocr.validation.write'), false) then
    raise exception using errcode = '42501', message = 'OCR validation access is required';
  end if;
  select validation.id, validation.job_id, validation.extraction_id, validation.created_at,
         validation.corrections, validation.accepted_fields, job.document_id
    into validation_row
    from ocr.validations validation
    join ocr.jobs job on job.id = validation.job_id and job.facility_id = validation.facility_id
   where validation.id = requested_validation_id and validation.facility_id = session_facility
     and validation.validated_by_membership_id = session_membership
     and validation.validated_by = actor_account and validation.disposition = 'validated'
     and validation.created_at > clock_timestamp() - interval '10 minutes';
  if validation_row.id is null then
    raise exception using errcode = 'P0002', message = 'Validation not found';
  end if;
  if ocr.learning_review_document(requested_validation_id) is null then
    raise exception using errcode = '55000', message = 'The OCR review was not checked for sensitive classes';
  end if;
  if requested_respelled is null or jsonb_typeof(requested_respelled) <> 'array'
     or jsonb_array_length(requested_respelled) > 1000
     or exists (
       select 1 from jsonb_array_elements(requested_respelled) entry
        where jsonb_typeof(entry) <> 'object'
           or (select array_agg(key order by key collate "C") from jsonb_object_keys(entry) key)
              is distinct from array['field', 'itemId']
           or jsonb_typeof(entry -> 'field') <> 'string' or jsonb_typeof(entry -> 'itemId') <> 'string') then
    raise exception using errcode = '22023', message = 'Invalid OCR respelled fields';
  end if;
  select extraction.structured_payload, extraction.provenance into reading, reading_provenance
    from ocr.extractions extraction
   where extraction.id = validation_row.extraction_id and extraction.job_id = validation_row.job_id
     and extraction.facility_id = session_facility;
  items := case when jsonb_typeof(reading -> 'items') = 'array' then reading -> 'items' end;
  pages := case when jsonb_typeof(reading -> 'pages') = 'array' then reading -> 'pages' else '[]'::jsonb end;
  corrections := case when jsonb_typeof(validation_row.corrections) = 'array' then validation_row.corrections end;
  accepted := case when jsonb_typeof(validation_row.accepted_fields) = 'object' then validation_row.accepted_fields
    else '{}'::jsonb end;
  -- Nothing to record: no reading items (none read, or the content was deleted) or no correction.
  if items is null or jsonb_array_length(items) = 0 or corrections is null
     or jsonb_array_length(corrections) = 0 then
    return 0;
  end if;
  -- Under an owner that row-level security limits, the 7-day deletion finds no
  -- document in a worker session: nothing is saved that nothing would delete.
  if row_security_active('ehr.documents') then
    raise exception using errcode = '55000',
      message = 'OCR reading corrections are not saved: the owner of the OCR functions does not bypass row-level security, so the 7-day deletion would not find them';
  end if;
  reading_provenance := case when jsonb_typeof(reading_provenance) = 'object' then reading_provenance
    else '{}'::jsonb end;
  select coalesce(jsonb_object_agg(code.name, code.value), '{}'::jsonb) into versions
    from (values
      ('processingContract', reading_provenance ->> 'processingContract'),
      ('promptVersion', reading_provenance -> 'reading' ->> 'promptVersion'),
      ('listVersion', reading_provenance -> 'reading' ->> 'listVersion'),
      ('schemaVersion', reading_provenance -> 'reading' ->> 'schemaVersion'),
      ('firstPassModel', reading_provenance -> 'reading' ->> 'firstPassModel'),
      ('rereadModel', reading_provenance -> 'reading' ->> 'rereadModel'),
      ('imagePromptVersion', reading_provenance -> 'reading' ->> 'imagePromptVersion'),
      ('hardPagePromptVersion', reading_provenance -> 'reading' ->> 'hardPagePromptVersion')) code(name, value)
   where code.value ~ '^[A-Za-z0-9][A-Za-z0-9._:/@+-]{0,119}$';
  hard_pages := case when jsonb_typeof(reading_provenance -> 'reading' -> 'hardPages') = 'array'
    then reading_provenance -> 'reading' -> 'hardPages' end;
  -- Each field of an item once, its first correction: the row it makes is one, and a thousand of one long text are not
  -- looked at a thousand times.
  for correction in
    select list.entry from (
      select entry, ordinal, row_number() over (partition by entry ->> 'itemId', entry ->> 'field' order by ordinal) as nth
        from jsonb_array_elements(corrections) with ordinality listed(entry, ordinal)
       where jsonb_typeof(entry) = 'object' and jsonb_typeof(entry -> 'itemId') = 'string'
         and jsonb_typeof(entry -> 'field') = 'string') list
     where list.nth = 1
     order by list.ordinal
     limit 1000
  loop
    select candidate into item
      from jsonb_array_elements(items) candidate
     where jsonb_typeof(candidate) = 'object' and candidate ->> 'id' = correction ->> 'itemId'
     limit 1;
    -- Only an item of the reading, never a note, and a field that fits its kind.
    continue when item is null or not coalesce(
      (item ->> 'id') ~ '^it-[0-9a-f]{16}(-[2-9]|-[1-9][0-9]+)?$'
      and item ->> 'kind' in ('medicine', 'diagnosis', 'allergy', 'lab_result', 'vital')
      and (correction ->> 'field' = 'reading'
        or (item ->> 'kind' = 'medicine' and correction ->> 'field' in ('medicationText', 'strengthText',
          'doseText', 'frequencyText'))
        or (item ->> 'kind' = 'lab_result' and correction ->> 'field' in ('test', 'result'))), false);
    -- The value read is the reader's own for that field, from the reading (its text values only); never the
    -- browser's old value.
    select coalesce(jsonb_object_agg(entry.key, entry.value), '{}'::jsonb) into item_texts
      from jsonb_each(case when jsonb_typeof(item -> 'fields') = 'object' then item -> 'fields' else '{}'::jsonb end)
           entry
     where jsonb_typeof(entry.value) = 'string';
    read_value := nullif(btrim(case correction ->> 'field'
      when 'medicationText' then item_texts ->> 'name'
      when 'strengthText' then item_texts ->> 'strength'
      when 'frequencyText' then item_texts ->> 'frequency'
      when 'test' then item_texts ->> 'test'
      when 'result' then concat_ws(' ', nullif(btrim(item_texts ->> 'value'), ''),
        nullif(btrim(item_texts ->> 'unit'), ''))
      when 'reading' then coalesce(
        nullif(btrim(case when jsonb_typeof(item -> 'plain') = 'string' then item ->> 'plain' end), ''),
        case when jsonb_typeof(item -> 'asWritten') = 'string' then item ->> 'asWritten' end)
    end), '');
    -- The value saved is what the review accepted for that field of that item, where accepted_fields has it;
    -- otherwise the correction's own new value, which nothing here can check.
    select candidate into accepted_entry
      from jsonb_array_elements(case
        when correction ->> 'field' in ('medicationText', 'strengthText', 'doseText', 'frequencyText')
          and jsonb_typeof(accepted -> 'medications') = 'array' then accepted -> 'medications'
        when correction ->> 'field' in ('test', 'result')
          and jsonb_typeof(accepted -> 'observations') = 'array' then accepted -> 'observations'
        when correction ->> 'field' = 'reading'
          and jsonb_typeof(accepted -> 'items') = 'array' then accepted -> 'items'
        else '[]'::jsonb end) candidate
     where jsonb_typeof(candidate) = 'object' and candidate ->> 'itemId' = item ->> 'id'
     limit 1;
    saved_value := nullif(btrim(case correction ->> 'field'
      when 'test' then accepted_entry ->> 'testName'
      when 'result' then coalesce(nullif(btrim(accepted_entry ->> 'valueText'), ''),
        concat_ws(' ', nullif(btrim(accepted_entry ->> 'value'), ''), nullif(btrim(accepted_entry ->> 'unit'), '')))
      else accepted_entry ->> (correction ->> 'field') end), '');
    saved_checked := saved_value is not null;
    if not saved_checked and jsonb_typeof(coalesce(correction -> 'newValue', correction -> 'correctedValue')) = 'string'
    then
      saved_value := coalesce(correction ->> 'newValue', correction ->> 'correctedValue');
    end if;
    -- The value read, saved again: not a correction.
    continue when ocr.learning_plain_value(saved_value) = ocr.learning_plain_value(read_value);
    item_reason := coalesce(
      case when correction ->> 'changeReason' in ('misread', 'clinical_update') then correction ->> 'changeReason' end,
      (select other ->> 'changeReason' from jsonb_array_elements(corrections) with ordinality others(other, ordinal)
        where jsonb_typeof(other) = 'object' and other ->> 'itemId' = item ->> 'id'
          and other ->> 'changeReason' in ('misread', 'clinical_update')
        order by others.ordinal limit 1));
    select bool_or(found.line -> 'handwritten' = 'true'::jsonb),
           coalesce(jsonb_agg(ocr.reading_box(found.line -> 'box') order by cited.ordinal)
             filter (where ocr.reading_box(found.line -> 'box') is not null), '[]'::jsonb)
      into handwritten, boxes
      from (select line_id, ordinal
              from jsonb_array_elements_text(case when jsonb_typeof(item -> 'lineIds') = 'array'
                then item -> 'lineIds' else '[]'::jsonb end) with ordinality cited_line(line_id, ordinal)
             order by ordinal limit 50) cited
      join lateral (select line
                      from jsonb_array_elements(pages) page_entry
                     cross join lateral jsonb_array_elements(case when jsonb_typeof(page_entry -> 'lines') = 'array'
                       then page_entry -> 'lines' else '[]'::jsonb end) line
                     where jsonb_typeof(line) = 'object' and line ->> 'id' = cited.line_id
                     limit 1) found on true;
    insert into ocr.reading_corrections (facility_id, document_id, job_id, extraction_id, validation_id, item_id,
      item_kind, page, field, value_read, value_saved, saved_value_checked, change_reason, respelled, item_box, line_boxes,
      source_handwritten, reading_confidence, check_reasons, read_by, hard_page, reader_versions, created_at)
    values (session_facility, validation_row.document_id, validation_row.job_id, validation_row.extraction_id,
      validation_row.id, item ->> 'id', item ->> 'kind',
      case when jsonb_typeof(item -> 'page') = 'number' and (item ->> 'page') ~ '^[1-9][0-9]{0,4}$'
             and (item ->> 'page')::integer <= 10000 then (item ->> 'page')::integer end,
      correction ->> 'field',
      left(read_value, 500),
      left(saved_value, 500), saved_checked, item_reason,
      requested_respelled @> jsonb_build_array(jsonb_build_object('itemId', item ->> 'id', 'field', correction ->> 'field')),
      ocr.reading_box(item -> 'box'), boxes, handwritten,
      case when item ->> 'confidence' in ('clear', 'check_carefully') then item ->> 'confidence' end,
      coalesce(array(select reason from jsonb_array_elements_text(case when jsonb_typeof(item -> 'checkReasons') = 'array'
          then item -> 'checkReasons' else '[]'::jsonb end) with ordinality reasons(reason, ordinal)
         where reason ~ '^[a-z][a-z0-9_]{0,63}$' order by reasons.ordinal limit 30), '{}'::text[]),
      case when item ->> 'readBy' in ('first_pass', 'reread') then item ->> 'readBy' end,
      case when hard_pages is not null and jsonb_typeof(item -> 'page') = 'number'
        then hard_pages @> jsonb_build_array(item -> 'page') end,
      versions, validation_row.created_at)
    on conflict (validation_id, item_id, field) do nothing;
    get diagnostics inserted = row_count;
    added := added + inserted;
  end loop;
  return added;
end
$$;

create function ocr.purge_deleted_reading_corrections(requested_limit integer)
returns integer
language plpgsql volatile security definer
set search_path = pg_catalog, ocr, auth, platform, pg_temp
as $$
declare
  actor_account uuid := auth.account_id_for_subject(platform.current_actor_subject());
  session_facility text;
  facility uuid;
  removed integer := 0;
  deleted integer;
begin
  if actor_account is null or not auth.account_has_active_role(actor_account, 'ocr_worker') then
    raise exception using errcode = '42501', message = 'Authorized OCR workload context is required';
  end if;
  if requested_limit is null or requested_limit not between 1 and 100000 then
    raise exception using errcode = '22023', message = 'Invalid purge limit';
  end if;
  -- The extractions are read under their facility policy, one facility at a
  -- time; the session is restored afterwards (as the source purge does).
  session_facility := current_setting('app.facility_id', true);
  for facility in select distinct correction.facility_id from ocr.reading_corrections correction loop
    exit when removed >= requested_limit;
    perform set_config('app.facility_id', facility::text, true);
    delete from ocr.reading_corrections old_row
     where old_row.id in (
       select correction.id from ocr.reading_corrections correction
         join ocr.extractions extraction on extraction.id = correction.extraction_id
        where correction.facility_id = facility and extraction.structured_payload = '{}'::jsonb
        limit requested_limit - removed);
    get diagnostics deleted = row_count;
    removed := removed + deleted;
  end loop;
  perform set_config('app.facility_id', coalesce(session_facility, ''), true);
  -- Rows no 7-day deletion will ever reach are never left without a word.
  if removed = 0 and row_security_active('ehr.documents') and exists (select 1 from ocr.reading_corrections) then
    raise exception using errcode = '55000',
      message = 'OCR reading corrections cannot be deleted with their reading: the owner of the OCR functions does not bypass row-level security, so the 7-day deletion finds no document';
  end if;
  return removed;
end
$$;

-- What a check could not do, done: a document with a mark and a review or a
-- reading nobody looked at loses what it has, and so does one that a patient
-- confirmation saved after its check makes sensitive. One page of the marked
-- documents a call, in the order of their ids, so that each call is short
-- and commits on its own. Its owner's limits: half a second for a lock.
create function ocr.purge_unchecked_learning(requested_limit integer, requested_after uuid)
returns table (documents integer, pending integer, last_document uuid)
language plpgsql volatile security definer
set search_path = pg_catalog, ocr, auth, platform, pg_temp
set lock_timeout = '500ms'
as $$
declare
  actor_account uuid := auth.account_id_for_subject(platform.current_actor_subject());
  started timestamptz := clock_timestamp();
  session_facility text;
  seen integer := 0;
  candidate record;
  unchecked boolean;
begin
  if actor_account is null or not auth.account_has_active_role(actor_account, 'ocr_worker') then
    raise exception using errcode = '42501', message = 'Authorized OCR workload context is required';
  end if;
  if requested_limit is null or requested_limit not between 1 and 1000 then
    raise exception using errcode = '22023', message = 'Invalid purge limit';
  end if;
  documents := 0;
  pending := 0;
  -- The reviews and readings are read under their facility policy, one
  -- document's facility at a time; the session is restored afterwards.
  session_facility := current_setting('app.facility_id', true);
  for candidate in
    select mark.document_id, min(mark.facility_id::text) as facility, bool_or(mark.reading_unchecked) as flagged,
           max(mark.checked_at) as checked_at
      from ocr.learning_checked_reviews mark
     where requested_after is null or mark.document_id > requested_after
     group by mark.document_id
     order by mark.document_id
     limit requested_limit
  loop
    -- A call that waited for many busy documents, or ran for 10 seconds, stops here; the next one goes on from it.
    exit when pending >= 20 or clock_timestamp() > started + interval '10 seconds';
    seen := seen + 1;
    last_document := candidate.document_id;
    perform set_config('app.facility_id', candidate.facility, true);
    begin
      unchecked := candidate.flagged
         or exists (select 1 from ocr.jobs job join ocr.validations validation on validation.job_id = job.id
                     where job.document_id = candidate.document_id
                       and validation.created_at < clock_timestamp() - interval '10 minutes'
                       and not exists (select 1 from ocr.learning_checked_reviews mark
                                        where mark.validation_id = validation.id))
         or ocr.learning_reading_unchecked(candidate.document_id, null);
      -- The website asks for the patient confirmation once a review is saved: after the check, or while it runs
      -- (hence the 10 minutes).
      if unchecked
         or exists (select 1 from ocr.jobs job join ocr.patient_confirmations confirmation on confirmation.job_id = job.id
                     where job.document_id = candidate.document_id
                       and confirmation.created_at > candidate.checked_at - interval '10 minutes') then
        if pg_catalog.pg_try_advisory_xact_lock(
             pg_catalog.hashtextextended('hid.ocr.learning.document:' || candidate.document_id, 0)) then
          -- The word check is slow, so only a new confirmation asks for it; a clean document's marks take the time of
          -- this check, so that later rounds do not ask again.
          if unchecked or ocr.reading_document_sensitive(candidate.document_id) then
            perform ocr.learning_forget_document(candidate.document_id);
            documents := documents + 1;
          else
            update ocr.learning_checked_reviews mark set checked_at = clock_timestamp()
             where mark.document_id = candidate.document_id;
          end if;
        else
          pending := pending + 1;
        end if;
      end if;
    exception when others then
      -- One document that fails keeps no other from its turn; it is tried again in a later round.
      pending := pending + 1;
    end;
  end loop;
  perform set_config('app.facility_id', coalesce(session_facility, ''), true);
  -- NULL once no marked document is left after these.
  if seen = 0 or not exists (select 1 from ocr.learning_checked_reviews mark where mark.document_id > last_document) then
    last_document := null;
  end if;
  return next;
end
$$;

-- Whether the session's facility holds fictional records only: one of the
-- sealed demo (0098) or sealed QA (0123) tenant's facilities. ocr-api asks it
-- before recording anything in its test_facilities mode.
create function ocr.correction_capture_test_facility()
returns boolean
language sql stable security definer
set search_path = pg_catalog, ocr, identity, platform, pg_temp
as $$
  select coalesce(identity.sealed_demo_facility(platform.current_facility_id())
    or identity.sealed_qa_facility(platform.current_facility_id()), false)
$$;

-- 0172's record command, taking the five content-free keys too.
create or replace function ocr.record_correction_observations(requested_validation_id uuid,
  requested_observations jsonb)
returns integer
language plpgsql volatile security definer
set search_path = pg_catalog, ocr, auth, platform, pg_temp
as $$
declare
  actor_subject text := platform.current_actor_subject();
  actor_account uuid := platform.current_account_id();
  session_facility uuid := platform.current_facility_id();
  session_membership uuid := platform.current_membership_id();
  learning_key bytea;
  added integer;
begin
  if requested_validation_id is null or actor_account is null or session_facility is null
     or session_membership is null
     or not coalesce(auth.membership_has_permission(actor_subject, session_membership, session_facility,
       'ocr.validation.write'), false) then
    raise exception using errcode = '42501', message = 'OCR validation access is required';
  end if;
  if not exists (
       select 1 from ocr.validations validation
        where validation.id = requested_validation_id and validation.facility_id = session_facility
          and validation.validated_by_membership_id = session_membership
          and validation.validated_by = actor_account and validation.disposition = 'validated'
          and validation.created_at > clock_timestamp() - interval '10 minutes') then
    raise exception using errcode = 'P0002', message = 'Validation not found';
  end if;
  if ocr.learning_review_document(requested_validation_id) is null then
    raise exception using errcode = '55000', message = 'The OCR review was not checked for sensitive classes';
  end if;
  if requested_observations is null or jsonb_typeof(requested_observations) <> 'array'
     or jsonb_array_length(requested_observations) > 200
     or exists (
       select 1 from jsonb_array_elements(requested_observations) entry
        where jsonb_typeof(entry) <> 'object'
           or coalesce((select array_agg(key order by key collate "C") from jsonb_object_keys(entry) key),
                '{}'::text[]) not in (array['contextDigest', 'field', 'itemId', 'readDigest', 'suggestValue'],
                array['contextDigest', 'doseSpecificFlag', 'field', 'hardPage', 'itemId', 'readBy', 'readDigest',
                  'readingConfidence', 'sourceHandwritten', 'suggestValue'])
           or jsonb_typeof(entry -> 'itemId') <> 'string'
           or jsonb_typeof(entry -> 'field') <> 'string'
           or entry ->> 'field' not in ('name', 'strength', 'frequency', 'test', 'unit', 'diagnosis')
           or jsonb_typeof(entry -> 'readDigest') <> 'string'
           or entry ->> 'readDigest' !~ '^[0-9a-f]{64}$'
           -- A strength, frequency or unit names the medicine or test it was read beside; nothing else does.
           or case when entry ->> 'field' in ('strength', 'frequency', 'unit')
                then coalesce(jsonb_typeof(entry -> 'contextDigest') <> 'string'
                  or entry ->> 'contextDigest' !~ '^[0-9a-f]{64}$', true)
                else coalesce(jsonb_typeof(entry -> 'contextDigest') <> 'null', true) end
           or jsonb_typeof(entry -> 'suggestValue') not in ('string', 'null')
           or (jsonb_typeof(entry -> 'suggestValue') = 'string'
               and (length(entry ->> 'suggestValue') not between 1 and 120
                    or entry ->> 'suggestValue' !~ '^[A-Za-z0-9][A-Za-z0-9 .,+/%()''-]*$'
                    or ocr.learning_value_sensitive(entry ->> 'suggestValue')))
           or (entry ? 'sourceHandwritten' and jsonb_typeof(entry -> 'sourceHandwritten') not in ('boolean', 'null'))
           or (entry ? 'doseSpecificFlag' and jsonb_typeof(entry -> 'doseSpecificFlag') not in ('boolean', 'null'))
           or (entry ? 'hardPage' and jsonb_typeof(entry -> 'hardPage') not in ('boolean', 'null'))
           or (entry ? 'readingConfidence' and jsonb_typeof(entry -> 'readingConfidence') <> 'null'
               and coalesce(entry ->> 'readingConfidence', '') not in ('clear', 'check_carefully'))
           or (entry ? 'readBy' and jsonb_typeof(entry -> 'readBy') <> 'null'
               and coalesce(entry ->> 'readBy', '') not in ('first_pass', 'reread'))) then
    raise exception using errcode = '22023', message = 'Invalid OCR correction observations';
  end if;
  select key_row.key into strict learning_key from ocr.learning_key key_row where key_row.id = 1;
  insert into ocr.correction_observations
    (facility_id, field_class, read_digest, suggest_value, staff_key, validation_key, source_handwritten,
     reading_confidence, dose_specific_flag, read_by, hard_page)
  select session_facility, entry ->> 'field',
         public.hmac(decode(entry ->> 'readDigest', 'hex')
           || coalesce(decode(entry ->> 'contextDigest', 'hex'), ''::bytea), learning_key, 'sha256'),
         entry ->> 'suggestValue',
         public.hmac(convert_to(actor_account::text, 'UTF8'), learning_key, 'sha256'),
         public.hmac(convert_to(requested_validation_id::text, 'UTF8'), learning_key, 'sha256'),
         case when jsonb_typeof(entry -> 'sourceHandwritten') = 'boolean'
           then (entry ->> 'sourceHandwritten')::boolean end,
         case when jsonb_typeof(entry -> 'readingConfidence') = 'string' then entry ->> 'readingConfidence' end,
         case when jsonb_typeof(entry -> 'doseSpecificFlag') = 'boolean'
           then (entry ->> 'doseSpecificFlag')::boolean end,
         case when jsonb_typeof(entry -> 'readBy') = 'string' then entry ->> 'readBy' end,
         case when jsonb_typeof(entry -> 'hardPage') = 'boolean' then (entry ->> 'hardPage')::boolean end
    from jsonb_array_elements(requested_observations) entry
   where ocr.learning_item_teaches(requested_validation_id, entry ->> 'itemId', entry ->> 'field')
  on conflict (validation_key, field_class, read_digest) do nothing;
  get diagnostics added = row_count;
  -- Retention: 180 days (the evidence window). The worker's sweep purges too.
  delete from ocr.correction_observations old_row
   where old_row.id in (select candidate.id from ocr.correction_observations candidate
                         where candidate.observed_on < (clock_timestamp() at time zone 'UTC')::date - 180
                         order by candidate.observed_on limit 1000);
  return added;
end
$$;

-- 0112's purge, deleting the document's reading corrections with its content.
create or replace function ocr.purge_worker_source_document(
  requested_document_id uuid, requested_deleted_versions integer, requested_correlation_id text
) returns table (outcome text, extractions integer, validations integer, confirmations integer)
language plpgsql volatile security definer
set search_path = pg_catalog, ocr, ehr, audit, auth, platform, pg_temp
as $$
declare
  actor_subject text := platform.current_actor_subject();
  actor_account uuid := auth.account_id_for_subject(actor_subject);
  document_row record;
  due_job_count integer;
  due_since timestamptz;
  session_facility text;
  blanked_extractions integer := 0;
  blanked_validations integer := 0;
  blanked_confirmations integer := 0;
  deleted_corrections integer := 0;
  already_deleted boolean;
begin
  if actor_account is null or not auth.account_has_active_role(actor_account, 'ocr_worker') then
    raise exception using errcode = '42501', message = 'Authorized OCR workload context is required';
  end if;
  if requested_document_id is null or requested_deleted_versions is null
     or requested_deleted_versions not between 0 and 100000
     or requested_correlation_id is null or length(requested_correlation_id) not between 8 and 128 then
    raise exception using errcode = '22023', message = 'Invalid OCR source deletion request';
  end if;
  select document.id, document.facility_id, document.patient_id, document.status
    into document_row from ehr.documents document where document.id = requested_document_id for update;
  if document_row.id is null then
    if row_security_active('ehr.documents') then
      raise exception using errcode = '55000',
        message = 'The OCR source purge cannot see the document: the owner of the OCR functions does not bypass row-level security';
    end if;
    raise exception using errcode = 'P0002', message = 'Document not found';
  end if;
  perform 1 from ocr.jobs job where job.document_id = document_row.id order by job.id for update;
  already_deleted := document_row.status = 'source_deleted';
  if not already_deleted then
    -- Only a document this worker claimed (the S3 deletion ran under the claim).
    if document_row.status is distinct from 'source_deleting' then
      return query select 'not_claimed'::text, 0, 0, 0;
      return;
    end if;
    select due.job_count, due.due_at into due_job_count, due_since
      from ocr.source_deletion_due(document_row.id) due;
    update ehr.documents set status = 'source_deleted', original_file_name = 'Source page deleted after 7 days',
      row_version = row_version + 1
     where id = document_row.id;
  end if;
  -- The OCR rows are read under their facility policies: name the document's
  -- facility for the blanking and restore the session afterwards.
  session_facility := current_setting('app.facility_id', true);
  perform set_config('app.facility_id', document_row.facility_id::text, true);
  -- A reading nobody looked at, or a patient confirmation ocr.purge_unchecked_learning has still to ask about, is
  -- about to lose its content: the document's marks remember that there was one.
  if exists (select 1 from ocr.learning_checked_reviews mark where mark.document_id = document_row.id)
     and (ocr.learning_reading_unchecked(document_row.id, null)
       or exists (select 1 from ocr.jobs job join ocr.patient_confirmations confirmation on confirmation.job_id = job.id
                   where job.document_id = document_row.id
                     and confirmation.created_at > (select max(mark.checked_at) from ocr.learning_checked_reviews mark
                                                     where mark.document_id = document_row.id) - interval '10 minutes')) then
    update ocr.learning_checked_reviews mark set reading_unchecked = true where mark.document_id = document_row.id;
  end if;
  update ocr.extractions extraction set raw_text = null, structured_payload = '{}'::jsonb
   where extraction.document_id = document_row.id
     and (extraction.raw_text is not null or extraction.structured_payload <> '{}'::jsonb);
  get diagnostics blanked_extractions = row_count;
  update ocr.validations validation set validated_payload = '{}'::jsonb, accepted_fields = '{}'::jsonb,
         rejected_fields = '[]'::jsonb, corrections = '[]'::jsonb, reason = 'Content deleted after 7 days'
    from ocr.jobs job
   where job.id = validation.job_id and job.document_id = document_row.id
     and (validation.validated_payload <> '{}'::jsonb or validation.accepted_fields <> '{}'::jsonb
       or validation.rejected_fields <> '[]'::jsonb or validation.corrections <> '[]'::jsonb
       or validation.reason <> 'Content deleted after 7 days');
  get diagnostics blanked_validations = row_count;
  update ocr.patient_confirmations confirmation set reason = 'Content deleted after 7 days', evidence_reference = null
    from ocr.jobs job
   where job.id = confirmation.job_id and job.document_id = document_row.id
     and (confirmation.reason <> 'Content deleted after 7 days' or confirmation.evidence_reference is not null);
  get diagnostics blanked_confirmations = row_count;
  -- The document's reading corrections go with its content.
  delete from ocr.reading_corrections reading_correction where reading_correction.document_id = document_row.id;
  get diagnostics deleted_corrections = row_count;
  -- Its marks too, now that nobody can review it again; not where a review, a reading or a
  -- confirmation of it was never looked at, which is how ocr.purge_unchecked_learning finds the document.
  delete from ocr.learning_checked_reviews mark
   where mark.document_id = document_row.id and not mark.reading_unchecked
     and not exists (select 1 from ocr.validations validation join ocr.jobs job on job.id = validation.job_id
                      where job.document_id = document_row.id
                        and not exists (select 1 from ocr.learning_checked_reviews other
                                         where other.validation_id = validation.id));
  perform set_config('app.facility_id', coalesce(session_facility, ''), true);
  if not already_deleted
     or blanked_extractions + blanked_validations + blanked_confirmations + deleted_corrections > 0 then
    insert into audit.events (
      correlation_id, actor_type, actor_subject, actor_account_id, facility_id,
      patient_id, action, outcome, resource_type, resource_id, provenance, details
    ) values (
      requested_correlation_id, 'workload', actor_subject, actor_account,
      document_row.facility_id, document_row.patient_id, 'ocr.source.deleted_after_7d', 'success',
      'document', document_row.id::text, 'application',
      jsonb_build_object('jobCount', coalesce(due_job_count,
          (select count(*)::integer from ocr.jobs job where job.document_id = document_row.id)),
        'objectVersionsDeleted', requested_deleted_versions,
        'extractionsBlanked', blanked_extractions, 'validationsBlanked', blanked_validations,
        'confirmationsBlanked', blanked_confirmations, 'readingCorrectionsDeleted', deleted_corrections,
        'alreadyDeleted', already_deleted,
        'secondsPastDue', case when due_since is null then null
          else greatest(0, floor(extract(epoch from clock_timestamp() - due_since)))::bigint end)
    );
  end if;
  return query select case when already_deleted then 'already_deleted' else 'deleted' end,
    blanked_extractions, blanked_validations, blanked_confirmations;
end
$$;

-- 4. Owners, policy, ACLs. New objects belong to the OCR functions' owner
-- (the applier, or the owner it acts as), whose policy is the table's only one.
do $$
declare
  ocr_owner name := (select pg_get_userbyid(relowner) from pg_class where oid = 'ocr.jobs'::regclass);
begin
  if ocr_owner <> current_user then
    execute format('alter table ocr.reading_corrections owner to %I', ocr_owner);
    execute format('alter function ocr.reading_box(jsonb) owner to %I', ocr_owner);
    execute format('alter function ocr.reading_document_sensitive(uuid) owner to %I', ocr_owner);
    execute format('alter function ocr.learning_reading_unchecked(uuid,uuid) owner to %I', ocr_owner);
    execute format('alter function ocr.reading_corrections_append_only() owner to %I', ocr_owner);
    execute format('alter function ocr.reading_corrections_delete_check() owner to %I', ocr_owner);
    execute format('alter function ocr.learning_forget_document(uuid) owner to %I', ocr_owner);
    execute format('alter function ocr.learning_review_check(uuid,boolean) owner to %I', ocr_owner);
    execute format('alter function ocr.purge_unchecked_learning(integer,uuid) owner to %I', ocr_owner);
    execute format('alter function ocr.record_reading_corrections(uuid,jsonb) owner to %I', ocr_owner);
    execute format('alter function ocr.purge_deleted_reading_corrections(integer) owner to %I', ocr_owner);
    execute format('alter function ocr.correction_capture_test_facility() owner to %I', ocr_owner);
  end if;
end
$$;
-- The policy compares the running role with the table's owner, not with a
-- name written here.
create policy reading_corrections_owner on ocr.reading_corrections for all
  using (current_user = (select pg_get_userbyid(relation.relowner) from pg_class relation
                          where relation.oid = 'ocr.reading_corrections'::regclass))
  with check (current_user = (select pg_get_userbyid(relation.relowner) from pg_class relation
                               where relation.oid = 'ocr.reading_corrections'::regclass));

revoke all on function ocr.reading_box(jsonb), ocr.reading_document_sensitive(uuid),
  ocr.learning_reading_unchecked(uuid,uuid),
  ocr.reading_corrections_append_only(), ocr.reading_corrections_delete_check(),
  ocr.learning_forget_document(uuid), ocr.learning_review_check(uuid,boolean),
  ocr.purge_unchecked_learning(integer,uuid),
  ocr.record_reading_corrections(uuid,jsonb), ocr.purge_deleted_reading_corrections(integer),
  ocr.correction_capture_test_facility() from public;

comment on function ocr.learning_review_check(uuid,boolean) is
  '0174: ocr-api asks before anything of one of its own reviews (accepted or rejected, of the last 10 minutes) is recorded: true, with a mark, when ocr-api found it clean and no reading or review of the document is sensitive and none was left unlooked at; else false, and everything the document''s reviews recorded is deleted.';
comment on function ocr.learning_forget_document(uuid) is
  '0174: deletes the corrections, observations, showings and marks of every review of a document and judges the rules they helped again. Granted to no role.';
comment on function ocr.purge_unchecked_learning(integer,uuid) is
  '0174: the OCR worker deletes what a document has when one of its reviews was never checked or one of its readings was never looked at, or a patient confirmation saved after its check makes it sensitive; one page of the marked documents, after the document named; answers how many documents, how many are left for a later round, and the last one looked at (NULL at the end).';
comment on function ocr.learning_reading_unchecked(uuid,uuid) is
  '0174: whether a document has a reading with content, but for the one named, that no review marked as checked was made of. Granted to no role.';
comment on function ocr.record_reading_corrections(uuid,jsonb) is
  '0174: ocr-api records the corrected fields of one accepted validation (its own, of the last 10 minutes), matched to the reading''s items by itemId, with the value read, boxes, flags and versions taken from the reading and the value saved from the review''s accepted fields where they hold it; never a note or an unchanged field; the fields ocr-api names as only written another way are kept but never counted as misread; refused (55000) for a review not marked as checked, and where the owner does not bypass row-level security; idempotent.';
comment on function ocr.purge_deleted_reading_corrections(integer) is
  '0174: the OCR worker deletes reading corrections whose extraction''s content is already deleted, up to the limit; 55000 when rows remain that the 7-day deletion cannot reach (an owner that does not bypass row-level security).';
comment on function ocr.reading_document_sensitive(uuid) is
  '0174: whether any reading, review or patient confirmation of the document, the name of a field in it or the name of the uploaded file holds a value of a sensitive class (ocr.learning_value_sensitive), or the document cannot be seen. Granted to no role.';
comment on function ocr.reading_corrections_delete_check() is
  '0174: a delete from ocr.reading_corrections is refused unless the OCR functions'' owner makes it and each row''s reading content is already deleted or its document is sensitive.';
comment on function ocr.correction_capture_test_facility() is
  '0174: whether the session''s facility is a sealed demo (0098) or sealed QA (0123) facility, which hold fictional records only; ocr-api records corrections in its test_facilities mode only where this is true.';
comment on function ocr.reading_box(jsonb) is
  '0174: a page-fraction box (left, top, width, height, each 0 to 1) or NULL. Granted to no role.';
comment on function ocr.reading_corrections_append_only() is
  '0174: ocr.reading_corrections is append-only: refuses every update and truncate.';
comment on function ocr.record_correction_observations(uuid,jsonb) is
  '0172 (0174: five content-free keys): ocr-api records the corrected fields of one validation (digest of the value read, closed-list value saved or NULL, staff HMAC, and whether the item was handwritten, its confidence, a dose-specific check, who read it and a hard page), after the validation committed, in its own transaction; purges rows older than 180 days.';
comment on function ocr.purge_worker_source_document(uuid,integer,text) is
  '0112 (0174: also deletes the document''s reading corrections, and says so with 55000 when its owner cannot see the document): the OCR worker purges a claimed document''s OCR content after deleting its source in S3.';

-- Grants (the same in runtime-grants.sql's 0174 block). A release applies only
-- migrations, so the roles that already exist get them here; on a fresh
-- database the role bootstrap makes them.
do $$
declare
  wanted record;
begin
  for wanted in
    select * from (values
      ('hid_ocr_runtime', 'usage on schema ocr'),
      ('hid_ocr_worker', 'usage on schema ocr'),
      ('hid_ocr_runtime', 'execute on function ocr.learning_review_check(uuid,boolean)'),
      ('hid_ocr_runtime', 'execute on function ocr.record_reading_corrections(uuid,jsonb)'),
      ('hid_ocr_worker', 'execute on function ocr.purge_unchecked_learning(integer,uuid)'),
      ('hid_ocr_runtime', 'execute on function ocr.correction_capture_test_facility()'),
      ('hid_ocr_worker', 'execute on function ocr.purge_deleted_reading_corrections(integer)'))
      grant_row(grantee, privilege)
     where exists (select 1 from pg_roles where rolname = grant_row.grantee)
  loop
    execute format('grant %s to %I', wanted.privilege, wanted.grantee);
  end loop;
end
$$;

-- 5. Post-checks.
do $$
declare
  mismatch text;
  ocr_owner oid := (select relowner from pg_class where oid = 'ocr.jobs'::regclass);
begin
  select string_agg(proc.oid::regprocedure::text, ', ') into mismatch
    from pg_proc proc
   where proc.oid in ('ocr.record_reading_corrections(uuid,jsonb)'::regprocedure,
       'ocr.learning_review_check(uuid,boolean)'::regprocedure,
       'ocr.purge_unchecked_learning(integer,uuid)'::regprocedure,
       'ocr.purge_deleted_reading_corrections(integer)'::regprocedure,
       'ocr.correction_capture_test_facility()'::regprocedure,
       'ocr.record_correction_observations(uuid,jsonb)'::regprocedure,
       'ocr.purge_worker_source_document(uuid,integer,text)'::regprocedure)
     and (not proc.prosecdef or proc.proowner <> ocr_owner or proc.proconfig is null
          or proc.proconfig[1] not like 'search_path=pg_catalog, ocr, %');
  if mismatch is not null then mismatch := 'attributes of ' || mismatch; end if;
  if mismatch is null and (select count(*) from pg_proc proc
        where proc.oid in ('ocr.reading_box(jsonb)'::regprocedure,
            'ocr.reading_document_sensitive(uuid)'::regprocedure,
            'ocr.learning_reading_unchecked(uuid,uuid)'::regprocedure,
            'ocr.learning_forget_document(uuid)'::regprocedure,
            'ocr.reading_corrections_append_only()'::regprocedure,
            'ocr.reading_corrections_delete_check()'::regprocedure)
          and not proc.prosecdef and proc.proowner = ocr_owner and proc.proconfig is not null) <> 6 then
    mismatch := 'attributes of ocr.reading_box(jsonb), ocr.reading_document_sensitive(uuid), '
      || 'ocr.learning_reading_unchecked(uuid,uuid), '
      || 'ocr.learning_forget_document(uuid) or a trigger function';
  end if;
  if mismatch is null then
    select string_agg(format('%s to %s', proc.oid::regprocedure, coalesce(grantee.rolname, 'PUBLIC')), '; ')
      into mismatch
      from pg_proc proc, aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) privilege
      left join pg_roles grantee on grantee.oid = privilege.grantee
     where proc.pronamespace = 'ocr'::regnamespace
       and proc.proname in ('record_reading_corrections', 'purge_deleted_reading_corrections', 'reading_box',
         'reading_document_sensitive', 'reading_corrections_append_only', 'reading_corrections_delete_check',
         'record_correction_observations', 'purge_worker_source_document',
         'correction_capture_test_facility', 'learning_forget_document', 'learning_review_check',
         'purge_unchecked_learning', 'learning_reading_unchecked')
       and privilege.grantee <> proc.proowner
       and (proc.proname, coalesce(grantee.rolname, 'PUBLIC')) not in (
         ('record_reading_corrections', 'hid_ocr_runtime'),
         ('learning_review_check', 'hid_ocr_runtime'),
         ('purge_unchecked_learning', 'hid_ocr_worker'),
         ('correction_capture_test_facility', 'hid_ocr_runtime'),
         ('purge_deleted_reading_corrections', 'hid_ocr_worker'),
         ('record_correction_observations', 'hid_ocr_runtime'),
         ('purge_worker_source_document', 'hid_ocr_worker'));
    if mismatch is not null then mismatch := 'unexpected EXECUTE: ' || mismatch; end if;
  end if;
  if mismatch is null and not exists (
       select 1 from pg_class class_row
        where class_row.oid = 'ocr.reading_corrections'::regclass
          and class_row.relowner = ocr_owner and class_row.relrowsecurity and class_row.relforcerowsecurity
          and (select count(*) from pg_policy policy_row where policy_row.polrelid = class_row.oid) = 1
          and not exists (select 1 from aclexplode(coalesce(class_row.relacl, acldefault('r', class_row.relowner))) privilege
                           where privilege.grantee <> class_row.relowner)) then
    mismatch := 'the owner, row-level security, policy or ACL of ocr.reading_corrections';
  end if;
  if mismatch is null and (select count(*) from pg_trigger trigger_row
        where trigger_row.tgrelid = 'ocr.reading_corrections'::regclass and not trigger_row.tgisinternal
          and trigger_row.tgenabled = 'O'
          and (trigger_row.tgname, trigger_row.tgfoid) in (
            ('ocr_reading_corrections_append_only', 'ocr.reading_corrections_append_only()'::regprocedure),
            ('ocr_reading_corrections_no_truncate', 'ocr.reading_corrections_append_only()'::regprocedure),
            ('ocr_reading_corrections_delete_check', 'ocr.reading_corrections_delete_check()'::regprocedure))) <> 3 then
    mismatch := 'the append-only triggers of ocr.reading_corrections';
  end if;
  if mismatch is not null then
    raise exception using errcode = '55000', message = format('0174: post-check failed: %s', mismatch);
  end if;
end;
$$;
