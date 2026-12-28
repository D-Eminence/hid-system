\set ON_ERROR_STOP on
-- QA item 4 (provisional 0217): six more fictional patient logins in the
-- sealed QA tenant, patient3@ to patient8@healthidentitydirectory.com, each a
-- sealed QA patient with its account, seeded as 0123 seeded patient1@ and
-- patient2@. The file itself, run as written (psql \ir), the way the runner
-- runs it inside its transaction. Rollback-only, apart from the dblink
-- extension below. On a migrated database 0217 has run already (without the
-- QA tenant, so it wrote nothing). Every case stops the suite when it fails,
-- and the suite counts the cases that ran.
--   1. busy refusals, first, before this transaction locks any table, with a
--      second session (dblink; superuser only, since dblink connects without
--      a password only for a superuser): identity.staff_invitations held in
--      ROW EXCLUSIVE mode (0217's SHARE cannot be had): 0217 tries for about 5
--      seconds (timed) and refuses with 55P03 "0217: ... stayed busy for 5
--      seconds; nothing applied; run the release again at a quieter time";
--      when this transaction already holds another file's strong lock (SHARE,
--      and ACCESS EXCLUSIVE) it refuses at once ("... so it does not wait;
--      ..."); the same for 0123's install lock, and for
--      identity.sealed_demo_members and identity.facilities (which 0217 only
--      reads) held ACCESS EXCLUSIVE. Those are the
--      messages the runner's dry run retries, and nothing is applied. Tables
--      0217 does not lock, held ACCESS EXCLUSIVE, do not stop it;
--   2. without the QA tenant (every database but Amazon RDS): the migration
--      wrote nothing (no fixed id, no member, no audit row), and running it
--      again writes nothing either; the locks it takes are exactly the ones
--      its Locks paragraph declares, and it holds the install lock; QA
--      Hospital's organisation and facility rows without the tenant's member
--      rows are not the tenant, and nothing is written there either;
--   3. with the QA tenant (0123's install, as the 0123 and 0151 suites call
--      it): the six logins, each a QA account and a QA patient, pending_reset
--      without a password, the email verified, subject patient:<id>; one
--      active patient each (QA, Patient Three to Eight, the Health ID, gender
--      and date of birth), no phone, email, NIN or contact; one verified
--      Health ID identifier and one CONTACT_VERIFIED assurance row each; no
--      membership, role, share or staff record; six audit rows with the
--      patient only; the rest of the QA tenant unchanged and 0123's install
--      called again adds nothing; the locks stay within the declared ones; the
--      seal holds (no membership at a real facility, no platform role, no
--      grant to a real facility's member); a QA Hospital desk reads the eight
--      QA patients and their Health IDs, a real desk reads none of the six,
--      by row or by Health ID;
--   4. a second run answers "0217: already applied" (55000) and changes
--      nothing;
--   5. refusals, nothing written: an address held (an account in another
--      case, a locked account, a staff record, also in another case, an open
--      organization application, a pending staff invitation; a deleted
--      account, a rejected application and an expired invitation do not hold
--      one); a fixed id held (an account, a patient, an identifier, a QA
--      patient or account member, one login written by hand with or without
--      six audit rows, and all six logins as written without their audit
--      rows; none of these is "already applied"); a Health ID held by
--      another patient or identifier;
--      the preconditions (0123 missing, each pinned function changed, the
--      demo-overlap trigger disabled, a column type, the Health ID check, the
--      unique index on lower(email), the members table's policy and
--      privileges; superuser only: another owner, an applier without the
--      owner's role, one that inherits it but may not SET ROLE to it);
--   6. nothing real changes: every row of the five tables that is not QA's,
--      and every audit row but 0217's, byte for byte; the platform overview
--      and, where applied, #397's three counts answer the same before and after;
--   7. the callers: no function, privilege or policy changes; no runtime
--      role holds any privilege on identity.sealed_qa_members.
-- Run as a superuser and as the NOSUPERUSER migrator that owns the schema.
-- The reads in 3 run as Identity's runtime role where the role running the
-- suite may take it, and otherwise through the select policies' own
-- expressions, as the owner.
-- Fictional data only; ids start e217, and real people's addresses end
-- @example.invalid. The QA logins are fictional and no file holds a password.
set plpgsql.variable_conflict = error;

select (select rolsuper from pg_roles where rolname = current_user) as qp_superuser,
       exists (select 1 from pg_available_extensions where name = 'dblink')
         and (select rolsuper from pg_roles where rolname = current_user) as qp_dblink_usable,
       not exists (select 1 from pg_extension where extname = 'dblink') as qp_dblink_create,
       pg_has_role(current_user, 'hid_identity_api_runtime', 'SET') as qp_as_runtime \gset
-- dblink is created before the transaction and dropped again at the end.
\if :qp_dblink_usable
\if :qp_dblink_create
create extension dblink with schema public;
\endif
\endif

begin;

\set run0217 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0217_qa_patient_logins.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'

-- A case: stops the suite at once when it fails. The cases that ran are counted in a setting until 1 is over (a new
-- sequence would hold a lock 0217 reads as an earlier file's), then in a sequence, so that a case inside a savepoint
-- rolled back still counts.
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception 'qa patient logins migration suite failed: %: expected [%] got [%]', case_name, expected,
      coalesce(actual, 'null');
  end if;
  if to_regclass('pg_temp.qp_passed') is null then
    perform set_config('qp.passed', (coalesce(nullif(current_setting('qp.passed', true), ''), '0')::integer + 1)::text,
                       true);
  else
    perform nextval('pg_temp.qp_passed');
  end if;
  raise notice 'qapatients suite: % passed', case_name;
end
$$;
grant execute on function pg_temp.expect(text, text, text) to public;
-- The runner's test for a file's own busy refusal (dry-run-attempts.mjs), or the answer.
create function pg_temp.answer(sqlstate text, message text) returns text language sql immutable as $$
  select case when sqlstate = '55P03' and message ~ '^0217: '
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              when sqlstate = '00000' then 'applied'
              else sqlstate || ' ' || message end;
$$;
-- 0217's fixed ids: prefix c0a00008 accounts, c0a00009 patients, c0a0000a identifiers; logins 3 to 8.
create function pg_temp.ids(prefix text) returns uuid[] language sql immutable as $$
  select array_agg((prefix || '-0000-4000-8000-00000000000' || n)::uuid order by n) from generate_series(3, 8) n;
$$;
create function pg_temp.hids() returns text[] language sql immutable as $$
  select array['HID-ZQAAAAA4', 'HID-ZQAAAAA5', 'HID-ZQAAAAA6', 'HID-ZQAAAAA7', 'HID-ZQAAAAA8', 'HID-ZQAAAAA9'];
$$;
-- What 0217 wrote: the rows at its fixed ids, its members and its audit rows.
create function pg_temp.made() returns text language sql as $$
  select (select count(*) from auth.accounts where id = any (pg_temp.ids('c0a00008')))
       + (select count(*) from identity.patients where id = any (pg_temp.ids('c0a00009')))
       + (select count(*) from identity.patient_identifiers where id = any (pg_temp.ids('c0a0000a')))
       + (select count(*) from identity.patient_assurance_states where patient_id = any (pg_temp.ids('c0a00009')))
       + (select count(*) from identity.sealed_qa_members
           where member_id = any (pg_temp.ids('c0a00008') || pg_temp.ids('c0a00009')))
       || ' rows, ' || (select count(*) from audit.events where correlation_id = 'qa-patient-logins') || ' audit rows';
$$;
-- A statement's outcome.
create function pg_temp.try(statement text) returns text language plpgsql as $$
begin
  execute statement;
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;

-- 1. Busy refusals.
\if :qp_dblink_usable
select pg_temp.expect('1a this transaction holds no strong table lock yet', '0',
  (select count(*)::text from pg_locks held
    where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
      and held.mode in ('ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock')));
select public.dblink_connect('qp_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_exec('qp_blocker', 'begin') as began \gset
select public.dblink_exec('qp_blocker', 'lock table identity.staff_invitations in row exclusive mode') as blocked \gset
select pg_temp.made() as made_before_busy \gset
select clock_timestamp() as busy_started \gset
:run0217
select pg_temp.expect('1b identity.staff_invitations written by another session: 0217 tries for about 5 seconds, then refuses as the runner retries',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || case when clock_timestamp() - :'busy_started'::timestamptz >= interval '4.5 seconds' then 'waited'
          else 'did not wait' end
  || ' | ' || pg_temp.made());
savepoint holding;
lock table ehr.catalog_versions in share mode;
select clock_timestamp() as busy_started \gset
:run0217
select pg_temp.made() as made_holding,
       (clock_timestamp() - :'busy_started'::timestamptz < interval '1 second')::text as at_once \gset
rollback to savepoint holding;
select pg_temp.expect('1c the same while this transaction holds an earlier file''s SHARE lock: refuses at once',
  'busy refusal: so it does not wait | true | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'at_once' || ' | ' || :'made_holding');
savepoint holding;
lock table ehr.catalog_versions in access exclusive mode;
select clock_timestamp() as busy_started \gset
:run0217
select pg_temp.made() as made_holding,
       (clock_timestamp() - :'busy_started'::timestamptz < interval '1 second')::text as at_once \gset
rollback to savepoint holding;
select pg_temp.expect('1d the same while this transaction holds an earlier file''s ACCESS EXCLUSIVE lock: refuses at once',
  'busy refusal: so it does not wait | true | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'at_once' || ' | ' || :'made_holding');
select public.dblink_exec('qp_blocker', 'rollback') as ended \gset
select public.dblink_exec('qp_blocker', 'begin') as began \gset
select held.locked as held_install from public.dblink('qp_blocker',
  'select pg_advisory_xact_lock(hashtextextended(''hid-sealed-qa-install'', 0))::text') as held(locked text) \gset
savepoint holding;
lock table ehr.catalog_versions in share mode;
:run0217
select pg_temp.made() as made_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1e 0123''s install lock held by another session: refused as busy, nothing applied',
  'busy refusal: so it does not wait | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'made_holding');
select public.dblink_exec('qp_blocker', 'rollback') as ended \gset
select public.dblink_exec('qp_blocker', 'begin') as began \gset
select public.dblink_exec('qp_blocker', 'lock table identity.sealed_demo_members in access exclusive mode') as blocked \gset
savepoint holding;
lock table ehr.catalog_versions in share mode;
:run0217
select pg_temp.made() as made_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1f identity.sealed_demo_members held ACCESS EXCLUSIVE by another session (0217 reads it): refused as busy',
  'busy refusal: so it does not wait | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'made_holding');
select public.dblink_exec('qp_blocker', 'rollback') as ended \gset
-- identity.facilities, which 0217 only reads (the test for the QA tenant): its lock is one of the NOWAIT attempt's too,
-- so 0217 refuses as busy rather than waiting (the runner's lock_timeout stands in here, at 2 seconds, for a read that
-- would wait).
select public.dblink_exec('qp_blocker', 'begin') as began \gset
select public.dblink_exec('qp_blocker', 'lock table identity.facilities in access exclusive mode') as blocked \gset
savepoint holding;
set local lock_timeout = '2s';
lock table ehr.catalog_versions in share mode;
:run0217
select pg_temp.made() as made_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1f2 identity.facilities held ACCESS EXCLUSIVE by another session (0217 reads it): refused as busy, not waited for',
  'busy refusal: so it does not wait | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'made_holding');
select public.dblink_exec('qp_blocker', 'rollback') as ended \gset
select public.dblink_exec('qp_blocker', 'begin') as began \gset
select public.dblink_exec('qp_blocker', 'lock table identity.staff_facility_memberships, auth.account_roles, '
  || 'identity.organizations, identity.consent_grants, identity.patient_nin_links, identity.registration_cases '
  || 'in access exclusive mode') as blocked \gset
savepoint holding;
select clock_timestamp() as busy_started \gset
:run0217
select pg_temp.made() as made_holding,
       (clock_timestamp() - :'busy_started'::timestamptz < interval '1 second')::text as at_once \gset
rollback to savepoint holding;
select pg_temp.expect('1g tables 0217 neither writes nor reads, held ACCESS EXCLUSIVE by another session: 0217 runs at once',
  'applied | true | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'at_once' || ' | ' || :'made_holding');
select public.dblink_exec('qp_blocker', 'rollback') as ended \gset
select public.dblink_disconnect('qp_blocker') as disconnected \gset
\else
\echo 'qa patient logins suite: run without superuser or dblink, so 1 (the busy refusals) is skipped'
\endif

create temporary sequence qp_passed;
grant usage on sequence pg_temp.qp_passed to public;
select setval('pg_temp.qp_passed', coalesce(nullif(current_setting('qp.passed', true), ''), '0')::bigint + 1, false)
  as counted \gset

-- The locks 0217 declares, at their strongest mode.
create function pg_temp.lock_rank(mode text) returns integer language sql immutable as $$
  select array_position(array['AccessShareLock', 'RowShareLock', 'RowExclusiveLock', 'ShareUpdateExclusiveLock',
    'ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock'], mode);
$$;
create temporary table declared_locks (table_name text primary key, mode text not null) on commit drop;
insert into declared_locks values
  ('audit.events', 'RowExclusiveLock'), ('auth.accounts', 'RowExclusiveLock'),
  ('identity.facilities', 'AccessShareLock'), ('identity.organization_applications', 'ShareLock'),
  ('identity.patient_assurance_states', 'RowExclusiveLock'), ('identity.patient_identifiers', 'RowExclusiveLock'),
  ('identity.patients', 'RowExclusiveLock'), ('identity.sealed_demo_members', 'AccessShareLock'),
  ('identity.sealed_qa_members', 'RowExclusiveLock'), ('identity.staff', 'ShareLock'),
  ('identity.staff_invitations', 'ShareLock');
create temporary table locks_before (relation oid, mode text) on commit drop;
create temporary table locks_after (relation oid, mode text) on commit drop;
create function pg_temp.record_locks(target text) returns void language plpgsql as $$
begin
  execute format('delete from %I', target);
  execute format('insert into %I select lock_row.relation, lock_row.mode from pg_locks lock_row
                   where lock_row.pid = pg_backend_pid() and lock_row.granted and lock_row.locktype = ''relation''',
                 target);
end
$$;
-- Each table whose lock 0217 added or strengthened, at its strongest mode.
create function pg_temp.added_locks() returns table (table_name text, mode text) language sql as $$
  select namespace.nspname || '.' || class.relname,
         (array_agg(locks_after.mode order by pg_temp.lock_rank(locks_after.mode) desc))[1]
    from locks_after
    join pg_class class on class.oid = locks_after.relation and class.relkind in ('r', 'p')
    join pg_namespace namespace on namespace.oid = class.relnamespace
   where namespace.nspname not in ('pg_catalog', 'information_schema') and namespace.nspname not like 'pg_temp%'
     and not exists (select 1 from locks_before
                      where locks_before.relation = locks_after.relation
                        and pg_temp.lock_rank(locks_before.mode) >= pg_temp.lock_rank(locks_after.mode))
   group by namespace.nspname, class.relname;
$$;
-- Whether this transaction holds 0123's install lock (a bigint key: the high half in classid, the low in objid).
create function pg_temp.install_lock_held() returns text language sql as $$
  select case when exists (
    select 1 from pg_locks held
     where held.pid = pg_backend_pid() and held.locktype = 'advisory' and held.granted and held.objsubid = 1
       and held.classid::bigint = (hashtextextended('hid-sealed-qa-install', 0) >> 32) & 4294967295
       and held.objid::bigint = hashtextextended('hid-sealed-qa-install', 0) & 4294967295)
    then 'install lock held' else 'install lock not held' end;
$$;

-- 2. Without the QA tenant.
select pg_temp.expect('2a no QA tenant here', 'false',
  identity.sealed_qa_facility('c0a00002-0000-4000-8000-000000000001')::text);
select pg_temp.expect('2b the migration wrote nothing (no fixed id, no member, no audit row)', '0 rows, 0 audit rows',
  pg_temp.made());
savepoint s2;
select pg_temp.record_locks('locks_before');
:run0217
select pg_temp.record_locks('locks_after');
select pg_temp.expect('2c run again: nothing written, the locks exactly the declared ones, the install lock held',
  'applied | 0 rows, 0 audit rows | ' || (select string_agg(table_name || ' ' || mode, ', ' order by table_name)
                                            from declared_locks) || ' | install lock held',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made() || ' | '
  || (select string_agg(table_name || ' ' || mode, ', ' order by table_name) from pg_temp.added_locks()) || ' | '
  || pg_temp.install_lock_held());
rollback to savepoint s2;
-- QA Hospital's organisation and facility rows without the QA tenant (no member row): the tenant is not installed,
-- so nothing is written.
insert into identity.organizations (id, name, slug)
values ('c0a00001-0000-4000-8000-000000000001', 'QA Hospital', 'qa4-suite-unsealed-qa-hospital');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
values ('c0a00002-0000-4000-8000-000000000001', 'c0a00001-0000-4000-8000-000000000001', 'QA Hospital',
  'QA4-SUITE-UNSEALED', 'Africa/Lagos', true, 'verified');
:run0217
select pg_temp.expect('2d QA Hospital''s rows present but not sealed: not the QA tenant, nothing written',
  'applied | false | 0 rows, 0 audit rows',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || identity.sealed_qa_facility('c0a00002-0000-4000-8000-000000000001')::text || ' | ' || pg_temp.made());
rollback to savepoint s2;

-- 3. With the QA tenant. Fixtures first (fictional): a real organisation, facility and front desk (an account, staff
-- record, membership and receptionist role), a real patient with a Health ID, and a platform administrator.
insert into identity.organizations (id, name, slug) values
  ('e2170001-0000-4000-8000-000000000001', 'Real Test Organization', 'real-test-organization-0217');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('e2170002-0000-4000-8000-000000000001', 'e2170001-0000-4000-8000-000000000001', 'Real Test Clinic',
   'REAL-TEST-0217', 'Africa/Lagos', true, 'verified');
insert into auth.accounts (id, subject, email, display_name, status) values
  ('e2170003-0000-4000-8000-000000000001', 'staff:e2170003-0000-4000-8000-000000000001', 'desk@example.invalid',
   'Real Desk', 'active'),
  ('e2170003-0000-4000-8000-000000000009', 'synthetic:qa4-suite:platform', 'platform@example.invalid',
   'Platform Admin', 'active');
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active) values
  ('e2170004-0000-4000-8000-000000000001', 'e2170003-0000-4000-8000-000000000001', 'Real Desk',
   'desk@example.invalid', 'verified', 'receptionist', true);
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active) values
  ('e2170005-0000-4000-8000-000000000001', 'e2170004-0000-4000-8000-000000000001', 'e2170003-0000-4000-8000-000000000001',
   'e2170001-0000-4000-8000-000000000001', 'e2170002-0000-4000-8000-000000000001', 'receptionist', 'receptionist',
   true, true);
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason) values
  ('e2170005-0000-4000-8000-000000000001', 'e2170003-0000-4000-8000-000000000001', 'receptionist', 'facility',
   'e2170005-0000-4000-8000-000000000001', 'e2170002-0000-4000-8000-000000000001', 'QA patient logins suite desk'),
  ('e2170005-0000-4000-8000-000000000009', 'e2170003-0000-4000-8000-000000000009', 'platform_super_admin', 'platform',
   null, null, 'QA patient logins suite platform administrator');
insert into identity.patients (id, hid_code, first_name, last_name, full_name, gender, dob, status) values
  ('e2170009-0000-4000-8000-000000000001', 'HID-E2RLQ7', 'Rafa', 'Realpatient', 'Rafa Realpatient', 'male',
   '1980-02-02', 'active');
insert into identity.patient_identifiers (id, patient_id, identifier_type, public_value, verified) values
  ('e217000a-0000-4000-8000-000000000001', 'e2170009-0000-4000-8000-000000000001', 'hid_code', 'HID-E2RLQ7', true);
select identity.sealed_qa_install() is not null as installed \gset
select pg_temp.expect('3a QA Hospital is a QA facility now, with patient1@ and patient2@', 'true 2',
  identity.sealed_qa_facility('c0a00002-0000-4000-8000-000000000001')::text || ' '
  || (select count(*) from identity.patients where identity.sealed_qa_patient(id))::text);
-- The QA tenant's rows that are not 0217's (to show nothing else of it changes).
create function pg_temp.tenant_print() returns text language sql as $$
  select md5(coalesce((select string_agg(to_jsonb(account)::text, ',' order by account.id) from auth.accounts account
                        where identity.sealed_qa_account(account.id)
                          and account.id <> all (pg_temp.ids('c0a00008'))), '')
      || '|' || coalesce((select string_agg(to_jsonb(patient)::text, ',' order by patient.id) from identity.patients patient
                           where identity.sealed_qa_patient(patient.id)
                             and patient.id <> all (pg_temp.ids('c0a00009'))), '')
      || '|' || coalesce((select string_agg(to_jsonb(identifier)::text, ',' order by identifier.id)
                            from identity.patient_identifiers identifier
                           where identity.sealed_qa_patient(identifier.patient_id)
                             and identifier.id <> all (pg_temp.ids('c0a0000a'))), '')
      || '|' || coalesce((select string_agg(to_jsonb(membership)::text, ',' order by membership.id)
                            from identity.staff_facility_memberships membership
                           where identity.sealed_qa_account(membership.account_id)), '')
      || '|' || coalesce((select string_agg(to_jsonb(assignment)::text, ',' order by assignment.id)
                            from auth.account_roles assignment
                           where identity.sealed_qa_account(assignment.account_id)), '')
      || '|' || coalesce((select string_agg(to_jsonb(grant_row)::text, ',' order by grant_row.id)
                            from identity.consent_grants grant_row
                           where identity.sealed_qa_patient(grant_row.patient_id)), '')
      || '|' || coalesce((select string_agg(member.member_kind || ' ' || member.member_id, ','
                                            order by member.member_kind, member.member_id)
                            from identity.sealed_qa_members member
                           where member.member_id <> all (pg_temp.ids('c0a00008') || pg_temp.ids('c0a00009'))), ''));
$$;
-- Every row of the five tables 0217 writes that is not QA's, and every audit row but 0217's.
create function pg_temp.real_print() returns text language sql as $$
  select md5(coalesce((select string_agg(to_jsonb(account)::text, ',' order by account.id) from auth.accounts account
                        where not identity.sealed_qa_account(account.id)), '')
      || '|' || coalesce((select string_agg(to_jsonb(patient)::text, ',' order by patient.id) from identity.patients patient
                           where not identity.sealed_qa_patient(patient.id)), '')
      || '|' || coalesce((select string_agg(to_jsonb(identifier)::text, ',' order by identifier.id)
                            from identity.patient_identifiers identifier
                           where not identity.sealed_qa_patient(identifier.patient_id)), '')
      || '|' || coalesce((select string_agg(to_jsonb(assurance)::text, ',' order by assurance.patient_id)
                            from identity.patient_assurance_states assurance
                           where not identity.sealed_qa_patient(assurance.patient_id)), '')
      || '|' || coalesce((select string_agg(to_jsonb(event_row)::text, ',' order by event_row.sequence_id)
                            from audit.events event_row where event_row.correlation_id <> 'qa-patient-logins'), ''));
$$;
select pg_temp.tenant_print() as tenant_before, pg_temp.real_print() as real_before \gset
select count(*) as qa_members_before from identity.sealed_qa_members \gset
savepoint before_0217;
select pg_temp.record_locks('locks_before');
:run0217
select pg_temp.record_locks('locks_after');
select pg_temp.expect('3b 0217 applies with the QA tenant: 36 rows (12 of them members), 6 audit rows',
  'applied | 36 rows, 6 audit rows', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
select pg_temp.expect('3c every lock it added is a declared one, at most at the declared mode; the install lock held',
  ' | install lock held',
  coalesce((select string_agg(added.table_name || ' ' || added.mode, ', ' order by added.table_name)
              from pg_temp.added_locks() added
              left join declared_locks declared on declared.table_name = added.table_name
             where declared.table_name is null or pg_temp.lock_rank(added.mode) > pg_temp.lock_rank(declared.mode)), '')
  || ' | ' || pg_temp.install_lock_held());
select pg_temp.expect('3d the six accounts: QA accounts, subject patient:<id>, pending_reset, no password, the email verified',
  (select string_agg(format('patient%s@healthidentitydirectory.com:QA Patient %s:patient:c0a00008-0000-4000-8000-00000000000%s:'
                            || 'pending_reset:true:true:true:hid-sealed-qa:1', n, name, n), ' ' order by n)
     from unnest(array[3, 4, 5, 6, 7, 8], array['Three', 'Four', 'Five', 'Six', 'Seven', 'Eight']) login(n, name)),
  (select string_agg(concat_ws(':', account.email, account.display_name, account.subject, account.status,
            (account.password_hash is null and account.password_algorithm is null and account.password_changed_at is null)::text,
            (account.email_verified_at is not null)::text, identity.sealed_qa_account(account.id)::text,
            account.source_system, account.token_version::text), ' ' order by account.id)
     from auth.accounts account where account.id = any (pg_temp.ids('c0a00008'))));
select pg_temp.expect('3e the six patients: QA patients, linked to their accounts, their names, Health IDs, genders and dates of birth; no phone, email, NIN or contact',
  'HID-ZQAAAAA4:QA:Patient Three:QA Patient Three:female:1985-01-20:active:true:true:hid-sealed-qa:true '
  || 'HID-ZQAAAAA5:QA:Patient Four:QA Patient Four:male:1970-06-05:active:true:true:hid-sealed-qa:true '
  || 'HID-ZQAAAAA6:QA:Patient Five:QA Patient Five:female:2001-11-30:active:true:true:hid-sealed-qa:true '
  || 'HID-ZQAAAAA7:QA:Patient Six:QA Patient Six:male:1962-03-08:active:true:true:hid-sealed-qa:true '
  || 'HID-ZQAAAAA8:QA:Patient Seven:QA Patient Seven:female:1995-07-19:active:true:true:hid-sealed-qa:true '
  || 'HID-ZQAAAAA9:QA:Patient Eight:QA Patient Eight:male:1958-12-01:active:true:true:hid-sealed-qa:true',
  (select string_agg(concat_ws(':', patient.hid_code, patient.first_name, patient.last_name, patient.full_name,
            patient.gender, patient.dob::text, patient.status, identity.sealed_qa_patient(patient.id)::text,
            (patient.account_id = (pg_temp.ids('c0a00008'))[array_position(pg_temp.ids('c0a00009'), patient.id)])::text,
            patient.source_system,
            (num_nonnulls(patient.phone_e164_ciphertext, patient.phone_lookup_hmac, patient.email_ciphertext,
               patient.email_lookup_hmac, patient.nin_hash, patient.nin_ciphertext, patient.nin_last4,
               patient.emergency_contact_ciphertext, patient.country, patient.state) = 0)::text), ' ' order by patient.id)
     from identity.patients patient where patient.id = any (pg_temp.ids('c0a00009'))));
select pg_temp.expect('3f one verified Health ID identifier and one CONTACT_VERIFIED assurance row each, nothing more',
  '6 6 6 6',
  (select count(*) from identity.patient_identifiers identifier
    where identifier.id = any (pg_temp.ids('c0a0000a')) and identifier.identifier_type = 'hid_code' and identifier.verified
      and identifier.public_value = (pg_temp.hids())[array_position(pg_temp.ids('c0a0000a'), identifier.id)]
      and identifier.patient_id = (pg_temp.ids('c0a00009'))[array_position(pg_temp.ids('c0a0000a'), identifier.id)]
      and identifier.source_system = 'hid-sealed-qa' and identifier.revoked_at is null)::text || ' '
  || (select count(*) from identity.patient_identifiers where patient_id = any (pg_temp.ids('c0a00009')))::text || ' '
  || (select count(*) from identity.patient_assurance_states assurance
       where assurance.patient_id = any (pg_temp.ids('c0a00009')) and assurance.state = 'CONTACT_VERIFIED'
         and assurance.account_id = (pg_temp.ids('c0a00008'))[array_position(pg_temp.ids('c0a00009'), assurance.patient_id)]
         and assurance.contact_verified_at is not null and assurance.nin_verified_at is null
         and assurance.source_system = 'hid-sealed-qa')::text || ' '
  || (select count(*) from identity.patient_assurance_states
       where account_id = any (pg_temp.ids('c0a00008')))::text);
select pg_temp.expect('3g no membership, role, share, consent grant, staff record or emergency contact for any of them',
  '0 0 0 0 0 0',
  (select count(*) from identity.staff_facility_memberships where account_id = any (pg_temp.ids('c0a00008')))::text || ' '
  || (select count(*) from auth.account_roles where account_id = any (pg_temp.ids('c0a00008')))::text || ' '
  || (select count(*) from identity.patient_consent_shares where patient_id = any (pg_temp.ids('c0a00009')))::text || ' '
  || (select count(*) from identity.consent_grants where patient_id = any (pg_temp.ids('c0a00009')))::text || ' '
  || (select count(*) from identity.staff where account_id = any (pg_temp.ids('c0a00008'))
                                          or lower(email) like 'patient_@healthidentitydirectory.com')::text || ' '
  || (select count(*) from identity.patient_emergency_contacts where patient_id = any (pg_temp.ids('c0a00009')))::text);
select pg_temp.expect('3h the six audit rows: the system actor, the patient only, no address, name or Health ID',
  (select string_agg(format('%s:{"decision": "QA item 4 (5 December 2026)", "patientId": "%s"}', id, id), ' ' order by id)
     from unnest(pg_temp.ids('c0a00009')) id),
  (select string_agg(event_row.resource_id || ':' || event_row.details::text, ' ' order by event_row.resource_id)
     from audit.events event_row
    where event_row.correlation_id = 'qa-patient-logins' and event_row.actor_type = 'system'
      and event_row.action = 'identity.sealed-qa.patient-login-add' and event_row.outcome = 'success'
      and event_row.resource_type = 'patient' and event_row.patient_id::text = event_row.resource_id
      and event_row.facility_id is null and event_row.organization_id is null
      and event_row.actor_account_id is null and event_row.actor_membership_id is null
      and event_row.actor_subject is null and event_row.provenance = 'migration'
      and event_row.purpose_of_use = 'healthcare-operations' and event_row.source_system = 'hid-sealed-qa'
      and event_row.reason not like '%@%' and event_row.details::text !~ '(@|HID-|Patient )'));
select pg_temp.expect('3i nothing else of the QA tenant changed; 12 QA members more; 0123''s install called again adds nothing',
  :'tenant_before' || ' ' || (:qa_members_before + 12)::text || ' 0',
  pg_temp.tenant_print() || ' ' || (select count(*) from identity.sealed_qa_members)::text || ' '
  || (identity.sealed_qa_install()->>'inserted'));
-- The seal (0123, unchanged) holds for them.
select pg_temp.expect('3j no membership at a real facility, no platform role, no grant to a real facility''s member',
  '42501 SEALED_QA_MEMBERSHIP_REFUSED|42501 SEALED_QA_PLATFORM_ROLE_REFUSED|42501 SEALED_QA_BOUNDARY',
  pg_temp.try($s$insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id,
      facility_id, membership_role, app_role, is_primary, active)
    values (gen_random_uuid(), 'e2170004-0000-4000-8000-000000000001', 'c0a00008-0000-4000-8000-000000000003',
      'e2170001-0000-4000-8000-000000000001', 'e2170002-0000-4000-8000-000000000001', 'receptionist', 'receptionist',
      false, true)$s$)
  || '|' || pg_temp.try($s$insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason)
    values (gen_random_uuid(), 'c0a00008-0000-4000-8000-000000000004', 'support', 'platform', 'QA patient logins suite probe')$s$)
  || '|' || pg_temp.try($s$insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id,
      facility_id, scope, status, reason, starts_at, expires_at, break_glass, purpose_of_use)
    values (gen_random_uuid(), 'c0a00009-0000-4000-8000-000000000005', 'e2170004-0000-4000-8000-000000000001',
      'e2170003-0000-4000-8000-000000000001', 'e2170005-0000-4000-8000-000000000001',
      'e2170002-0000-4000-8000-000000000001', 'read_records', 'active', 'Owner SQL across the boundary',
      clock_timestamp(), clock_timestamp() + interval '1 day', false, 'direct-care')$s$));
-- The reads, in a desk's context: the six patients' rows, their Health ID identifiers, and every patient row the desk
-- reads. As Identity's runtime role when the suite may take it (the policies apply); otherwise, as the owner, through
-- the select policies' own expressions (an identifier is read when its patient is, as its policy says).
create function pg_temp.as_desk(subject text, membership uuid, facility uuid) returns void language sql as $$
  select set_config('app.actor_subject', subject, true), set_config('app.membership_id', membership::text, true),
         set_config('app.facility_id', facility::text, true),
         set_config('app.correlation_id', 'qa-patient-logins-suite-' || substr(md5(random()::text), 1, 8), true),
         set_config('app.purpose_of_use', 'healthcare-operations', true), set_config('app.patient_id', '', true),
         set_config('app.session_id', '', true), set_config('app.account_id', '', true);
$$;
create function pg_temp.reads() returns text language plpgsql as $$
declare
  policy text;
  six_patients bigint;
  six_identifiers bigint;
  every_patient bigint;
begin
  if current_user = 'hid_identity_api_runtime' then
    select count(*) into six_patients from identity.patients where id = any (pg_temp.ids('c0a00009'));
    select count(*) into six_identifiers from identity.patient_identifiers
     where identifier_type = 'hid_code' and upper(public_value) = any (pg_temp.hids());
    select count(*) into every_patient from identity.patients;
  else
    select string_agg('(' || pg_get_expr(policy_row.polqual, policy_row.polrelid) || ')', ' or ') into policy
      from pg_policy policy_row
     where policy_row.polrelid = 'identity.patients'::regclass and policy_row.polcmd in ('r', '*')
       and policy_row.polpermissive;
    execute format('select count(*) from identity.patients where id = any ($1) and (%s)', policy)
      into six_patients using pg_temp.ids('c0a00009');
    execute format('select count(*) from identity.patient_identifiers identifier where identifier.identifier_type = '
      || '''hid_code'' and upper(identifier.public_value) = any ($1) and exists (select 1 from identity.patients '
      || 'where id = identifier.patient_id and (%s))', policy)
      into six_identifiers using pg_temp.hids();
    execute format('select count(*) from identity.patients where (%s)', policy) into every_patient;
  end if;
  return six_patients || '|' || six_identifiers || '|' || every_patient;
end
$$;
grant execute on function pg_temp.as_desk(text, uuid, uuid), pg_temp.reads(), pg_temp.ids(text), pg_temp.hids()
  to public;
savepoint reads;
-- The QA clinician (ehr@, whose doctor role holds identity.registration.write) has set a password: active.
update auth.accounts set status = 'active' where id = 'c0a00003-0000-4000-8000-000000000001';
select pg_temp.as_desk('sealed-qa:c0a00003-0000-4000-8000-000000000001', 'c0a00005-0000-4000-8000-000000000011',
  'c0a00002-0000-4000-8000-000000000001');
\if :qp_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.reads() as qa_desk_reads \gset
reset role;
select pg_temp.as_desk('staff:e2170003-0000-4000-8000-000000000001', 'e2170005-0000-4000-8000-000000000001',
  'e2170002-0000-4000-8000-000000000001');
\if :qp_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.reads() as real_desk_reads \gset
reset role;
rollback to savepoint reads;
select pg_temp.expect('3k a QA Hospital desk reads the six and their Health IDs, and only the eight QA patients',
  '6|6|8', :'qa_desk_reads');
select pg_temp.expect('3l a real desk reads none of the six, by row or by Health ID, and only the real patient',
  '0|0|1', :'real_desk_reads');

-- 4. A second run.
select pg_temp.made() as made_once, pg_temp.tenant_print() as tenant_once, pg_temp.real_print() as real_once \gset
:run0217
select pg_temp.expect('4a a second run: "0217: already applied", nothing changed',
  '55000 0217: already applied | ' || :'made_once' || ' | ' || :'tenant_once' || ' | ' || :'real_once',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made() || ' | '
  || pg_temp.tenant_print() || ' | ' || pg_temp.real_print());
rollback to savepoint before_0217;
select pg_temp.expect('4b back before 0217, with the QA tenant', '0 rows, 0 audit rows', pg_temp.made());

-- 5. Refusals, with the QA tenant: an address held, a fixed id held, a Health ID held; the preconditions.
create function pg_temp.invite(address text, expires timestamptz) returns void language sql as $$
  insert into identity.staff_invitations (id, organization_id, facility_id, invited_by_account_id,
    invited_by_membership_id, invitee_name, invitee_email, role_code, licence_body, licence_number, attestation_version,
    attested_at, link_token_hmac, email_code_hmac, key_version, last_sent_at, last_send_id, expires_at, idempotency_key,
    request_sha256, correlation_id)
  values (gen_random_uuid(), 'e2170001-0000-4000-8000-000000000001', 'e2170002-0000-4000-8000-000000000001',
    'e2170003-0000-4000-8000-000000000001', 'e2170005-0000-4000-8000-000000000001', 'Invited Person', address,
    'receptionist', null, null, 'facility-staff-attestation-v1', clock_timestamp() - interval '1 hour', repeat('1', 64),
    repeat('2', 64), 'v1', clock_timestamp() - interval '1 hour', gen_random_uuid(), expires, 'qa4-suite-invite',
    repeat('c', 64), 'qa4-suite-invite');
$$;
savepoint taken;
\set taken_case 'select pg_temp.expect(:''case_name'', :''expected'' || '' | 0 rows, 0 audit rows'', pg_temp.answer(:''LAST_ERROR_SQLSTATE'', :''LAST_ERROR_MESSAGE'') || '' | '' || pg_temp.made()); rollback to savepoint taken;'
\set free_case 'select pg_temp.expect(:''case_name'', ''applied | 36 rows, 6 audit rows'', pg_temp.answer(:''LAST_ERROR_SQLSTATE'', :''LAST_ERROR_MESSAGE'') || '' | '' || pg_temp.made()); rollback to savepoint taken;'

\set expected '55000 0217: SEALED_QA_ADDRESS_TAKEN'
insert into auth.accounts (id, subject, email, display_name, status) values
  ('e2170003-0000-4000-8000-000000000002', 'patient:e2170003-0000-4000-8000-000000000002',
   'Patient3@HealthIdentityDirectory.com', 'Someone Else', 'active');
:run0217
\set case_name '5a patient3@ held by another account, in another case'
:taken_case
insert into auth.accounts (id, subject, email, display_name, status) values
  ('e2170003-0000-4000-8000-000000000002', 'patient:e2170003-0000-4000-8000-000000000002',
   'patient8@healthidentitydirectory.com', 'Someone Else', 'locked');
:run0217
\set case_name '5b patient8@ held by a locked account'
:taken_case
insert into auth.accounts (id, subject, email, display_name, status) values
  ('e2170003-0000-4000-8000-000000000002', 'staff:e2170003-0000-4000-8000-000000000002', 'other@example.invalid',
   'Someone Else', 'active');
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active) values
  ('e2170004-0000-4000-8000-000000000002', 'e2170003-0000-4000-8000-000000000002', 'Someone Else',
   'patient5@healthidentitydirectory.com', 'verified', 'nurse', true);
:run0217
\set case_name '5c patient5@ held by a staff record'
:taken_case
insert into auth.accounts (id, subject, email, display_name, status) values
  ('e2170003-0000-4000-8000-000000000002', 'staff:e2170003-0000-4000-8000-000000000002', 'other@example.invalid',
   'Someone Else', 'active');
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active) values
  ('e2170004-0000-4000-8000-000000000002', 'e2170003-0000-4000-8000-000000000002', 'Someone Else',
   'Patient5@HealthIdentityDirectory.com', 'verified', 'nurse', true);
:run0217
\set case_name '5c2 patient5@ held by a staff record, in another case'
:taken_case
insert into identity.organization_applications (id, product_code, organization_name, organization_type,
  cac_registration_number, administrator_name, administrator_email, status)
values ('e2170007-0000-4000-8000-000000000001', 'ehr', 'Applicant Clinic Ltd', 'hospital', 'RC2170001', 'Applicant Admin',
  'patient4@healthidentitydirectory.com', 'pending_verification');
:run0217
\set case_name '5d patient4@ the first administrator of an open organization application'
:taken_case
select pg_temp.invite('patient6@healthidentitydirectory.com', clock_timestamp() + interval '2 days');
:run0217
\set case_name '5e patient6@ invited by a pending staff invitation'
:taken_case
insert into auth.accounts (id, subject, email, display_name, status) values
  ('e2170003-0000-4000-8000-000000000002', 'patient:e2170003-0000-4000-8000-000000000002',
   'patient3@healthidentitydirectory.com', 'Someone Deleted', 'deleted');
:run0217
\set case_name '5f a deleted account does not hold the address'
:free_case
insert into identity.organization_applications (id, product_code, organization_name, organization_type,
  cac_registration_number, administrator_name, administrator_email, status, reviewed_at, review_reason,
  reviewed_by_account_id)
values ('e2170007-0000-4000-8000-000000000001', 'ehr', 'Applicant Clinic Ltd', 'hospital', 'RC2170001', 'Applicant Admin',
  'patient4@healthidentitydirectory.com', 'rejected', clock_timestamp(), 'Not a real applicant (suite)',
  'e2170003-0000-4000-8000-000000000009');
:run0217
\set case_name '5g a rejected application does not hold it'
:free_case
select pg_temp.invite('patient6@healthidentitydirectory.com', clock_timestamp() - interval '1 minute');
:run0217
\set case_name '5h an expired pending invitation does not hold it'
:free_case

\set expected '55000 0217: SEALED_QA_ID_TAKEN'
insert into auth.accounts (id, subject, email, display_name, status) values
  ('c0a00008-0000-4000-8000-000000000005', 'staff:c0a00008-0000-4000-8000-000000000005', 'someone@example.invalid',
   'Not QA Patient Five', 'active');
:run0217
select pg_temp.expect('5i a fixed account id held by a real account: refused, nothing written',
  :'expected' || ' | 1 rows, 0 audit rows',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint taken;
insert into identity.patients (id, hid_code, first_name, last_name, full_name, gender, dob, status) values
  ('c0a00009-0000-4000-8000-000000000007', 'HID-E2RLQ8', 'Sade', 'Realpatient', 'Sade Realpatient', 'female',
   '1981-03-03', 'active');
:run0217
select pg_temp.expect('5j a fixed patient id held by a real patient: refused, nothing written',
  :'expected' || ' | 1 rows, 0 audit rows',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint taken;
insert into identity.patient_identifiers (id, patient_id, identifier_type, public_value, verified) values
  ('c0a0000a-0000-4000-8000-000000000008', 'e2170009-0000-4000-8000-000000000001', 'hid_code', 'HID-E2RLQ9', true);
:run0217
select pg_temp.expect('5k a fixed identifier id held by a real patient''s identifier: refused, nothing written',
  :'expected' || ' | 1 rows, 0 audit rows',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint taken;
insert into identity.sealed_qa_members (member_kind, member_id) values ('patient', 'c0a00009-0000-4000-8000-000000000006');
:run0217
select pg_temp.expect('5l a fixed patient id already a QA member: refused, nothing written',
  :'expected' || ' | 1 rows, 0 audit rows',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint taken;
insert into identity.sealed_qa_members (member_kind, member_id) values ('account', 'c0a00008-0000-4000-8000-000000000004');
:run0217
select pg_temp.expect('5l2 a fixed account id already a QA member: refused, nothing written',
  :'expected' || ' | 1 rows, 0 audit rows',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint taken;
-- One login written by hand exactly as 0217 writes it, without its audit row: not "already applied".
insert into identity.sealed_qa_members (member_kind, member_id) values
  ('account', 'c0a00008-0000-4000-8000-000000000003'), ('patient', 'c0a00009-0000-4000-8000-000000000003');
insert into auth.accounts (id, subject, email, display_name, status, email_verified_at, source_system) values
  ('c0a00008-0000-4000-8000-000000000003', 'patient:c0a00008-0000-4000-8000-000000000003',
   'patient3@healthidentitydirectory.com', 'QA Patient Three', 'pending_reset', clock_timestamp(), 'hid-sealed-qa');
insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, gender, dob, status,
  source_system) values
  ('c0a00009-0000-4000-8000-000000000003', 'c0a00008-0000-4000-8000-000000000003', 'HID-ZQAAAAA4', 'QA',
   'Patient Three', 'QA Patient Three', 'female', '1985-01-20', 'active', 'hid-sealed-qa');
insert into identity.patient_identifiers (id, patient_id, identifier_type, public_value, verified, source_system) values
  ('c0a0000a-0000-4000-8000-000000000003', 'c0a00009-0000-4000-8000-000000000003', 'hid_code', 'HID-ZQAAAAA4', true,
   'hid-sealed-qa');
insert into identity.patient_assurance_states (patient_id, account_id, state, source_system, contact_verified_at) values
  ('c0a00009-0000-4000-8000-000000000003', 'c0a00008-0000-4000-8000-000000000003', 'CONTACT_VERIFIED', 'hid-sealed-qa',
   clock_timestamp());
savepoint one_login;
:run0217
select pg_temp.expect('5m one login of the six written by hand, without its audit row: refused, nothing more written',
  :'expected' || ' | 6 rows, 0 audit rows',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint one_login;
-- The same login with six audit rows of 0217's: still not "already applied".
insert into audit.events (correlation_id, actor_type, action, outcome, provenance, source_system, details)
select 'qa-patient-logins', 'system', 'identity.sealed-qa.patient-login-add', 'success', 'migration', 'hid-sealed-qa',
       '{}'
  from generate_series(1, 6);
:run0217
select pg_temp.expect('5m2 one login written by hand and six audit rows: refused, not already applied, nothing more written',
  :'expected' || ' | 6 rows, 6 audit rows',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint taken;
-- All six logins exactly as 0217 writes them, without their audit rows (taken away with the audit guard off, in this
-- transaction only): not "already applied".
:run0217
alter table audit.events disable trigger audit_events_no_mutation;
delete from audit.events where correlation_id = 'qa-patient-logins';
alter table audit.events enable trigger audit_events_no_mutation;
select pg_temp.made() as six_without_audit \gset
:run0217
select pg_temp.expect('5m3 all six logins as written, without their audit rows: refused, not already applied, nothing more written',
  '36 rows, 0 audit rows | ' || :'expected' || ' | 36 rows, 0 audit rows',
  :'six_without_audit' || ' | ' || pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || pg_temp.made());
rollback to savepoint taken;

\set expected '55000 0217: SEALED_QA_KEY_TAKEN'
insert into identity.patients (id, hid_code, first_name, last_name, full_name, gender, dob, status) values
  ('e2170009-0000-4000-8000-000000000002', 'HID-ZQAAAAA6', 'Kemi', 'Realpatient', 'Kemi Realpatient', 'female',
   '1982-04-04', 'active');
:run0217
\set case_name '5n HID-ZQAAAAA6 held by a real patient'
:taken_case
insert into identity.patient_identifiers (id, patient_id, identifier_type, public_value, verified) values
  ('e217000a-0000-4000-8000-000000000002', 'e2170009-0000-4000-8000-000000000001', 'hid_code', 'hid-zqaaaaa9', true);
:run0217
\set case_name '5o HID-ZQAAAAA9 held by another patient''s Health ID identifier, in lower case'
:taken_case

-- The preconditions.
alter table identity.sealed_qa_members rename to sealed_qa_members_elsewhere;
:run0217
select pg_temp.expect('5p 0123''s members table missing: refused',
  '55000 0217: 0123 (the sealed QA tenant) must be applied first',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint taken;
create or replace function identity.sealed_qa_patient(requested_patient_id uuid)
returns boolean language sql stable security definer set search_path = pg_catalog, pg_temp as $$ select true $$;
:run0217
\set expected '55000 0217: these functions differ from 0123''s or are missing: identity.sealed_qa_patient(uuid); nothing applied'
\set case_name '5q identity.sealed_qa_patient replaced: refused'
:taken_case
do $$
begin
  execute replace(pg_get_functiondef('identity.sealed_qa_install()'::regprocedure), '-- One install at a time.',
                  '-- One install at a time!');
end
$$;
:run0217
\set expected '55000 0217: these functions differ from 0123''s or are missing: identity.sealed_qa_install(); nothing applied'
\set case_name '5r 0123''s install changed by one byte: refused'
:taken_case
create or replace function identity.sealed_qa_recipient(requested_address text)
returns boolean language sql immutable set search_path = pg_catalog, pg_temp as $$ select true $$;
:run0217
\set expected '55000 0217: these functions differ from 0123''s or are missing: identity.sealed_qa_recipient(text); nothing applied'
\set case_name '5s identity.sealed_qa_recipient replaced by one that takes any address: refused'
:taken_case
alter table identity.sealed_qa_members disable trigger sealed_qa_members_not_demo;
:run0217
\set expected '55000 0217: the seal trigger sealed_qa_members_not_demo is missing, disabled or calls another function'
\set case_name '5t the demo-overlap trigger disabled: refused'
:taken_case
alter table identity.patient_assurance_states alter column source_system type varchar(100);
:run0217
\set expected '55000 0217: a column this migration relies on is missing or of another type: identity.patient_assurance_states.source_system text'
\set case_name '5u a column of another type: refused'
:taken_case
alter table identity.patients drop constraint patients_hid_code_check;
alter table identity.patients add constraint patients_hid_code_check check (hid_code ~ '^HID-[A-Z0-9]{6,32}$');
:run0217
\set expected '55000 0217: the Health ID check or a unique index this migration relies on differs: identity.patients patients_hid_code_check; nothing applied'
\set case_name '5v the Health ID check changed: refused'
:taken_case
drop index auth.accounts_email_ci_uq;
:run0217
\set expected '55000 0217: the Health ID check or a unique index this migration relies on differs: auth.accounts_email_ci_uq; nothing applied'
\set case_name '5w the unique index on accounts'' lower(email) dropped: refused'
:taken_case
alter policy sealed_qa_members_owner on identity.sealed_qa_members using (true);
:run0217
\set expected '55000 0217: identity.sealed_qa_members is not as 0123 made it (its columns, keys, row-level security, owner-only policy, triggers or privileges); nothing applied'
\set case_name '5x the members table''s policy widened: refused'
:taken_case
grant select on identity.sealed_qa_members to hid_identity_runtime;
:run0217
\set case_name '5y a runtime role given SELECT on the members table: refused'
:taken_case
\if :qp_superuser
-- Superuser only: another owner, and an applier without the owner's role.
alter table identity.patient_assurance_states owner to hid_migration_admin;
alter function identity.sealed_qa_patient(uuid) owner to hid_migration_admin;
:run0217
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as other_owner_answer, pg_temp.made() as other_owner_made \gset
rollback to savepoint taken;
select pg_temp.expect('5z1 another owner of a written table and of a helper: refused, naming both',
  format('42501 0217: these are not owned by %s, the owner of identity.sealed_qa_members: '
    || 'identity.patient_assurance_states, identity.sealed_qa_patient(uuid) | 0 rows, 0 audit rows',
    (select relowner::regrole::text from pg_class where oid = 'identity.sealed_qa_members'::regclass)),
  :'other_owner_answer' || ' | ' || :'other_owner_made');
create role e217_applier nologin;
grant usage on schema identity, auth, audit to e217_applier;
set local role e217_applier;
:run0217
reset role;
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as no_role_answer, pg_temp.made() as no_role_made \gset
select relowner::regrole::text as members_owner from pg_class where oid = 'identity.sealed_qa_members'::regclass \gset
grant :members_owner to e217_applier with inherit true, set false;
set local role e217_applier;
:run0217
reset role;
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as no_set_answer, pg_temp.made() as no_set_made \gset
rollback to savepoint taken;
select pg_temp.expect('5z2 an applier without the owner''s role: refused in words',
  format('42501 0217: e217_applier must own, or inherit from and be able to SET ROLE to, %s, the owner of '
    || 'identity.sealed_qa_members and 0123''s sealed QA install | 0 rows, 0 audit rows',
    (select relowner::regrole::text from pg_class where oid = 'identity.sealed_qa_members'::regclass)),
  :'no_role_answer' || ' | ' || :'no_role_made');
select pg_temp.expect('5z3 an applier that inherits the owner but may not SET ROLE to it: refused in words',
  format('42501 0217: e217_applier must own, or inherit from and be able to SET ROLE to, %s, the owner of '
    || 'identity.sealed_qa_members and 0123''s sealed QA install | 0 rows, 0 audit rows',
    (select relowner::regrole::text from pg_class where oid = 'identity.sealed_qa_members'::regclass)),
  :'no_set_answer' || ' | ' || :'no_set_made');
\else
\echo 'qa patient logins suite: not a superuser, so 5z1-5z3 (another owner, an applier without the owner''s role) are skipped'
\endif

-- 6. Nothing real changes: the five tables' other rows and every other audit row; the platform overview and, where
-- hid-system #397's admin dashboard counts are applied, its three counts, as a platform administrator (0123's R8 and
-- those counts leave sealed QA patients and accounts out).
create function pg_temp.counts() returns text language plpgsql as $$
declare
  answer text;
  dashboard text;
begin
  select row(overview.*)::text into answer from identity.admin_platform_overview() overview;
  if to_regprocedure('identity.admin_activity_counts(integer)') is not null then
    execute $q$
      select (select md5(string_agg(row(activity.*)::text, ',' order by activity.day))
                from identity.admin_activity_counts(7) activity) || ' '
          || (select md5(coalesce(string_agg(row(failure.*)::text, ',' order by failure.code), ''))
                from identity.admin_message_failures(24) failure) || ' '
          || (select md5(string_agg(row(summary.*)::text, ',')) from identity.admin_activity_summary(7) summary)
    $q$ into dashboard;
    answer := answer || ' ' || coalesce(dashboard, 'unreadable');
  end if;
  return answer;
end
$$;
savepoint s6;
select set_config('app.actor_subject', 'synthetic:qa4-suite:platform', true),
       set_config('app.correlation_id', 'qa-patient-logins-suite-platform', true),
       set_config('app.purpose_of_use', 'healthcare-operations', true),
       set_config('app.facility_id', '', true), set_config('app.membership_id', '', true) \gset
select pg_temp.real_print() as real_before_6, pg_temp.counts() as counts_before_6 \gset
:run0217
select pg_temp.expect('6a 0217 applied; every row of the five tables that is not QA''s, and every audit row but 0217''s, unchanged',
  'applied | 36 rows, 6 audit rows | ' || :'real_before_6',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made() || ' | ' || pg_temp.real_print());
select pg_temp.expect('6b the platform overview and the dashboard''s counts, where applied, answer the same (the six are sealed)',
  :'counts_before_6', pg_temp.counts());
-- The same counts move for a real patient and a real account made today (so 6b would see an unsealed one).
insert into auth.accounts (id, subject, email, display_name, status) values
  ('e2170003-0000-4000-8000-000000000003', 'patient:e2170003-0000-4000-8000-000000000003', 'real6@example.invalid',
   'Real Six', 'active');
insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, gender, dob, status) values
  ('e2170009-0000-4000-8000-000000000003', 'e2170003-0000-4000-8000-000000000003', 'HID-E2RLQA', 'Real', 'Six',
   'Real Six', 'female', '1990-05-05', 'active');
select pg_temp.expect('6c a real patient made now moves the overview''s registered patients (so 6b reads the counts that would move)',
  'moved', case when pg_temp.counts() is distinct from :'counts_before_6' then 'moved' else 'unchanged' end);
rollback to savepoint s6;

-- 7. The callers: no function, privilege or policy changes, and the members table stays the owner's alone.
create function pg_temp.surface() returns text language sql as $$
  select md5(coalesce((select string_agg(proc.oid::regprocedure::text || ' ' || md5(proc.prosrc) || ' '
                                         || coalesce(proc.proacl::text, ''), ',' order by proc.oid::regprocedure::text)
                         from pg_proc proc join pg_namespace namespace on namespace.oid = proc.pronamespace
                        where namespace.nspname not in ('pg_catalog', 'information_schema')
                          and namespace.nspname not like 'pg_temp%' and namespace.nspname not like 'pg_toast%'), '')
      || '|' || coalesce((select string_agg(relation.oid::regclass::text || ' ' || coalesce(relation.relacl::text, ''),
                                            ',' order by relation.oid::regclass::text)
                            from pg_class relation
                           where relation.oid in ('identity.sealed_qa_members'::regclass, 'auth.accounts'::regclass,
                             'identity.patients'::regclass, 'identity.patient_identifiers'::regclass,
                             'identity.patient_assurance_states'::regclass, 'audit.events'::regclass)), '')
      || '|' || coalesce((select string_agg(policy.polrelid::regclass::text || ' ' || policy.polname, ','
                                            order by policy.polrelid::regclass::text, policy.polname)
                            from pg_policy policy), ''));
$$;
savepoint s7;
select pg_temp.surface() as surface_before \gset
select identity.sealed_qa_install() is not null as installed \gset
:run0217
select pg_temp.expect('7a 0217 applied: no function, privilege or policy added or changed',
  'applied | ' || :'surface_before', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || pg_temp.surface());
select pg_temp.expect('7b no runtime role holds any privilege on identity.sealed_qa_members',
  '',
  coalesce((select string_agg(role_row.rolname, ', ' order by role_row.rolname)
              from pg_roles role_row
             where role_row.rolname like 'hid\_%runtime'
               and has_table_privilege(role_row.oid, 'identity.sealed_qa_members',
                                       'SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER')), ''));
rollback to savepoint s7;

do $$
declare
  superuser_run boolean := (select rolsuper from pg_roles where rolname = current_user);
  dblink_run boolean := superuser_run and exists (select 1 from pg_extension where extname = 'dblink');
  wanted integer := 52 + case when dblink_run then 8 else 0 end + case when superuser_run then 3 else 0 end;
begin
  if currval('pg_temp.qp_passed') is distinct from wanted::bigint then
    raise exception 'qa patient logins migration suite failed: % cases ran, % expected',
      currval('pg_temp.qp_passed'), wanted;
  end if;
  raise notice 'qa patient logins migration suite: % cases passed', wanted;
end $$;
rollback;

\if :qp_dblink_usable
\if :qp_dblink_create
drop extension dblink;
\endif
\endif
