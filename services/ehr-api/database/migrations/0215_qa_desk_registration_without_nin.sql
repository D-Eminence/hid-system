-- QA item 1 (provisional 0215): the front desk of a QA facility registers a
-- patient without a NIN, as a real facility's desk does, and every patient it
-- creates is a sealed QA patient. The sealed demo facility stays refused.
-- Written on staging-novu-ci-20261005 at 9cff1f1a (0001-0165); it applies
-- after release J's 0166-0174, none of which replaces a body this file
-- replaces or reads (measured on a copy at 0174: the three bodies, the
-- seal helpers and the members table are as 0164 leaves them). The number is
-- provisional. No migration number appears inside a function body this file
-- writes, so renumbering keeps every md5; its messages start with the number
-- (the runner's dry run reads a busy refusal by it), as 0174's do. The
-- declaration in config/production-schema-compatibility.json is not part of
-- this file.
--
-- Why: the owner, through the coordinator on 5 December 2026 (hid-system
-- #258, comment 7427961297; assignment 7427965685): "make everything work on
-- QAs. accross all apps", with the Demo tenant kept sealed. 0123 D9 ("no new
-- patient is created inside QA") is lifted for registration without a NIN
-- only, the way 0145 D10 lifts it for unknown records: the new patient is
-- added to identity.sealed_qa_members in the same transaction, by the owner,
-- right after its patient row and before anything refers to it. So a QA desk
-- never makes a real patient, and a failure anywhere leaves no patient.
--
-- WHAT IT DOES (nothing else)
-- Q1 identity.register_patient_without_nin (0145's body):
--    refused at the sealed demo facility only (42501
--    NO_NIN_REGISTRATION_SEALED_FACILITY, the same code and message);
--    at a QA facility (identity.sealed_qa_facility, read once into qa_desk)
--    the patient it creates is inserted into identity.sealed_qa_members
--    ('patient') right after its identity.patients row and before its case,
--    contacts, phone lookup, events and outbox row (0145 D10's step and
--    place); a registration without a NIN creates no account and no
--    identifier, so the patient is the only member written;
--    possible duplicates are read on the desk's own side: a candidate (by
--    name and date of birth, sign-in phone, desk-recorded phone, an
--    identified unknown record's held phone, or the stated Health ID) is a
--    sealed QA patient at a QA facility and a real patient at a real one;
--    another facility's unknown record named by the stated Health ID, an
--    open registration without a NIN and an unknown record in review count
--    only when their facility is on the desk's side. A sealed demo patient
--    or facility never counts. At a real facility every rule reads exactly
--    what it read before;
--    the audit row of a QA facility's registration adds sealedQa: true; a
--    real facility's keeps exactly its keys.
-- Q2 identity.review_patient_without_nin (0130's body): create_new is
--    refused at the sealed demo facility (42501
--    NO_NIN_REGISTRATION_SEALED_FACILITY; no case without a NIN can arise
--    there, so this only guards the rule); at a QA facility the patient it
--    creates is a sealed QA patient, inserted right after its patient row
--    (0145 D10's words). link_existing already takes only a candidate on the
--    case's side of both seals; reject creates nothing.
-- Q3 identity.appointment_sms_claim (0156's body): a queued reminder SMS of a
--    sealed QA patient is closed unsent (failed, SEALED_QA_PATIENT) by the
--    closing pass at any hour, and is never leased, so no reminder SMS goes
--    to a phone a QA desk typed. A real patient's is claimed as before. The
--    clock line stays byte for byte.
-- Each is CREATE OR REPLACE from its live definition with text replacements,
-- each anchor found exactly once, so owner, ACL, SECURITY DEFINER,
-- volatility, language and search_path stay as they are. The three comments
-- say the same. No table, column, policy, trigger, grant or row changes, and
-- no audit row is written (no data changes).
--
-- Locks: ACCESS SHARE on identity.sealed_qa_members and nothing else. The
-- members table's precondition reads its column default, check and policy as
-- PostgreSQL prints them, and printing them opens the table. ACCESS SHARE
-- waits only for ACCESS EXCLUSIVE (a schema change), so no reader or writer of
-- any table waits for this file. It is taken first, NOWAIT, in one attempt
-- made up to 50 times 100 ms apart (about 5 seconds), then 55P03 "0215: ...
-- stayed busy for 5 seconds; nothing applied; run the release again at a
-- quieter time"; when this transaction already holds an earlier migration's
-- locks that stop other sessions (the runner's dry run applies every pending
-- file in one transaction), one attempt, no sleep ("... so it does not wait;
-- nothing applied; ..."). Both are the busy refusals the runner's dry run
-- retries. The rest reads the catalogs and replaces three plpgsql bodies
-- (their pg_proc rows); a plpgsql body is not analysed when it is created, so
-- no other table is opened, and a call already running finishes on the old
-- body. A concurrent replacement of one of these functions is not NOWAIT: the
-- runner's lock_timeout (5 s) ends it (55P03 lock timeout; nothing applied).
-- Measured with pg_locks before commit and with a second session holding
-- every other table (qa-desk-registration-migration.integration.sql).
--
-- Before this file no QA facility can hold a case, contact or phone lookup
-- without a NIN (both functions refuse it), so nothing already written needs
-- a change.
--
-- What waits: identity-api in the same pull request (withoutNin.enabled is
-- false at the demo facility only; deploy it after this file is live); the
-- website's Create record (Lekan) follows withoutNin.enabled; class B
-- (verified phones for a QA patient's SMS, QoreID at QA); item 18 (a QA desk's
-- patients get ordinary 6-character Health IDs); item 16 (support's lists show
-- QA cases without a label); the final number; the declaration. The reminder
-- sweep (ehr.appointment_send_reminders) is not changed: with the SMS control
-- on it still queues a QA patient's SMS, which the claim closes unsent.
--
-- Old services on this schema: today's identity-api sends a QA desk's
-- registration to the database, which now registers it. An identity-api that
-- answers withoutNin.enabled false at every sealed facility hides a desk that
-- works (harmless). This branch's identity-api before this file offers a QA
-- desk a registration the database still refuses: hence the deploy order.
--
-- Undo (not in the ledger; by hand, only if the owner signs it): put the
-- three bodies back from their definitions with the replacements reversed
-- (the post-check's reverse replacement gives exactly the pinned before
-- md5s), and the three comments back as 0145, 0130 and 0156 wrote them. QA
-- patients registered meanwhile stay sealed QA patients (membership is
-- permanent), with their cases, contacts and phone lookups on the QA side;
-- SMS rows closed SEALED_QA_PATIENT stay closed. QA desks are then refused
-- again.
--
-- The whole file is one statement (do $qadesk$), so whatever raises in it,
-- however the file is run, applies nothing:
-- 0. The applier is the owner of the register command or inherits from it
--    (42501); markers of the files whose objects it uses (55000): 0123
--    (identity.sealed_qa_members), 0130 (identity.no_nin_case_writes), 0145
--    (identity.unknown_patients), 0156 (ehr.appointment_sms_outbox) and the
--    three functions; one owner for the three functions and the members
--    table (42501; so the member insert runs as the table's owner, outside
--    its policy, as 0145 D10's does); then the lock (above). Nothing
--    applied.
-- 1. Preconditions (55000; nothing applied):
--    a. not applied yet: "0215: already applied" when the three bodies are
--       at their after-md5s with their settings and comments; "0215: the
--       schema is not in the reviewed state" when any body is at its
--       after-md5 or holds this file's text (qa_desk, SEALED_QA_PATIENT, the
--       review's member insert) otherwise;
--    b. the three bodies at their before-md5s, each anchor once; the five
--       unchanged helpers they call or the member insert runs
--       (identity.sealed_qa_facility, sealed_qa_patient,
--       sealed_demo_facility, sealed_demo_patient, sealed_qa_members_not_demo)
--       at their md5s; each function plpgsql, volatile, SECURITY DEFINER,
--       search_path pg_catalog, pg_temp, and EXECUTE only for
--       hid_identity_runtime (granted by the owner, no grant option, no
--       PUBLIC; none where that role does not exist yet, as in a fresh
--       build);
--    c. identity.sealed_qa_members as 0123 made it: its columns, primary key
--       and kind check, row-level security enabled and not forced, its one
--       policy (the owner only, for every command), its three triggers
--       enabled, no privilege for any role but its owner.
-- 2. Q1-Q3 and the three comments.
-- 3. Post-checks: each body at its after-md5, exactly the old body with the
--    replacements (forward and reversed), each inserted text once, no number
--    added; owner, ACL, SECURITY DEFINER, volatility, language and settings
--    unchanged; the members table unchanged; the comments.

do $qadesk$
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
  -- The three functions: key, signature, md5 of pg_proc.prosrc before and after this file.
  targets constant text[][] := array[
    ['register', 'identity.register_patient_without_nin(uuid,text,text,date,text,text,text,bytea,bytea,text,text,text,text,text)',
     '9d52fa7bac6a2eeb0761104ebba2a4ed', '39d42cc814ef02db8da5c859c5fb44a8'],
    ['review', 'identity.review_patient_without_nin(uuid,bigint,text,uuid,text,text,text,text)',
     '3882239423c8ff89004346b744d1fa50', '007d8498a994362ba1b5b063183e21e7'],
    ['claim', 'identity.appointment_sms_claim(text,integer)',
     '1bab230716405b689cd27271ad45f7cd', '1bd6efd9c91e65189edd756ad3613bf7']];
  -- Their language, volatility, SECURITY DEFINER, settings and grants (to roles other than the owner):
  -- "language|volatility|definer|settings|grantee:privilege[*]/grantor", * marking WITH GRANT OPTION and the
  -- grantor written 'owner' when it is the function's owner. Without the runtime role (a fresh build creates the
  -- runtime roles after the migrations) no grant.
  expected_settings constant text := 'plpgsql|v|true|search_path=pg_catalog, pg_temp|hid_identity_runtime:EXECUTE/owner';
  -- The helpers the new bodies call, or the member insert runs, unchanged: md5 of pg_proc.prosrc.
  helpers constant text[][] := array[
    ['identity.sealed_qa_facility(uuid)', 'fe9846d94cd744bf37c3f72053d9931f'],
    ['identity.sealed_qa_patient(uuid)', '1728c2ed495d2255accfba6260571a97'],
    ['identity.sealed_demo_facility(uuid)', 'd91d91c1d3e1a455e49c5960f313a6e7'],
    ['identity.sealed_demo_patient(uuid)', '18fc6ced32fbc0803f56b4870b1de762'],
    ['identity.sealed_qa_members_not_demo()', 'b306df4f70f9d207467cedbf75a5c7aa']];
  -- The replacements, in order: the function's key, the text found exactly once, the text put in its place.
  edits constant text[][] := array[
    -- Q1 the register command.
    ['register',
     E'  stated_unknown_record uuid; -- 0145: another facility''s unknown record, by the stated Health ID\n',
     E'  stated_unknown_record uuid; -- 0145: another facility''s unknown record, by the stated Health ID\n'
     || E'  qa_desk boolean; -- a QA facility''s desk: the patients it creates are sealed QA patients\n'],
    ['register',
     E'  if identity.sealed_demo_facility(actor_facility) or identity.sealed_qa_facility(actor_facility) then\n'
     || E'    raise exception using errcode = ''42501'', message = ''NO_NIN_REGISTRATION_SEALED_FACILITY'';\n'
     || E'  end if;\n',
     E'  -- The sealed demo facility registers no one. A QA facility registers on its own side: the patient it\n'
     || E'  -- creates is a sealed QA patient, and only QA patients, cases and records count as possible duplicates.\n'
     || E'  if identity.sealed_demo_facility(actor_facility) then\n'
     || E'    raise exception using errcode = ''42501'', message = ''NO_NIN_REGISTRATION_SEALED_FACILITY'';\n'
     || E'  end if;\n'
     || E'  qa_desk := identity.sealed_qa_facility(actor_facility);\n'],
    ['register',
     E'  -- and the audit row names the record. A sealed record never counts (this\n'
     || E'  -- facility is not sealed).\n',
     E'  -- and the audit row names the record. Only a record on this facility''s\n'
     || E'  -- side counts (a QA record at a QA facility, a real one at a real facility).\n'],
    ['register',
     E'       and not identity.sealed_demo_patient(patient.id) and not identity.sealed_qa_patient(patient.id);\n',
     E'       and not identity.sealed_demo_patient(patient.id) and identity.sealed_qa_patient(patient.id) = qa_desk;\n'],
    ['register',
     E'       -- This facility is not sealed (refused above), so a sealed demo or QA\n'
     || E'       -- patient is never a candidate here.\n'
     || E'       where not identity.sealed_demo_patient(hits.patient_id)\n'
     || E'         and not identity.sealed_qa_patient(hits.patient_id)\n',
     E'       -- Candidates on this facility''s side only: QA patients at a QA facility,\n'
     || E'       -- real ones at a real facility (the demo facility is refused above).\n'
     || E'       where not identity.sealed_demo_patient(hits.patient_id)\n'
     || E'         and identity.sealed_qa_patient(hits.patient_id) = qa_desk\n'],
    ['register',
     E'  -- Open registrations without a NIN that look like the same person.\n'
     || E'  select count(*)::integer into open_cases\n'
     || E'    from identity.registration_cases registration\n'
     || E'   where registration.identity_evidence = ''none'' and registration.status = ''review_required''\n',
     E'  -- Open registrations without a NIN that look like the same person, at\n'
     || E'  -- facilities on this facility''s side (QA at a QA facility, real at a real one).\n'
     || E'  select count(*)::integer into open_cases\n'
     || E'    from identity.registration_cases registration\n'
     || E'   where registration.identity_evidence = ''none'' and registration.status = ''review_required''\n'
     || E'     and identity.sealed_qa_facility(registration.facility_id) = qa_desk\n'
     || E'     and not identity.sealed_demo_facility(registration.facility_id)\n'],
    ['register',
     E'  -- person (a real facility''s only: this facility is not sealed).\n',
     E'  -- person, at a facility on this facility''s side only.\n'],
    ['register',
     E'       and not identity.sealed_qa_facility(held.facility_id) and not identity.sealed_demo_facility(held.facility_id)\n',
     E'       and identity.sealed_qa_facility(held.facility_id) = qa_desk and not identity.sealed_demo_facility(held.facility_id)\n'],
    ['register',
     E'            requested_dob, requested_gender, ''active'', ''hid-desk-registration'');\n',
     E'            requested_dob, requested_gender, ''active'', ''hid-desk-registration'');\n'
     || E'    -- At a QA facility the new patient is a sealed QA patient, in this transaction and before anything\n'
     || E'    -- refers to it, as an unknown record made there is.\n'
     || E'    if qa_desk then\n'
     || E'      insert into identity.sealed_qa_members (member_kind, member_id) values (''patient'', new_patient);\n'
     || E'    end if;\n'],
    ['register',
     E'      ''contactRecorded'', has_contact, ''facilityDailyCount'', facility_count + 1)\n',
     E'      ''contactRecorded'', has_contact, ''facilityDailyCount'', facility_count + 1)\n'
     || E'      -- A QA facility''s registration says so; a real facility''s keeps exactly its keys.\n'
     || E'      || case when qa_desk then jsonb_build_object(''sealedQa'', true) else ''{}''::jsonb end\n'],
    -- Q2 the review command.
    ['review',
     E'  elsif requested_decision = ''create_new'' then\n'
     || E'    target_patient := pg_catalog.gen_random_uuid();\n',
     E'  elsif requested_decision = ''create_new'' then\n'
     || E'    -- The sealed demo facility creates no patient (no case without a NIN can arise there).\n'
     || E'    if identity.sealed_demo_facility(actor_facility) then\n'
     || E'      raise exception using errcode = ''42501'', message = ''NO_NIN_REGISTRATION_SEALED_FACILITY'';\n'
     || E'    end if;\n'
     || E'    target_patient := pg_catalog.gen_random_uuid();\n'],
    ['review',
     E'            case_row.dob, case_row.gender, ''active'', ''hid-desk-registration'');\n',
     E'            case_row.dob, case_row.gender, ''active'', ''hid-desk-registration'');\n'
     || E'    -- At a QA facility the new patient is a sealed QA patient, in this transaction and before anything\n'
     || E'    -- refers to it.\n'
     || E'    if identity.sealed_qa_facility(actor_facility) then\n'
     || E'      insert into identity.sealed_qa_members (member_kind, member_id) values (''patient'', target_patient);\n'
     || E'    end if;\n'],
    -- Q3 the SMS claim.
    ['claim',
     E'                                      and patient.notifications_enabled) then ''PATIENT_NOT_REACHABLE''\n',
     E'                                      and patient.notifications_enabled) then ''PATIENT_NOT_REACHABLE''\n'
     || E'                  -- A sealed QA patient gets no SMS, whatever phone a QA desk recorded.\n'
     || E'                  when identity.sealed_qa_patient(candidate.patient_id) then ''SEALED_QA_PATIENT''\n'],
    ['claim',
     E'           and patient.status = ''active'' and patient.notifications_enabled\n'
     || E'         order by candidate.created_at, candidate.id\n',
     E'           and patient.status = ''active'' and patient.notifications_enabled\n'
     || E'           and not identity.sealed_qa_patient(candidate.patient_id)\n'
     || E'         order by candidate.created_at, candidate.id\n']];
  -- The comments, as this file writes them.
  register_comment constant text := '0130 (ID-2, owner Q106 of 18 November 2026), with 0145 (ID-7) and QA item 1 '
    || '(5 December 2026): the desk registers a patient without a NIN. No possible duplicate: the same desk person '
    || 'creates the patient at once (approved_new_identity, source hid-desk-registration). Any possible duplicate '
    || '(same date of birth and last name, same phone, including an identified unknown record''s held phone, the '
    || 'stated Health ID, an open registration without a NIN, or an unknown record in review whose held details '
    || 'match): review_required, for an approver. A record that is still unknown is never a candidate; a stated '
    || 'Health ID of this facility''s unknown record is refused (PATIENT_RECORD_UNKNOWN: identify it), and of another '
    || 'facility''s sends the case for review with no candidate. Phone and address required unless the reason is child '
    || '(under 18). No daily limit (owner Q109); the count at the facility today is returned for an operations alert. '
    || 'Refused at the sealed demo facility. At a QA facility the patient it creates is a sealed QA patient, written '
    || 'in the same transaction, and only QA patients, and open registrations and unknown records at QA facilities, '
    || 'count as possible duplicates; at a real facility only real ones. Audited with criteria kinds only, a replay '
    || 'too.';
  review_comment constant text := '0130 (ID-2, owner Q106 of 18 November 2026): an approver who did not create the '
    || 'case decides a registration without a NIN that has possible duplicates: create_new, link_existing (one of its '
    || 'candidates) or reject, with a written reason. Link-existing is always an approver''s decision. QA item 1 '
    || '(5 December 2026): create_new is refused at the sealed demo facility; at a QA facility the patient it creates '
    || 'is a sealed QA patient, written in the same transaction.';
  claim_comment constant text := '0156 (APPT-1): leases up to the batch (1-100) of reminder SMS to the sender (3-128 '
    || 'characters), as system:auth, only while appointment_sms_reminders_enabled is on (otherwise none), and only '
    || 'between 07:00 and 21:00 Lagos. Each with the facility name, the start time and the phone ciphertext as this '
    || 'facility records it when claimed (the newest unerased one, as the sweep and the call list take it) and its '
    || 'registration case (the associated data); a lease is always answered. Leases only a row whose appointment is '
    || 'booked, reminded since its last move and starts within 24 hours, whose patient is active with notices on, is '
    || 'not a sealed QA patient and has an unerased phone this facility recorded; lapsed leases come back; at most 5 '
    || 'attempts. A row that can never be sent is closed unsent (failed): APPOINTMENT_NOT_BOOKED, APPOINTMENT_STARTED, '
    || 'PATIENT_NOT_REACHABLE, SEALED_QA_PATIENT (QA item 1: a sealed QA patient gets no SMS, whatever phone a QA '
    || 'desk recorded), CONTACT_ERASED or ATTEMPTS_EXHAUSTED.';
  comments text[];
  -- Text only this file's bodies hold, one per function.
  marks constant text[] := array['qa_desk', 'insert into identity.sealed_qa_members', 'SEALED_QA_PATIENT'];
  settings_expected text;
  settings_now text[];
  members_before text;
  missing text;
  found_absent boolean;
  before_state jsonb := '{}';
  source text;
  replaced text;
  reversed text;
  applied_functions integer := 0;
  t integer;
  e integer;
begin
  comments := array[register_comment, review_comment, claim_comment];

  -- 0. The applier: the owner of the register command (read from the catalogs by name, so an applier without access
  -- to these schemas is refused in these words), or a role that inherits from it. Then the markers of the files whose
  -- objects this file uses (1b pins every body it reads or replaces), one owner for the three functions and the
  -- members table, and the lock.
  owner_oid := (select proc.proowner from pg_proc proc
                 where proc.pronamespace = (select namespace.oid from pg_namespace namespace
                                             where namespace.nspname = 'identity')
                   and proc.proname = 'register_patient_without_nin'
                   and array_to_string(proc.proargtypes::oid[]::regtype[], ',')
                       = 'uuid,text,text,date,text,text,text,bytea,bytea,text,text,text,text,text');
  if owner_oid is not null and not (applier = owner_oid or pg_has_role(applier, owner_oid, 'USAGE')) then
    raise exception using errcode = '42501',
      message = format('0215: %s must own, or inherit from, %s', current_user, pg_get_userbyid(owner_oid));
  end if;
  if to_regclass('identity.sealed_qa_members') is null or to_regclass('identity.no_nin_case_writes') is null
     or to_regclass('identity.unknown_patients') is null or to_regclass('ehr.appointment_sms_outbox') is null
     or to_regprocedure(targets[1][2]) is null or to_regprocedure(targets[2][2]) is null
     or to_regprocedure(targets[3][2]) is null then
    raise exception using errcode = '55000', message = '0215: 0123, 0130, 0145 and 0156 must be applied first';
  end if;
  with foreign_owned as (
         select 'identity.sealed_qa_members' as what
          where (select relation.relowner from pg_class relation
                  where relation.oid = 'identity.sealed_qa_members'::regclass) <> owner_oid
         union all
         select targets[n][2] from generate_series(2, 3) n
          where (select proc.proowner from pg_proc proc where proc.oid = to_regprocedure(targets[n][2])) <> owner_oid)
  select exists (select 1 from foreign_owned), (select string_agg(foreign_owned.what, ', ') from foreign_owned)
    into found_absent, missing;
  if found_absent then
    raise exception using errcode = '42501',
      message = format('0215: these are not owned by %s, the owner of identity.register_patient_without_nin: %s',
        coalesce(pg_get_userbyid(owner_oid), 'nobody'), missing);
  end if;

  loop
  attempt := attempt + 1;
  begin
  lock table identity.sealed_qa_members in access share mode nowait;
  exit;

  exception when lock_not_available then
    if holding then
      raise exception using errcode = '55P03',
        message = '0215: the members table this file checks (identity.sealed_qa_members) is busy, and this transaction '
          || 'already holds an earlier migration''s locks, so it does not wait; nothing applied; run the release again '
          || 'at a quieter time';
    end if;
    if attempt >= 50 then
      raise exception using errcode = '55P03',
        message = '0215: the members table this file checks (identity.sealed_qa_members) stayed busy for 5 seconds; '
          || 'nothing applied; run the release again at a quieter time';
    end if;
    perform pg_sleep(0.1);
  end;
  end loop;

  -- 1. Preconditions.
  -- The three functions' language, volatility, SECURITY DEFINER, settings and grants, in the form above, and what
  -- they must be.
  settings_expected := case when exists (select 1 from pg_roles where rolname = 'hid_identity_runtime')
                            then expected_settings
                            else regexp_replace(expected_settings, '\|hid_identity_runtime:EXECUTE/owner$', '|') end;
  select array_agg(coalesce(described.settings, 'missing') order by target_number) into settings_now
    from generate_series(1, 3) target_number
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

  -- a. Not applied yet. Applied exactly: the three bodies at their after-md5s with their settings and comments.
  if exists (select 1 from generate_series(1, 3) n
              join pg_proc proc on proc.oid = to_regprocedure(targets[n][2])
             where md5(proc.prosrc) = targets[n][4] or strpos(proc.prosrc, marks[n]) > 0) then
    if not exists (select 1 from generate_series(1, 3) n
                    left join pg_proc proc on proc.oid = to_regprocedure(targets[n][2])
                   where md5(proc.prosrc) is distinct from targets[n][4]
                      or settings_now[n] is distinct from settings_expected
                      or obj_description(proc.oid, 'pg_proc') is distinct from comments[n]) then
      raise exception using errcode = '55000', message = '0215: already applied';
    end if;
    raise exception using errcode = '55000',
      message = '0215: the schema is not in the reviewed state (a body this file replaces holds its text, or is at '
        || 'its after-md5, with other content, settings or comments than this file leaves); nothing applied';
  end if;

  -- b. The three bodies as 0001-0174 leave them, each anchor once, with their settings and grants; the helpers.
  select string_agg(listed.signature, ', ' order by listed.n) into missing
    from (select n, targets[n][2] as signature
            from generate_series(1, 3) n
            left join pg_proc proc on proc.oid = to_regprocedure(targets[n][2])
           where md5(proc.prosrc) is distinct from targets[n][3]
              or settings_now[n] is distinct from settings_expected
              or exists (select 1 from generate_series(1, array_length(edits, 1)) edit
                          where edits[edit][1] = targets[n][1]
                            and (length(proc.prosrc) - length(replace(proc.prosrc, edits[edit][2], '')))
                                / length(edits[edit][2]) is distinct from 1)
          union all
          select 3 + n, helpers[n][1]
            from generate_series(1, array_length(helpers, 1)) n
            left join pg_proc proc on proc.oid = to_regprocedure(helpers[n][1])
           where md5(proc.prosrc) is distinct from helpers[n][2]) listed;
  if missing is not null then
    raise exception using errcode = '55000',
      message = '0215: these functions are not as this file reads or replaces them: ' || missing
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
      message = '0215: identity.sealed_qa_members is not as 0123 made it (its columns, keys, row-level security, '
        || 'owner-only policy, triggers or privileges); nothing applied';
  end if;

  -- Each function's body, owner, ACL, SECURITY DEFINER, volatility, language and settings before (the post-check
  -- compares).
  select jsonb_object_agg(targets[n][1], jsonb_build_object('src', proc.prosrc, 'owner', proc.proowner::text,
           'acl', coalesce(proc.proacl::text, ''), 'definer', proc.prosecdef, 'volatile', proc.provolatile,
           'language', proc.prolang::text, 'config', coalesce(proc.proconfig::text, '')))
    into before_state
    from generate_series(1, 3) n
    join pg_proc proc on proc.oid = to_regprocedure(targets[n][2]);

  -- 2. Q1-Q3: each function from its live definition with its replacements, in order.
  for t in 1 .. 3 loop
    source := pg_get_functiondef(to_regprocedure(targets[t][2]));
    for e in 1 .. array_length(edits, 1) loop
      continue when edits[e][1] <> targets[t][1];
      if (length(source) - length(replace(source, edits[e][2], ''))) / length(edits[e][2]) <> 1 then
        raise exception using errcode = '55000',
          message = '0215: ' || targets[t][2] || ' does not read as this file replaces it; nothing applied';
      end if;
      source := replace(source, edits[e][2], edits[e][3]);
    end loop;
    execute source;
    applied_functions := applied_functions + 1;
  end loop;
  execute format('comment on function %s is %L', targets[1][2], register_comment);
  execute format('comment on function %s is %L', targets[2][2], review_comment);
  execute format('comment on function %s is %L', targets[3][2], claim_comment);

  -- 3. Post-checks.
  -- Each body: at its after-md5; exactly the old body with the replacements, forward and reversed; each inserted
  -- text once; no number added; owner, ACL, SECURITY DEFINER, volatility, language and settings unchanged.
  missing := null;
  for t in 1 .. 3 loop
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
       or strpos(source, '0215') > 0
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
  if missing is not null or applied_functions <> 3 then
    raise exception using errcode = '55000', message = '0215: post-check failed: ' || coalesce(missing, 'the functions');
  end if;
  -- The helpers and the members table unchanged.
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
      message = '0215: post-check failed: the seal helpers or identity.sealed_qa_members';
  end if;

  raise notice '0215: a QA facility''s desk registers patients without a NIN as sealed QA patients, its duplicates on its own side; the sealed demo facility is refused; a sealed QA patient''s reminder SMS is closed unsent (SEALED_QA_PATIENT).';
end
$qadesk$;
