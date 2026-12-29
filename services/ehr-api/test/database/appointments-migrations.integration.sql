\set ON_ERROR_STOP on
-- 0155 and 0156 (APPT-1, Release D): the migration files themselves, run as
-- written (psql \ir) the way the runner runs them inside its transaction.
-- Rollback-only, apart from the dblink extension below. On a migrated
-- database both have run already:
--   1. busy refusals, first, before this transaction locks any table:
--      every lock each header declares is taken in the file's NOWAIT lock
--      step at exactly its declared mode (1a2): a second session (dblink)
--      holds one declared table at a time, while this transaction holds an
--      earlier file's lock so the file makes one attempt; in each mode that
--      conflicts with the declared one the file refuses at once (busy), and
--      in the strongest mode compatible with it the file gets past its lock
--      step and answers "already applied" (a lock taken late, or weaker or
--      stronger than declared, fails a case; a late lock that would wait
--      meets the 3-second lock timeout set for these cases); the cases are
--      compared with the declared list. Then the second session holds
--      ehr.visit_queue (for 0155) or platform.control_settings (for 0156) in
--      ACCESS SHARE mode (readers go on; the file's ACCESS EXCLUSIVE cannot be
--      had): the file tries for about 5 seconds and refuses with 55P03
--      "0155: ... stayed busy for 5 seconds; nothing applied; run the release
--      again at a quieter time"; when this transaction already holds another
--      file's strong lock, it refuses at once ("... so it does not wait;
--      ..."). Both messages are the ones the runner's dry run retries (its
--      own number first, its wording last; hid-system#306), and nothing is
--      applied. The same when the other session holds
--      identity.sealed_qa_members, and again when it holds
--      identity.sealed_demo_members (each in ACCESS EXCLUSIVE, one at a time);
--   2. a second run of each answers "already applied" (55000) and changes
--      nothing; "already applied" only for the whole of a file: seven
--      appointment role rows held by other roles than 0155's, a helper of
--      0155 missing, an appointment code 0155 does not add, or one of 0156's
--      sender calls missing is a half state;
--   3. 0156 taken away for this transaction: a half state ("not in the
--      reviewed state"), a changed pinned body, not exactly the 11 controls,
--      and a default privilege of schema identity that grants EXECUTE with
--      grant option refuse with 55000 and apply nothing; then 0156 applies:
--      its objects, the control seeded off, one audit row; it takes no lock
--      beyond its header's and holds every lock its header declares (3g and
--      3h see only what the setup above has not already locked, hence 1a2);
--   4. 0155 taken away too, with a fictional active membership at a real
--      facility holding one of the four roles (so 0155's closing count reads
--      the seals, as on production): a half state, a changed pinned body, a
--      front-desk code 0001-0151 give taken away, a waiting-list CHECK
--      without own_facility, with another condition or with a value no lane
--      adds refuse; another lane's additions (an extra front-desk code, as
--      Billing's 0162; 'emergency', as Emergency's 0168) are accepted, and the
--      CHECK keeps 'emergency' after appointment; then 0155 applies: the four
--      tables, the 18 functions, the seven role rows and seven audit rows, the
--      CHECK; it takes no lock beyond its header's and holds every lock its
--      header declares (as 3g and 3h); then 0156 applies on top.
-- Synthetic values only.
set plpgsql.variable_conflict = error;

-- dblink is created before the transaction (creating it inside would lock its
-- result type at ACCESS EXCLUSIVE, which the files read as "this transaction
-- holds an earlier migration's locks") and dropped again at the end.
select exists (select 1 from pg_available_extensions where name = 'dblink') as m155_dblink_available,
       not exists (select 1 from pg_extension where extname = 'dblink') as m155_dblink_create \gset
\if :m155_dblink_available
\if :m155_dblink_create
create extension dblink with schema public;
\endif
\endif

begin;

\set run0155 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0155_appointments.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'
\set run0156 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0156_appointment_notices_and_call_list.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'

-- A case: stops the suite at once when it fails. (Functions only until 1 is
-- done: a temporary table or sequence would be a relation this transaction
-- holds at ACCESS EXCLUSIVE.)
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception '0155-0156 migrations suite failed: %: expected [%] got [%]', case_name, expected,
      coalesce(actual, 'null');
  end if;
  -- Counted in a setting until 1 is done, then in a sequence (which keeps its count across ROLLBACK TO SAVEPOINT).
  if to_regclass('pg_temp.m155_passed') is null then
    perform set_config('m155.passed', (coalesce(nullif(current_setting('m155.passed', true), ''), '0')::integer + 1)::text,
                       true);
  else
    perform nextval('pg_temp.m155_passed');
  end if;
end
$$;
-- The runner's test for a file's own busy refusal (dry-run-attempts.mjs).
create function pg_temp.answer(file text, sqlstate text, message text) returns text language sql immutable as $$
  select case when sqlstate = '55P03' and message ~ ('^' || file || ': ')
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              when sqlstate = '00000' then 'applied'
              else sqlstate || ' ' || message end;
$$;
-- What each file makes, in one line.
create function pg_temp.made0155() returns text language sql as $$
  select (select count(*) from pg_class where oid in (to_regclass('ehr.appointment_settings'),
            to_regclass('ehr.appointment_clinics'), to_regclass('ehr.appointments'), to_regclass('ehr.appointment_events')))
      || ' tables, ' || (select count(*) from pg_proc proc join pg_namespace namespace on namespace.oid = proc.pronamespace
                          where namespace.nspname = 'ehr' and proc.proname like 'appointment%'
                            and proc.proname not in ('appointment_notice', 'appointment_events_notify',
                                                     'appointment_send_reminders', 'appointment_my_list'))
      || ' functions, ' || (select count(*) from auth.role_permissions where permission_code like 'ehr.appointment.%')
      || ' role rows, ' || (select count(*) from audit.events where correlation_id = '0155-appointments-appt1')
      || ' audit rows';
$$;
create function pg_temp.made0156() returns text language sql as $$
  select (select count(*) from pg_class where oid in (to_regclass('ehr.appointment_email_outbox'),
            to_regclass('ehr.appointment_sms_outbox')))
      || ' tables, ' || (select count(*) from pg_proc
                          where oid in (to_regprocedure('ehr.appointment_notice(uuid,text,timestamptz)'),
                                        to_regprocedure('ehr.appointment_events_notify()'),
                                        to_regprocedure('ehr.appointment_send_reminders(integer)'),
                                        to_regprocedure('ehr.appointment_my_list(uuid,text,integer,timestamptz,uuid)'),
                                        to_regprocedure('identity.appointment_call_list(date,uuid,uuid)'),
                                        to_regprocedure('identity.appointment_sms_claim(text,integer)'),
                                        to_regprocedure('identity.appointment_sms_record(uuid,text,text,text)'),
                                        to_regprocedure('identity.appointment_email_claim(text,integer,integer)'),
                                        to_regprocedure('identity.appointment_email_record(uuid,text,text,text)')))
      || ' functions, ' || (select count(*) from platform.control_settings
                             where control_key = 'appointment_sms_reminders_enabled' and not enabled)
      || ' control off, ' || (select count(*) from audit.events where correlation_id = '0156-appointment-notices-appt1')
      || ' audit rows';
$$;

-- The locks each file's header declares (pg_locks' names), the one list 1a2, 3 and 4 compare with.
create function pg_temp.declared_all() returns table (file text, table_name text, mode text) language sql immutable as $$
  values
  ('0155', 'identity.patients', 'ShareRowExclusiveLock'), ('0155', 'identity.facilities', 'ShareRowExclusiveLock'),
  ('0155', 'identity.staff_facility_memberships', 'ShareRowExclusiveLock'),
  ('0155', 'auth.role_permissions', 'ShareRowExclusiveLock'), ('0155', 'ehr.visit_queue', 'AccessExclusiveLock'),
  ('0155', 'auth.permissions', 'RowExclusiveLock'), ('0155', 'audit.events', 'RowExclusiveLock'),
  ('0155', 'auth.roles', 'RowShareLock'), ('0155', 'auth.accounts', 'RowShareLock'),
  ('0155', 'identity.organizations', 'RowShareLock'), ('0155', 'identity.consent_directives', 'AccessShareLock'),
  ('0155', 'identity.consent_directive_versions', 'AccessShareLock'),
  ('0155', 'identity.facility_profiles', 'AccessShareLock'), ('0155', 'auth.account_roles', 'AccessShareLock'),
  ('0155', 'identity.sealed_demo_members', 'AccessShareLock'), ('0155', 'identity.sealed_qa_members', 'AccessShareLock'),
  ('0156', 'platform.control_settings', 'AccessExclusiveLock'),
  ('0156', 'ehr.appointment_events', 'ShareRowExclusiveLock'), ('0156', 'ehr.appointments', 'ShareRowExclusiveLock'),
  ('0156', 'identity.patients', 'ShareRowExclusiveLock'), ('0156', 'identity.facilities', 'ShareRowExclusiveLock'),
  ('0156', 'identity.patient_facility_contacts', 'AccessShareLock'), ('0156', 'identity.staff', 'AccessShareLock'),
  ('0156', 'auth.accounts', 'AccessShareLock'), ('0156', 'auth.permissions', 'AccessShareLock'),
  ('0156', 'audit.events', 'RowExclusiveLock');
$$;
-- A pg_locks mode name as LOCK TABLE writes it ('ShareRowExclusiveLock': 'share row exclusive').
create function pg_temp.lock_words(mode text) returns text language sql immutable as $$
  select lower(regexp_replace(regexp_replace(mode, 'Lock$', ''), '([a-z])([A-Z])', '\1 \2', 'g'));
$$;
-- PostgreSQL's table lock conflicts (the manual's table 13.2).
create function pg_temp.lock_conflicts(held text, wanted text) returns boolean language sql immutable as $$
  select case held
    when 'access share' then wanted = 'access exclusive'
    when 'row share' then wanted in ('exclusive', 'access exclusive')
    when 'row exclusive' then wanted in ('share', 'share row exclusive', 'exclusive', 'access exclusive')
    when 'share update exclusive' then wanted in ('share update exclusive', 'share', 'share row exclusive', 'exclusive',
      'access exclusive')
    when 'share' then wanted in ('row exclusive', 'share update exclusive', 'share row exclusive', 'exclusive',
      'access exclusive')
    when 'share row exclusive' then wanted in ('row exclusive', 'share update exclusive', 'share', 'share row exclusive',
      'exclusive', 'access exclusive')
    when 'exclusive' then wanted in ('row share', 'row exclusive', 'share update exclusive', 'share',
      'share row exclusive', 'exclusive', 'access exclusive')
    when 'access exclusive' then true
  end;
$$;
-- The modes another session holds a declared table in for 1a2: each mode that conflicts with the declared one but with
-- as few weaker modes as possible (together they admit only the declared mode or a stronger one), and the strongest
-- mode compatible with it (which admits nothing stronger). Every declared lock is then shown taken in the file's
-- NOWAIT lock step, at exactly its declared mode.
create function pg_temp.lock_holds(declared text) returns table (hold text) language sql immutable as $$
  select hold from (values
    ('access share', 'access exclusive'), ('access share', 'exclusive'),
    ('row share', 'exclusive'), ('row share', 'share row exclusive'),
    ('row exclusive', 'share'), ('row exclusive', 'share update exclusive'),
    ('share row exclusive', 'row exclusive'), ('share row exclusive', 'share'), ('share row exclusive', 'row share'),
    ('access exclusive', 'access share')) holds(declared_mode, hold)
   where holds.declared_mode = pg_temp.lock_words(declared);
$$;
-- 1a2's answer for one case: another session held the table in the given mode while this transaction held an earlier
-- file's lock. The file must refuse at once, as busy, exactly when the held mode conflicts with the declared one, and
-- otherwise go past its lock step to "already applied". Each case is listed, so the cases can be compared with the
-- declared locks.
create function pg_temp.lock_case(file text, table_name text, hold text, sqlstate text, message text) returns void
language plpgsql as $$
declare
  declared text := (select pg_temp.lock_words(declared_row.mode) from pg_temp.declared_all() declared_row
                     where declared_row.file = lock_case.file and declared_row.table_name = lock_case.table_name);
begin
  perform pg_temp.expect(format('1a2 %s, %s held in %s mode by another session (declared: %s)', file, table_name, hold,
      coalesce(declared, 'none')),
    case when declared is null then 'declared'
         when pg_temp.lock_conflicts(hold, declared) then 'busy refusal: so it does not wait'
         else '55000 ' || file || ': already applied' end,
    pg_temp.answer(file, sqlstate, message));
  perform set_config('m155.lock_cases', coalesce(nullif(current_setting('m155.lock_cases', true), ''), '')
    || file || ' ' || table_name || ' ' || hold || ';', true);
end
$$;
-- Holds a table in the other session, in its own transaction (begun here, ended by lock_release).
create function pg_temp.lock_hold(table_name text, hold text) returns void language plpgsql as $$
begin
  perform public.dblink_exec('m155_blocker', 'begin');
  perform public.dblink_exec('m155_blocker', format('lock table %s in %s mode nowait', table_name, hold));
end
$$;
create function pg_temp.lock_release() returns void language plpgsql as $$
begin
  perform public.dblink_exec('m155_blocker', 'rollback');
end
$$;

-- 1. Busy refusals.
\if :m155_dblink_available
select pg_temp.expect('1a this transaction holds no strong table lock yet', '0',
  (select count(*)::text from pg_locks held
    where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
      and held.mode in ('ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock')));
select public.dblink_connect('m155_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
-- 1a2. Every lock each header declares is taken in the file's NOWAIT lock step, first, at exactly its declared mode.
-- Before this transaction locks any table (so nothing the setup in 3 and 4 takes can hide one), another session holds
-- one declared table at a time while this transaction holds an earlier file's lock, so the file makes one attempt:
-- in each mode that conflicts with the declared one (as few weaker modes as possible), the lock step refuses at once
-- (busy); in the strongest mode compatible with it, the file gets past its lock step and answers "already applied".
-- A lock taken later than the lock step, or weaker or stronger than declared, fails a case (a late lock that has to
-- wait meets the lock timeout set here, which is not the busy refusal). Then the cases are compared with the list.
select public.dblink_exec('m155_blocker', 'set lock_timeout = ''3s''') as blocker_timeout \gset
set local lock_timeout = '3s';
-- Each case: the other session holds the table (lc_table, lc_hold) while this transaction holds an earlier file's
-- lock; the file runs; then both let go and the answer is checked. (SQL and the file's run on separate lines: a
-- psql meta-command takes the rest of its line as arguments.)
\set hold 'select pg_temp.lock_hold(:''lc_table'', :''lc_hold''); savepoint holding; lock table ehr.catalog_versions in share mode;'
\set check0155 'rollback to savepoint holding; select pg_temp.lock_release(); select pg_temp.lock_case(''0155'', :''lc_table'', :''lc_hold'', :''LAST_ERROR_SQLSTATE'', :''LAST_ERROR_MESSAGE'');'
\set check0156 'rollback to savepoint holding; select pg_temp.lock_release(); select pg_temp.lock_case(''0156'', :''lc_table'', :''lc_hold'', :''LAST_ERROR_SQLSTATE'', :''LAST_ERROR_MESSAGE'');'
\pset tuples_only on
\pset format unaligned
\set lc_table identity.patients \set lc_hold 'row exclusive'
:hold :run0155
:check0155
\set lc_table identity.patients \set lc_hold share
:hold :run0155
:check0155
\set lc_table identity.patients \set lc_hold 'row share'
:hold :run0155
:check0155
\set lc_table identity.facilities \set lc_hold 'row exclusive'
:hold :run0155
:check0155
\set lc_table identity.facilities \set lc_hold share
:hold :run0155
:check0155
\set lc_table identity.facilities \set lc_hold 'row share'
:hold :run0155
:check0155
\set lc_table identity.staff_facility_memberships \set lc_hold 'row exclusive'
:hold :run0155
:check0155
\set lc_table identity.staff_facility_memberships \set lc_hold share
:hold :run0155
:check0155
\set lc_table identity.staff_facility_memberships \set lc_hold 'row share'
:hold :run0155
:check0155
\set lc_table auth.role_permissions \set lc_hold 'row exclusive'
:hold :run0155
:check0155
\set lc_table auth.role_permissions \set lc_hold share
:hold :run0155
:check0155
\set lc_table auth.role_permissions \set lc_hold 'row share'
:hold :run0155
:check0155
\set lc_table ehr.visit_queue \set lc_hold 'access share'
:hold :run0155
:check0155
\set lc_table auth.permissions \set lc_hold share
:hold :run0155
:check0155
\set lc_table auth.permissions \set lc_hold 'share update exclusive'
:hold :run0155
:check0155
\set lc_table audit.events \set lc_hold share
:hold :run0155
:check0155
\set lc_table audit.events \set lc_hold 'share update exclusive'
:hold :run0155
:check0155
\set lc_table auth.roles \set lc_hold exclusive
:hold :run0155
:check0155
\set lc_table auth.roles \set lc_hold 'share row exclusive'
:hold :run0155
:check0155
\set lc_table auth.accounts \set lc_hold exclusive
:hold :run0155
:check0155
\set lc_table auth.accounts \set lc_hold 'share row exclusive'
:hold :run0155
:check0155
\set lc_table identity.organizations \set lc_hold exclusive
:hold :run0155
:check0155
\set lc_table identity.organizations \set lc_hold 'share row exclusive'
:hold :run0155
:check0155
\set lc_table identity.consent_directives \set lc_hold 'access exclusive'
:hold :run0155
:check0155
\set lc_table identity.consent_directives \set lc_hold exclusive
:hold :run0155
:check0155
\set lc_table identity.consent_directive_versions \set lc_hold 'access exclusive'
:hold :run0155
:check0155
\set lc_table identity.consent_directive_versions \set lc_hold exclusive
:hold :run0155
:check0155
\set lc_table identity.facility_profiles \set lc_hold 'access exclusive'
:hold :run0155
:check0155
\set lc_table identity.facility_profiles \set lc_hold exclusive
:hold :run0155
:check0155
\set lc_table auth.account_roles \set lc_hold 'access exclusive'
:hold :run0155
:check0155
\set lc_table auth.account_roles \set lc_hold exclusive
:hold :run0155
:check0155
\set lc_table identity.sealed_demo_members \set lc_hold 'access exclusive'
:hold :run0155
:check0155
\set lc_table identity.sealed_demo_members \set lc_hold exclusive
:hold :run0155
:check0155
\set lc_table identity.sealed_qa_members \set lc_hold 'access exclusive'
:hold :run0155
:check0155
\set lc_table identity.sealed_qa_members \set lc_hold exclusive
:hold :run0155
:check0155
\set lc_table platform.control_settings \set lc_hold 'access share'
:hold :run0156
:check0156
\set lc_table ehr.appointment_events \set lc_hold 'row exclusive'
:hold :run0156
:check0156
\set lc_table ehr.appointment_events \set lc_hold share
:hold :run0156
:check0156
\set lc_table ehr.appointment_events \set lc_hold 'row share'
:hold :run0156
:check0156
\set lc_table ehr.appointments \set lc_hold 'row exclusive'
:hold :run0156
:check0156
\set lc_table ehr.appointments \set lc_hold share
:hold :run0156
:check0156
\set lc_table ehr.appointments \set lc_hold 'row share'
:hold :run0156
:check0156
\set lc_table identity.patients \set lc_hold 'row exclusive'
:hold :run0156
:check0156
\set lc_table identity.patients \set lc_hold share
:hold :run0156
:check0156
\set lc_table identity.patients \set lc_hold 'row share'
:hold :run0156
:check0156
\set lc_table identity.facilities \set lc_hold 'row exclusive'
:hold :run0156
:check0156
\set lc_table identity.facilities \set lc_hold share
:hold :run0156
:check0156
\set lc_table identity.facilities \set lc_hold 'row share'
:hold :run0156
:check0156
\set lc_table identity.patient_facility_contacts \set lc_hold 'access exclusive'
:hold :run0156
:check0156
\set lc_table identity.patient_facility_contacts \set lc_hold exclusive
:hold :run0156
:check0156
\set lc_table identity.staff \set lc_hold 'access exclusive'
:hold :run0156
:check0156
\set lc_table identity.staff \set lc_hold exclusive
:hold :run0156
:check0156
\set lc_table auth.accounts \set lc_hold 'access exclusive'
:hold :run0156
:check0156
\set lc_table auth.accounts \set lc_hold exclusive
:hold :run0156
:check0156
\set lc_table auth.permissions \set lc_hold 'access exclusive'
:hold :run0156
:check0156
\set lc_table auth.permissions \set lc_hold exclusive
:hold :run0156
:check0156
\set lc_table audit.events \set lc_hold share
:hold :run0156
:check0156
\set lc_table audit.events \set lc_hold 'share update exclusive'
:hold :run0156
:check0156
\pset format aligned
\pset tuples_only off
set local lock_timeout = default;
select pg_temp.expect('1a2 the cases above are exactly the declared locks, each in every mode its check needs', '',
  (select coalesce(string_agg(difference.item, ', ' order by difference.item), '') from (
     (select declared_row.file || ' ' || declared_row.table_name || ' ' || hold_row.hold as item
        from pg_temp.declared_all() declared_row cross join lateral pg_temp.lock_holds(declared_row.mode) hold_row
      except
      select unnest(string_to_array(rtrim(current_setting('m155.lock_cases'), ';'), ';')))
     union all
     (select unnest(string_to_array(rtrim(current_setting('m155.lock_cases'), ';'), ';'))
      except
      select declared_row.file || ' ' || declared_row.table_name || ' ' || hold_row.hold
        from pg_temp.declared_all() declared_row cross join lateral pg_temp.lock_holds(declared_row.mode) hold_row))
     difference(item)));
select pg_temp.made0155() as made0155_before \gset
select pg_temp.made0156() as made0156_before \gset
select public.dblink_exec('m155_blocker', 'begin') as began \gset
select public.dblink_exec('m155_blocker', 'lock table ehr.visit_queue in access share mode') as blocked \gset
:run0155
select pg_temp.expect('1b ehr.visit_queue read by another session: 0155 tries for 5 seconds, then refuses as the runner retries',
  'busy refusal: stayed busy for 5 seconds | ' || :'made0155_before',
  pg_temp.answer('0155', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0155());
savepoint holding;
lock table ehr.catalog_versions in share mode;
:run0155
select pg_temp.made0155() as made0155_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1c the same while this transaction holds an earlier file''s lock: 0155 refuses at once',
  'busy refusal: so it does not wait | ' || :'made0155_before',
  pg_temp.answer('0155', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'made0155_holding');
select public.dblink_exec('m155_blocker', 'rollback') as ended \gset
select public.dblink_exec('m155_blocker', 'begin') as began \gset
select public.dblink_exec('m155_blocker', 'lock table identity.sealed_qa_members in access exclusive mode') as blocked \gset
:run0155
select pg_temp.expect('1c2 identity.sealed_qa_members held by another session: 0155 tries for 5 seconds, then refuses as the runner retries',
  'busy refusal: stayed busy for 5 seconds | ' || :'made0155_before',
  pg_temp.answer('0155', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0155());
select public.dblink_exec('m155_blocker', 'rollback') as ended \gset
select public.dblink_exec('m155_blocker', 'begin') as began \gset
select public.dblink_exec('m155_blocker', 'lock table identity.sealed_demo_members in access exclusive mode') as blocked \gset
:run0155
select pg_temp.expect('1c3 identity.sealed_demo_members held by another session: 0155 tries for 5 seconds, then refuses as the runner retries',
  'busy refusal: stayed busy for 5 seconds | ' || :'made0155_before',
  pg_temp.answer('0155', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0155());
select public.dblink_exec('m155_blocker', 'rollback') as ended \gset
select public.dblink_exec('m155_blocker', 'begin') as began \gset
select public.dblink_exec('m155_blocker', 'lock table platform.control_settings in access share mode') as blocked \gset
:run0156
select pg_temp.expect('1d platform.control_settings read by another session: 0156 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | ' || :'made0156_before',
  pg_temp.answer('0156', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0156());
savepoint holding;
lock table ehr.catalog_versions in share mode;
:run0156
select pg_temp.made0156() as made0156_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1e the same while this transaction holds an earlier file''s lock: 0156 refuses at once',
  'busy refusal: so it does not wait | ' || :'made0156_before',
  pg_temp.answer('0156', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'made0156_holding');
select public.dblink_exec('m155_blocker', 'rollback') as ended \gset
select public.dblink_disconnect('m155_blocker') as disconnected \gset
\else
\echo '0155-0156 migrations suite: dblink is not available on this server, so 1 (the busy refusals) is skipped'
\endif

create temporary sequence m155_passed;
select setval('pg_temp.m155_passed', coalesce(nullif(current_setting('m155.passed', true), ''), '0')::bigint + 1, false)
  as counted \gset

-- 2. A second run.
select pg_temp.made0155() as made0155_applied \gset
select pg_temp.made0156() as made0156_applied \gset
select pg_temp.expect('2a 0155 and 0156 are applied here', '4 tables, 18 functions, 7 role rows, 7 audit rows | '
  || '2 tables, 9 functions, 1 control off, 1 audit rows', :'made0155_applied' || ' | ' || :'made0156_applied');
:run0155
select pg_temp.expect('2b 0155 again: already applied, nothing changed', '55000 0155: already applied | ' || :'made0155_applied',
  pg_temp.answer('0155', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0155());
:run0156
select pg_temp.expect('2c 0156 again: already applied, nothing changed', '55000 0156: already applied | ' || :'made0156_applied',
  pg_temp.answer('0156', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0156());
-- "Already applied" only for the whole of a file (each rolled back after): seven appointment role rows held by other
-- roles than A5's, a helper of 0155 missing, an appointment code 0155 does not add, and one of 0156's sender calls
-- missing are each a half state.
savepoint s2;
delete from auth.role_permissions where role_code = 'doctor' and permission_code = 'ehr.appointment.write';
insert into auth.role_permissions (role_code, permission_code) values ('nurse', 'ehr.appointment.write');
:run0155
rollback to savepoint s2;
select pg_temp.expect('2d seven appointment role rows, but not A5''s: not "already applied"',
  '55000 0155: the schema is not in the reviewed state (part of 0155 is there); nothing applied',
  pg_temp.answer('0155', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
drop function ehr.appointment_caller(text[], text[]);
:run0155
rollback to savepoint s2;
select pg_temp.expect('2e one of 0155''s helpers missing: not "already applied"',
  '55000 0155: the schema is not in the reviewed state (part of 0155 is there); nothing applied',
  pg_temp.answer('0155', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
insert into auth.permissions (code, description) values ('ehr.appointment.admin', 'Synthetic extra appointment code');
:run0155
rollback to savepoint s2;
select pg_temp.expect('2f an appointment code 0155 does not add: not "already applied"',
  '55000 0155: the schema is not in the reviewed state (part of 0155 is there); nothing applied',
  pg_temp.answer('0155', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
drop function identity.appointment_email_record(uuid, text, text, text);
:run0156
rollback to savepoint s2;
select pg_temp.expect('2g one of 0156''s sender calls missing: not "already applied"',
  '55000 0156: the schema is not in the reviewed state (part of 0156 is there); nothing applied',
  pg_temp.answer('0156', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));

-- The locks a file adds, on tables that were there before it ran: (table, mode) pairs held by this backend after
-- the run and not before; catalogs, temporary objects and the runner's own schema left out.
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
create function pg_temp.added_locks(existing regclass[]) returns table (table_name text, mode text) language sql as $$
  select after_run.table_name, after_run.mode from locks_seen after_run
   where after_run.label = 'after' and after_run.table_name::regclass = any (existing)
  except
  select before_run.table_name, before_run.mode from locks_seen before_run where before_run.label = 'before';
$$;
create function pg_temp.lock_rank(mode text) returns integer language sql immutable as $$
  select array_position(array['AccessShareLock', 'RowShareLock', 'RowExclusiveLock', 'ShareUpdateExclusiveLock',
    'ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock'], mode);
$$;
-- A lock the header declares covers the same table at the same or a weaker mode (a file that takes SHARE ROW
-- EXCLUSIVE on a table also reads it).
create temporary table declared_locks as select * from pg_temp.declared_all();
-- Every table that exists now, before 3 and 4 take the files away (their own new tables are left out of the
-- comparison because they do not exist before the run).
create temporary table existing_tables as
  select array_agg(relation.oid::regclass) as tables from pg_class relation
    join pg_namespace namespace on namespace.oid = relation.relnamespace
   where relation.relkind in ('r', 'p', 'v', 'm')
     and namespace.nspname not in ('pg_catalog', 'information_schema', 'migration')
     and namespace.nspname not like 'pg_temp%' and namespace.nspname not like 'pg_toast%'
     and relation.relname not like 'appointment%';

-- 3. 0156 taken away for this transaction (its history row with triggers off: the audit log is append-only).
drop trigger appointment_events_notify on ehr.appointment_events;
drop function ehr.appointment_events_notify(), ehr.appointment_notice(uuid, text, timestamptz),
  ehr.appointment_send_reminders(integer), ehr.appointment_my_list(uuid, text, integer, timestamptz, uuid),
  identity.appointment_call_list(date, uuid, uuid), identity.appointment_sms_claim(text, integer),
  identity.appointment_sms_record(uuid, text, text, text), identity.appointment_email_claim(text, integer, integer),
  identity.appointment_email_record(uuid, text, text, text);
drop table ehr.appointment_email_outbox, ehr.appointment_sms_outbox;
-- (0221, QA item B3, adds a control after 0156's: its key and row go too, for this transaction.)
delete from platform.control_settings where control_key in ('appointment_sms_reminders_enabled', 'qa_external_mail_enabled');
alter table platform.control_settings drop constraint control_settings_control_key_check;
alter table platform.control_settings add constraint control_settings_control_key_check check (control_key in (
  'patient_portal_enabled', 'provider_portal_enabled', 'outreach_portal_enabled',
  'maintenance_mode', 'uploads_enabled', 'break_glass_enabled',
  'provider_self_service_enabled', 'staff_invitations_enabled',
  'cross_facility_orders_enabled', 'cross_facility_route_access_enabled',
  'outreach_organiser_signup_enabled'));
do $$
begin
  execute replace(replace(pg_get_functiondef('platform.control_enabled(text)'::regprocedure),
      E',\n    ''qa_external_mail_enabled''\n  ) then', E'\n  ) then'),
    E'    ''outreach_organiser_signup_enabled'',''appointment_sms_reminders_enabled''\n  ) then',
    E'    ''outreach_organiser_signup_enabled''\n  ) then');
end $$;
set local session_replication_role = replica;
delete from audit.events where correlation_id = '0156-appointment-notices-appt1';
set local session_replication_role = origin;
select pg_temp.expect('3a the state before 0156, for this transaction', '0 tables, 0 functions, 0 control off, 0 audit rows',
  pg_temp.made0156());
select pg_temp.expect('3b platform.control_enabled is 0115''s body again', '1d24fbded6edff32d934d319b0135fb2',
  (select md5(prosrc) from pg_proc where oid = 'platform.control_enabled(text)'::regprocedure));

savepoint s156;
create table ehr.appointment_sms_outbox (id integer);
:run0156
rollback to savepoint s156;
select pg_temp.expect('3c a half state (one of its tables there) is refused, nothing applied',
  '55000 0156: the schema is not in the reviewed state (part of 0156 is there); nothing applied | '
  || '0 tables, 0 functions, 0 control off, 0 audit rows',
  pg_temp.answer('0156', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0156());
do $$
begin
  execute regexp_replace(pg_get_functiondef('notification.enqueue_patient_inbox_item(uuid,text,text,uuid,jsonb)'::regprocedure),
    '\mbegin\M', 'begin -- changed');
end $$;
:run0156
rollback to savepoint s156;
select pg_temp.expect('3d a body it calls changed (0037''s inbox function) is refused, nothing applied',
  '55000 0156: these bodies are not as 0001-0155 left them: notification.enqueue_patient_inbox_item(uuid,text,text,uuid,jsonb) | '
  || '0 tables, 0 functions, 0 control off, 0 audit rows',
  pg_temp.answer('0156', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0156());
delete from platform.control_settings where control_key = 'uploads_enabled';
:run0156
rollback to savepoint s156;
select pg_temp.expect('3e not exactly the 11 controls: refused, nothing applied',
  '55000 0156: platform.control_settings does not hold exactly the 11 controls 0001-0155 seed | '
  || '0 tables, 0 functions, 0 control off, 0 audit rows',
  pg_temp.answer('0156', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0156());

-- A default privilege of schema identity that grants EXECUTE on new functions with grant option (to the Identity
-- runtime, the role that should hold EXECUTE): 0156's post-check refuses it, nothing applied.
alter default privileges in schema identity grant execute on functions to hid_identity_runtime with grant option;
:run0156
rollback to savepoint s156;
select pg_temp.expect('3e2 a default privilege with grant option on the new functions: refused, nothing applied',
  '55000 0156: post-check failed (the functions'' security or grants) | '
  || '0 tables, 0 functions, 0 control off, 0 audit rows',
  pg_temp.answer('0156', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0156());

delete from locks_seen;
select pg_temp.record_locks('before');
:run0156
select pg_temp.record_locks('after');
select pg_temp.expect('3f 0156 applies: its objects, the control off, one audit row',
  'applied | 2 tables, 9 functions, 1 control off, 1 audit rows',
  pg_temp.answer('0156', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0156());
select pg_temp.expect('3g 0156 takes no lock beyond its header''s', '',
  coalesce((select string_agg(added.table_name || ' ' || added.mode, ', ' order by added.table_name, added.mode)
              from pg_temp.added_locks((select tables from existing_tables)) added
             where not exists (select 1 from declared_locks declared where declared.file = '0156'
                                and declared.table_name = added.table_name
                                and pg_temp.lock_rank(declared.mode) >= pg_temp.lock_rank(added.mode))), ''));
select pg_temp.expect('3h and holds every lock its header declares', '',
  coalesce((select string_agg(declared.table_name || ' ' || declared.mode, ', ' order by declared.table_name)
              from declared_locks declared
             where declared.file = '0156'
               and not exists (select 1 from locks_seen held where held.label = 'after'
                                and held.table_name = declared.table_name and held.mode = declared.mode)), ''));
select pg_temp.expect('3i platform.control_enabled is 0115''s body plus the one key', '3fe37993cd36970f2d957d29b8bc39f3',
  (select md5(prosrc) from pg_proc where oid = 'platform.control_enabled(text)'::regprocedure));
rollback to savepoint s156;

-- 4. 0155 taken away too (0156 is away already in this transaction).
drop function ehr.appointment_book(text, uuid, text, uuid, uuid, timestamptz, integer, text, text, text, text),
  ehr.appointment_list(date, uuid, uuid, text[], integer, timestamptz, timestamptz, uuid),
  ehr.appointment_read(uuid), ehr.appointment_patient_list(uuid),
  ehr.appointment_reschedule(uuid, bigint, timestamptz, integer, uuid, boolean, text, text, text),
  ehr.appointment_cancel(uuid, bigint, text, text, text), ehr.appointment_mark_no_show(uuid, bigint, text, text),
  ehr.appointment_check_in(uuid, bigint, boolean, text, text, text), ehr.appointment_bookable_staff(),
  ehr.appointment_clinic_list(boolean),
  ehr.appointment_clinic_save(uuid, bigint, text, text, integer, boolean, boolean, text, text),
  ehr.appointment_settings_read(), ehr.appointment_settings_save(bigint, integer, text, text),
  ehr.appointment_cards(uuid[], uuid, uuid, uuid), ehr.appointment_caller(text[], text[]),
  ehr.appointment_audit(text, uuid, uuid, uuid, uuid, text, text, uuid, text, text, text, text, jsonb),
  ehr.appointment_idempotency(uuid, text, text);
drop table ehr.appointment_events, ehr.appointments, ehr.appointment_clinics, ehr.appointment_settings;
drop function ehr.appointment_events_immutable();
delete from auth.role_permissions where permission_code in ('ehr.appointment.read', 'ehr.appointment.write');
delete from auth.permissions where code in ('ehr.appointment.read', 'ehr.appointment.write');
alter table ehr.visit_queue drop constraint visit_queue_check_in_basis_check;
alter table ehr.visit_queue add constraint visit_queue_check_in_basis_check
  check (check_in_basis in ('search', 'own_facility'));
set local session_replication_role = replica;
delete from audit.events where correlation_id = '0155-appointments-appt1';
set local session_replication_role = origin;
select pg_temp.expect('4a the state before 0155, for this transaction', '0 tables, 0 functions, 0 role rows, 0 audit rows',
  pg_temp.made0155());
-- A fictional front-desk member at a real facility (triggers off, as the suites seed; nothing here reads the
-- sealed-member tables), so the closing count reaches identity.sealed_demo_facility and identity.sealed_qa_facility
-- even on a fresh build, as it does on production.
set local session_replication_role = replica;
insert into identity.organizations (id, name, slug) values
  ('e1610000-0000-4000-8000-000000000001', 'Seal Count Group', 'seal-count-group');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('e1610000-0000-4000-8000-000000000002', 'e1610000-0000-4000-8000-000000000001', 'Seal Count Clinic', 'SEAL-COUNT',
   'Africa/Lagos', true, 'verified');
insert into auth.accounts (id, subject, email, display_name, status) values
  ('e1610000-0000-4000-8000-000000000003', 'synthetic:seal-count-desk', 'seal-count-desk@example.invalid',
   'Seal Count Desk', 'active');
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role) values
  ('e1610000-0000-4000-8000-000000000004', 'e1610000-0000-4000-8000-000000000003', 'Seal Count Desk',
   'seal-count-desk@example.invalid', 'verified', 'receptionist');
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active) values
  ('e1610000-0000-4000-8000-000000000005', 'e1610000-0000-4000-8000-000000000004', 'e1610000-0000-4000-8000-000000000003',
   'e1610000-0000-4000-8000-000000000001', 'e1610000-0000-4000-8000-000000000002', 'receptionist', 'receptionist',
   true, true);
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason) values
  ('e1610000-0000-4000-8000-000000000006', 'e1610000-0000-4000-8000-000000000003', 'receptionist', 'facility',
   'e1610000-0000-4000-8000-000000000005', 'e1610000-0000-4000-8000-000000000002', 'Synthetic seal count role');
set local session_replication_role = origin;
select pg_temp.expect('4a2 an active membership at a facility holds one of the four roles, so 0155''s closing count reads the seals',
  'true',
  (select (count(*) > 0)::text from identity.staff_facility_memberships membership
     join auth.account_roles assignment on assignment.membership_id = membership.id and assignment.revoked_at is null
    where membership.active and membership.facility_id is not null
      and assignment.role_code in ('receptionist', 'doctor', 'clinician', 'nurse')));

savepoint s155;
create table ehr.appointment_settings (id integer);
:run0155
rollback to savepoint s155;
select pg_temp.expect('4b a half state (one of its tables there) is refused, nothing applied',
  '55000 0155: the schema is not in the reviewed state (part of 0155 is there); nothing applied | '
  || '0 tables, 0 functions, 0 role rows, 0 audit rows',
  pg_temp.answer('0155', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0155());
do $$
begin
  execute regexp_replace(pg_get_functiondef('ehr.visit_queue_check_in(text,uuid)'::regprocedure),
    '\mbegin\M', 'begin -- changed');
end $$;
:run0155
rollback to savepoint s155;
select pg_temp.expect('4c a body it calls changed (0135''s check-in) is refused, nothing applied',
  '55000 0155: these bodies are not as 0001-0151 left them: ehr.visit_queue_check_in(text,uuid) | '
  || '0 tables, 0 functions, 0 role rows, 0 audit rows',
  pg_temp.answer('0155', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0155());
delete from auth.role_permissions where role_code = 'receptionist' and permission_code = 'ehr.encounter.read';
:run0155
rollback to savepoint s155;
select pg_temp.expect('4d a code 0001-0151 give the front desk taken away: refused, nothing applied',
  '55000 0155: the role table is not in the reviewed state (receptionist lacks a code 0001-0151 give it); nothing '
  || 'applied | 0 tables, 0 functions, 0 role rows, 0 audit rows',
  pg_temp.answer('0155', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0155());
alter table ehr.visit_queue drop constraint visit_queue_check_in_basis_check;
alter table ehr.visit_queue add constraint visit_queue_check_in_basis_check
  check (check_in_basis in ('search', 'emergency')) not valid;
:run0155
rollback to savepoint s155;
-- (NOT VALID, so the waiting-list rows of a copy of production need not fit it.)
select pg_temp.expect('4e a waiting-list basis CHECK without own_facility: refused, nothing applied',
  '55000 0155: the waiting-list basis CHECK is not as 0135 left it (search and own_facility, then only emergency, the '
  || 'value Emergency''s 0168 adds); nothing applied | 0 tables, 0 functions, 0 role rows, 0 audit rows',
  pg_temp.answer('0155', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0155());
alter table ehr.visit_queue drop constraint visit_queue_check_in_basis_check;
alter table ehr.visit_queue add constraint visit_queue_check_in_basis_check
  check (check_in_basis in ('search', 'own_facility', 'emergency') and check_in_basis <> 'own_facility_old');
:run0155
rollback to savepoint s155;
select pg_temp.expect('4e2 a waiting-list basis CHECK with another condition: refused, nothing applied',
  '55000 0155: the waiting-list basis CHECK is not as 0135 left it (search and own_facility, then only emergency, the '
  || 'value Emergency''s 0168 adds); nothing applied | 0 tables, 0 functions, 0 role rows, 0 audit rows',
  pg_temp.answer('0155', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0155());
alter table ehr.visit_queue drop constraint visit_queue_check_in_basis_check;
alter table ehr.visit_queue add constraint visit_queue_check_in_basis_check
  check (check_in_basis in ('search', 'own_facility', 'walk_in'));
:run0155
rollback to savepoint s155;
select pg_temp.expect('4e5 a basis value no lane adds (walk_in) after 0135''s two: refused, nothing applied',
  '55000 0155: the waiting-list basis CHECK is not as 0135 left it (search and own_facility, then only emergency, the '
  || 'value Emergency''s 0168 adds); nothing applied | 0 tables, 0 functions, 0 role rows, 0 audit rows',
  pg_temp.answer('0155', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0155());
-- Another lane's additions: a code added to the front desk (as Billing's 0162 adds its own) and a basis value added
-- after 0135's two (as Emergency's 0168 adds emergency).
insert into auth.role_permissions (role_code, permission_code) values ('receptionist', 'ehr.vital.write');
alter table ehr.visit_queue drop constraint visit_queue_check_in_basis_check;
alter table ehr.visit_queue add constraint visit_queue_check_in_basis_check
  check (check_in_basis in ('search', 'own_facility', 'emergency'));
:run0155
select pg_temp.expect('4e3 another lane''s extra front-desk code and extra basis value: 0155 applies',
  'applied | 4 tables, 18 functions, 7 role rows, 7 audit rows | receptionist keeps ehr.vital.write',
  pg_temp.answer('0155', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0155() || ' | '
  || (select 'receptionist keeps ' || string_agg(permission_code, ',') from auth.role_permissions
       where role_code = 'receptionist' and permission_code = 'ehr.vital.write'));
select pg_temp.expect('4e4 and the CHECK keeps the extra value after appointment (as 0168 leaves it after 0155)',
  'CHECK ((check_in_basis = ANY (ARRAY[''search''::text, ''own_facility''::text, ''appointment''::text, ''emergency''::text])))',
  (select pg_get_constraintdef(oid) from pg_constraint
    where conrelid = 'ehr.visit_queue'::regclass and conname = 'visit_queue_check_in_basis_check'));
rollback to savepoint s155;
:run0156
select pg_temp.expect('4f 0156 without 0155: refused', '55000 0156: 0155 must be applied first',
  pg_temp.answer('0156', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));

delete from locks_seen;
select pg_temp.record_locks('before');
:run0155
select pg_temp.record_locks('after');
select pg_temp.expect('4g 0155 applies: 4 tables, 18 functions, 7 role rows, 7 audit rows',
  'applied | 4 tables, 18 functions, 7 role rows, 7 audit rows',
  pg_temp.answer('0155', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0155());
select pg_temp.expect('4h 0155 takes no lock beyond its header''s', '',
  coalesce((select string_agg(added.table_name || ' ' || added.mode, ', ' order by added.table_name, added.mode)
              from pg_temp.added_locks((select tables from existing_tables)) added
             where not exists (select 1 from declared_locks declared where declared.file = '0155'
                                and declared.table_name = added.table_name
                                and pg_temp.lock_rank(declared.mode) >= pg_temp.lock_rank(added.mode))), ''));
select pg_temp.expect('4i and holds every lock its header declares', '',
  coalesce((select string_agg(declared.table_name || ' ' || declared.mode, ', ' order by declared.table_name)
              from declared_locks declared
             where declared.file = '0155'
               and not exists (select 1 from locks_seen held where held.label = 'after'
                                and held.table_name = declared.table_name and held.mode = declared.mode)), ''));
select pg_temp.expect('4j the waiting-list basis CHECK admits appointment',
  'CHECK ((check_in_basis = ANY (ARRAY[''search''::text, ''own_facility''::text, ''appointment''::text])))',
  (select pg_get_constraintdef(oid) from pg_constraint
    where conrelid = 'ehr.visit_queue'::regclass and conname = 'visit_queue_check_in_basis_check'));
:run0156
select pg_temp.expect('4k then 0156 applies on top', 'applied | 2 tables, 9 functions, 1 control off, 1 audit rows',
  pg_temp.answer('0156', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0156());
:run0155
select pg_temp.expect('4l and each answers already applied again', '55000 0155: already applied',
  pg_temp.answer('0155', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));

select nextval('pg_temp.m155_passed') - 1 as passed \gset
\echo '0155-0156 migrations suite: ' :passed ' cases passed'
rollback;

\if :m155_dblink_available
\if :m155_dblink_create
drop extension dblink;
\endif
\endif
