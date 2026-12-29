\set ON_ERROR_STOP on
-- 0175 (ID-8b): the migration file itself, run as written (psql \ir) the way
-- the runner runs it inside its transaction. Rollback-only, apart from the
-- dblink extension below. On a migrated database 0175 has run already:
--   0. a later file (0186, card links) builds the patient's access log from
--      0175's body and adds its own kinds: for this transaction that body is
--      put back as 0175 left it, so every case runs on what 0175 made;
--   1. busy refusals, first, before this transaction locks any table: each
--      lock the header declares (SHARE on identity.patient_merges, ACCESS
--      EXCLUSIVE on lab.work_items and ehr.record_versions, ACCESS SHARE on
--      the six tables the consent
--      gate's body names, on identity.unknown_patients and on the two more
--      tables the own-work tests' bodies name, identity.own_work_patients and
--      identity.patients) is taken in the
--      file's NOWAIT lock step at exactly that mode: a second session
--      (dblink) holds one of them at a time, while this transaction holds an
--      earlier file's lock so the file makes one attempt; in the weakest mode
--      that conflicts with it (ROW EXCLUSIVE for SHARE, ACCESS SHARE for
--      ACCESS EXCLUSIVE, ACCESS EXCLUSIVE for ACCESS SHARE) the file refuses
--      at once (busy), and in the strongest mode compatible with it (SHARE,
--      EXCLUSIVE; none for ACCESS EXCLUSIVE) it goes past its lock step and
--      answers "already applied"; each run is timed, so a lock that waited
--      (and then ended in 55P03, which reads like a busy refusal) fails its
--      case. Then the second session writes to
--      identity.patient_merges (ROW EXCLUSIVE, as a merge request does): the
--      file tries for about 5 seconds (and less than 6.5) and refuses with
--      55P03 "0175: ...
--      stayed busy for 5 seconds; nothing applied; run the release again at a
--      quieter time"; while this transaction already holds another file's
--      strong lock, it refuses at once ("... so it does not wait; ..."). A
--      write in flight on identity.consent_grants does not stop it. Both
--      refusals are the messages the runner's dry run retries
--      (hid-system#306); nothing is applied;
--   2. a second run answers "already applied" (55000) and changes nothing; a
--      new function missing, either policy missing, one replaced body changed
--      (the access log, an own-work test, the notices' Seen), or another
--      identity function named like patient_merge is a half state;
--   3. 0175 taken away for this transaction (its five functions, its index
--      and its two policies dropped, the seven bodies it replaces put back as
--      0001-0154 left them, and 0168's list and Seen made again as 0168 left
--      them, with 0168's columns, owner and grants, each checked by its md5,
--      without compiling them,
--      so this backend's type cache never builds identity.unknown_patients'
--      row type before 3g): a half state (the index alone, the policy alone), each pinned
--      body changed alone (the seven it replaces and the twenty-two it calls,
--      then 0168's list, Seen, session and ehr.context_allows, and Seen's
--      owner), each policy it reads through changed, a table it reads or writes
--      under forced row-level security or another owner, a hid_ role a member
--      of the owner, a column changed, the gate's or an own-work test's
--      attributes changed, 0174's
--      statuses changed, lab.work_items or ehr.record_versions not forced, a
--      version row's or a lab item's column renamed, 0154, 0168 or 0174
--      missing, and an option-A object there each refuse with 55000 and apply
--      nothing;
--      then 3g, in this backend with its type cache still cold (shown: a
--      field of identity.unknown_patients' row type waits for a lock): with
--      identity.unknown_patients held by a second session the file refuses
--      busy at once; with every other table of every schema but the
--      catalog's held in ACCESS EXCLUSIVE (all but the declared ones) it
--      applies all the same, so it locks none of them, not even for a moment
--      while plpgsql's validator builds a %rowtype; then 0175 applies: the
--      index, the five functions, the nine bodies and the two policies; it
--      takes no lock beyond its header's, holds every lock its header
--      declares, holds no lock on any ehr., lab. or pharmacy. table but
--      lab.work_items and ehr.record_versions, and takes ACCESS EXCLUSIVE on
--      nothing else; the owners and grants are as it says (0168's list and
--      Seen: the gate's owner, from_merged_record, EXECUTE to the EHR runtime
--      as before); a second run answers "already applied".
-- The cases are counted in a temporary sequence made before the transaction,
-- so a case inside a savepoint that is later rolled back still counts.
-- Fictional values only.
set plpgsql.variable_conflict = error;

-- dblink is created before the transaction (creating it inside would lock its
-- result type at ACCESS EXCLUSIVE, which the file reads as "this transaction
-- holds an earlier migration's locks") and dropped again at the end.
select exists (select 1 from pg_available_extensions where name = 'dblink') as m208_dblink_available,
       not exists (select 1 from pg_extension where extname = 'dblink') as m208_dblink_create,
       current_user as m208_login \gset
create temporary sequence m208_passed;
-- The schema's owner, read from the catalogue (the owner of 0003's identity.consent_grants, which 0104's gate reads;
-- 0175 makes its functions the gate's owner's), and whether it bypasses row-level security: relb_migrator (NOBYPASSRLS)
-- in production, the acceptance run's own user (a superuser) in CI. No case names the role. Read before the
-- transaction, so it holds no lock.
select pg_get_userbyid(relation.relowner) as m208_owner,
       (select role_row.rolsuper or role_row.rolbypassrls from pg_roles role_row where role_row.oid = relation.relowner)
         as m208_owner_bypasses_rls
  from pg_class relation where relation.oid = 'identity.consent_grants'::regclass \gset
\if :m208_dblink_available
\if :m208_dblink_create
create extension dblink with schema public;
\endif
\endif

begin;

\set run0175 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0175_patient_merge_link.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'

-- A case: stops the suite at once when it fails. (Functions only until 1 is done: a temporary table or sequence
-- would be a relation this transaction holds at ACCESS EXCLUSIVE.)
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception '0175 migrations suite failed: %: expected [%] got [%]', case_name, expected, coalesce(actual, 'null');
  end if;
  perform nextval('pg_temp.m208_passed');
end
$$;
-- The runner's test for a file's own busy refusal (dry-run-attempts.mjs).
create function pg_temp.answer(sqlstate text, message text) returns text language sql immutable as $$
  select case when sqlstate = '55P03' and message ~ '^0175: '
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              when sqlstate = '00000' then 'applied'
              else sqlstate || ' ' || message end;
$$;
-- The bodies 0175 replaces: signature, 0001-0154's md5, language, volatility (and STRICT, as 0133's own-work tests are),
-- search_path.
create function pg_temp.replaced() returns table (signature text, body_md5 text, language_name text, volatility text,
  search_path text) language sql immutable as $$
  values
    ('identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamp with time zone)', '732d11892dd4e27e1ff9093ae3b7de5a', 'sql', 'stable', 'identity, auth, pg_temp'),
    ('identity.list_unknown_patients(text,integer,timestamp with time zone,uuid)', '185f6979cc430e8ced7a5e26f8b0e8ee', 'plpgsql', 'volatile', 'pg_catalog, pg_temp'),
    ('identity.identify_unknown_patient(uuid,bigint,text,text,date,text,text,bytea,bytea,text,text,text)', '8ad79060ddaceb0d44f372cba89c1370', 'plpgsql', 'volatile', 'pg_catalog, pg_temp'),
    ('identity.decide_unknown_patient(uuid,text,bigint,text,text,text)', 'd14aa8da8806da914c451ec3351d377c', 'plpgsql', 'volatile', 'pg_catalog, pg_temp'),
    ('identity.patient_self_access_log(text,uuid,integer,timestamp with time zone,bigint)', '5c90ad906fc73ddf25a8eef4d1f19129', 'plpgsql', 'stable', 'pg_catalog, pg_temp'),
    ('identity.lab_work_patient_allows(uuid,uuid,uuid,text)', 'ef568a87ef2d6d35004638e12796f969', 'sql', 'stable strict', 'pg_catalog, pg_temp'),
    ('identity.pharmacy_work_patient_allows(uuid,uuid,uuid,text)', 'cfc636db0a3457b5661adde458d4d07a', 'sql', 'stable strict', 'pg_catalog, pg_temp');
$$;
-- L10: 0168's list and Seen, which 0175 drops and makes again with one more column: signature, 0168's md5.
create function pg_temp.notice_replaced() returns table (signature text, body_md5 text) language sql immutable as $$
  values
    ('ehr.list_order_notices(text,integer,timestamp with time zone,uuid,integer)', '77acb39a9641a5cd47d61ec973834afa'),
    ('ehr.mark_order_notice_seen(uuid)', '5e2695adee178d8c35e4c608ac295b91');
$$;
-- What the file makes, in one line: the index, the five new functions, the replaced bodies that are 0175's (not
-- 0001-0154's or 0168's), the grants of the helper and the two commands, and the policies on lab.work_items and
-- ehr.record_versions.
create function pg_temp.made() returns text language sql as $$
  select (select count(*) from pg_class where relname = 'patient_merges_one_live_link_per_source_ux') || ' index, '
      || (select count(*) from unnest(array['identity.patient_record_ids(uuid)', 'identity.approve_patient_merge(uuid,bigint,text,text)',
            'identity.undo_patient_merge(uuid,bigint,text,text,text)', 'identity.record_merge_source_held(uuid)',
            'identity.record_merge_target_deletion_pending(uuid)']) wanted(signature)
           where to_regprocedure(wanted.signature) is not null) || ' functions, '
      || (select count(*) from (select replaced.signature, replaced.body_md5 from pg_temp.replaced() replaced
                                union all
                                select notice.signature, notice.body_md5 from pg_temp.notice_replaced() notice) replaced
           where to_regprocedure(replaced.signature) is not null
             and (select md5(proc.prosrc) from pg_proc proc where proc.oid = to_regprocedure(replaced.signature))
                 is distinct from replaced.body_md5) || ' replaced, '
      || (select count(*) from pg_proc proc, lateral aclexplode(proc.proacl) acl
           where proc.oid in (to_regprocedure('identity.patient_record_ids(uuid)'),
                              to_regprocedure('identity.approve_patient_merge(uuid,bigint,text,text)'),
                              to_regprocedure('identity.undo_patient_merge(uuid,bigint,text,text,text)'))
             and acl.grantee <> proc.proowner) || ' granted, '
      || (select count(*) from pg_policy policy_row
           where (policy_row.polrelid = 'lab.work_items'::regclass and policy_row.polname = 'lab_work_items_cancel_check_read')
              or (policy_row.polrelid = 'ehr.record_versions'::regclass
                  and policy_row.polname = 'record_versions_cancel_check_read')) || ' policies';
$$;
-- The locks the header declares (pg_locks' names).
create function pg_temp.declared() returns table (table_name text, mode text) language sql immutable as $$
  values ('identity.patient_merges', 'ShareLock'), ('lab.work_items', 'AccessExclusiveLock'), ('ehr.record_versions', 'AccessExclusiveLock'), ('identity.consent_grants', 'AccessShareLock'), ('auth.accounts', 'AccessShareLock'), ('identity.purpose_of_use_codes', 'AccessShareLock'), ('identity.consent_directives', 'AccessShareLock'), ('identity.consent_directive_versions', 'AccessShareLock'), ('identity.staff_facility_memberships', 'AccessShareLock'), ('identity.unknown_patients', 'AccessShareLock'), ('identity.own_work_patients', 'AccessShareLock'), ('identity.patients', 'AccessShareLock');
$$;
-- The declared locks taken first by this transaction, but for one table: so no other session (autovacuum's
-- truncation, which takes ACCESS EXCLUSIVE for a moment, included) can make a case's run busy where the case expects
-- it past the lock step while this transaction holds strong locks (one NOWAIT attempt, no retry).
create function pg_temp.quiet(except_table text) returns void language plpgsql as $$
declare
  item record;
begin
  for item in select declared.table_name, declared.mode from pg_temp.declared() declared
               where declared.table_name is distinct from except_table loop
    execute format('lock table %s in %s mode', item.table_name,
      case item.mode when 'ShareLock' then 'share' when 'AccessExclusiveLock' then 'access exclusive'
                     else 'access share' end);
  end loop;
end
$$;
create function pg_temp.lock_hold(table_name text, hold text) returns void language plpgsql as $$
begin
  perform public.dblink_exec('m208_blocker', 'begin');
  perform public.dblink_exec('m208_blocker', format('lock table %s in %s mode nowait', table_name, hold));
end
$$;
create function pg_temp.lock_release() returns void language plpgsql as $$
begin
  perform public.dblink_exec('m208_blocker', 'rollback');
end
$$;
-- A body changed (a comment added at its end), as a later file would change it; not compiled, so this backend's type
-- cache stays cold for 3g.
create function pg_temp.change_body(signature text) returns void language plpgsql set check_function_bodies = off as $$
begin
  execute regexp_replace(pg_get_functiondef(signature::regprocedure), '\$function\$\s*$',
    E'-- changed for the suite\n$function$');
end
$$;

-- 0. A later file replaced one of the bodies 0175 leaves: 0186 (card links) builds the patient's access log from
-- 0175's and adds its own kinds. For this transaction that body is put back as 0175 left it (0186's text by the
-- exact reverse edits, checked by its md5, not compiled), so every case below runs on what 0175 made. Without 0186
-- nothing is changed.
create function pg_temp.access_log_of_0175() returns text language plpgsql set check_function_bodies = off as $$
declare
  signature constant text := 'identity.patient_self_access_log(text,uuid,integer,timestamp with time zone,bigint)';
  body_0175 constant text := 'cf46afe30c2ec9dfc72c6f138c3fc65d';
  definition text := pg_get_functiondef(signature::regprocedure);
  body text;
  edit record;
begin
  select proc.prosrc into body from pg_proc proc where proc.oid = signature::regprocedure;
  if md5(body) = body_0175 then
    return 'as 0175 left it';
  end if;
  definition := left(definition, strpos(definition, body) - 1) || '%s' || substr(definition, strpos(definition, body) + length(body));
  for edit in select edits.new_text, edits.old_text from (values
    ($b$           event.facility_id, event.resource_id,
$b$, $b$           event.facility_id,
$b$),
    ($b$             then event.details ->> 'record' end as merge_record,
           -- Card links only (0186): why a link ended.
           case when event.action = 'identity.card-share.replace' then 'replaced'
                when event.action = 'identity.card-share.expire' then 'expired'
                when event.action = 'identity.card-share.end' then event.details->>'reason' end as card_reason,
           -- 0180's marks, shown since 0186: a replayed mark or withdrawal is not a second one.
           case when event.action in ('lab.result.discussion.record', 'lab.result.discussion.withdraw')
             then event.details ->> 'replayed' end as discussion_replayed
$b$, $b$             then event.details ->> 'record' end as merge_record
$b$),
    ($b$       -- 0186: never a card link's refusal or failure, nor a read of an opened card's records. None is ever an entry
       -- (classified, below), and whoever holds a link decides how many there are, so they would use up the rows of a page.
       and not (event.outcome <> 'success' and event.action like 'identity.card-share.%')
       and event.action <> 'ehr.card-share.records.read'
$b$, ''),
    ($b$        -- Card links (0186): opens by the person the link went to, the
        -- patient's sends, and every ending, the patient's (ended, replaced by
        -- a new link to the same address) and the system's (expired, a second
        -- lock, the address asked to stop, the patient can no longer share,
        -- replaced when the new link was used before its email's outcome was known).
        when raw.actor_type = 'system' and raw.action = 'identity.card-share.open' then 'card_opened'
        when raw.actor_type = 'patient' and raw.action = 'identity.card-share.create' then 'card_shared'
        when raw.actor_type = 'patient' and raw.action in ('identity.card-share.end', 'identity.card-share.replace')
          then 'card_ended'
        when raw.actor_type = 'system' and raw.action in ('identity.card-share.end', 'identity.card-share.expire',
            'identity.card-share.replace') then 'card_ended'
        -- "Discussed with the patient" (0180): a clinician marked a test
        -- result, or took the mark back. Never which test, nor why. Health
        -- ID's own withdrawals (the undo of a merge, 0175) are written on the
        -- merged record, which has no login.
        when raw.actor_type = 'staff' and raw.action = 'lab.result.discussion.record'
          and raw.discussion_replayed = 'false' then 'result_discussed'
        when raw.actor_type = 'staff' and raw.action = 'lab.result.discussion.withdraw'
          and raw.discussion_replayed = 'false' then 'result_discussion_withdrawn'
$b$, ''),
    ($b$            || '|result\.discussion\.list'
$b$, ''),
    ($b$      (array_agg(numbered.facility_id order by numbered.occurred_at desc, numbered.sequence_id desc))[1] as facility_id,
      (array_agg(numbered.resource_id order by numbered.occurred_at desc, numbered.sequence_id desc))[1] as resource_id,
      (array_agg(numbered.card_reason order by numbered.occurred_at desc, numbered.sequence_id desc))[1] as card_reason
$b$, $b$      (array_agg(numbered.facility_id order by numbered.occurred_at desc, numbered.sequence_id desc))[1] as facility_id
$b$),
    ($b$                when islands.kind = 'card_opened' then 'card_recipient'
$b$, ''),
    ($b$              'share', case when islands.kind in ('card_opened', 'card_shared', 'card_ended') then islands.resource_id end,
              'reason', case when islands.kind = 'card_ended' then islands.card_reason end,
$b$, ''),
    ($b$         where membership.id = (element.value->>'membership')::uuid)
        -- A card link's masked address (a•••@gmail.com), while it is kept.
        when element.value->>'share' is not null then (
        select share.recipient_hint from identity.card_shares share
         where share.id::text = element.value->>'share' and share.patient_id = patient_id_value) end,
$b$, $b$         where membership.id = (element.value->>'membership')::uuid) end,
$b$),
    ($b$      -- A card link's ending carries its reason, and a send that was not emailed says so (review F5, F6): the
      -- address is blocked or capped, or its email was refused later, which only the link itself knows.
      || case when element.value->>'reason' is not null
           then jsonb_build_object('reason', element.value->>'reason')
         when element.value->>'action' = 'card_shared' and exists (select 1 from identity.card_shares share
                where share.id::text = element.value->>'share' and share.patient_id = patient_id_value
                  and share.ended_reason = 'not_sent')
           then jsonb_build_object('reason', 'not_sent') else '{}'::jsonb end
$b$, '')
  ) edits(new_text, old_text) loop
    body := replace(body, edit.new_text, edit.old_text);
  end loop;
  if md5(body) <> body_0175 then
    raise exception '0175 migrations suite failed: % could not be put back as 0175 left it (md5 %)', signature, md5(body);
  end if;
  execute replace(definition, '%s', body);
  return 'as 0175 left it';
end
$$;
select pg_temp.expect('0 the patient''s access log is 0175''s in this transaction', 'as 0175 left it',
  pg_temp.access_log_of_0175());

-- 1. Busy refusals.
\if :m208_dblink_available
select pg_temp.expect('1a this transaction holds no strong table lock yet', '0',
  (select count(*)::text from pg_locks held
    where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
      and held.mode in ('ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock')));
select public.dblink_connect('m208_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(:'m208_login'),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_exec('m208_blocker', 'set lock_timeout = ''3s''') as blocker_timeout \gset
set local lock_timeout = '3s';
select pg_temp.made() as made_before \gset
select pg_temp.expect('1a1 0175 is applied here', '1 index, 5 functions, 9 replaced, 7 granted, 2 policies', :'made_before');
-- 1a2. Each declared lock in the two modes its check needs: the other session holds the table; this transaction holds
-- an earlier file's lock (ehr.catalog_versions in SHARE, as the runner's dry run would), so the file makes one attempt.
-- Each run is timed: a lock that waits (lock_timeout 3 s here, 5 s in the runner) also ends in 55P03, which the file
-- reports as its busy refusal, so a run that took a second or more says "(waited)" and fails its case: every lock is
-- taken NOWAIT.
\set hold 'select pg_temp.lock_hold(:''lc_table'', :''lc_hold''); savepoint holding; select pg_temp.quiet(:''lc_table''); lock table ehr.catalog_versions in share mode; select clock_timestamp() as lc_started \\gset'
\set check 'rollback to savepoint holding; select pg_temp.lock_release(); select pg_temp.expect(:''lc_case'', :''lc_expected'', pg_temp.answer(:''LAST_ERROR_SQLSTATE'', :''LAST_ERROR_MESSAGE'') || '' | '' || pg_temp.made() || case when clock_timestamp() - :''lc_started''::timestamptz >= interval ''1 second'' then '' (waited)'' else '''' end);'
\pset tuples_only on
\pset format unaligned
\set lc_table identity.patient_merges \set lc_hold 'row exclusive' \set lc_case '1a2 identity.patient_merges held in ROW EXCLUSIVE: busy at once'
select 'busy refusal: so it does not wait | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table identity.patient_merges \set lc_hold 'share' \set lc_case '1a2 identity.patient_merges held in SHARE: past the lock step'
select '55000 0175: already applied | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table identity.consent_grants \set lc_hold 'access exclusive' \set lc_case '1a2 identity.consent_grants held in ACCESS EXCLUSIVE: busy at once'
select 'busy refusal: so it does not wait | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table identity.consent_grants \set lc_hold 'exclusive' \set lc_case '1a2 identity.consent_grants held in EXCLUSIVE: past the lock step'
select '55000 0175: already applied | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table auth.accounts \set lc_hold 'access exclusive' \set lc_case '1a2 auth.accounts held in ACCESS EXCLUSIVE: busy at once'
select 'busy refusal: so it does not wait | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table auth.accounts \set lc_hold 'exclusive' \set lc_case '1a2 auth.accounts held in EXCLUSIVE: past the lock step'
select '55000 0175: already applied | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table identity.purpose_of_use_codes \set lc_hold 'access exclusive' \set lc_case '1a2 identity.purpose_of_use_codes held in ACCESS EXCLUSIVE: busy at once'
select 'busy refusal: so it does not wait | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table identity.purpose_of_use_codes \set lc_hold 'exclusive' \set lc_case '1a2 identity.purpose_of_use_codes held in EXCLUSIVE: past the lock step'
select '55000 0175: already applied | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table identity.consent_directives \set lc_hold 'access exclusive' \set lc_case '1a2 identity.consent_directives held in ACCESS EXCLUSIVE: busy at once'
select 'busy refusal: so it does not wait | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table identity.consent_directives \set lc_hold 'exclusive' \set lc_case '1a2 identity.consent_directives held in EXCLUSIVE: past the lock step'
select '55000 0175: already applied | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table identity.consent_directive_versions \set lc_hold 'access exclusive' \set lc_case '1a2 identity.consent_directive_versions held in ACCESS EXCLUSIVE: busy at once'
select 'busy refusal: so it does not wait | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table identity.consent_directive_versions \set lc_hold 'exclusive' \set lc_case '1a2 identity.consent_directive_versions held in EXCLUSIVE: past the lock step'
select '55000 0175: already applied | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table identity.staff_facility_memberships \set lc_hold 'access exclusive' \set lc_case '1a2 identity.staff_facility_memberships held in ACCESS EXCLUSIVE: busy at once'
select 'busy refusal: so it does not wait | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table identity.staff_facility_memberships \set lc_hold 'exclusive' \set lc_case '1a2 identity.staff_facility_memberships held in EXCLUSIVE: past the lock step'
select '55000 0175: already applied | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table identity.unknown_patients \set lc_hold 'access exclusive' \set lc_case '1a2 identity.unknown_patients (identify''s and decide''s %rowtype) held in ACCESS EXCLUSIVE: busy at once'
select 'busy refusal: so it does not wait | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table identity.unknown_patients \set lc_hold 'exclusive' \set lc_case '1a2 identity.unknown_patients held in EXCLUSIVE: past the lock step'
select '55000 0175: already applied | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table identity.own_work_patients \set lc_hold 'access exclusive' \set lc_case '1a2 identity.own_work_patients (the own-work tests'' bodies, L9) held in ACCESS EXCLUSIVE: busy at once'
select 'busy refusal: so it does not wait | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table identity.own_work_patients \set lc_hold 'exclusive' \set lc_case '1a2 identity.own_work_patients held in EXCLUSIVE: past the lock step'
select '55000 0175: already applied | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table identity.patients \set lc_hold 'access exclusive' \set lc_case '1a2 identity.patients (the own-work tests'' bodies, L9) held in ACCESS EXCLUSIVE: busy at once'
select 'busy refusal: so it does not wait | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table identity.patients \set lc_hold 'exclusive' \set lc_case '1a2 identity.patients held in EXCLUSIVE: past the lock step'
select '55000 0175: already applied | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table lab.work_items \set lc_hold 'access share' \set lc_case '1a2 lab.work_items (its new policy) held in ACCESS SHARE (a read): busy at once'
select 'busy refusal: so it does not wait | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\set lc_table ehr.record_versions \set lc_hold 'access share' \set lc_case '1a2 ehr.record_versions (its new policy) held in ACCESS SHARE (a read): busy at once'
select 'busy refusal: so it does not wait | ' || :'made_before' as lc_expected \gset
:hold
:run0175
:check
\pset format aligned
\pset tuples_only off
set local lock_timeout = default;
-- 1b. A writer on identity.patient_merges (a merge request in flight): the file tries for about 5 seconds, then refuses.
select public.dblink_exec('m208_blocker', 'begin') as began \gset
select public.dblink_exec('m208_blocker', 'lock table identity.patient_merges in row exclusive mode') as blocked \gset
select clock_timestamp() as busy_started \gset
:run0175
select pg_temp.expect('1b a write in flight on identity.patient_merges: 0175 tries for 5 seconds, then refuses as the runner retries',
  'busy refusal: stayed busy for 5 seconds | ' || :'made_before' || ' | waited',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made() || ' | '
  || case when clock_timestamp() - :'busy_started'::timestamptz >= interval '6.5 seconds' then 'too long'
          when clock_timestamp() - :'busy_started'::timestamptz >= interval '4.5 seconds' then 'waited'
          else 'did not wait' end);
savepoint holding;
lock table ehr.catalog_versions in share mode;
:run0175
select pg_temp.made() as made_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1c the same while this transaction holds an earlier file''s lock: 0175 refuses at once',
  'busy refusal: so it does not wait | ' || :'made_before',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'made_holding');
select public.dblink_exec('m208_blocker', 'rollback') as ended \gset
select public.dblink_exec('m208_blocker', 'begin') as began \gset
select public.dblink_exec('m208_blocker', 'lock table identity.consent_grants in row exclusive mode') as blocked \gset
set local lock_timeout = '3s';
:run0175
set local lock_timeout = default;
select pg_temp.expect('1d a write in flight on identity.consent_grants (a grant being made) does not stop it: past the lock step',
  '55000 0175: already applied | ' || :'made_before', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || pg_temp.made());
select public.dblink_exec('m208_blocker', 'rollback') as ended \gset
select public.dblink_disconnect('m208_blocker') as disconnected \gset
\else
\echo '0175 migrations suite: dblink is not available on this server, so 1 (the busy refusals) is skipped'
\endif

-- 2. A second run.
select pg_temp.made() as made_applied \gset
select pg_temp.expect('2a 0175 is applied here', '1 index, 5 functions, 9 replaced, 7 granted, 2 policies', :'made_applied');
:run0175
select pg_temp.expect('2b 0175 again: already applied, nothing changed', '55000 0175: already applied | ' || :'made_applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
savepoint s2;
drop function identity.patient_record_ids(uuid);
:run0175
rollback to savepoint s2;
select pg_temp.expect('2c the helper missing: a half state, not "already applied"',
  '55000 0175: the schema is not in the reviewed state (part of 0175, or another merge design, is there); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
drop function identity.record_merge_target_deletion_pending(uuid);
:run0175
rollback to savepoint s2;
select pg_temp.expect('2d a reader missing: a half state',
  '55000 0175: the schema is not in the reviewed state (part of 0175, or another merge design, is there); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
create function identity.patient_merge_extra() returns integer language sql as 'select 1';
:run0175
rollback to savepoint s2;
select pg_temp.expect('2e another identity function named like patient_merge: a half state',
  '55000 0175: the schema is not in the reviewed state (part of 0175, or another merge design, is there); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.change_body('identity.patient_self_access_log(text,uuid,integer,timestamp with time zone,bigint)');
:run0175
rollback to savepoint s2;
select pg_temp.expect('2f one replaced body not 0175''s: a half state',
  '55000 0175: the schema is not in the reviewed state (part of 0175, or another merge design, is there); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.change_body('identity.pharmacy_work_patient_allows(uuid,uuid,uuid,text)');
:run0175
rollback to savepoint s2;
select pg_temp.expect('2f2 one own-work test not 0175''s (L9): a half state',
  '55000 0175: the schema is not in the reviewed state (part of 0175, or another merge design, is there); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
drop policy lab_work_items_cancel_check_read on lab.work_items;
:run0175
rollback to savepoint s2;
select pg_temp.expect('2g the marker read of lab.work_items missing: a half state',
  '55000 0175: the schema is not in the reviewed state (part of 0175, or another merge design, is there); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
drop policy record_versions_cancel_check_read on ehr.record_versions;
:run0175
rollback to savepoint s2;
select pg_temp.expect('2g2 the marker read of ehr.record_versions missing: a half state',
  '55000 0175: the schema is not in the reviewed state (part of 0175, or another merge design, is there); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.change_body('ehr.mark_order_notice_seen(uuid)');
:run0175
rollback to savepoint s2;
select pg_temp.expect('2h Seen not 0175''s (L10): a half state',
  '55000 0175: the schema is not in the reviewed state (part of 0175, or another merge design, is there); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));

-- 3. 0175 taken away for this transaction: its functions, index and policy dropped, the seven bodies put back as
-- 0001-0154 left them (each rebuilt from 0175's text by the exact reverse edits, and checked by its md5), without
-- compiling them (0145's identify and decide declare identity.unknown_patients%rowtype, which 3g needs uncompiled).
create function pg_temp.restore_bodies() returns text language plpgsql set check_function_bodies = off as $$
declare
  item record;
  edit record;
  body text;
  restored integer := 0;
begin
  for item in select * from pg_temp.replaced() loop
    select proc.prosrc into body from pg_proc proc where proc.oid = item.signature::regprocedure;
    for edit in
      select edits.new_text, edits.old_text
        from (values
    ('identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamp with time zone)', $b$    and coalesce(request_action in ('read_records', 'write_records'), false)
    -- 0173 (ID-8b): write_records on a live source only inside a named
    -- correction, while this transaction's setting names that source.
    and (
      effective.patient_id is not distinct from request_patient_id
      or request_action = 'read_records'
      or coalesce(current_setting('app.merged_record_correction', true) = request_patient_id::text, false)
    )
$b$, $b$    and coalesce(request_action in ('read_records', 'write_records'), false)
$b$),
    ('identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamp with time zone)', $b$          join auth.accounts account_row on account_row.id = grant_row.account_id
          where grant_row.patient_id = effective.patient_id
$b$, $b$          join auth.accounts account_row on account_row.id = grant_row.account_id
          where grant_row.patient_id = request_patient_id
$b$),
    ('identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamp with time zone)', $b$           and membership.facility_id = request_facility_id
          where directive.patient_id in (effective.patient_id, request_patient_id)
$b$, $b$           and membership.facility_id = request_facility_id
          where directive.patient_id = request_patient_id
$b$),
    ('identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamp with time zone)', $b$          join auth.accounts emergency_account on emergency_account.id = emergency_grant.account_id
          where emergency_grant.patient_id = effective.patient_id
$b$, $b$          join auth.accounts emergency_account on emergency_account.id = emergency_grant.account_id
          where emergency_grant.patient_id = request_patient_id
$b$),
    ('identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamp with time zone)', $b$          select 1
          from identity.records_processing_direct_care_cover(effective.patient_id, request_subject,
$b$, $b$          select 1
          from identity.records_processing_direct_care_cover(request_patient_id, request_subject,
$b$),
    ('identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamp with time zone)', $b$        -- 0173 (ID-8b): the cover tests the kept record's deny directives; the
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
$b$, ''),
    ('identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamp with time zone)', $b$    )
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
$b$, $b$    )
$b$),
    ('identity.list_unknown_patients(text,integer,timestamp with time zone,uuid)', $b$             and (requested_status = 'all' or unknown_record.status in ('open', 'sent_for_review'))
             -- 0173 (ID-8b): a record merged into another (a live link) is not listed.
             and not exists (select 1 from identity.patient_merges merge_row
                              where merge_row.source_patient_id = unknown_record.patient_id
                                and merge_row.status = 'merged')
$b$, $b$             and (requested_status = 'all' or unknown_record.status in ('open', 'sent_for_review'))
$b$),
    ('identity.identify_unknown_patient(uuid,bigint,text,text,date,text,text,bytea,bytea,text,text,text)', $b$   for update;
  -- 0173 (ID-8b): a record merged into another (a live link in identity.patient_merges) is not found here. Read
  -- after the row lock, which approve takes too, so a merge approved meanwhile is seen.
  if found and exists (select 1 from identity.patient_merges merge_row
                        where merge_row.source_patient_id = record_row.patient_id and merge_row.status = 'merged') then
    record_row := null;
  end if;
  if record_row.patient_id is null then
$b$, $b$   for update;
  if not found then
$b$),
    ('identity.identify_unknown_patient(uuid,bigint,text,text,date,text,text,bytea,bytea,text,text,text)', $b$      jsonb_build_object('refusal', 'not_found',
        'notFoundReason', case when exists (select 1 from identity.patient_merges merge_row
                                             where merge_row.source_patient_id = requested_patient_id
                                               and merge_row.status = 'merged') then 'merged'
          else identity.unknown_patient_missing_reason(requested_patient_id, actor.actor_facility) end));
$b$, $b$      jsonb_build_object('refusal', 'not_found',
        'notFoundReason', identity.unknown_patient_missing_reason(requested_patient_id, actor.actor_facility)));
$b$),
    ('identity.decide_unknown_patient(uuid,text,bigint,text,text,text)', $b$   for update;
  -- 0173 (ID-8b): a record merged into another (a live link in identity.patient_merges) is not found here. Read
  -- after the row lock, which approve takes too, so a merge approved meanwhile is seen.
  if found and exists (select 1 from identity.patient_merges merge_row
                        where merge_row.source_patient_id = record_row.patient_id and merge_row.status = 'merged') then
    record_row := null;
  end if;
  if record_row.patient_id is null then
$b$, $b$   for update;
  if not found then
$b$),
    ('identity.decide_unknown_patient(uuid,text,bigint,text,text,text)', $b$      jsonb_build_object('refusal', 'not_found',
        'notFoundReason', case when exists (select 1 from identity.patient_merges merge_row
                                             where merge_row.source_patient_id = requested_patient_id
                                               and merge_row.status = 'merged') then 'merged'
          else identity.unknown_patient_missing_reason(requested_patient_id, actor.actor_facility) end));
$b$, $b$      jsonb_build_object('refusal', 'not_found',
        'notFoundReason', identity.unknown_patient_missing_reason(requested_patient_id, actor.actor_facility)));
$b$),
    ('identity.patient_self_access_log(text,uuid,integer,timestamp with time zone,bigint)', $b$           -- 0138: a desk link's outcome (nin_linked, or already_linked).
           case when event.action = 'identity.patient.nin-link' then event.details ->> 'outcome' end as link_outcome,
           -- 0173 (ID-8b): which record a merge's or an undo's row is written for (source or target); a replay's
           -- row is not a second merge.
           case when event.action in ('identity.patient-merge.approve', 'identity.patient-merge.undo')
                 and event.details ->> 'replayed' = 'false'
             then event.details ->> 'record' end as merge_record
$b$, $b$           -- 0138: a desk link's outcome (nin_linked, or already_linked).
           case when event.action = 'identity.patient.nin-link' then event.details ->> 'outcome' end as link_outcome
$b$),
    ('identity.patient_self_access_log(text,uuid,integer,timestamp with time zone,bigint)', $b$          and raw.link_outcome = 'nin_linked' then 'nin_added'
        -- 0173 (ID-8b): "Records from another record were added to yours at <facility>", and the undo of that;
        -- the kept record's (target's) rows only.
        when raw.actor_type = 'staff' and raw.action = 'identity.patient-merge.approve'
          and raw.merge_record = 'target' then 'records_merged_in'
        when raw.actor_type = 'staff' and raw.action = 'identity.patient-merge.undo'
          and raw.merge_record = 'target' then 'records_merge_undone'
$b$, $b$          and raw.link_outcome = 'nin_linked' then 'nin_added'
$b$),
    ('identity.lab_work_patient_allows(uuid,uuid,uuid,text)', $b$                 where patient.id = row_patient_id
                   and (patient.status = 'active'
                     -- 0173 (ID-8b, Q10 A): or merged into another record by a live link (its identity.patient_merges
                     -- row 'merged'): the facility's own lab or pharmacy keeps working on the items it already holds
                     -- for it.
                     or (patient.status = 'merged'
                         and exists (select 1 from identity.patient_merges merge_row
                                      where merge_row.source_patient_id = patient.id
                                        and merge_row.status = 'merged'))))
$b$, $b$                 where patient.id = row_patient_id and patient.status = 'active')
$b$),
    ('identity.lab_work_patient_allows(uuid,uuid,uuid,text)', $b$       where directive.patient_id in (row_patient_id,
               -- 0173 (ID-8b): and the kept record of a live link whose source is the row's patient (the deny
               -- directives of both records apply, as in the gate).
               (select merge_row.target_patient_id from identity.patient_merges merge_row
                 where merge_row.status = 'merged' and merge_row.source_patient_id = row_patient_id))
$b$, $b$       where directive.patient_id = row_patient_id
$b$),
    ('identity.pharmacy_work_patient_allows(uuid,uuid,uuid,text)', $b$       where directive.patient_id in (row_patient_id,
               -- 0173 (ID-8b): and the kept record of a live link whose source is the row's patient (the deny
               -- directives of both records apply, as in the gate).
               (select merge_row.target_patient_id from identity.patient_merges merge_row
                 where merge_row.status = 'merged' and merge_row.source_patient_id = row_patient_id))
$b$, $b$       where directive.patient_id = row_patient_id
$b$),
    ('identity.pharmacy_work_patient_allows(uuid,uuid,uuid,text)', $b$                 where patient.id = row_patient_id
                   and (patient.status = 'active'
                     -- 0173 (ID-8b, Q10 A): or merged into another record by a live link (its identity.patient_merges
                     -- row 'merged'): the facility's own lab or pharmacy keeps working on the items it already holds
                     -- for it.
                     or (patient.status = 'merged'
                         and exists (select 1 from identity.patient_merges merge_row
                                      where merge_row.source_patient_id = patient.id
                                        and merge_row.status = 'merged'))))
$b$, $b$                 where patient.id = row_patient_id and patient.status = 'active')
$b$)
             ) edits(signature, new_text, old_text)
       where edits.signature = item.signature
    loop
      body := replace(body, edit.new_text, edit.old_text);
    end loop;
    if md5(body) <> item.body_md5 then
      raise exception '0175 migrations suite failed: % could not be put back as 0001-0154 left it (md5 %)',
        item.signature, md5(body);
    end if;
    execute format('create or replace function %s(%s) returns %s language %s %s security definer set search_path = %s as %L',
      (select proc.oid::regproc::text from pg_proc proc where proc.oid = item.signature::regprocedure),
      pg_get_function_arguments(item.signature::regprocedure), pg_get_function_result(item.signature::regprocedure),
      item.language_name, item.volatility, item.search_path, body);
    restored := restored + 1;
  end loop;
  return restored || ' put back';
end
$$;
-- L10's two put back as 0168 left them: each body rebuilt from 0175's text by the exact reverse edits (checked by
-- 0168's md5), then dropped and made again with 0168's result columns (without from_merged_record), its owner, its
-- EXECUTE grants and 0168's comment, as the header's undo says.
create function pg_temp.restore_notices() returns text language plpgsql set check_function_bodies = off as $$
declare
  item record;
  edit record;
  body text;
  owner_name name;
  acl_text text;
  comment_text text;
  grantee_oid oid;
  header text;
  restored integer := 0;
begin
  for item in select * from pg_temp.notice_replaced() loop
    select proc.prosrc, pg_get_userbyid(proc.proowner), proc.proacl::text, obj_description(proc.oid, 'pg_proc')
      into body, owner_name, acl_text, comment_text
      from pg_proc proc where proc.oid = item.signature::regprocedure;
    for edit in
      select edits.new_text, edits.old_text
        from (values
    ('ehr.list_order_notices(text,integer,timestamp with time zone,uuid,integer)', $b$  first_shown uuid[];
  ended_count integer := 0;
  order_shown uuid;
  shown_merged boolean[] := array[]::boolean[];
  via_merge uuid[] := array[]::uuid[];
$b$, $b$  first_shown uuid[];
  ended_count integer := 0;
$b$),
    ('ehr.list_order_notices(text,integer,timestamp with time zone,uuid,integer)', $b$    if allowed then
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
$b$, $b$    if allowed then
      shown_patients := shown_patients || order_patient;
      shown_encounters := shown_encounters || order_encounter;
      shown_displays := shown_displays || order_display;
    else
      ended_count := ended_count + 1;
      shown_patients := shown_patients || null::uuid;
      shown_encounters := shown_encounters || null::uuid;
      shown_displays := shown_displays || null::text;
    end if;
$b$),
    ('ehr.list_order_notices(text,integer,timestamp with time zone,uuid,integer)', $b$      'resultCount', coalesce(cardinality(page_ids), 0), 'accessEndedCount', ended_count, 'hasMore', more,
      'patientIds', to_jsonb(first_shown))
    || case when cardinality(via_merge) > 0
            then jsonb_build_object('viaMerge', true, 'recordPatientIds', to_jsonb(via_merge)) else '{}'::jsonb end
  );
$b$, $b$      'resultCount', coalesce(cardinality(page_ids), 0), 'accessEndedCount', ended_count, 'hasMore', more,
      'patientIds', to_jsonb(first_shown))
  );
$b$),
    ('ehr.list_order_notices(text,integer,timestamp with time zone,uuid,integer)', $b$           resume_tier_value, resume_at_value, resume_id_value, coalesce(listed.from_merged, false)
      from unnest(page_ids, shown_patients, shown_encounters, shown_displays, shown_merged)
           with ordinality listed(id, patient_id, encounter_id, display, from_merged, position)
$b$, $b$           resume_tier_value, resume_at_value, resume_id_value
      from unnest(page_ids, shown_patients, shown_encounters, shown_displays)
           with ordinality listed(id, patient_id, encounter_id, display, position)
$b$),
    ('ehr.mark_order_notice_seen(uuid)', $b$  order_display text;
  shown_patient uuid;
begin
$b$, $b$  order_display text;
begin
$b$),
    ('ehr.mark_order_notice_seen(uuid)', $b$    raise exception using errcode = '42501', message = 'ORDER_NOTICE_CONSENT_REQUIRED';
  end if;
  -- An order of a record merged into another (a live link) is read through
  -- the kept record, which the answer and the audit row name (Q9), with the
  -- order's own record in the row's details.
  shown_patient := coalesce((select merge_row.target_patient_id from identity.patient_merges merge_row
                              where merge_row.source_patient_id = order_patient and merge_row.status = 'merged'),
                            order_patient);
$b$, $b$    raise exception using errcode = '42501', message = 'ORDER_NOTICE_CONSENT_REQUIRED';
  end if;
$b$),
    ('ehr.mark_order_notice_seen(uuid)', $b$    actor.actor_organization, actor.actor_facility, shown_patient, 'ehr.order-notice.seen', 'success',
    'order-notice', requested_notice_id::text, actor.actor_purpose, 'application', 'ehr-api',
    jsonb_build_object('alreadySeen', found_seen_at is not null)
    || case when shown_patient <> order_patient
            then jsonb_build_object('viaMerge', true, 'recordPatientId', order_patient) else '{}'::jsonb end
  );
$b$, $b$    actor.actor_organization, actor.actor_facility, order_patient, 'ehr.order-notice.seen', 'success',
    'order-notice', requested_notice_id::text, actor.actor_purpose, 'application', 'ehr-api',
    jsonb_build_object('alreadySeen', found_seen_at is not null)
  );
$b$),
    ('ehr.mark_order_notice_seen(uuid)', $b$           notice.needs_seen, notice.seen_at, notice.row_version, false, shown_patient, patient.full_name,
           patient.gender, patient.dob, right(patient.hid_code, 4), shown_patient <> order_patient
      from ehr.order_notices notice
      join identity.patients patient on patient.id = shown_patient
$b$, $b$           notice.needs_seen, notice.seen_at, notice.row_version, false, order_patient, patient.full_name,
           patient.gender, patient.dob, right(patient.hid_code, 4)
      from ehr.order_notices notice
      join identity.patients patient on patient.id = order_patient
$b$)
             ) edits(signature, new_text, old_text)
       where edits.signature = item.signature
    loop
      body := replace(body, edit.new_text, edit.old_text);
    end loop;
    if md5(body) <> item.body_md5 then
      raise exception '0175 migrations suite failed: % could not be put back as 0168 left it (md5 %)', item.signature,
        md5(body);
    end if;
    header := format('%s(%s) returns %s',
      (select proc.oid::regproc::text from pg_proc proc where proc.oid = item.signature::regprocedure),
      pg_get_function_arguments(item.signature::regprocedure),
      replace(pg_get_function_result(item.signature::regprocedure), ', from_merged_record boolean)', ')'));
    execute format('drop function %s', item.signature);
    execute format('create function %s language plpgsql volatile security definer set search_path = pg_catalog, pg_temp '
      || 'as %L', header, body);
    execute format('alter function %s owner to %I', item.signature, owner_name);
    execute format('revoke all on function %s from public', item.signature);
    for grantee_oid in select acl.grantee from aclexplode(acl_text::aclitem[]) acl
                        where acl.grantee <> (select role_row.oid from pg_roles role_row where role_row.rolname = owner_name)
    loop
      execute format('grant execute on function %s to %I', item.signature, pg_get_userbyid(grantee_oid));
    end loop;
    execute format('comment on function %s is %L', item.signature, regexp_replace(comment_text, ' 0175 \(ID-8b, Q9\).*$', ''));
    restored := restored + 1;
  end loop;
  return restored || ' put back';
end
$$;
select pg_temp.expect('3a the seven bodies put back', '7 put back', pg_temp.restore_bodies());
select pg_temp.restore_notices() as notices_restored \gset
select pg_temp.expect('3a2 L10''s two put back as 0168 left them, with 0168''s columns, owner and grants',
  '2 put back | ' || :'m208_owner' || ' ' || :'m208_owner' || ' | f f | hid_ehr_runtime=X hid_ehr_runtime=X',
  :'notices_restored' || ' | '
  || (select string_agg(pg_get_userbyid(proc.proowner), ' ' order by notice.signature)
        from pg_temp.notice_replaced() notice join pg_proc proc on proc.oid = notice.signature::regprocedure) || ' | '
  || (select string_agg(left((pg_get_function_result(proc.oid) like '%from_merged_record%')::text, 1), ' '
                        order by notice.signature)
        from pg_temp.notice_replaced() notice join pg_proc proc on proc.oid = notice.signature::regprocedure) || ' | '
  || (select string_agg(pg_get_userbyid(acl.grantee) || '=X', ' ' order by notice.signature)
        from pg_temp.notice_replaced() notice join pg_proc proc on proc.oid = notice.signature::regprocedure,
             lateral aclexplode(proc.proacl) acl
       where acl.grantee <> proc.proowner));
-- 0175 refuses while a hid_ role can act as the tables' owner, and a superuser can act as anyone. The rehearsal's
-- superuser is named hid_rehearsal_admin and does not own hid_service_suites, its copy with another owner: there, for
-- this transaction only, it has another name and the cases run as a second superuser. No runtime role is a superuser.
select session_user::text like 'hid\_%' and relation.relowner <> session_user::regrole as m208_other_name
  from pg_class relation where relation.oid = 'identity.consent_grants'::regclass \gset
\if :m208_other_name
create role migration_suite_superuser superuser nologin;
set session authorization migration_suite_superuser;
select format('alter role %I rename to rehearsal_admin_for_this_transaction', :'m208_login') \gexec
\endif
drop function identity.patient_record_ids(uuid), identity.approve_patient_merge(uuid, bigint, text, text),
  identity.undo_patient_merge(uuid, bigint, text, text, text), identity.record_merge_source_held(uuid),
  identity.record_merge_target_deletion_pending(uuid);
drop index identity.patient_merges_one_live_link_per_source_ux;
drop policy lab_work_items_cancel_check_read on lab.work_items;
drop policy record_versions_cancel_check_read on ehr.record_versions;
select pg_temp.made() as made_away \gset
select pg_temp.expect('3b the state before 0175, for this transaction', '0 index, 0 functions, 0 replaced, 0 granted, 0 policies', :'made_away');
-- 3b2-3e run with this transaction holding strong locks (one attempt each): it holds every declared lock first, until
-- 3g, which needs identity.unknown_patients free.
savepoint quiet;
select pg_temp.quiet(null);
savepoint s3;
create unique index patient_merges_one_live_link_per_source_ux on identity.patient_merges (source_patient_id)
  where status = 'merged';
:run0175
rollback to savepoint s3;
select pg_temp.expect('3b2 a half state (the index alone) is refused, nothing applied',
  '55000 0175: the schema is not in the reviewed state (part of 0175, or another merge design, is there); nothing applied | '
  || :'made_away', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
create policy lab_work_items_cancel_check_read on lab.work_items for select using (false);
:run0175
rollback to savepoint s3;
select pg_temp.expect('3b5 a half state (the policy alone) is refused, nothing applied',
  '55000 0175: the schema is not in the reviewed state (part of 0175, or another merge design, is there); nothing applied | '
  || :'made_away', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
create policy record_versions_cancel_check_read on ehr.record_versions for select using (false);
:run0175
rollback to savepoint s3;
select pg_temp.expect('3b6 a half state (the version rows'' policy alone) is refused, nothing applied',
  '55000 0175: the schema is not in the reviewed state (part of 0175, or another merge design, is there); nothing applied | '
  || :'made_away', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
create table identity.patient_merge_moves (id uuid);
:run0175
rollback to savepoint s3;
select pg_temp.expect('3b3 an option-A object (identity.patient_merge_moves) is refused, nothing applied',
  '55000 0175: the schema is not in the reviewed state (part of 0175, or another merge design, is there); nothing applied | '
  || :'made_away', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
alter table identity.patients add column merged_into_patient_id uuid;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3b4 identity.patients.merged_into_patient_id (option A) is refused, nothing applied',
  '55000 0175: the schema is not in the reviewed state (part of 0175, or another merge design, is there); nothing applied | '
  || :'made_away', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());

-- 3c. Each pinned body changed alone (the 29 the file pins: the seven it replaces, then those it calls; the two
-- own-work tests, which L9 replaces, last).
select pg_temp.change_body('identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamp with time zone)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c01 a changed pin (identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamp with time zone)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamp with time zone) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.list_unknown_patients(text,integer,timestamp with time zone,uuid)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c02 a changed pin (identity.list_unknown_patients(text,integer,timestamp with time zone,uuid)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.list_unknown_patients(text,integer,timestamp with time zone,uuid) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.identify_unknown_patient(uuid,bigint,text,text,date,text,text,bytea,bytea,text,text,text)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c03 a changed pin (identity.identify_unknown_patient(uuid,bigint,text,text,date,text,text,bytea,bytea,text,text,text)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.identify_unknown_patient(uuid,bigint,text,text,date,text,text,bytea,bytea,text,text,text) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.decide_unknown_patient(uuid,text,bigint,text,text,text)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c04 a changed pin (identity.decide_unknown_patient(uuid,text,bigint,text,text,text)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.decide_unknown_patient(uuid,text,bigint,text,text,text) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.patient_self_access_log(text,uuid,integer,timestamp with time zone,bigint)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c05 a changed pin (identity.patient_self_access_log(text,uuid,integer,timestamp with time zone,bigint)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.patient_self_access_log(text,uuid,integer,timestamp with time zone,bigint) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.patient_merge_actor()');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c06 a changed pin (identity.patient_merge_actor()): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.patient_merge_actor() | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.patient_merge_audit(record,text,text,uuid,uuid,text,jsonb)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c07 a changed pin (identity.patient_merge_audit(record,text,text,uuid,uuid,text,jsonb)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.patient_merge_audit(record,text,text,uuid,uuid,text,jsonb) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.patient_merge_source_state(uuid,uuid)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c08 a changed pin (identity.patient_merge_source_state(uuid,uuid)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.patient_merge_source_state(uuid,uuid) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.patient_merge_items(uuid[],uuid)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c09 a changed pin (identity.patient_merge_items(uuid[],uuid)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.patient_merge_items(uuid[],uuid) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.patient_merge_refusal(text,text,uuid,uuid,uuid)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c10 a changed pin (identity.patient_merge_refusal(text,text,uuid,uuid,uuid)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.patient_merge_refusal(text,text,uuid,uuid,uuid) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.patient_record_kind(uuid)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c11 a changed pin (identity.patient_record_kind(uuid)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.patient_record_kind(uuid) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.sealed_demo_facility(uuid)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c12 a changed pin (identity.sealed_demo_facility(uuid)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.sealed_demo_facility(uuid) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.sealed_qa_facility(uuid)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c13 a changed pin (identity.sealed_qa_facility(uuid)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.sealed_qa_facility(uuid) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.sealed_demo_patient(uuid)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c14 a changed pin (identity.sealed_demo_patient(uuid)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.sealed_demo_patient(uuid) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.sealed_qa_patient(uuid)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c15 a changed pin (identity.sealed_qa_patient(uuid)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.sealed_qa_patient(uuid) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('ehr.unknown_patient_cancel_scan_open()');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c16 a changed pin (ehr.unknown_patient_cancel_scan_open()): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: ehr.unknown_patient_cancel_scan_open() | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.has_active_membership(text,uuid,uuid)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c17 a changed pin (identity.has_active_membership(text,uuid,uuid)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.has_active_membership(text,uuid,uuid) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.records_processing_direct_care_cover(uuid,text,uuid,uuid,text,timestamp with time zone)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c18 a changed pin (identity.records_processing_direct_care_cover(uuid,text,uuid,uuid,text,timestamp with time zone)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.records_processing_direct_care_cover(uuid,text,uuid,uuid,text,timestamp with time zone) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.unknown_patient_actor(text)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c19 a changed pin (identity.unknown_patient_actor(text)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.unknown_patient_actor(text) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.unknown_patient_audit(text,uuid,uuid,uuid,uuid,text,text,text,uuid,text,jsonb)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c20 a changed pin (identity.unknown_patient_audit(text,uuid,uuid,uuid,uuid,text,text,text,uuid,text,jsonb)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.unknown_patient_audit(text,uuid,uuid,uuid,uuid,text,text,text,uuid,text,jsonb) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.unknown_patient_cards(uuid[])');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c21 a changed pin (identity.unknown_patient_cards(uuid[])): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.unknown_patient_cards(uuid[]) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.unknown_patient_missing_reason(uuid,uuid)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c22 a changed pin (identity.unknown_patient_missing_reason(uuid,uuid)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.unknown_patient_missing_reason(uuid,uuid) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.patient_self_session(text,uuid)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c23 a changed pin (identity.patient_self_session(text,uuid)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.patient_self_session(text,uuid) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('platform.current_actor_subject()');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c24 a changed pin (platform.current_actor_subject()): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: platform.current_actor_subject() | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('platform.current_membership_id()');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c25 a changed pin (platform.current_membership_id()): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: platform.current_membership_id() | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('platform.current_facility_id()');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c26 a changed pin (platform.current_facility_id()): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: platform.current_facility_id() | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('platform.current_purpose_of_use()');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c27 a changed pin (platform.current_purpose_of_use()): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: platform.current_purpose_of_use() | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.lab_work_patient_allows(uuid,uuid,uuid,text)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c28 a changed pin (identity.lab_work_patient_allows(uuid,uuid,uuid,text)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.lab_work_patient_allows(uuid,uuid,uuid,text) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('identity.pharmacy_work_patient_allows(uuid,uuid,uuid,text)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c29 a changed pin (identity.pharmacy_work_patient_allows(uuid,uuid,uuid,text)): refused, nothing applied',
  '55000 0175: these bodies are not as 0001-0154 and 0174 left them: identity.pharmacy_work_patient_allows(uuid,uuid,uuid,text) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
-- 0168's four (L10): its list and Seen, which L10 replaces, and the two they call.
select pg_temp.change_body('ehr.list_order_notices(text,integer,timestamp with time zone,uuid,integer)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c30 a changed pin (0168''s list): refused, nothing applied',
  '55000 0175: these bodies are not as 0168 left them: ehr.list_order_notices(text,integer,timestamp with time zone,uuid,integer) | '
  || :'made_away', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('ehr.mark_order_notice_seen(uuid)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c31 a changed pin (0168''s Seen): refused, nothing applied',
  '55000 0175: these bodies are not as 0168 left them: ehr.mark_order_notice_seen(uuid) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('ehr.order_notice_session()');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c32 a changed pin (0168''s session, which both call): refused, nothing applied',
  '55000 0175: these bodies are not as 0168 left them: ehr.order_notice_session() | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.change_body('ehr.context_allows(uuid,uuid,text)');
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c33 a changed pin (ehr.context_allows, which both call): refused, nothing applied',
  '55000 0175: these bodies are not as 0168 left them: ehr.context_allows(uuid,uuid,text) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
alter function ehr.mark_order_notice_seen(uuid) owner to hid_migration_admin;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3c34 0168''s Seen owned by another role: refused, nothing applied',
  '55000 0175: these bodies are not as 0168 left them: ehr.mark_order_notice_seen(uuid) | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());

-- 3d. The policies it reads through, each changed alone.
alter policy lab_requests_cancel_check_read on ehr.lab_requests using (true);
:run0175
rollback to savepoint s3;
select pg_temp.expect('3d1 0145''s marker read of the lab requests changed: refused, nothing applied',
  '55000 0175: these policies are not as 0001-0154 left them: ehr.lab_requests.lab_requests_cancel_check_read | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
alter policy prescriptions_cancel_check_read on ehr.prescriptions using (true);
:run0175
rollback to savepoint s3;
select pg_temp.expect('3d1b 0145''s marker read of the prescriptions changed (approve''s orders in work read through it): refused',
  '55000 0175: these policies are not as 0001-0154 left them: ehr.prescriptions.prescriptions_cancel_check_read | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
alter policy consultation_drafts_owner_read on ehr.consultation_drafts using (true);
:run0175
rollback to savepoint s3;
select pg_temp.expect('3d2 0141''s owner read of the drafts changed: refused, nothing applied',
  '55000 0175: these policies are not as 0001-0154 left them: ehr.consultation_drafts.consultation_drafts_owner_read | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
-- 0175 reads 0096's two owner policies only when the owner is subject to row-level security: an owner that bypasses
-- it (a superuser build's) reads those tables without them, so there the changed policy does not refuse. A column
-- checked after the policies is renamed too (3e4's), so a run that passes the policies stops at the columns: nothing
-- applies, and no identify or decide is compiled before 3g needs this backend's type cache cold.
alter policy legal_holds_owner on platform.legal_holds using (current_user = 'hid_identity_runtime'::name);
alter table pharmacy.own_prescription_sends rename column state to send_state;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3d3 0096''s holds owner policy changed (another role): refused, nothing applied',
  case when :'m208_owner_bypasses_rls'::boolean
       then '55000 0175: these columns are not as 0001-0154 and 0174 left them: pharmacy.own_prescription_sends.state'
       else '55000 0175: these policies are not as 0001-0154 left them: platform.legal_holds.legal_holds_owner' end
  || ' | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
drop policy patient_account_deletion_requests_owner on identity.patient_account_deletion_requests;
alter table pharmacy.own_prescription_sends rename column state to send_state;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3d4 0096''s deletion requests owner policy gone: refused, nothing applied',
  case when :'m208_owner_bypasses_rls'::boolean
       then '55000 0175: these columns are not as 0001-0154 and 0174 left them: pharmacy.own_prescription_sends.state'
       else '55000 0175: these policies are not as 0001-0154 left them: '
            || 'identity.patient_account_deletion_requests.patient_account_deletion_requests_owner' end
  || ' | ' || :'made_away', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());

-- 3e. The other preconditions, each changed alone.
alter table ehr.visit_queue force row level security;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e1 a table it reads as the owner under forced row-level security (the waiting list): refused',
  '55000 0175: these tables are not the consent gate owner''s as this file reads them: ehr.visit_queue | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
alter table pharmacy.prescription_item_claims owner to hid_migration_admin;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e2 a table it reads owned by another role: refused',
  '55000 0175: these tables are not the consent gate owner''s as this file reads them: pharmacy.prescription_item_claims | '
  || :'made_away', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select format('grant %I to hid_identity_runtime', :'m208_owner') \gexec
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e3 a hid_ role a member of the owner: refused',
  '55000 0175: a hid_ role is a member of the consent gate''s owner | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
alter table pharmacy.own_prescription_sends rename column state to send_state;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e4 a column it reads renamed: refused',
  '55000 0175: these columns are not as 0001-0154 and 0174 left them: pharmacy.own_prescription_sends.state | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
alter function identity.has_active_consent_grant(uuid, text, uuid, uuid, text, text, timestamp with time zone) volatile;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e5 the gate''s attributes changed: refused',
  '55000 0175: the consent gate''s or the own-work tests'' attributes, or the owner of the bodies this file replaces, are not '
  || 'as 0001-0154 left them | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
alter function identity.lab_work_patient_allows(uuid, uuid, uuid, text) called on null input;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e5b an own-work test''s attributes changed (not STRICT): refused',
  '55000 0175: the consent gate''s or the own-work tests'' attributes, or the owner of the bodies this file replaces, are not '
  || 'as 0001-0154 left them | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
alter function identity.patient_self_access_log(text, uuid, integer, timestamp with time zone, bigint) owner to hid_migration_admin;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e6 a replaced body owned by another role: refused',
  '55000 0175: the consent gate''s or the own-work tests'' attributes, or the owner of the bodies this file replaces, are not '
  || 'as 0001-0154 left them | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
alter function identity.pharmacy_work_patient_allows(uuid, uuid, uuid, text) owner to hid_migration_admin;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e6b an own-work test owned by another role: refused',
  '55000 0175: the consent gate''s or the own-work tests'' attributes, or the owner of the bodies this file replaces, are not '
  || 'as 0001-0154 left them | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
alter table identity.patient_merges drop constraint patient_merges_status_check;
alter table identity.patient_merges add constraint patient_merges_status_check
  check (status in ('requested', 'merged', 'refused', 'cancelled'));
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e7 0174''s statuses changed: refused',
  '55000 0175: identity.patient_merges'' statuses are not as 0174 left them | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
alter table lab.work_items no force row level security;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e10 lab.work_items not forced (the marker read relies on it): refused',
  '55000 0175: these tables are not the consent gate owner''s as this file reads them: lab.work_items | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
alter table lab.work_items rename column source_ehr_order_id to source_order_id;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e11 the column that ties a work item to its request renamed: refused',
  '55000 0175: these columns are not as 0001-0154 and 0174 left them: lab.work_items.source_ehr_order_id | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
revoke execute on function ehr.unknown_patient_cancel_scan_open() from public;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e12 0145''s marker test not executable by PUBLIC (every reader of lab.work_items plans it): refused',
  '55000 0175: ehr.unknown_patient_cancel_scan_open() is not executable by PUBLIC as 0145 left it | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
alter table ehr.record_versions no force row level security;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e13 ehr.record_versions not forced (undo''s marker read relies on it): refused',
  '55000 0175: these tables are not the consent gate owner''s as this file reads them: ehr.record_versions | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
alter table ehr.record_versions rename column changed_by to changed_by_account;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e14 a version row''s column the report reads renamed: refused',
  '55000 0175: these columns are not as 0001-0154 and 0174 left them: ehr.record_versions.changed_by | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
alter table lab.work_items rename column requested_by to requested_by_account;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e15 the lab item''s requester (approve''s orders in work) renamed: refused',
  '55000 0175: these columns are not as 0001-0154 and 0174 left them: lab.work_items.requested_by | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
drop table ehr.order_notices;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e16 0168 not applied (its notices table missing): refused',
  '55000 0175: 0001-0154, 0168 and 0174 must be applied first | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
drop table pharmacy.refill_scans;
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e8 0154 not applied: refused',
  '55000 0175: 0001-0154, 0168 and 0174 must be applied first | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
drop function identity.request_patient_merge(uuid, text, text, text, text);
:run0175
rollback to savepoint s3;
select pg_temp.expect('3e9 0174 not applied (its request missing): refused',
  '55000 0175: 0001-0154, 0168 and 0174 must be applied first | ' || :'made_away',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());

rollback to savepoint quiet;
savepoint s3;

-- 3g. Not even for a moment: a lock taken and released inside the run is gone from pg_locks afterwards (3h-3l cannot
-- see it), so a second session holds the tables while the file runs, in this backend, whose type cache has not built
-- identity.unknown_patients' row type (nothing here compiled 0145's or 0175's identify or decide: 3a and 3c put
-- bodies back without compiling them), as the runner's new connection has not. Shown first: a field of that row type
-- waits for the second session's lock. Then, with identity.unknown_patients held, the file refuses busy at once (this
-- transaction holds identity.patient_merges since it dropped the index); with every other table of every schema but
-- the catalog's held in ACCESS EXCLUSIVE (all but the eleven declared tables), it applies all the same, with
-- lock_timeout set so a wait would fail the case instead of hanging.
\if :m208_dblink_available
select public.dblink_connect('m208_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(:'m208_login'),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_exec('m208_blocker', 'set lock_timeout = ''3s''') as blocker_timeout \gset
select blocker.pid as blocker_pid from public.dblink('m208_blocker', 'select pg_backend_pid()') as blocker(pid integer) \gset
create function pg_temp.state_of(statement text) returns text language plpgsql as $$
begin
  execute statement;
  return 'ok';
exception when others then
  return sqlstate;
end
$$;
select pg_temp.lock_hold('identity.unknown_patients', 'access exclusive');
savepoint cold;
set local lock_timeout = '1s';
select pg_temp.expect('3g0 this backend''s type cache is cold for identity.unknown_patients (a field of its row type waits)',
  '55P03', pg_temp.state_of('select (null::identity.unknown_patients).patient_id'));
rollback to savepoint cold;
set local lock_timeout = '3s';
select clock_timestamp() as cold_started \gset
:run0175
select pg_temp.expect('3g1 identity.unknown_patients held by another session: the file refuses busy at once, not a lock timeout',
  'busy refusal: so it does not wait | ' || :'made_away' || ' | at once',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made() || ' | '
  || case when clock_timestamp() - :'cold_started'::timestamptz < interval '1 second' then 'at once' else 'waited' end);
select pg_temp.lock_release();
select string_agg(format('%I.%I', namespace.nspname, relation.relname), ', ' order by namespace.nspname, relation.relname)
         as held_tables,
       count(*) as held_count
  from pg_class relation join pg_namespace namespace on namespace.oid = relation.relnamespace
 where relation.relkind in ('r', 'p') and relation.relpersistence <> 't'
   and namespace.nspname not in ('pg_catalog', 'information_schema') and namespace.nspname !~ '^pg_'
   and not exists (select 1 from pg_temp.declared() declared where declared.table_name = namespace.nspname || '.' || relation.relname) \gset
select public.dblink_exec('m208_blocker', 'begin') as began \gset
select public.dblink_exec('m208_blocker', 'lock table ' || :'held_tables' || ' in access exclusive mode nowait') as held \gset
:run0175
select pg_temp.expect('3g2 every table of every schema but the catalog''s, all but the declared ones, held in ACCESS EXCLUSIVE by another session: 0175 applies all the same',
  'applied | 1 index, 5 functions, 9 replaced, 7 granted, 2 policies | held ' || :'held_count' || ' of ' || :'held_count',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made() || ' | held '
  || (select count(*) from pg_locks held join pg_class relation on relation.oid = held.relation
       where held.pid = :blocker_pid and held.locktype = 'relation' and held.granted and held.mode = 'AccessExclusiveLock'
         and relation.relkind in ('r', 'p'))
  || ' of ' || :'held_count');
rollback to savepoint s3;
select pg_temp.lock_release();
select pg_temp.expect('3g3 that run is rolled back with its savepoint', :'made_away', pg_temp.made());
select public.dblink_disconnect('m208_blocker') as disconnected \gset
set local lock_timeout = default;
\else
\echo '0175 migrations suite: dblink is not available on this server, so 3g (no other table even for a moment) is skipped'
\endif

-- The locks the file adds, on tables that were there before it ran.
create temporary table locks_seen (label text, table_name text, mode text);
create function pg_temp.record_locks(label text) returns void language sql as $$
  insert into locks_seen
  select label, namespace.nspname || '.' || relation.relname, held.mode
    from pg_locks held
    join pg_class relation on relation.oid = held.relation
    join pg_namespace namespace on namespace.oid = relation.relnamespace
   where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
     and relation.relkind in ('r', 'p', 'v', 'm')
     and namespace.nspname not in ('pg_catalog', 'information_schema', 'migration')
     and namespace.nspname not like 'pg_temp%' and namespace.nspname not like 'pg_toast%';
$$;
create function pg_temp.lock_rank(mode text) returns integer language sql immutable as $$
  select array_position(array['AccessShareLock', 'RowShareLock', 'RowExclusiveLock', 'ShareUpdateExclusiveLock',
    'ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock'], mode);
$$;
select pg_temp.record_locks('before');
:run0175
select pg_temp.record_locks('after');
select pg_temp.expect('3h 0175 applies: the index, the five functions, the nine bodies, seven grants, the two policies',
  'applied | 1 index, 5 functions, 9 replaced, 7 granted, 2 policies', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.expect('3i 0175 takes no lock beyond its header''s (on the tables that were there before it)', '',
  coalesce((select string_agg(added.table_name || ' ' || added.mode, ', ' order by added.table_name, added.mode)
              from (select after_run.table_name, after_run.mode from locks_seen after_run where after_run.label = 'after'
                    except
                    select before_run.table_name, before_run.mode from locks_seen before_run where before_run.label = 'before') added
             where not exists (select 1 from pg_temp.declared() declared
                                where declared.table_name = added.table_name
                                  and pg_temp.lock_rank(declared.mode) >= pg_temp.lock_rank(added.mode))), ''));
select pg_temp.expect('3j and holds every lock its header declares', '',
  coalesce((select string_agg(declared.table_name || ' ' || declared.mode, ', ' order by declared.table_name)
              from pg_temp.declared() declared
             where not exists (select 1 from locks_seen held where held.label = 'after'
                                and held.table_name = declared.table_name and held.mode = declared.mode)), ''));
select pg_temp.expect('3k no lock at all on any ehr., lab. or pharmacy. table after the run but lab.work_items and '
    || 'ehr.record_versions (their policies)', '',
  coalesce((select string_agg(distinct held.table_name, ', ') from locks_seen held
             where held.label = 'after' and split_part(held.table_name, '.', 1) in ('ehr', 'lab', 'pharmacy')
               and held.table_name not in ('lab.work_items', 'ehr.record_versions')), ''));
-- (This transaction holds identity.patient_merges, lab.work_items and ehr.record_versions in ACCESS EXCLUSIVE since it
-- dropped the index and the policies above, so 3l sees the run's locks on the other tables; on
-- identity.patient_merges the run asks SHARE and on the other two ACCESS EXCLUSIVE, which 3j shows held, and 3i shows
-- it asks nothing stronger anywhere else.)
select pg_temp.expect('3l ACCESS EXCLUSIVE on no table by the run', '',
  coalesce((select string_agg(after_run.table_name, ', ') from locks_seen after_run
             where after_run.label = 'after' and after_run.mode = 'AccessExclusiveLock'
               and not exists (select 1 from locks_seen before_run where before_run.label = 'before'
                                and before_run.table_name = after_run.table_name and before_run.mode = 'AccessExclusiveLock')), ''));
select pg_temp.expect('3m owners: the helper and the commands the gate''s; each reader its table''s; the replaced bodies kept theirs',
  format('%1$s %1$s %1$s %1$s %1$s | %1$s %1$s %1$s %1$s %1$s %1$s %1$s | %1$s %1$s | t t | hid_ehr_runtime=X hid_ehr_runtime=X', :'m208_owner'),
  (select string_agg(pg_get_userbyid(proc.proowner), ' ' order by ord) from unnest(array['identity.patient_record_ids(uuid)',
     'identity.approve_patient_merge(uuid,bigint,text,text)', 'identity.undo_patient_merge(uuid,bigint,text,text,text)',
     'identity.record_merge_source_held(uuid)', 'identity.record_merge_target_deletion_pending(uuid)'])
     with ordinality wanted(signature, ord) join pg_proc proc on proc.oid = wanted.signature::regprocedure)
  || ' | ' || (select string_agg(pg_get_userbyid(proc.proowner), ' ' order by replaced.signature)
                 from pg_temp.replaced() replaced join pg_proc proc on proc.oid = replaced.signature::regprocedure)
  || ' | ' || (select string_agg(pg_get_userbyid(proc.proowner), ' ' order by notice.signature)
                 from pg_temp.notice_replaced() notice join pg_proc proc on proc.oid = notice.signature::regprocedure)
  || ' | ' || (select string_agg(left((pg_get_function_result(proc.oid) like '%, from_merged_record boolean)')::text, 1), ' '
                                 order by notice.signature)
                 from pg_temp.notice_replaced() notice join pg_proc proc on proc.oid = notice.signature::regprocedure)
  || ' | ' || (select string_agg(pg_get_userbyid(acl.grantee) || '=X', ' ' order by notice.signature)
                 from pg_temp.notice_replaced() notice join pg_proc proc on proc.oid = notice.signature::regprocedure,
                      lateral aclexplode(proc.proacl) acl
                where acl.grantee <> proc.proowner));
:run0175
select pg_temp.expect('3n and answers already applied again', '55000 0175: already applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));

select last_value as passed from pg_temp.m208_passed \gset
\echo '0175 migrations suite: ' :passed ' cases passed'
rollback;

\if :m208_dblink_available
\if :m208_dblink_create
drop extension dblink;
\endif
\endif
