\set ON_ERROR_STOP on
-- QA item 1 (provisional 0215): a QA facility's desk registers patients
-- without a NIN as sealed QA patients; the sealed demo facility stays refused;
-- a sealed QA patient's reminder SMS is closed unsent. The file itself, run
-- as written (psql \ir), the way the runner runs it inside its transaction.
-- Rollback-only, apart from the dblink extension below. On a migrated
-- database 0215 has run already. Every case stops the suite when it fails.
--   1. locks, first, before this transaction locks any table, with 0215
--      taken away and a second session (dblink; superuser only, since dblink
--      connects without a password only for a superuser): with every table
--      the three bodies use but identity.sealed_qa_members held ACCESS
--      EXCLUSIVE, 0215 applies at once; with the members table held, it
--      tries for about 5 seconds (timed) and refuses with 55P03 "0215: ...
--      stayed busy for 5 seconds; nothing applied; run the release again at a
--      quieter time", or at once ("... so it does not wait; ...") when this
--      transaction already holds another file's strong lock (SHARE, and
--      ACCESS EXCLUSIVE); both are the messages the runner's dry run retries,
--      and nothing is applied;
--   2. a second run answers "0215: already applied" and changes nothing;
--   3. 0215 taken away for this transaction (the three bodies back to their
--      before-md5s by the reverse replacement, the comments back): half
--      states (one body alone, one edit alone, the comments left) and every
--      precondition (markers, each body, each pinned helper, SECURITY
--      DEFINER, search_path, volatility, EXECUTE for PUBLIC, with grant
--      option or for another runtime, the members table's kind check, a
--      column default, row-level security, policy, triggers and privileges,
--      and, superuser only, another owner and an applier that does not
--      inherit the owner) refuse, nothing applied;
--   4. 0215 applies on the before bodies, taking ACCESS SHARE on the members
--      table and no other lock on a relation outside the catalogs: the bodies,
--      settings and comments the migrated database had, the members table
--      unchanged; near-complete states are not "already applied";
--   5. behaviour, with Identity's runtime role in each desk's context (as
--      the applier when it cannot take that role): the demo desk refused and
--      writing nothing; a QA desk creates a sealed QA patient with its case,
--      contacts, lookup, event, outbox row and audit row (sealedQa), and
--      nothing is left unsealed when the member insert or a later step fails;
--      a real desk answers exactly as before 0215; possible duplicates on the
--      desk's own side both ways (name and date of birth, sign-in phone,
--      desk phone, stated Health ID, another facility's unknown record,
--      an identified record's held phone), the open-case count and records
--      in review on the same side; review at a QA facility seals create_new,
--      and its member insert failing fails the decision; the demo facility's
--      create_new refused, and a demo case counted at no desk; the SMS claim
--      closes a sealed QA patient's reminder and never leases it, a real
--      patient's and a demo patient's are leased, nothing with the control
--      off. The demo cases stand in for rows no command can write today;
--   6. the callers: EXECUTE for Identity's runtime only, a staff session
--      refused by the claim, another purpose or no permission refused by the
--      desk, no runtime privilege on identity.sealed_qa_members; Identity's
--      capability read (registration-without-nin.service.ts,
--      WITHOUT_NIN_SEALED_SQL, word for word): true at the demo facility only.
-- Fictional data only; ids start e215.
set plpgsql.variable_conflict = error;

select (select rolsuper from pg_roles where rolname = current_user) as qd_superuser,
       exists (select 1 from pg_available_extensions where name = 'dblink')
         and (select rolsuper from pg_roles where rolname = current_user) as qd_dblink_usable,
       not exists (select 1 from pg_extension where extname = 'dblink') as qd_dblink_create,
       pg_has_role(current_user, 'hid_identity_api_runtime', 'SET') as qd_as_runtime \gset
-- dblink is created before the transaction and dropped again at the end.
\if :qd_dblink_usable
\if :qd_dblink_create
create extension dblink with schema public;
\endif
\endif

begin;

\set run0215 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0215_qa_desk_registration_without_nin.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'

-- A case: stops the suite at once when it fails.
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception 'qa desk registration migration suite failed: %: expected [%] got [%]', case_name, expected,
      coalesce(actual, 'null');
  end if;
  raise notice 'qadesk suite: % passed', case_name;
end
$$;
-- The runner's test for a file's own busy refusal (dry-run-attempts.mjs), or the answer.
create function pg_temp.answer(sqlstate text, message text) returns text language sql immutable as $$
  select case when sqlstate = '55P03' and message ~ '^0215: '
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              when sqlstate = '00000' then 'applied'
              else sqlstate || ' ' || message end;
$$;
-- The three functions 0215 replaces, and where each body stands: before or after 0215 (md5 of prosrc), or other.
create function pg_temp.targets() returns text[] language sql immutable as $$
  select array['identity.register_patient_without_nin(uuid,text,text,date,text,text,text,bytea,bytea,text,text,text,text,text)',
    'identity.review_patient_without_nin(uuid,bigint,text,uuid,text,text,text,text)',
    'identity.appointment_sms_claim(text,integer)'];
$$;
create function pg_temp.made0215() returns text language sql as $$
  select string_agg(target.key || ' ' || case md5(proc.prosrc) when target.before_md5 then 'before'
                                            when target.after_md5 then 'after' else 'other' end, ', ' order by target.n)
    from (values (1, 'register', '9d52fa7bac6a2eeb0761104ebba2a4ed', '39d42cc814ef02db8da5c859c5fb44a8'),
                 (2, 'review', '3882239423c8ff89004346b744d1fa50', '007d8498a994362ba1b5b063183e21e7'),
                 (3, 'claim', '1bab230716405b689cd27271ad45f7cd', '1bd6efd9c91e65189edd756ad3613bf7'))
         target(n, key, before_md5, after_md5)
    join pg_proc proc on proc.oid = to_regprocedure((pg_temp.targets())[target.n]);
$$;
-- Their bodies (md5), their owner, ACL, SECURITY DEFINER, volatility, language and settings, and their comments (md5).
create function pg_temp.bodies() returns text language sql as $$
  select string_agg(md5(proc.prosrc), ',' order by signature.n)
    from unnest(pg_temp.targets()) with ordinality signature(name, n)
    join pg_proc proc on proc.oid = to_regprocedure(signature.name);
$$;
create function pg_temp.settings() returns text language sql as $$
  select string_agg(proc.proowner::regrole::text || ':' || coalesce(proc.proacl::text, '') || ':' || proc.prosecdef || ':'
                    || proc.provolatile::text || ':' || proc.prolang::regproc::text || ':'
                    || coalesce(proc.proconfig::text, ''), ',' order by signature.n)
    from unnest(pg_temp.targets()) with ordinality signature(name, n)
    join pg_proc proc on proc.oid = to_regprocedure(signature.name);
$$;
create function pg_temp.comments() returns text language sql as $$
  select string_agg(md5(coalesce(obj_description(proc.oid, 'pg_proc'), '')), ',' order by signature.n)
    from unnest(pg_temp.targets()) with ordinality signature(name, n)
    join pg_proc proc on proc.oid = to_regprocedure(signature.name);
$$;
-- identity.sealed_qa_members' owner, ACL, row-level security, policies and triggers, in one line.
create function pg_temp.members_table() returns text language sql as $$
  select relation.relowner::regrole::text || ' ' || coalesce(relation.relacl::text, '') || ' '
         || relation.relrowsecurity || '/' || relation.relforcerowsecurity || ' '
         || (select string_agg(policy.polname || ':' || policy.polcmd::text || ':' || policy.polroles::text || ':'
                               || pg_get_expr(policy.polqual, policy.polrelid) || ':'
                               || pg_get_expr(policy.polwithcheck, policy.polrelid), ';' order by policy.polname)
               from pg_policy policy where policy.polrelid = relation.oid) || ' '
         || (select string_agg(trigger_row.tgname || ':' || trigger_row.tgenabled::text, ';' order by trigger_row.tgname)
               from pg_trigger trigger_row where trigger_row.tgrelid = relation.oid and not trigger_row.tgisinternal)
    from pg_class relation where relation.oid = 'identity.sealed_qa_members'::regclass;
$$;
-- The comments 0145, 0130 and 0156 wrote, which 0215 replaces.
create function pg_temp.old_comments() returns text[] language sql immutable as $$
  select array[
    '0130 (ID-2, owner Q106 of 18 November 2026), with 0145 (ID-7): the desk registers a patient without a NIN. No possible duplicate: the same desk person creates the patient at once (approved_new_identity, source hid-desk-registration). Any possible duplicate (same date of birth and last name, same phone, including an identified unknown record''s held phone, the stated Health ID, an open registration without a NIN, or an unknown record in review whose held details match): review_required, for an approver. A record that is still unknown is never a candidate; a stated Health ID of this facility''s unknown record is refused (PATIENT_RECORD_UNKNOWN: identify it), and of another facility''s sends the case for review with no candidate. Phone and address required unless the reason is child (under 18). No daily limit (owner Q109); the count at the facility today is returned for an operations alert. Refused at sealed demo and QA facilities. Audited with criteria kinds only, a replay too.',
    '0130 (ID-2, owner Q106 of 18 November 2026): an approver who did not create the case decides a registration without a NIN that has possible duplicates: create_new, link_existing (one of its candidates) or reject, with a written reason. Link-existing is always an approver''s decision.',
    '0156 (APPT-1): leases up to the batch (1-100) of reminder SMS to the sender (3-128 characters), as system:auth, only while appointment_sms_reminders_enabled is on (otherwise none), and only between 07:00 and 21:00 Lagos. Each with the facility name, the start time and the phone ciphertext as this facility records it when claimed (the newest unerased one, as the sweep and the call list take it) and its registration case (the associated data); a lease is always answered. Leases only a row whose appointment is booked, reminded since its last move and starts within 24 hours, whose patient is active with notices on and has an unerased phone this facility recorded; lapsed leases come back; at most 5 attempts. A row that can never be sent is closed unsent (failed): APPOINTMENT_NOT_BOOKED, APPOINTMENT_STARTED, PATIENT_NOT_REACHABLE, CONTACT_ERASED or ATTEMPTS_EXHAUSTED.'];
$$;
-- 0215's replacements, word for word as the file holds them: the function's key, the text found, the text put in its
-- place.
create function pg_temp.edits() returns text[] language sql immutable as $$
  select array[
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
     || E'         order by candidate.created_at, candidate.id\n']]::text[];
$$;
-- 0215 taken away: each body from its definition with the replacements reversed (each inserted text found once), and
-- the comments back.
create function pg_temp.drop0215() returns void language plpgsql as $$
declare
  all_edits constant text[] := pg_temp.edits();
  keys constant text[] := array['register', 'review', 'claim'];
  source text;
begin
  for t in 1 .. 3 loop
    source := pg_get_functiondef((pg_temp.targets())[t]::regprocedure);
    for e in reverse array_length(all_edits, 1) .. 1 loop
      continue when all_edits[e][1] <> keys[t];
      if (length(source) - length(replace(source, all_edits[e][3], ''))) / length(all_edits[e][3]) <> 1 then
        raise exception 'qadesk suite: % does not hold one of 0215''s texts once', (pg_temp.targets())[t];
      end if;
      source := replace(source, all_edits[e][3], all_edits[e][2]);
    end loop;
    execute source;
    execute format('comment on function %s is %L', (pg_temp.targets())[t], (pg_temp.old_comments())[t]);
  end loop;
end
$$;
-- One function with 0215's replacements (all of them, or its first few).
create function pg_temp.apply_edits(target_key text, upto integer default null) returns void language plpgsql as $$
declare
  all_edits constant text[] := pg_temp.edits();
  source text;
  done integer := 0;
begin
  source := pg_get_functiondef((pg_temp.targets())[array_position(array['register', 'review', 'claim'], target_key)]
    ::regprocedure);
  for e in 1 .. array_length(all_edits, 1) loop
    continue when all_edits[e][1] <> target_key;
    exit when upto is not null and done >= upto;
    source := replace(source, all_edits[e][2], all_edits[e][3]);
    done := done + 1;
  end loop;
  execute source;
end
$$;
-- A function's text changed at its first match.
create function pg_temp.edit_function(signature text, pattern text, replacement text) returns void language plpgsql as $$
begin
  execute regexp_replace(pg_get_functiondef(signature::regprocedure), pattern, replacement);
end
$$;

-- 1. Locks. 0215 locks identity.sealed_qa_members in ACCESS SHARE mode, NOWAIT, and no other table: with every other
-- table the three bodies read or write held ACCESS EXCLUSIVE by another session it applies at once; with the members
-- table held it refuses as the runner's dry run expects. lock_timeout makes any other wait fail the case rather than
-- hang the suite.
\if :qd_dblink_usable
set local lock_timeout = '8s';
-- How long since the time read before the run: 'waited' (at least 4.5 s), 'at once' (under 1 s), or the seconds.
create function pg_temp.elapsed(started double precision) returns text language sql as $$
  select case when extract(epoch from clock_timestamp()) - started >= 4.5 then 'waited'
              when extract(epoch from clock_timestamp()) - started < 1 then 'at once'
              else round((extract(epoch from clock_timestamp()) - started)::numeric, 1)::text || ' s' end;
$$;
select pg_temp.expect('1a this transaction holds no lock on a relation outside the catalogs yet', '0',
  (select count(*)::text from pg_locks held
     join pg_class relation on relation.oid = held.relation
     join pg_namespace namespace on namespace.oid = relation.relnamespace
    where held.pid = pg_backend_pid() and held.locktype = 'relation'
      and namespace.nspname not in ('pg_catalog', 'information_schema') and namespace.nspname not like 'pg_temp%'
      and namespace.nspname not like 'pg_toast%'));
savepoint s1;
select pg_temp.drop0215();
select pg_temp.expect('1b 0215 taken away: the three bodies at their before-md5s',
  'register before, review before, claim before', pg_temp.made0215());
select public.dblink_connect('qd_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_exec('qd_blocker', 'begin') as began \gset
select public.dblink_exec('qd_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qd_blocker', 'lock table identity.patients, identity.registration_cases, '
  || 'identity.registration_case_candidates, identity.registration_case_contacts, identity.registration_case_events, '
  || 'identity.patient_facility_contacts, identity.desk_registration_phone_lookups, identity.no_nin_case_writes, '
  || 'identity.unknown_patients, identity.outbox_events, identity.sealed_demo_members, '
  || 'identity.staff_facility_memberships, identity.facilities, identity.organizations, audit.events, '
  || 'ehr.appointment_sms_outbox, ehr.appointments, platform.control_settings in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0215
select pg_temp.expect('1c every table the bodies use but the members table held ACCESS EXCLUSIVE by another session: 0215 applies at once',
  'applied | at once | register after, review after, claim after',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made0215());
select public.dblink_exec('qd_blocker', 'rollback') as ended \gset
rollback to savepoint s1;
savepoint s1;
select pg_temp.drop0215();
select public.dblink_exec('qd_blocker', 'begin') as began \gset
select public.dblink_exec('qd_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qd_blocker', 'lock table identity.sealed_qa_members in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0215
select pg_temp.expect('1d the members table held by another session: 0215 tries for 5 seconds, then refuses, nothing applied',
  'busy refusal: stayed busy for 5 seconds | waited | register before, review before, claim before',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made0215());
savepoint holding;
lock table ehr.appointments in share mode;
select extract(epoch from clock_timestamp()) as started \gset
:run0215
select pg_temp.elapsed(:started) as elapsed_holding \gset
select pg_temp.made0215() as made_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1e the same while this transaction holds an earlier file''s lock: 0215 refuses at once',
  'busy refusal: so it does not wait | at once | register before, review before, claim before',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'elapsed_holding' || ' | '
  || :'made_holding');
-- The mode earlier files take most often in the runner's dry run.
savepoint holding;
lock table ehr.appointments in access exclusive mode;
select extract(epoch from clock_timestamp()) as started \gset
:run0215
select pg_temp.elapsed(:started) as elapsed_holding \gset
select pg_temp.made0215() as made_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1e2 the same while this transaction holds an earlier file''s ACCESS EXCLUSIVE lock: 0215 refuses at once',
  'busy refusal: so it does not wait | at once | register before, review before, claim before',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'elapsed_holding' || ' | '
  || :'made_holding');
select public.dblink_exec('qd_blocker', 'rollback') as ended \gset
select public.dblink_disconnect('qd_blocker') as disconnected \gset
rollback to savepoint s1;
\else
\echo 'qadesk suite: not a superuser, or no dblink: 1 (the second session) is skipped; 4b measures the locks'
\endif

-- 2. Already applied.
select pg_temp.expect('2a the migrated database holds 0215', 'register after, review after, claim after',
  pg_temp.made0215());
select pg_temp.bodies() as bodies_applied \gset
select pg_temp.settings() as settings_applied \gset
select pg_temp.comments() as comments_applied \gset
-- (Printing the members table's policy opens it: read in a savepoint, so 4b sees 0215's own lock.)
savepoint s2;
select pg_temp.members_table() as members_applied \gset
rollback to savepoint s2;
:run0215
select pg_temp.expect('2b a second run: already applied, nothing changed',
  '55000 0215: already applied | register after, review after, claim after | true | true',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0215() || ' | '
  || (pg_temp.settings() = :'settings_applied')::text || ' | ' || (pg_temp.comments() = :'comments_applied')::text);
select pg_temp.expect('2c the comments say what 0215 does',
  'true|false|true|true',
  (strpos(obj_description((pg_temp.targets())[1]::regprocedure, 'pg_proc'), 'Refused at the sealed demo facility. At a QA facility the patient it creates is a sealed QA patient') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.targets())[1]::regprocedure, 'pg_proc'), 'Refused at sealed demo and QA facilities') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.targets())[2]::regprocedure, 'pg_proc'), 'create_new is refused at the sealed demo facility; at a QA facility the patient it creates is a sealed QA patient') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.targets())[3]::regprocedure, 'pg_proc'), 'PATIENT_NOT_REACHABLE, SEALED_QA_PATIENT') > 0)::text);

-- 3. 0215 taken away for this transaction.
select pg_temp.drop0215();
select pg_temp.expect('3a the state before 0215: 0145''s, 0130''s and 0156''s bodies and comments again',
  'register before, review before, claim before | true',
  pg_temp.made0215() || ' | ' || (pg_temp.comments() = (select string_agg(md5(comment_text), ',' order by n)
                                                         from unnest(pg_temp.old_comments()) with ordinality c(comment_text, n)))::text);
select pg_temp.expect('3b the owner, ACL, SECURITY DEFINER, volatility, language and settings are as the runner left them',
  :'settings_applied', pg_temp.settings());
create function pg_temp.refused(kind text, detail text default null) returns text language sql immutable as $$
  select case kind
    when 'markers' then '55000 0215: 0123, 0130, 0145 and 0156 must be applied first'
    when 'reviewed' then '55000 0215: the schema is not in the reviewed state (a body this file replaces holds its '
                         || 'text, or is at its after-md5, with other content, settings or comments than this file '
                         || 'leaves); nothing applied'
    when 'functions' then '55000 0215: these functions are not as this file reads or replaces them: ' || detail
                          || '; nothing applied'
    when 'members' then '55000 0215: identity.sealed_qa_members is not as 0123 made it (its columns, keys, row-level '
                        || 'security, owner-only policy, triggers or privileges); nothing applied'
  end;
$$;
savepoint s3;
-- Half states.
select pg_temp.apply_edits('register');
:run0215
rollback to savepoint s3;
select pg_temp.expect('3c the register body alone at its after-md5: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.apply_edits('review');
:run0215
rollback to savepoint s3;
select pg_temp.expect('3d the review body alone: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.apply_edits('claim');
:run0215
rollback to savepoint s3;
select pg_temp.expect('3e the claim alone: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.apply_edits('register', 1);
:run0215
rollback to savepoint s3;
select pg_temp.expect('3f the register body with its first edit only (qa_desk declared): not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.apply_edits('claim', 1);
:run0215
rollback to savepoint s3;
select pg_temp.expect('3g the claim with its closing rule only: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.apply_edits('register');
select pg_temp.apply_edits('review');
select pg_temp.apply_edits('claim');
:run0215
rollback to savepoint s3;
select pg_temp.expect('3h the three bodies at their after-md5s with the comments as before: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- Markers.
alter table identity.no_nin_case_writes rename to qadesk_suite_renamed;
:run0215
rollback to savepoint s3;
select pg_temp.expect('3i 0130''s marker table missing: refused', pg_temp.refused('markers'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter function identity.appointment_sms_claim(text, integer) rename to qadesk_suite_renamed;
:run0215
rollback to savepoint s3;
select pg_temp.expect('3j the SMS claim missing: refused', pg_temp.refused('markers'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- Each body, each pinned helper.
select pg_temp.edit_function((pg_temp.targets())[1], '\mbegin\M', 'begin /* changed */');
:run0215
rollback to savepoint s3;
select pg_temp.expect('3k the register body changed: refused', pg_temp.refused('functions', (pg_temp.targets())[1]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function((pg_temp.targets())[2], '\mbegin\M', 'begin /* changed */');
:run0215
rollback to savepoint s3;
select pg_temp.expect('3l the review body changed: refused', pg_temp.refused('functions', (pg_temp.targets())[2]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function((pg_temp.targets())[3], '\mbegin\M', 'begin /* changed */');
:run0215
rollback to savepoint s3;
select pg_temp.expect('3m the claim body changed: refused', pg_temp.refused('functions', (pg_temp.targets())[3]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function('identity.sealed_qa_patient(uuid)', '\mselect\M', 'select /* changed */');
:run0215
rollback to savepoint s3;
select pg_temp.expect('3n identity.sealed_qa_patient changed: refused',
  pg_temp.refused('functions', 'identity.sealed_qa_patient(uuid)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function('identity.sealed_demo_facility(uuid)', '\mselect\M', 'select /* changed */');
select pg_temp.edit_function('identity.sealed_qa_members_not_demo()', '\mbegin\M', 'begin /* changed */');
:run0215
rollback to savepoint s3;
select pg_temp.expect('3o identity.sealed_demo_facility and the members'' not-demo trigger function changed: refused',
  pg_temp.refused('functions', 'identity.sealed_demo_facility(uuid), identity.sealed_qa_members_not_demo()'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function('identity.sealed_qa_facility(uuid)', '\mselect\M', 'select /* changed */');
:run0215
rollback to savepoint s3;
select pg_temp.expect('3o2 identity.sealed_qa_facility changed: refused',
  pg_temp.refused('functions', 'identity.sealed_qa_facility(uuid)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function('identity.sealed_demo_patient(uuid)', '\mselect\M', 'select /* changed */');
:run0215
rollback to savepoint s3;
select pg_temp.expect('3o3 identity.sealed_demo_patient changed: refused',
  pg_temp.refused('functions', 'identity.sealed_demo_patient(uuid)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter function identity.review_patient_without_nin(uuid, bigint, text, uuid, text, text, text, text) security invoker;
:run0215
rollback to savepoint s3;
select pg_temp.expect('3p the review command no longer SECURITY DEFINER: refused',
  pg_temp.refused('functions', (pg_temp.targets())[2]), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter function identity.appointment_sms_claim(text, integer) set search_path = pg_catalog, identity, pg_temp;
:run0215
rollback to savepoint s3;
select pg_temp.expect('3q the claim''s search_path changed: refused', pg_temp.refused('functions', (pg_temp.targets())[3]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter function identity.appointment_sms_claim(text, integer) stable;
:run0215
rollback to savepoint s3;
select pg_temp.expect('3r the claim made stable: refused', pg_temp.refused('functions', (pg_temp.targets())[3]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.register_patient_without_nin(uuid, text, text, date, text, text, text, bytea, bytea,
  text, text, text, text, text) to public;
:run0215
rollback to savepoint s3;
select pg_temp.expect('3s the register command granted to PUBLIC: refused',
  pg_temp.refused('functions', (pg_temp.targets())[1]), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.review_patient_without_nin(uuid, bigint, text, uuid, text, text, text, text)
  to hid_identity_runtime with grant option;
:run0215
rollback to savepoint s3;
select pg_temp.expect('3t the runtime''s grant on the review command made WITH GRANT OPTION: refused',
  pg_temp.refused('functions', (pg_temp.targets())[2]), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.appointment_sms_claim(text, integer) to hid_ehr_runtime;
:run0215
rollback to savepoint s3;
select pg_temp.expect('3u the claim granted to another runtime: refused',
  pg_temp.refused('functions', (pg_temp.targets())[3]), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- The members table.
alter table identity.sealed_qa_members force row level security;
:run0215
rollback to savepoint s3;
select pg_temp.expect('3v the members table''s row-level security forced: refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
create policy qadesk_suite_second on identity.sealed_qa_members for select using (true);
:run0215
rollback to savepoint s3;
select pg_temp.expect('3w a second policy on the members table: refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
drop policy sealed_qa_members_owner on identity.sealed_qa_members;
create policy sealed_qa_members_owner on identity.sealed_qa_members for all
  using (current_user = 'hid_identity_runtime') with check (current_user = 'hid_identity_runtime');
:run0215
rollback to savepoint s3;
select pg_temp.expect('3x the members policy naming another role: refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter table identity.sealed_qa_members disable trigger sealed_qa_members_not_demo;
:run0215
rollback to savepoint s3;
select pg_temp.expect('3y the members'' not-demo trigger disabled: refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant select on identity.sealed_qa_members to hid_identity_runtime;
:run0215
rollback to savepoint s3;
select pg_temp.expect('3z a runtime granted SELECT on the members table: refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant insert (member_kind, member_id) on identity.sealed_qa_members to hid_identity_runtime;
:run0215
rollback to savepoint s3;
select pg_temp.expect('3za a runtime granted INSERT on the members table''s columns: refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
create trigger qadesk_suite_fourth before insert on identity.sealed_qa_members
  for each row execute function identity.sealed_qa_members_not_demo();
:run0215
rollback to savepoint s3;
select pg_temp.expect('3zb a fourth trigger on the members table: refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- 0215 writes ('patient', id) through this table, so its kind check and its columns are pinned too.
alter table identity.sealed_qa_members drop constraint sealed_qa_members_member_kind_check;
alter table identity.sealed_qa_members add constraint sealed_qa_members_member_kind_check
  check (member_kind in ('organization', 'facility', 'account')) not valid;
:run0215
rollback to savepoint s3;
select pg_temp.expect('3zb2 the members'' kind check without ''patient'': refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter table identity.sealed_qa_members alter column recorded_at drop default;
:run0215
rollback to savepoint s3;
select pg_temp.expect('3zb3 the members'' recorded_at without its default: refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- Another owner, and an applier that neither owns nor inherits the owner (roles the migrator cannot act as: the
-- superuser pass only).
\if :qd_superuser
select pg_get_userbyid(proowner) as qd_owner from pg_proc where oid = (pg_temp.targets())[1]::regprocedure \gset
alter table identity.sealed_qa_members owner to hid_identity_runtime;
:run0215
rollback to savepoint s3;
select pg_temp.expect('3zc the members table owned by another role: refused (42501)',
  format('42501 0215: these are not owned by %s, the owner of identity.register_patient_without_nin: '
    || 'identity.sealed_qa_members', :'qd_owner'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter function identity.appointment_sms_claim(text, integer) owner to hid_ehr_runtime;
:run0215
rollback to savepoint s3;
select pg_temp.expect('3zd the claim owned by another role: refused (42501)',
  format('42501 0215: these are not owned by %s, the owner of identity.register_patient_without_nin: %s',
    :'qd_owner', (pg_temp.targets())[3]), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
set local role hid_identity_api_runtime;
:run0215
reset role;
rollback to savepoint s3;
select pg_temp.expect('3ze an applier that neither owns nor inherits the owner: refused (42501)',
  format('42501 0215: hid_identity_api_runtime must own, or inherit from, %s', :'qd_owner'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
\endif
select pg_temp.expect('3zf nothing of 0215 is left after the refusals', 'register before, review before, claim before',
  pg_temp.made0215());

-- 4. 0215 on the before bodies, measuring the locks.
create temporary table qd_locks (label text, table_name text, mode text);
create function pg_temp.record_locks(label text) returns void language sql as $$
  insert into qd_locks
  select label, namespace.nspname || '.' || relation.relname, held.mode
    from pg_locks held
    join pg_class relation on relation.oid = held.relation
    join pg_namespace namespace on namespace.oid = relation.relnamespace
   where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
     and namespace.nspname not in ('pg_catalog', 'information_schema')
     and namespace.nspname not like 'pg_temp%' and namespace.nspname not like 'pg_toast%';
$$;
select pg_temp.record_locks('before');
:run0215
select pg_temp.record_locks('after');
select pg_temp.expect('4a 0215 applies', 'applied | register after, review after, claim after',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0215());
select pg_temp.expect('4b 0215 takes ACCESS SHARE on the members table and no other lock on a relation outside the catalogs',
  'identity.sealed_qa_members AccessShareLock',
  (select coalesce(string_agg(added.table_name || ' ' || added.mode, ', ' order by added.table_name), '')
     from (select table_name, mode from qd_locks where label = 'after'
           except select table_name, mode from qd_locks where label = 'before') added));
select pg_temp.expect('4c the bodies, settings and comments are exactly what the runner left; the members table unchanged',
  :'bodies_applied' || '|' || :'settings_applied' || '|' || :'comments_applied' || '|' || :'members_applied',
  pg_temp.bodies() || '|' || pg_temp.settings() || '|' || pg_temp.comments() || '|' || pg_temp.members_table());
:run0215
select pg_temp.expect('4d a second run: already applied', '55000 0215: already applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- Near-complete states: everything 0215 leaves but one piece is not "already applied".
savepoint s4;
do $$
begin
  execute replace(pg_get_functiondef((pg_temp.targets())[3]::regprocedure),
    E'           and not identity.sealed_qa_patient(candidate.patient_id)\n', '');
end $$;
:run0215
rollback to savepoint s4;
select pg_temp.expect('4e all of 0215 but the claim''s lease rule: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
comment on function identity.review_patient_without_nin(uuid, bigint, text, uuid, text, text, text, text) is 'Changed.';
:run0215
rollback to savepoint s4;
select pg_temp.expect('4f all of 0215 but the review comment: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.appointment_sms_claim(text, integer) to public;
:run0215
rollback to savepoint s4;
select pg_temp.expect('4g all of 0215 with the claim granted to PUBLIC: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));

-- 5. Behaviour. Two real facilities (R1, R2), two QA facilities (Q1, Q2: organisation, facility and accounts sealed
-- QA) and a demo facility (D: sealed demo), each with a desk and an approver; Q1 also has a lab member.
create function pg_temp.uid(prefix text, k integer) returns uuid language sql immutable as $$
  select (prefix || '-0000-4000-8000-' || lpad(k::text, 12, '0'))::uuid;
$$;
create temporary table qd_facilities (label text primary key, organization uuid, facility uuid, side text);
insert into qd_facilities values
  ('R1', pg_temp.uid('e2150000', 1), pg_temp.uid('e2150000', 2), 'real'),
  ('R2', pg_temp.uid('e2150000', 11), pg_temp.uid('e2150000', 12), 'real'),
  ('Q1', pg_temp.uid('e2150000', 21), pg_temp.uid('e2150000', 22), 'qa'),
  ('Q2', pg_temp.uid('e2150000', 31), pg_temp.uid('e2150000', 32), 'qa'),
  ('D', pg_temp.uid('e2150000', 41), pg_temp.uid('e2150000', 42), 'demo');
create temporary table qd_members (n integer primary key, facility_label text, role_code text, name text);
insert into qd_members values
  (1, 'R1', 'receptionist', 'Ada Deskreal'), (2, 'R1', 'admin', 'Bola Approverreal'),
  (3, 'R2', 'receptionist', 'Chidi Deskrealtwo'), (4, 'R2', 'admin', 'Dayo Approverrealtwo'),
  (5, 'Q1', 'receptionist', 'Efe Deskqa'), (6, 'Q1', 'admin', 'Femi Approverqa'),
  (7, 'Q2', 'receptionist', 'Gbenga Deskqatwo'), (8, 'Q2', 'admin', 'Hauwa Approverqatwo'),
  (9, 'D', 'receptionist', 'Ife Deskdemo'), (10, 'D', 'admin', 'Jide Approverdemo'),
  (11, 'Q1', 'lab', 'Kemi Labqa');
create temporary table qd_patients (label text primary key, id uuid not null);
create temporary table qd_cases (label text primary key, id uuid not null);
grant select on qd_facilities, qd_members, qd_patients, qd_cases to public;

insert into identity.organizations (id, name, slug)
select facility.organization, 'QA desk suite group ' || facility.label, 'qa-desk-suite-group-' || lower(facility.label)
  from qd_facilities facility;
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
select facility.facility, facility.organization, 'QA desk suite clinic ' || facility.label, 'QDS-' || facility.label,
       'Africa/Lagos', true, 'verified'
  from qd_facilities facility;
insert into identity.sealed_qa_members (member_kind, member_id)
select 'organization', facility.organization from qd_facilities facility where facility.side = 'qa'
union all select 'facility', facility.facility from qd_facilities facility where facility.side = 'qa'
union all select 'account', pg_temp.uid('e2150100', member.n)
            from qd_members member join qd_facilities facility on facility.label = member.facility_label
           where facility.side = 'qa';
insert into identity.sealed_demo_members (member_kind, member_id)
select 'organization', facility.organization from qd_facilities facility where facility.side = 'demo'
union all select 'facility', facility.facility from qd_facilities facility where facility.side = 'demo'
union all select 'account', pg_temp.uid('e2150100', member.n)
            from qd_members member join qd_facilities facility on facility.label = member.facility_label
           where facility.side = 'demo';
insert into auth.accounts (id, subject, email, display_name, status)
select pg_temp.uid('e2150100', member.n), 'synthetic:qadesk-member-' || member.n,
       'qadesk-member-' || member.n || '@example.invalid', member.name, 'active'
  from qd_members member;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select pg_temp.uid('e2150200', member.n), pg_temp.uid('e2150100', member.n), member.name,
       'qadesk-member-' || member.n || '@example.invalid', 'verified', member.role_code
  from qd_members member;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active)
select pg_temp.uid('e2150300', member.n), pg_temp.uid('e2150200', member.n), pg_temp.uid('e2150100', member.n),
       facility.organization, facility.facility, member.role_code, member.role_code, true, true
  from qd_members member join qd_facilities facility on facility.label = member.facility_label;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select gen_random_uuid(), pg_temp.uid('e2150100', member.n), member.role_code, 'facility',
       pg_temp.uid('e2150300', member.n), facility.facility, 'Synthetic QA desk registration suite role'
  from qd_members member join qd_facilities facility on facility.label = member.facility_label;

-- Patients. RP1 (real), QP1 (QA) and DP1 (demo) share a name and date of birth; RP2 is real only, QP2 QA only; RP3
-- holds a sign-in phone; RP4 and QP3 are named by Health ID.
insert into qd_patients values
  ('RP1', pg_temp.uid('e2150400', 1)), ('QP1', pg_temp.uid('e2150400', 2)), ('DP1', pg_temp.uid('e2150400', 3)),
  ('RP2', pg_temp.uid('e2150400', 4)), ('QP2', pg_temp.uid('e2150400', 5)), ('RP3', pg_temp.uid('e2150400', 6)),
  ('RP4', pg_temp.uid('e2150400', 7)), ('QP3', pg_temp.uid('e2150400', 8));
insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, status,
  phone_e164_ciphertext, phone_lookup_hmac, contact_key_version) values
  (pg_temp.uid('e2150400', 1), 'HID-QDSRA2', 'Ada', 'Twinname', 'Ada Twinname', '1980-01-02', 'active', null, null, null),
  (pg_temp.uid('e2150400', 2), 'HID-QDSQA2', 'Ada', 'Twinname', 'Ada Twinname', '1980-01-02', 'active', null, null, null),
  (pg_temp.uid('e2150400', 3), 'HID-QDSDA2', 'Ada', 'Twinname', 'Ada Twinname', '1980-01-02', 'active', null, null, null),
  (pg_temp.uid('e2150400', 4), 'HID-QDSRB3', 'Bayo', 'Realonly', 'Bayo Realonly', '1975-05-05', 'active', null, null, null),
  (pg_temp.uid('e2150400', 5), 'HID-QDSQB3', 'Chika', 'Qaonly', 'Chika Qaonly', '1970-07-07', 'active', null, null, null),
  (pg_temp.uid('e2150400', 6), 'HID-QDSRC4', 'Dapo', 'Phonereal', 'Dapo Phonereal', '1965-06-06', 'active',
   decode(repeat('ab', 32), 'hex'), repeat('b2', 32), 'k1'),
  (pg_temp.uid('e2150400', 7), 'HID-QDSRD5', 'Emeka', 'Statedreal', 'Emeka Statedreal', '1960-01-01', 'active', null, null, null),
  (pg_temp.uid('e2150400', 8), 'HID-QDSQD5', 'Funmi', 'Statedqa', 'Funmi Statedqa', '1961-01-01', 'active', null, null, null);
insert into identity.sealed_qa_members (member_kind, member_id)
select 'patient', id from qd_patients where label like 'Q%';
insert into identity.sealed_demo_members (member_kind, member_id)
select 'patient', id from qd_patients where label like 'D%';
-- Unknown records: open at each facility (QU_A, QU_B, RU_A, RU_B), identified with a held phone (QU_I, RU_I), and in
-- review with held details (QU_R, RU_R). Q* are sealed QA patients.
create temporary table qd_unknown (label text primary key, k integer, facility_label text, desk integer, status text,
  held_phone text, proposed_last_name text, proposed_dob date);
insert into qd_unknown values
  ('QU_A', 11, 'Q1', 5, 'open', null, null, null), ('QU_B', 12, 'Q2', 7, 'open', null, null, null),
  ('RU_A', 13, 'R1', 1, 'open', null, null, null), ('RU_B', 14, 'R2', 3, 'open', null, null, null),
  ('QU_I', 15, 'Q2', 7, 'identified', repeat('d4', 32), null, null),
  ('RU_I', 16, 'R2', 3, 'identified', repeat('e5', 32), null, null),
  ('QU_R', 17, 'Q2', 7, 'sent_for_review', null, 'Heldqa', '1993-03-03'),
  ('RU_R', 18, 'R2', 3, 'sent_for_review', null, 'Heldreal', '1994-04-04');
insert into qd_patients select unknown_record.label, pg_temp.uid('e2150400', unknown_record.k) from qd_unknown unknown_record;
insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, status)
select pg_temp.uid('e2150400', unknown_record.k), 'HID-QDSU' || chr(64 + unknown_record.k - 10) || '2',
       'Unknown', 'U-09' || unknown_record.k, 'Unknown patient U-09' || unknown_record.k, null, 'active'
  from qd_unknown unknown_record;
insert into identity.sealed_qa_members (member_kind, member_id)
select 'patient', pg_temp.uid('e2150400', unknown_record.k) from qd_unknown unknown_record
 where unknown_record.label like 'Q%';
insert into identity.unknown_patients (patient_id, facility_id, label_number, unknown_reason, status,
  created_by_account_id, created_by_membership_id, idempotency_key, request_sha256, identified_at,
  identified_by_account_id, identified_by_membership_id, proposed_first_name, proposed_last_name, proposed_dob,
  contact_phone_ciphertext, contact_address_ciphertext, contact_key_version, contact_phone_lookup_hmac)
select pg_temp.uid('e2150400', unknown_record.k), facility.facility, 900 + unknown_record.k, 'unconscious',
       unknown_record.status, pg_temp.uid('e2150100', unknown_record.desk), pg_temp.uid('e2150300', unknown_record.desk),
       'qadesk-suite-unknown-' || unknown_record.label, md5(unknown_record.label) || md5(unknown_record.label || '/'),
       case when unknown_record.status <> 'open' then clock_timestamp() end,
       case when unknown_record.status <> 'open' then pg_temp.uid('e2150100', unknown_record.desk) end,
       case when unknown_record.status <> 'open' then pg_temp.uid('e2150300', unknown_record.desk) end,
       case when unknown_record.proposed_last_name is not null then 'Held' end, unknown_record.proposed_last_name,
       unknown_record.proposed_dob,
       case when unknown_record.held_phone is not null then decode(repeat('33', 40), 'hex') end,
       case when unknown_record.held_phone is not null then decode(repeat('44', 60), 'hex') end,
       case when unknown_record.held_phone is not null then 'k1' end, unknown_record.held_phone
  from qd_unknown unknown_record join qd_facilities facility on facility.label = unknown_record.facility_label;

-- The context Identity sets for a member, and for the system sender.
create function pg_temp.as_member(n integer, purpose text default 'healthcare-operations') returns void language sql as $$
  select set_config('app.actor_subject', 'synthetic:qadesk-member-' || n, true),
    set_config('app.membership_id', pg_temp.uid('e2150300', n)::text, true),
    set_config('app.facility_id', (select facility.facility::text from pg_temp.qd_members member
                                     join pg_temp.qd_facilities facility on facility.label = member.facility_label
                                    where member.n = as_member.n), true),
    set_config('app.correlation_id', 'qadesk-suite-' || n || '-' || (random() * 1e9)::bigint, true),
    set_config('app.purpose_of_use', purpose, true), set_config('app.patient_id', '', true),
    set_config('app.account_id', '', true), set_config('app.session_id', '', true);
$$;
create function pg_temp.as_system() returns void language sql as $$
  select set_config('app.actor_subject', 'system:auth', true), set_config('app.membership_id', '', true),
    set_config('app.facility_id', '', true),
    set_config('app.correlation_id', 'qadesk-suite-system-' || (random() * 1e9)::bigint, true),
    set_config('app.purpose_of_use', '', true), set_config('app.patient_id', '', true),
    set_config('app.account_id', '', true), set_config('app.session_id', '', true);
$$;
-- A registration's case id, phone lookup hashes and Health ID, from its label.
create function pg_temp.case_of(label text) returns uuid language sql immutable as $$
  select md5('qadesk-case:' || label)::uuid;
$$;
create function pg_temp.phone_of(label text) returns text language sql immutable as $$
  select md5('qadesk-phone:' || label) || md5('qadesk-phone-two:' || label);
$$;
create function pg_temp.hid_of(label text) returns text language sql immutable as $$
  select 'HID-QS' || translate(upper(substr(md5('qadesk-hid:' || label), 1, 8)), '01', 'WX');
$$;
create function pg_temp.patient_of(label text) returns uuid language sql security definer as $$
  select patient.id from pg_temp.qd_patients patient where patient.label = patient_of.label;
$$;
-- Read as the suite's owner: which side a patient is on, and a patient's or facility's label.
create function pg_temp.side_of(patient uuid) returns text language sql security definer as $$
  select case when patient is null then 'no patient' when identity.sealed_qa_patient(patient) then 'QA patient'
              when identity.sealed_demo_patient(patient) then 'demo patient' else 'real patient' end;
$$;
create function pg_temp.label_of(patient uuid) returns text language sql security definer as $$
  select coalesce((select labelled.label from pg_temp.qd_patients labelled where labelled.id = patient), 'unlabelled');
$$;
create function pg_temp.remember(label text, patient uuid, registration uuid) returns void language sql security definer as $$
  insert into pg_temp.qd_patients select label, patient where patient is not null;
  insert into pg_temp.qd_cases values (label, registration);
$$;
-- A registration's outcome from its audit row: status / candidates / open registrations / kinds / sealedQa / the
-- patient's side.
create function pg_temp.summary(registration uuid, status text, patient uuid) returns text language sql security definer as $$
  select concat_ws('/', status,
           coalesce((select string_agg(labelled.label, '+' order by labelled.label)
                       from (select pg_temp.label_of(candidate::uuid) as label
                               from jsonb_array_elements_text(audit_row.details->'candidatePatientIds') candidate) labelled),
                    '-'),
           'open ' || coalesce(audit_row.details->>'openRegistrationCount', '?'),
           coalesce((select string_agg(kind, '+' order by kind)
                       from jsonb_array_elements_text(audit_row.details->'duplicateKinds') kind), '-'),
           case when audit_row.details ? 'sealedQa' then 'sealedQa ' || (audit_row.details->>'sealedQa')
                else 'no sealedQa key' end,
           pg_temp.side_of(patient))
    from audit.events audit_row
   where audit_row.resource_type = 'registration-case' and audit_row.resource_id = registration::text
     and audit_row.action = 'identity.registration.without-nin';
$$;
-- Everything the case's event and audit row hold (in the desk's context), for the before-and-after comparison.
create function pg_temp.details(registration uuid) returns text language sql security definer as $$
  select (select string_agg(event_row.event_type || ' ' || coalesce(event_row.reason, '-') || ' ' || event_row.details::text
                            || ' ' || (event_row.patient_id is not null)::text, ';')
            from identity.registration_case_events event_row where event_row.case_id = registration)
         || ' | ' || (select string_agg(audit_row.outcome || ' ' || audit_row.details::text || ' '
                                        || (audit_row.patient_id is not null)::text, ';')
                        from audit.events audit_row
                       where audit_row.resource_id = registration::text
                         and audit_row.action = 'identity.registration.without-nin');
$$;
-- One registration at a member's desk: its summary (with its details when asked), or the refusal's code and message.
-- Undone after unless kept. A phone of '' is the label's own; null is none (a child's registration).
create function pg_temp.reg(n integer, label text, first_name text, last_name text, born date, phone text default '',
  stated text default null, keep boolean default false, fixed_case uuid default null,
  purpose text default 'healthcare-operations', with_details boolean default false) returns text
language plpgsql as $$
declare
  answer record;
  outcome text;
  registration uuid := coalesce(fixed_case, pg_temp.case_of(label));
  hmacs text := case when phone = '' then pg_temp.phone_of(label) else phone end;
begin
  begin
    perform pg_temp.as_member(n, purpose);
    select * into answer from identity.register_patient_without_nin(registration, first_name, last_name, born, 'female',
      case when hmacs is null then 'child' else 'no_nin' end, hmacs,
      case when hmacs is null then null else decode(repeat('11', 40), 'hex') end,
      case when hmacs is null then null else decode(repeat('22', 60), 'hex') end,
      case when hmacs is null then null else 'k1' end,
      stated, 'qadesk-suite-' || md5(label), md5(label) || md5(label || '/'), pg_temp.hid_of(label));
    outcome := pg_temp.summary(registration, answer.case_status, answer.subject_patient_id);
    if with_details then
      outcome := outcome || ' | ' || pg_temp.details(registration);
    end if;
    if keep then
      perform pg_temp.remember(label, answer.subject_patient_id, registration);
      return outcome;
    end if;
    raise exception using errcode = 'QD001', message = 'qadesk suite: undo';
  exception when sqlstate 'QD001' then
    return outcome;
  end;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
-- One review decision by a member: status / version / the patient's side / replayed, or the refusal. Undone after.
create function pg_temp.review(n integer, label text, decision text, patient_label text default null) returns text
language plpgsql as $$
declare
  answer record;
  outcome text;
begin
  begin
    perform pg_temp.as_member(n);
    select * into answer from identity.review_patient_without_nin(pg_temp.case_of(label), 1, decision,
      pg_temp.patient_of(patient_label), 'Checked the person at the desk against the card',
      'qadesk-review-' || md5(label || '/' || decision), md5(label || decision) || md5(decision || label),
      case when decision = 'create_new' then pg_temp.hid_of(label || '/' || decision) end);
    outcome := concat_ws('/', answer.case_status, answer.case_version, pg_temp.side_of(answer.subject_patient_id),
      answer.replayed::text);
    raise exception using errcode = 'QD001', message = 'qadesk suite: undo';
  exception when sqlstate 'QD001' then
    return outcome;
  end;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
-- What a kept case wrote (in its desk's context): the case, contact, facility contact, phone lookup, event, outbox
-- row, audit row and member row.
create function pg_temp.case_rows(label text) returns text language sql security definer as $$
  select concat_ws('|',
    (select registration.status || ' at ' || facility.label from identity.registration_cases registration
       join pg_temp.qd_facilities facility on facility.facility = registration.facility_id
      where registration.id = pg_temp.case_of(case_rows.label)),
    'contact ' || (select count(*) from identity.registration_case_contacts contact
                    where contact.registration_case_id = pg_temp.case_of(case_rows.label)),
    'facility contact ' || (select count(*) from identity.patient_facility_contacts facility_contact
                             where facility_contact.registration_case_id = pg_temp.case_of(case_rows.label)
                               and facility_contact.patient_id = pg_temp.patient_of(case_rows.label)),
    'lookup ' || (select count(*) from identity.desk_registration_phone_lookups lookup
                   where lookup.registration_case_id = pg_temp.case_of(case_rows.label)
                     and lookup.patient_id = pg_temp.patient_of(case_rows.label)),
    'event ' || (select string_agg(event_row.event_type, ',') from identity.registration_case_events event_row
                  where event_row.case_id = pg_temp.case_of(case_rows.label)),
    'outbox ' || (select string_agg(outbox.event_type, ',') from identity.outbox_events outbox
                   where outbox.aggregate_id = pg_temp.case_of(case_rows.label)),
    'audit ' || (select count(*) from audit.events audit_row
                  where audit_row.resource_id = pg_temp.case_of(case_rows.label)::text
                    and audit_row.action = 'identity.registration.without-nin'),
    'member ' || (select count(*) from identity.sealed_qa_members member
                   where member.member_kind = 'patient' and member.member_id = pg_temp.patient_of(case_rows.label)));
$$;
-- Counts that a refused or failed call must leave as they were.
create function pg_temp.footprint() returns text language sql security definer as $$
  select (select count(*) from identity.patients) || ' patients, '
      || (select count(*) from identity.registration_cases) || ' cases, '
      || (select count(*) from identity.sealed_qa_members) || ' QA members, '
      || (select count(*) from identity.desk_registration_phone_lookups) || ' lookups, '
      || (select count(*) from audit.events where action like 'identity.registration.without-nin%') || ' audit rows';
$$;
create function pg_temp.patients_with(hid text) returns text language sql security definer as $$
  select count(*)::text from identity.patients where upper(hid_code) = upper(hid);
$$;

\if :qd_as_runtime
set local role hid_identity_api_runtime;
\endif

-- 5a. The demo facility: refused, nothing written.
select pg_temp.footprint() as footprint_before \gset
select pg_temp.expect('5a the demo desk is refused and writes nothing',
  '42501 NO_NIN_REGISTRATION_SEALED_FACILITY | ' || :'footprint_before',
  pg_temp.reg(9, 'demo-desk', 'Lola', 'Demoonly', '1999-09-09') || ' | ' || pg_temp.footprint());

-- 5b. A QA desk with no possible duplicate creates a sealed QA patient, with everything a real desk writes.
select pg_temp.expect('5b a QA desk creates the patient at once, a sealed QA patient; its audit row says sealedQa',
  'approved_new_identity/-/open 0/-/sealedQa true/QA patient',
  pg_temp.reg(5, 'qa-new', 'Ngozi', 'Freshqa', '1990-03-04', keep => true));
select pg_temp.as_member(5);
select pg_temp.expect('5c the case, contact, facility contact, phone lookup, event, outbox row, audit row and member row',
  'approved_new_identity at Q1|contact 1|facility contact 1|lookup 1|event approved_new_identity|outbox PatientRegistered|audit 1|member 1',
  pg_temp.case_rows('qa-new'));
select pg_temp.expect('5d a QA child without a phone: created, a sealed QA patient',
  'approved_new_identity/-/open 0/-/sealedQa true/QA patient',
  pg_temp.reg(5, 'qa-child', 'Little', 'Qachild', ((clock_timestamp() at time zone 'Africa/Lagos')::date - 5 * 365),
    phone => null));
\if :qd_as_runtime
-- The registration read (row-level security on identity.patients, as Identity's runtime): the QA desk reads the
-- patient it made; a real desk does not.
select pg_temp.as_member(5);
select count(*)::text as qa_desk_reads from identity.patients where id = pg_temp.patient_of('qa-new') \gset
select pg_temp.as_member(1);
select count(*)::text as real_desk_reads from identity.patients where id = pg_temp.patient_of('qa-new') \gset
select pg_temp.expect('5e the QA desk reads its new patient; a real desk does not', '1/0',
  :'qa_desk_reads' || '/' || :'real_desk_reads');
\endif

-- Nothing left unsealed: the member insert failing fails the whole registration; a step after it failing too.
reset role;
savepoint s5_seal;
create function pg_temp.refuse_member() returns trigger language plpgsql as $$
begin
  raise exception using errcode = 'P0001', message = 'QADESK_SUITE_MEMBER_REFUSED';
end
$$;
create trigger qadesk_suite_refuse before insert on identity.sealed_qa_members
  for each row execute function pg_temp.refuse_member();
\if :qd_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.footprint() as footprint_before \gset
select pg_temp.expect('5f the member insert refused: the registration fails, no patient with its Health ID, nothing written',
  'P0001 QADESK_SUITE_MEMBER_REFUSED | 0 | ' || :'footprint_before',
  pg_temp.reg(5, 'qa-seal-fails', 'Obi', 'Sealfails', '1991-04-05', keep => true) || ' | '
  || pg_temp.patients_with(pg_temp.hid_of('qa-seal-fails')) || ' | ' || pg_temp.footprint());
reset role;
rollback to savepoint s5_seal;
\if :qd_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.footprint() as footprint_before \gset
select pg_temp.expect('5g a later step fails (the case id of an existing case): no patient, no member, nothing written',
  '23505 | 0 | ' || :'footprint_before',
  split_part(pg_temp.reg(5, 'qa-later-fails', 'Peju', 'Laterfails', '1992-05-06', keep => true,
    fixed_case => pg_temp.case_of('qa-new')), ' ', 1) || ' | '
  || pg_temp.patients_with(pg_temp.hid_of('qa-later-fails')) || ' | ' || pg_temp.footprint());

-- 5h. A real desk answers exactly as before 0215: the same answer, candidates, event and audit row (no sealedQa key).
select pg_temp.reg(1, 'real-dups', 'Ada', 'Twinname', '1980-01-02', repeat('b2', 32), 'HID-QDSRD5',
  with_details => true) as real_dups_after \gset
select pg_temp.reg(1, 'real-fresh', 'Kola', 'Freshreal', '1988-08-08', with_details => true) as real_fresh_after \gset
reset role;
savepoint s5_before;
select pg_temp.drop0215();
\if :qd_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.reg(1, 'real-dups', 'Ada', 'Twinname', '1980-01-02', repeat('b2', 32), 'HID-QDSRD5',
  with_details => true) as real_dups_before \gset
select pg_temp.reg(1, 'real-fresh', 'Kola', 'Freshreal', '1988-08-08', with_details => true) as real_fresh_before \gset
reset role;
rollback to savepoint s5_before;
\if :qd_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5h a real desk with real possible duplicates: as before 0215',
  :'real_dups_before', :'real_dups_after');
select pg_temp.expect('5i a real desk with none: as before 0215', :'real_fresh_before', :'real_fresh_after');
select pg_temp.expect('5j which: the real namesake, the sign-in phone and the stated Health ID; never QP1 or DP1',
  'review_required/RP1+RP3+RP4/open 0/name_and_date_of_birth+phone+stated_health_id/no sealedQa key/no patient',
  split_part(:'real_dups_after', ' | ', 1));
select pg_temp.expect('5k a real desk''s new patient is real, its audit row without sealedQa',
  'approved_new_identity/-/open 0/-/no sealedQa key/real patient', split_part(:'real_fresh_after', ' | ', 1));

-- 5l. Possible duplicates on the desk's own side, both ways.
select pg_temp.expect('5l a QA desk, a namesake on each side: only the QA patient is a candidate',
  'review_required/QP1/open 0/name_and_date_of_birth/sealedQa true/no patient',
  pg_temp.reg(5, 'qa-twin', 'Ada', 'Twinname', '1980-01-02'));
select pg_temp.expect('5m a QA desk, a real patient''s name and date of birth only: created, sealed',
  'approved_new_identity/-/open 0/-/sealedQa true/QA patient',
  pg_temp.reg(5, 'qa-realname', 'Bayo', 'Realonly', '1975-05-05'));
select pg_temp.expect('5n a real desk, a QA patient''s name and date of birth only: created, real',
  'approved_new_identity/-/open 0/-/no sealedQa key/real patient',
  pg_temp.reg(1, 'real-qaname', 'Chika', 'Qaonly', '1970-07-07'));
select pg_temp.expect('5o a QA desk, a real patient''s sign-in phone: created, sealed',
  'approved_new_identity/-/open 0/-/sealedQa true/QA patient',
  pg_temp.reg(5, 'qa-realphone', 'Rotimi', 'Phoneqa', '1983-03-08', repeat('b2', 32)));
select pg_temp.expect('5p a QA desk, a real patient''s Health ID stated: created, sealed',
  'approved_new_identity/-/open 0/-/sealedQa true/QA patient',
  pg_temp.reg(5, 'qa-realhid', 'Sade', 'Statesreal', '1984-04-09', stated => 'HID-QDSRD5'));
select pg_temp.expect('5q a QA desk, a QA patient''s Health ID stated: sent for review with it',
  'review_required/QP3/open 0/stated_health_id/sealedQa true/no patient',
  pg_temp.reg(5, 'qa-qahid', 'Tobi', 'Statesqa', '1985-05-10', stated => 'hid-qdsqd5'));
select pg_temp.expect('5r a real desk, a QA patient''s Health ID stated: created, real',
  'approved_new_identity/-/open 0/-/no sealedQa key/real patient',
  pg_temp.reg(1, 'real-qahid', 'Uche', 'Statesqa', '1986-06-11', stated => 'HID-QDSQD5'));
select pg_temp.expect('5s another QA facility, the QA desk''s recorded phone: sent for review with the QA desk''s patient',
  'review_required/qa-new/open 0/phone/sealedQa true/no patient',
  pg_temp.reg(7, 'qa2-deskphone', 'Vera', 'Otherqa', '1987-07-12', pg_temp.phone_of('qa-new')));
select pg_temp.expect('5t a real desk, the QA desk''s recorded phone: created, real',
  'approved_new_identity/-/open 0/-/no sealedQa key/real patient',
  pg_temp.reg(1, 'real-deskphone', 'Wale', 'Otherreal', '1987-07-12', pg_temp.phone_of('qa-new')));
select pg_temp.expect('5u a QA desk, another QA facility''s unknown record by Health ID: to review, no candidate',
  'review_required/-/open 0/stated_health_id/sealedQa true/no patient',
  pg_temp.reg(5, 'qa-qaunknown', 'Xena', 'Unknownqa', '1988-08-13', stated => 'HID-QDSUB2'));
select pg_temp.expect('5v a real desk, a QA facility''s unknown record by Health ID: created, real',
  'approved_new_identity/-/open 0/-/no sealedQa key/real patient',
  pg_temp.reg(1, 'real-qaunknown', 'Yemi', 'Unknownqa', '1988-08-13', stated => 'HID-QDSUB2'));
select pg_temp.expect('5w a real desk, another real facility''s unknown record by Health ID: to review, no candidate',
  'review_required/-/open 0/stated_health_id/no sealedQa key/no patient',
  pg_temp.reg(1, 'real-realunknown', 'Zara', 'Unknownreal', '1989-09-14', stated => 'HID-QDSUD2'));
select pg_temp.expect('5x a QA desk, a real facility''s unknown record by Health ID: created, sealed',
  'approved_new_identity/-/open 0/-/sealedQa true/QA patient',
  pg_temp.reg(5, 'qa-realunknown', 'Amaka', 'Unknownreal', '1989-09-14', stated => 'HID-QDSUD2'));
select pg_temp.expect('5y a QA desk, an identified QA record''s held phone: to review with it',
  'review_required/QU_I/open 0/phone/sealedQa true/no patient',
  pg_temp.reg(5, 'qa-qaheld', 'Bisi', 'Heldphoneqa', '1979-01-15', repeat('d4', 32)));
select pg_temp.expect('5z a real desk, an identified QA record''s held phone: created, real',
  'approved_new_identity/-/open 0/-/no sealedQa key/real patient',
  pg_temp.reg(1, 'real-qaheld', 'Chuka', 'Heldphoneqa', '1979-01-15', repeat('d4', 32)));
select pg_temp.expect('5za a real desk, an identified real record''s held phone: to review with it',
  'review_required/RU_I/open 0/phone/no sealedQa key/no patient',
  pg_temp.reg(1, 'real-realheld', 'Dimeji', 'Heldphonereal', '1978-02-16', repeat('e5', 32)));
select pg_temp.expect('5zb a QA desk, an identified real record''s held phone: created, sealed',
  'approved_new_identity/-/open 0/-/sealedQa true/QA patient',
  pg_temp.reg(5, 'qa-realheld', 'Ebere', 'Heldphonereal', '1978-02-16', repeat('e5', 32)));

-- 5zc. Open registrations and records in review count on the same side only. Two open cases are kept, each sent to
-- review by another facility's unknown record (no candidate): at Q2 (QA) and at R2 (real), one by name and date of
-- birth and one by phone.
select pg_temp.expect('5zc the open QA case at Q2', 'review_required/-/open 0/stated_health_id/sealedQa true/no patient',
  pg_temp.reg(7, 'qa2-open', 'Efe', 'Openqa', '1991-01-01', stated => 'HID-QDSUA2', keep => true));
select pg_temp.expect('5zd the open QA case at Q2 with a phone', 'review_required/-/open 0/stated_health_id/sealedQa true/no patient',
  pg_temp.reg(7, 'qa2-open-phone', 'Funke', 'Phoneopenqa', '1985-05-05', repeat('f6', 32), 'HID-QDSUA2', keep => true));
select pg_temp.expect('5ze the open real case at R2', 'review_required/-/open 0/stated_health_id/no sealedQa key/no patient',
  pg_temp.reg(3, 'real2-open', 'Hadiza', 'Openreal', '1992-02-02', stated => 'HID-QDSUC2', keep => true));
select pg_temp.expect('5zf the open real case at R2 with a phone',
  'review_required/-/open 0/stated_health_id/no sealedQa key/no patient',
  pg_temp.reg(3, 'real2-open-phone', 'Ike', 'Phoneopenreal', '1986-06-06', repeat('a7', 32), 'HID-QDSUC2', keep => true));
select pg_temp.expect('5zg a QA desk, the QA open case''s name and date of birth: counted',
  'review_required/-/open 1/open_registration/sealedQa true/no patient',
  pg_temp.reg(5, 'qa-openqa', 'Gozie', 'Openqa', '1991-01-01'));
select pg_temp.expect('5zh a real desk, the QA open case''s name and date of birth: not counted',
  'approved_new_identity/-/open 0/-/no sealedQa key/real patient',
  pg_temp.reg(1, 'real-openqa', 'Halima', 'Openqa', '1991-01-01'));
select pg_temp.expect('5zi a real desk, the real open case''s name and date of birth: counted',
  'review_required/-/open 1/open_registration/no sealedQa key/no patient',
  pg_temp.reg(1, 'real-openreal', 'Ifeoma', 'Openreal', '1992-02-02'));
select pg_temp.expect('5zj a QA desk, the real open case''s name and date of birth: not counted',
  'approved_new_identity/-/open 0/-/sealedQa true/QA patient',
  pg_temp.reg(5, 'qa-openreal', 'Jumoke', 'Openreal', '1992-02-02'));
select pg_temp.expect('5zk a QA desk, the QA open case''s phone: counted',
  'review_required/-/open 1/open_registration/sealedQa true/no patient',
  pg_temp.reg(5, 'qa-openqa-phone', 'Kunle', 'Otherphone', '1970-10-10', repeat('f6', 32)));
select pg_temp.expect('5zl a real desk, the QA open case''s phone: not counted',
  'approved_new_identity/-/open 0/-/no sealedQa key/real patient',
  pg_temp.reg(1, 'real-openqa-phone', 'Lanre', 'Otherphone', '1970-10-10', repeat('f6', 32)));
select pg_temp.expect('5zm a real desk, the real open case''s phone: counted',
  'review_required/-/open 1/open_registration/no sealedQa key/no patient',
  pg_temp.reg(1, 'real-openreal-phone', 'Mobola', 'Otherphone', '1971-11-11', repeat('a7', 32)));
select pg_temp.expect('5zn a QA desk, the real open case''s phone: not counted',
  'approved_new_identity/-/open 0/-/sealedQa true/QA patient',
  pg_temp.reg(5, 'qa-openreal-phone', 'Nkem', 'Otherphone', '1971-11-11', repeat('a7', 32)));
select pg_temp.expect('5zo a QA desk, a QA record in review with the same details: counted',
  'review_required/-/open 1/open_registration/sealedQa true/no patient',
  pg_temp.reg(5, 'qa-heldqa', 'Musa', 'Heldqa', '1993-03-03'));
select pg_temp.expect('5zp a real desk, a QA record in review with the same details: not counted',
  'approved_new_identity/-/open 0/-/no sealedQa key/real patient',
  pg_temp.reg(1, 'real-heldqa', 'Musa', 'Heldqa', '1993-03-03'));
select pg_temp.expect('5zq a real desk, a real record in review with the same details: counted',
  'review_required/-/open 1/open_registration/no sealedQa key/no patient',
  pg_temp.reg(1, 'real-heldreal', 'Nneka', 'Heldreal', '1994-04-04'));
select pg_temp.expect('5zr a QA desk, a real record in review with the same details: not counted',
  'approved_new_identity/-/open 0/-/sealedQa true/QA patient',
  pg_temp.reg(5, 'qa-heldreal', 'Nneka', 'Heldreal', '1994-04-04'));

-- 5zs. Review at a QA facility: create_new makes a sealed QA patient; link_existing to its QA candidate; reject; the
-- case's creator refused. A real facility's create_new makes a real patient; the demo facility's is refused.
select pg_temp.expect('5zs a QA case for review', 'review_required/QP2/open 0/name_and_date_of_birth/sealedQa true/no patient',
  pg_temp.reg(5, 'qa-review', 'Chika', 'Qaonly', '1970-07-07', keep => true));
select pg_temp.expect('5zt the QA approver creates the patient: a sealed QA patient', 'approved_new_identity/2/QA patient/false',
  pg_temp.review(6, 'qa-review', 'create_new'));
select pg_temp.expect('5zu the QA approver links the QA candidate', 'linked_existing/2/QA patient/false',
  pg_temp.review(6, 'qa-review', 'link_existing', 'QP2'));
select pg_temp.expect('5zv the QA approver rejects', 'rejected/2/no patient/false', pg_temp.review(6, 'qa-review', 'reject'));
-- Nothing left unsealed by an approver's create_new either: its member insert failing fails the decision. (5f's
-- refusing trigger went with its savepoint, so it is made again here.)
reset role;
savepoint s5_review_seal;
create function pg_temp.refuse_member() returns trigger language plpgsql as $$
begin
  raise exception using errcode = 'P0001', message = 'QADESK_SUITE_MEMBER_REFUSED';
end
$$;
create trigger qadesk_suite_refuse before insert on identity.sealed_qa_members
  for each row execute function pg_temp.refuse_member();
\if :qd_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.footprint() as footprint_before \gset
select pg_temp.expect('5zv2 the member insert refused: the QA approver''s create_new fails, no patient with its Health ID, nothing written',
  'P0001 QADESK_SUITE_MEMBER_REFUSED | 0 | ' || :'footprint_before',
  pg_temp.review(6, 'qa-review', 'create_new') || ' | '
  || pg_temp.patients_with(pg_temp.hid_of('qa-review/create_new')) || ' | ' || pg_temp.footprint());
reset role;
rollback to savepoint s5_review_seal;
\if :qd_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5zw a QA case started by an approver (the open QA case above counts too)',
  'review_required/QP2/open 1/name_and_date_of_birth+open_registration/sealedQa true/no patient',
  pg_temp.reg(6, 'qa-review-own', 'Chika', 'Qaonly', '1970-07-07', keep => true));
select pg_temp.expect('5zx its creator cannot decide it', '42501 NO_NIN_REVIEW_SECOND_PERSON',
  pg_temp.review(6, 'qa-review-own', 'create_new'));
select pg_temp.expect('5zy a real case for review', 'review_required/RP2/open 0/name_and_date_of_birth/no sealedQa key/no patient',
  pg_temp.reg(1, 'real-review', 'Bayo', 'Realonly', '1975-05-05', keep => true));
select pg_temp.expect('5zz the real approver creates the patient: real', 'approved_new_identity/2/real patient/false',
  pg_temp.review(2, 'real-review', 'create_new'));
-- A case without a NIN at the demo facility cannot arise (registration is refused there); one is written here as the
-- owner, with the case marker, in the demo desk's context, to stand in for it.
reset role;
select pg_temp.as_member(9);
insert into identity.no_nin_case_writes (case_id) values (pg_temp.case_of('demo-case'));
insert into identity.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id, status,
  first_name, last_name, full_name, dob, gender, identity_evidence, no_nin_reason, idempotency_key, request_sha256)
values (pg_temp.case_of('demo-case'), pg_temp.uid('e2150000', 42), pg_temp.uid('e2150100', 9), pg_temp.uid('e2150300', 9),
  'review_required', 'Ada', 'Democase', 'Ada Democase', '1982-02-02', 'female', 'none', 'no_nin',
  'qadesk-suite-demo-case-key', md5('demo-case') || md5('demo-case/'));
delete from identity.no_nin_case_writes where case_id = pg_temp.case_of('demo-case');
\if :qd_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.footprint() as footprint_before \gset
select pg_temp.expect('5zza the demo approver''s create_new is refused and creates no patient',
  '42501 NO_NIN_REGISTRATION_SEALED_FACILITY | ' || :'footprint_before',
  pg_temp.review(10, 'demo-case', 'create_new') || ' | ' || pg_temp.footprint());
-- The demo case is an open registration at no desk: not at a real one, not at a QA one.
select pg_temp.expect('5zza2 a real desk, the demo case''s name and date of birth: not counted',
  'approved_new_identity/-/open 0/-/no sealedQa key/real patient',
  pg_temp.reg(1, 'real-democase', 'Ada', 'Democase', '1982-02-02'));
select pg_temp.expect('5zza3 a QA desk, the demo case''s name and date of birth: not counted',
  'approved_new_identity/-/open 0/-/sealedQa true/QA patient',
  pg_temp.reg(5, 'qa-democase', 'Ada', 'Democase', '1982-02-02'));

-- 5zzb. The SMS claim. Three queued reminders, the oldest first: A (the QA desk's patient at Q1, pending), B (another
-- QA desk patient at Q1, under a lapsed lease), C (a real desk's patient at R1, pending), each for an appointment
-- booked, reminded and starting in three hours, to the phone the desk recorded. The claim is copied for this
-- transaction with its clock line at noon Lagos (as appointment-notices.integration.sql does), so the cases run at any
-- hour.
select pg_temp.expect('5zzb a second QA desk patient', 'approved_new_identity/-/open 0/-/sealedQa true/QA patient',
  pg_temp.reg(5, 'qa-sms-b', 'Ola', 'Smsqa', '1977-03-03', keep => true));
select pg_temp.expect('5zzc a real desk patient', 'approved_new_identity/-/open 0/-/no sealedQa key/real patient',
  pg_temp.reg(1, 'real-sms', 'Olu', 'Smsreal', '1977-07-07', keep => true));
reset role;
create temporary table qd_sms (label text primary key, patient_label text, facility_label text, k integer, state text,
  created timestamptz);
insert into qd_sms values
  ('A', 'qa-new', 'Q1', 1, 'pending', '2001-01-01 00:00:01+00'),
  ('B', 'qa-sms-b', 'Q1', 2, 'claimed', '2001-01-01 00:00:02+00'),
  ('C', 'real-sms', 'R1', 3, 'pending', '2001-01-01 00:00:03+00');
grant select on qd_sms to public;
insert into ehr.appointments (id, facility_id, organization_id, patient_id, department_code, starts_at, length_minutes,
  ends_at, appointment_day, visit_type, status, booking_basis, booked_by_account_id, booked_by_membership_id,
  status_changed_by_membership_id, updated_by_membership_id, reminder_sent_at)
select pg_temp.uid('e2150700', sms.k), facility.facility, facility.organization, pg_temp.patient_of(sms.patient_label),
       'general_outpatient', slot.starts, 30, slot.starts + interval '30 minutes',
       (slot.starts at time zone 'Africa/Lagos')::date, 'follow_up', 'booked', 'own_facility',
       pg_temp.uid('e2150100', desk.n), pg_temp.uid('e2150300', desk.n), pg_temp.uid('e2150300', desk.n),
       pg_temp.uid('e2150300', desk.n), clock_timestamp() - interval '1 hour'
  from qd_sms sms
  join qd_facilities facility on facility.label = sms.facility_label
  join qd_members desk on desk.facility_label = sms.facility_label and desk.role_code = 'receptionist'
  cross join (select date_trunc('hour', clock_timestamp()) + interval '3 hours' as starts) slot;
insert into ehr.appointment_sms_outbox (id, appointment_id, facility_id, patient_id, contact_id, created_at, state,
  attempt_count, claimed_by, claimed_until)
select pg_temp.uid('e2150800', sms.k), pg_temp.uid('e2150700', sms.k), facility.facility,
       pg_temp.patient_of(sms.patient_label),
       (select facility_contact.id from identity.patient_facility_contacts facility_contact
         where facility_contact.patient_id = pg_temp.patient_of(sms.patient_label)
           and facility_contact.facility_id = facility.facility),
       sms.created, sms.state, case when sms.state = 'claimed' then 1 else 0 end,
       case when sms.state = 'claimed' then 'qadesk-suite-old-sender' end,
       case when sms.state = 'claimed' then clock_timestamp() - interval '1 minute' end
  from qd_sms sms join qd_facilities facility on facility.label = sms.facility_label;
-- The control as production reads it (0156's FORCE lifted for this transaction, as appointment-notices does), and
-- the claim's copy.
alter table platform.control_settings no force row level security;
create function pg_temp.claim_copy() returns text language plpgsql as $$
declare
  clock_line constant text :=
    'lagos_hour integer := extract(hour from (clock_timestamp() at time zone ''Africa/Lagos''))::integer;';
  copy_line constant text :=
    'lagos_hour integer := coalesce(nullif(current_setting(''n215.lagos_hour'', true), '''')::integer, '
    || 'extract(hour from (clock_timestamp() at time zone ''Africa/Lagos''))::integer);';
  definition text := pg_get_functiondef('identity.appointment_sms_claim(text, integer)'::regprocedure);
  found integer;
begin
  found := (length(definition) - length(replace(definition, clock_line, ''))) / length(clock_line);
  if found = 1 then
    execute replace(definition, clock_line, copy_line);
  end if;
  return found::text;
end
$$;
select pg_temp.expect('5zzd the claim''s copy: its clock line found once, and replaced', '1', pg_temp.claim_copy());
select set_config('n215.lagos_hour', '12', true) as qd_lagos_hour \gset
create function pg_temp.sms_claim(batch integer) returns text language plpgsql as $$
declare
  claimed text;
begin
  perform pg_temp.as_system();
  select string_agg(coalesce((select registration_case.label from pg_temp.qd_cases registration_case
                                where registration_case.id = claim.registration_case_id), 'unlabelled')
                    || ' at ' || claim.facility_name, ',')
    into claimed from identity.appointment_sms_claim('qadesk-suite-sender', batch) claim;
  return coalesce(claimed, '(none)');
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
create function pg_temp.sms_rows() returns text language sql security definer as $$
  select string_agg(sms.label || ' ' || outbox.state || ':' || coalesce(outbox.last_error_code, '-') || ':'
                    || coalesce(outbox.claimed_by, '-'), ', ' order by sms.label)
    from pg_temp.qd_sms sms join ehr.appointment_sms_outbox outbox on outbox.id = pg_temp.uid('e2150800', sms.k);
$$;
\if :qd_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5zze with the control off: nothing leased, nothing closed',
  '(none) | A pending:-:-, B claimed:-:qadesk-suite-old-sender, C pending:-:-',
  pg_temp.sms_claim(10) || ' | ' || pg_temp.sms_rows());
reset role;
update platform.control_settings set enabled = true where control_key = 'appointment_sms_reminders_enabled';
\if :qd_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5zzf a claim of one: the QA patient''s oldest closed unsent, the QA row under a lapsed lease never leased, the real one leased',
  'real-sms at QA desk suite clinic R1 | A failed:SEALED_QA_PATIENT:-, B claimed:-:qadesk-suite-old-sender, C claimed:-:qadesk-suite-sender',
  pg_temp.sms_claim(1) || ' | ' || pg_temp.sms_rows());
select pg_temp.expect('5zzg the next claim of one: the other QA row closed unsent, nothing leased',
  '(none) | A failed:SEALED_QA_PATIENT:-, B failed:SEALED_QA_PATIENT:-, C claimed:-:qadesk-suite-sender',
  pg_temp.sms_claim(1) || ' | ' || pg_temp.sms_rows());
-- 5zzh. A demo patient's reminder is leased as before 0215. The demo desk records no contact today; one is written
-- here as the owner, on the demo case above, to stand in for it: D, for DP1 at the demo facility.
reset role;
select pg_temp.as_member(9);
insert into identity.registration_case_contacts (registration_case_id, facility_id, phone_ciphertext,
  address_ciphertext, key_version, created_by_account_id, created_by_membership_id)
values (pg_temp.case_of('demo-case'), pg_temp.uid('e2150000', 42), decode(repeat('11', 40), 'hex'),
  decode(repeat('22', 60), 'hex'), 'k1', pg_temp.uid('e2150100', 9), pg_temp.uid('e2150300', 9));
insert into identity.patient_facility_contacts (patient_id, facility_id, registration_case_id, phone_ciphertext,
  address_ciphertext, key_version, created_by_account_id, created_by_membership_id)
values (pg_temp.patient_of('DP1'), pg_temp.uid('e2150000', 42), pg_temp.case_of('demo-case'),
  decode(repeat('11', 40), 'hex'), decode(repeat('22', 60), 'hex'), 'k1', pg_temp.uid('e2150100', 9),
  pg_temp.uid('e2150300', 9));
insert into qd_cases values ('demo-case', pg_temp.case_of('demo-case'));
insert into qd_sms values ('D', 'DP1', 'D', 4, 'pending', '2001-01-01 00:00:04+00');
insert into ehr.appointments (id, facility_id, organization_id, patient_id, department_code, starts_at, length_minutes,
  ends_at, appointment_day, visit_type, status, booking_basis, booked_by_account_id, booked_by_membership_id,
  status_changed_by_membership_id, updated_by_membership_id, reminder_sent_at)
select pg_temp.uid('e2150700', sms.k), facility.facility, facility.organization, pg_temp.patient_of(sms.patient_label),
       'general_outpatient', slot.starts, 30, slot.starts + interval '30 minutes',
       (slot.starts at time zone 'Africa/Lagos')::date, 'follow_up', 'booked', 'own_facility',
       pg_temp.uid('e2150100', desk.n), pg_temp.uid('e2150300', desk.n), pg_temp.uid('e2150300', desk.n),
       pg_temp.uid('e2150300', desk.n), clock_timestamp() - interval '1 hour'
  from qd_sms sms
  join qd_facilities facility on facility.label = sms.facility_label
  join qd_members desk on desk.facility_label = sms.facility_label and desk.role_code = 'receptionist'
  cross join (select date_trunc('hour', clock_timestamp()) + interval '3 hours' as starts) slot
 where sms.label = 'D';
insert into ehr.appointment_sms_outbox (id, appointment_id, facility_id, patient_id, contact_id, created_at, state,
  attempt_count)
select pg_temp.uid('e2150800', sms.k), pg_temp.uid('e2150700', sms.k), facility.facility,
       pg_temp.patient_of(sms.patient_label),
       (select facility_contact.id from identity.patient_facility_contacts facility_contact
         where facility_contact.patient_id = pg_temp.patient_of(sms.patient_label)
           and facility_contact.facility_id = facility.facility),
       sms.created, sms.state, 0
  from qd_sms sms join qd_facilities facility on facility.label = sms.facility_label
 where sms.label = 'D';
\if :qd_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5zzh the next claim of one: the demo patient''s reminder leased, as before 0215',
  'demo-case at QA desk suite clinic D | A failed:SEALED_QA_PATIENT:-, B failed:SEALED_QA_PATIENT:-, '
  || 'C claimed:-:qadesk-suite-sender, D claimed:-:qadesk-suite-sender',
  pg_temp.sms_claim(1) || ' | ' || pg_temp.sms_rows());

-- 6. The callers.
reset role;
select pg_temp.expect('6a EXECUTE on the three for Identity''s runtime only',
  'true,true,true|false,false,false,false,false,false',
  (select string_agg(has_function_privilege('hid_identity_runtime', signature, 'execute')::text, ',' order by n)
     from unnest(pg_temp.targets()) with ordinality target(signature, n)) || '|'
  || (select string_agg(allowed.any_execute::text, ',' order by allowed.runtime)
        from (select runtime, bool_or(has_function_privilege(runtime, signature, 'execute')) as any_execute
                from unnest(array['public', 'hid_ehr_runtime', 'hid_outreach_runtime', 'hid_lab_runtime',
                                  'hid_pharmacy_runtime', 'hid_schema_test_runtime']) runtime
                cross join unnest(pg_temp.targets()) signature
               group by runtime) allowed));
select pg_temp.expect('6b no runtime may read or write identity.sealed_qa_members',
  'false,false,false,false',
  has_table_privilege('hid_identity_runtime', 'identity.sealed_qa_members', 'select')::text || ','
  || has_table_privilege('hid_identity_runtime', 'identity.sealed_qa_members', 'insert')::text || ','
  || has_table_privilege('hid_identity_api_runtime', 'identity.sealed_qa_members', 'select')::text || ','
  || has_any_column_privilege('hid_identity_api_runtime', 'identity.sealed_qa_members', 'insert')::text);
create function pg_temp.try(statement text) returns text language plpgsql as $$
begin
  execute statement;
  return 'ran';
exception when others then
  return sqlstate;
end
$$;
\if :qd_as_runtime
set local role hid_identity_api_runtime;
select pg_temp.expect('6c Identity''s runtime cannot write a member itself', '42501',
  pg_temp.try('insert into identity.sealed_qa_members (member_kind, member_id) values (''patient'', gen_random_uuid())'));
\endif
create function pg_temp.claim_as_staff() returns text language plpgsql as $$
begin
  perform pg_temp.as_member(5);
  perform 1 from identity.appointment_sms_claim('qadesk-suite-sender', 1);
  return 'ran';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
select pg_temp.expect('6d the claim refuses a staff session', '42501 APPOINTMENT_SMS_SYSTEM_ONLY', pg_temp.claim_as_staff());
select pg_temp.expect('6e the QA desk for another purpose: refused', '42501 NO_NIN_REGISTRATION_DENIED',
  pg_temp.reg(5, 'qa-purpose', 'Pelu', 'Purpose', '1990-01-01', purpose => 'treatment'));
select pg_temp.expect('6f a QA member without the registration permission: refused', '42501 NO_NIN_REGISTRATION_DENIED',
  pg_temp.reg(11, 'qa-lab', 'Remi', 'Labmember', '1990-01-01'));
-- Identity's capability read (registration-without-nin.service.ts, WITHOUT_NIN_SEALED_SQL), word for word: whether
-- the desk is refused a registration without a NIN.
create function pg_temp.desk_without_nin_sealed(uuid) returns boolean language sql as $$
select coalesce(identity.sealed_demo_facility($1::uuid), false) as sealed
$$;
select pg_temp.expect('6g the capability read: true at the demo facility only (QA, real and no facility: false)',
  'true,false,false,false,false',
  pg_temp.desk_without_nin_sealed(pg_temp.uid('e2150000', 42))::text || ','
  || pg_temp.desk_without_nin_sealed(pg_temp.uid('e2150000', 22))::text || ','
  || pg_temp.desk_without_nin_sealed(pg_temp.uid('e2150000', 32))::text || ','
  || pg_temp.desk_without_nin_sealed(pg_temp.uid('e2150000', 2))::text || ','
  || pg_temp.desk_without_nin_sealed(null)::text);
reset role;

rollback;

\if :qd_dblink_usable
\if :qd_dblink_create
drop extension dblink;
\endif
\endif
