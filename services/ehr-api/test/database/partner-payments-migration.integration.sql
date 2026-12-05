\set ON_ERROR_STOP on
-- EARN-1 E5 (provisional 0214): the partner payments and reports, the file
-- itself, run as written (psql \ir) the way the runner runs it inside its
-- transaction, and then its functions as identity-api calls them.
-- Rollback-only, apart from the dblink extension below. On a migrated
-- database E5 has run already, without the sealed QA tenant (0123 seeds it
-- only where a role named rds_superuser exists), so it wrote no QA row; this
-- suite installs the tenant in its own transaction for its QA cases, as
-- 0151's does. E5 is run as the owner of schema partner, which must own
-- identity.sealed_qa_members (a superuser session takes that role for the
-- suite; the runtime, ownership and concurrency cases need a superuser
-- session and are skipped otherwise):
--   1. busy refusals, first, before this transaction locks any table: a
--      second session (dblink) writes partner.members, partner.commissions,
--      staff invitations, organization applications or staff records, holds
--      the QA step's tables as an index build does, takes partner.leads or
--      partner.commission_adjustments in ACCESS EXCLUSIVE, or holds 0123's
--      install lock or the ledger lock: E5 tries for about 5 seconds and
--      refuses with 55P03 "earn1e: ... stayed busy for 5 seconds; nothing
--      applied; run the release again at a quieter time"; while this
--      transaction holds another file's strong lock it refuses at once ("...
--      so it does not wait; ..."), but the runner's own ledger table altered
--      in it is no such lock; readers, row locks and ordinary account and
--      audit writers do not stop it;
--   2. a second run answers "earn1e: already applied", also after other
--      bodies of the two functions it replaces and with another table beside
--      it;
--   3. E5 (and everything in schema partner) taken away and E2, E3 and E4
--      applied again for this transaction: the half states and the
--      preconditions (E1-E4 absent by their objects, E2-E4 not as reviewed,
--      every pinned body, the seal trigger, an address of another domain,
--      each audit pin, every pinned column, each ownership and privilege
--      check, the QA step's fixed ids) refuse, nothing applied;
--   4. E5 applies within its declared locks, without the QA tenant (a NOTICE,
--      no QA row), makes exactly its objects, policies, constraints (NOT NULL
--      among them), indexes, triggers, functions and grants, replaces two
--      bodies, leaves schema partner's ACL as it was, writes no row, answers
--      "already applied" again, and a missing piece is not "already
--      applied"; without hid_schema_test_runtime it grants to
--      hid_identity_runtime alone; E1-E5 apply in one transaction;
--   5. the runtimes: identity-api's login role executes the entry points and
--      nothing else of E5; ehr-api's and pharmacy-api's execute nothing;
--   6. the table rules: truncate, update and delete refused, the CHECKs, the
--      unique backstops, the foreign keys;
--   7. the money rules of contract 5.6 through the functions: allocation
--      oldest first, selected commissions, the caps, adjustments against
--      allocations, reversals, and E2's and E4's readers following;
--   8. admin_adjust; 9. admin_record_payment and its notify envelope;
--  10. admin_reverse_payment; 11. the payment lists and reads;
--  12. the overviews; 13. the reports; 14. the partner caller matrix;
--  15. admin_import; 16. idempotency, the audit rows and events, the ledger
--      and leads locks and the lock clauses; a member of the owner reads no
--      payment row;
--  17. the sealed QA step with the tenant installed: the rows, the logins,
--      the address and id refusals, a second run and the redo after the undo.
-- Fictional people, places and amounts only; ids start e5.
set plpgsql.variable_conflict = error;

-- dblink is created before the transaction (creating it inside would lock its result type at ACCESS EXCLUSIVE,
-- which E5 reads as "this transaction holds an earlier migration's locks") and dropped again at the end.
select exists (select 1 from pg_available_extensions where name = 'dblink')
         and current_setting('is_superuser') = 'on' as e5_dblink_available,
       not exists (select 1 from pg_extension where extname = 'dblink') as e5_dblink_create,
       current_setting('is_superuser') = 'on' as e5_superuser \gset
\if :e5_dblink_available
\if :e5_dblink_create
create extension dblink with schema public;
\endif
\endif

begin;

-- The second session is opened before this session takes the owner's role (dblink needs a superuser or a password).
\if :e5_dblink_available
select public.dblink_connect('e5_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
\endif
-- E5 runs as the owner of schema partner (contract 5.1: equality), which owns identity.sealed_qa_members (contract
-- 14). A superuser session takes that role.
select pg_get_userbyid(nspowner) as e5_owner from pg_namespace where nspname = 'partner' \gset
set local role :"e5_owner";

\set runE5 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0214_partner_payments_and_reports.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'
\set runE4 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0213_partner_commission_ledger.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'
\set runE3 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0212_partner_leads_and_catalogue.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'
\set runE2 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0211_partner_members_and_agreements.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'

-- A case: stops the suite at once when it fails. (Functions only until 1 is done: a temporary table or sequence
-- would be a relation this transaction holds at ACCESS EXCLUSIVE.)
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception 'EARN-1 E5 migration suite failed: %: expected [%] got [%]', case_name, expected,
      coalesce(actual, 'null');
  end if;
  raise notice 'EARN-1 E5 suite: % passed', case_name;
end
$$;
-- The runner's test for a file's own busy refusal (dry-run-attempts.mjs: E5's tag), or the answer.
create function pg_temp.answer(sqlstate text, message text) returns text language sql immutable as $$
  select case when sqlstate = '55P03' and message ~ '^earn1e: '
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              when sqlstate = '00000' then 'applied'
              else sqlstate || ' ' || message end;
$$;
-- What E5 makes, in one line, counted by name (no later file exists).
create function pg_temp.made() returns text language sql as $$
  select (select count(*) from pg_class where relnamespace = 'partner'::regnamespace and relkind = 'r'
            and relname in ('payments', 'payment_allocations', 'payment_reversals')) || ' tables, '
    || (select count(*) from pg_proc where pronamespace = 'partner'::regnamespace
          and proname = any (array['payment_json', 'registrations_json', 'report_rows', 'overview', 'earnings_list',
                                   'payments_list', 'payment_get', 'report', 'admin_overview', 'admin_adjust',
                                   'admin_payments_list', 'admin_payment_get', 'admin_record_payment',
                                   'admin_reverse_payment', 'admin_report', 'admin_import'])) || ' functions'
$$;
-- E2's, E3's and E4's objects, counted by name, and the md5s of the two bodies E5 replaces.
create function pg_temp.e234_state() returns text language sql as $$
  select (select count(*) from pg_class where relnamespace = 'partner'::regnamespace and relkind = 'r'
            and relname not in ('payments', 'payment_allocations', 'payment_reversals')) || ' tables, '
    || (select count(*) from pg_proc where pronamespace = 'partner'::regnamespace
          and proname <> all (array['payment_json', 'registrations_json', 'report_rows', 'overview', 'earnings_list',
                                    'payments_list', 'payment_get', 'report', 'admin_overview', 'admin_adjust',
                                    'admin_payments_list', 'admin_payment_get', 'admin_record_payment',
                                    'admin_reverse_payment', 'admin_report', 'admin_import'])) || ' functions, '
    || 'commission_balance ' || coalesce((select md5(prosrc) from pg_proc
                                           where oid = to_regprocedure('partner.commission_balance(uuid)')), '-')
    || ', member_totals ' || coalesce((select md5(prosrc) from pg_proc
                                        where oid = to_regprocedure('partner.member_totals(uuid)')), '-')
$$;
-- The QA step's rows: the fixed ids held (accounts, sealed members, members) and its audit rows.
create function pg_temp.qa_made() returns text language sql as $$
  select ((select count(*) from auth.accounts where id in ('c0a00003-0000-4000-8000-0000000000e1',
                                                           'c0a00003-0000-4000-8000-0000000000e2')
             or subject in ('sealed-qa:c0a00003-0000-4000-8000-0000000000e1',
                            'sealed-qa:c0a00003-0000-4000-8000-0000000000e2'))
          + (select count(*) from unnest(array['c0a00003-0000-4000-8000-0000000000e1',
                                               'c0a00003-0000-4000-8000-0000000000e2']::uuid[]) account(id)
              where identity.sealed_qa_account(account.id))
          + coalesce((select count(*) from partner.members
                       where id in ('c0a0000e-0000-4000-8000-0000000000e1', 'c0a0000e-0000-4000-8000-0000000000e2')), 0)
          + coalesce((select count(*) from partner.member_parent_history
                       where member_id in ('c0a0000e-0000-4000-8000-0000000000e1',
                                           'c0a0000e-0000-4000-8000-0000000000e2')), 0))
    || ' rows, ' || (select count(*) from audit.events where correlation_id = 'earn1-sealed-qa-partner-logins')
    || ' audit rows'
$$;
-- Schema partner's owner and ACL.
create function pg_temp.schema_state() returns text language sql as $$
  select pg_get_userbyid(nspowner) || ' ' || coalesce(nspacl::text, '') from pg_namespace where nspname = 'partner';
$$;
-- Every table and function in schema partner taken away (E2, E3, E4 and E5).
create function pg_temp.take_all_away() returns void language plpgsql as $$
declare
  item text;
begin
  for item in select oid::regclass::text from pg_class where relnamespace = 'partner'::regnamespace and relkind = 'r' loop
    execute 'drop table if exists ' || item || ' cascade';
  end loop;
  for item in select oid::regprocedure::text from pg_proc where pronamespace = 'partner'::regnamespace loop
    execute 'drop function ' || item;
  end loop;
end
$$;
-- E5 alone taken away: its three tables, its 16 functions, and the two bodies it replaces put back (their
-- definitions as E4 left them, read in 3).
create function pg_temp.take_e5_away(definitions text[]) returns void language plpgsql as $$
declare
  item text;
begin
  drop table partner.payment_reversals, partner.payment_allocations, partner.payments;
  for item in select oid::regprocedure::text from pg_proc
               where pronamespace = 'partner'::regnamespace
                 and proname = any (array['payment_json', 'registrations_json', 'report_rows', 'overview',
                                          'earnings_list', 'payments_list', 'payment_get', 'report', 'admin_overview',
                                          'admin_adjust', 'admin_payments_list', 'admin_payment_get',
                                          'admin_record_payment', 'admin_reverse_payment', 'admin_report',
                                          'admin_import']) loop
    execute 'drop function ' || item;
  end loop;
  foreach item in array definitions loop
    execute item;
  end loop;
end
$$;
-- Each pinned body changed by a comment at its end (CREATE OR REPLACE keeps everything else).
create function pg_temp.touch(signature text) returns void language plpgsql as $$
begin
  execute regexp_replace(pg_get_functiondef(signature::regprocedure), '\$function\$\s*$',
    '-- changed' || chr(10) || '$function$');
end
$$;
\set made_all '3 tables, 16 functions'
\set made_none '0 tables, 0 functions'
\set e234_reviewed '20 tables, 90 functions, commission_balance 61f988adddbee5ef3afa6afba8e53b9b, member_totals da0e81d8f2221f271e6da5817ac03427'
\set qa_none '0 rows, 0 audit rows'
\set qa_all '8 rows, 2 audit rows'
\set already '55000 earn1e: already applied'
\set reviewed '55000 earn1e: schema partner is not in the reviewed state (part of this file, or another object, is there); nothing applied'
-- The suite expects E5 applied without the QA tenant (CI and throwaway clusters).
select pg_temp.expect('0 E5 is applied here, and its QA step wrote nothing', :'made_all' || ' | ' || :'qa_none',
  pg_temp.made() || ' | ' || pg_temp.qa_made());

-- 1. Busy refusals. Each run is timed: a busy refusal waits about 5 seconds (50 tries 100 ms apart) unless this
-- transaction holds an earlier file's lock, when it refuses at once. lock_timeout is 1 s, so a lock E5 did not take
-- NOWAIT would take at least 50 s, and anything from 6.5 s is 'too long', which no case expects (E1's form).
\if :e5_dblink_available
set local lock_timeout = '1s';
create function pg_temp.elapsed(started double precision) returns text language sql as $$
  select case when extract(epoch from clock_timestamp()) - started >= 6.5 then 'too long'
              when extract(epoch from clock_timestamp()) - started >= 4.5 then 'waited'
              when extract(epoch from clock_timestamp()) - started < 1 then 'at once'
              else round((extract(epoch from clock_timestamp()) - started)::numeric, 1)::text || ' s' end;
$$;
-- One busy case: the second session takes the lock given, E5 runs, the answer, the time and what E5 made.
create function pg_temp.blocker(statement text) returns text language sql as $$
  select public.dblink_exec('e5_blocker', 'begin') || ' ' || public.dblink_exec('e5_blocker', statement)
$$;
select pg_temp.expect('1a this transaction holds no strong table lock yet', '0',
  (select count(*)::text from pg_locks held
    where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
      and held.mode in ('ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock')));
\set busy 'busy refusal: stayed busy for 5 seconds | waited | 3 tables, 16 functions'
select pg_temp.blocker('lock table partner.members in row exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.expect('1b partner.members written by another session: E5 tries for 5 seconds, then refuses', :'busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
select pg_temp.blocker('lock table partner.commissions in row exclusive mode') as blocked \gset
savepoint holding;
lock table ehr.catalog_versions in share mode;
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.elapsed(:started) as elapsed_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1c partner.commissions written while this transaction holds an earlier file''s lock: E5 refuses at once',
  'busy refusal: so it does not wait | at once',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'elapsed_holding');
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.expect('1c partner.commissions written by another session: E5 tries for 5 seconds, then refuses', :'busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
select pg_temp.blocker('lock table identity.staff_invitations in row exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.expect('1d identity.staff_invitations written by another session (E5 holds it in SHARE): 5 seconds, then refused', :'busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
select pg_temp.blocker('lock table identity.organization_applications in row exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.expect('1d identity.organization_applications written by another session: 5 seconds, then refused', :'busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
select pg_temp.blocker('lock table identity.staff in row exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.expect('1d identity.staff written by another session (no staff record takes an address meanwhile): 5 seconds, then refused', :'busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
-- SHARE, as an index build takes it, conflicts with the QA step's ROW EXCLUSIVE.
select pg_temp.blocker('lock table auth.accounts in share mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
       || pg_temp.made() as answer_accounts \gset
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
select pg_temp.blocker('lock table audit.events in share mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
       || pg_temp.made() as answer_audit \gset
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
select pg_temp.blocker('lock table identity.sealed_qa_members in share mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
       || pg_temp.made() as answer_sealed \gset
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
select pg_temp.blocker('lock table partner.member_parent_history in share mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
       || pg_temp.made() as answer_history \gset
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
select pg_temp.expect('1e auth.accounts, audit.events, identity.sealed_qa_members and partner.member_parent_history held as an index build holds them (SHARE): each 5 seconds, then refused',
  :'busy' || ' | ' || :'busy' || ' | ' || :'busy' || ' | ' || :'busy',
  :'answer_accounts' || ' | ' || :'answer_audit' || ' | ' || :'answer_sealed' || ' | ' || :'answer_history');
select pg_temp.blocker('lock table partner.leads in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
       || pg_temp.made() as answer_leads \gset
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
select pg_temp.blocker('lock table partner.commission_adjustments in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
       || pg_temp.made() as answer_adjustments \gset
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
select pg_temp.blocker('lock table identity.sealed_demo_members in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
       || pg_temp.made() as answer_demo \gset
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
select pg_temp.blocker('lock table identity.facilities in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
       || pg_temp.made() as answer_facilities \gset
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
select pg_temp.expect('1e partner.leads, partner.commission_adjustments (the replaced bodies name them), identity.sealed_demo_members and identity.facilities in ACCESS EXCLUSIVE: each 5 seconds, then refused',
  :'busy' || ' | ' || :'busy' || ' | ' || :'busy' || ' | ' || :'busy',
  :'answer_leads' || ' | ' || :'answer_adjustments' || ' | ' || :'answer_demo' || ' | ' || :'answer_facilities');
select public.dblink_exec('e5_blocker', 'begin') as began \gset
select count(*) as held from public.dblink('e5_blocker',
  'select pg_advisory_xact_lock(hashtextextended(''hid-sealed-qa-install'', 0))::text') as taken(nothing text) \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
       || pg_temp.made() as answer_install \gset
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
select public.dblink_exec('e5_blocker', 'begin') as began \gset
select count(*) as held from public.dblink('e5_blocker',
  'select pg_advisory_xact_lock_shared(hashtextextended(''hid-partner-ledger'', 0))::text') as taken(nothing text) \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
       || pg_temp.made() as answer_ledger_lock \gset
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
select pg_temp.expect('1f 0123''s install lock held by another session, and the ledger lock held there (even shared): each 5 seconds, then refused (tried, never waited for)',
  :'busy' || ' | ' || :'busy', :'answer_install' || ' | ' || :'answer_ledger_lock');
-- Readers, row locks (as a foreign key check takes) and ordinary writers of the ROW EXCLUSIVE tables do not stop E5.
select pg_temp.blocker('lock table partner.members, partner.commissions, partner.leads, partner.commission_adjustments, '
  || 'identity.staff_invitations, identity.organization_applications, identity.staff, identity.sealed_demo_members, '
  || 'identity.facilities in access share mode') as blocked \gset
select public.dblink_exec('e5_blocker', 'lock table auth.accounts, audit.events, identity.sealed_qa_members, '
  || 'partner.member_parent_history in row exclusive mode') as blocked \gset
select count(*) as blocked from public.dblink('e5_blocker', 'select 1 from partner.members limit 1 for update')
  as locked_row(one integer) \gset
select count(*) as blocked from public.dblink('e5_blocker', 'select 1 from auth.accounts limit 1 for update')
  as locked_row(one integer) \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.expect('1g readers, row locks and ordinary account, audit, sealed member and history writers do not stop E5: it answers at once',
  :'already' || ' | at once', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || pg_temp.elapsed(:started));
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
-- The runner's dry run alters its own ledger table in the transaction before the first file (apply-migrations.mjs,
-- its bootstrap): that lock is no earlier file's, so E5 still tries for 5 seconds and the runner can retry it.
select to_regclass('migration.schema_migrations') is not null as e5_ledger_table \gset
\if :e5_ledger_table
select pg_temp.blocker('lock table partner.members in row exclusive mode') as blocked \gset
savepoint ledger;
reset role;
alter table migration.schema_migrations add column if not exists effective_checksum_sha256 char(64);
set local role :"e5_owner";
select extract(epoch from clock_timestamp()) as started \gset
:runE5
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
       || pg_temp.made() as answer_ledger \gset
rollback to savepoint ledger;
select pg_temp.expect('1h the runner''s ledger table altered in this transaction (as its bootstrap does) is no earlier file''s lock: E5 tries for 5 seconds, then refuses',
  :'busy', :'answer_ledger');
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
\else
\echo 'EARN-1 E5 suite: no migration.schema_migrations here; case 1h is skipped'
\endif
select public.dblink_disconnect('e5_blocker') as disconnected \gset
set local lock_timeout = 0;
\else
\echo 'EARN-1 E5 suite: dblink is not available, or this session is not a superuser; the busy refusals (1) are skipped'
\endif

-- 2. Already applied, whatever other bodies of the two functions E5 replaces or another table beside it.
:runE5
select pg_temp.expect('2a a second run', :'already', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.expect('2a what E5 made, and no QA row (no tenant here)', :'made_all' || ' | ' || :'qa_none',
  pg_temp.made() || ' | ' || pg_temp.qa_made());
savepoint later;
create or replace function partner.commission_balance(commission uuid)
returns table (earned_kobo bigint, allocated_kobo bigint, outstanding_kobo bigint, payment_status text)
language sql stable security definer set search_path = pg_catalog, pg_temp
as $fn$ select 1::bigint, 1::bigint, 0::bigint, 'paid'::text $fn$;
create or replace function partner.member_totals(member uuid)
returns table (earned_kobo bigint, paid_kobo bigint, outstanding_kobo bigint, facilities integer, onboarded integer)
language sql stable security definer set search_path = pg_catalog, pg_temp
as $fn$ select 1::bigint, 1::bigint, 0::bigint, 0::integer, 0::integer $fn$;
:runE5
select pg_temp.expect('2b after other bodies of commission_balance and member_totals', :'already',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
create table partner.e5_suite_later (id uuid);
:runE5
select pg_temp.expect('2c with another table beside it', :'already',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint later;

-- The helpers of the function cases, and the admin accounts (platform roles), made here so that 16d can run before
-- this transaction takes the ledger lock.
-- From here on: the table for saved answers, and the functions as identity-api calls them.
create temporary table e5_saved (label text primary key, value jsonb, correlation text) on commit drop;
-- Whether this session may act as identity-api's login role (a superuser session may).
create function pg_temp.runtime_ok() returns boolean language sql as $$
  select pg_has_role(session_user, 'hid_identity_api_runtime', 'SET')
$$;
create function pg_temp.as_actor(subject text) returns void language sql as $$
  select set_config('app.actor_subject', coalesce(subject, ''), true),
         set_config('app.correlation_id', 'e5-suite-' || replace(gen_random_uuid()::text, '-', ''), true),
         set_config('app.purpose_of_use', 'healthcare-operations', true),
         set_config('app.facility_id', '', true), set_config('app.membership_id', '', true);
$$;
-- Runs one statement as identity-api's login role for an actor (a subject, or system:auth). Success keeps the jsonb
-- answer (and the correlation id) under label and answers 'ok'; a refusal answers its SQLSTATE, message and detail.
create function pg_temp.go(label text, subject text, statement text) returns text language plpgsql as $$
declare
  answer jsonb;
  failed_state text;
  failed_message text;
  failed_detail text;
  owner_name text := current_user;
begin
  perform pg_temp.as_actor(subject);
  if pg_temp.runtime_ok() then
    execute 'set local role hid_identity_api_runtime';
  end if;
  execute statement into answer;
  execute format('set local role %I', owner_name);
  insert into pg_temp.e5_saved as saved (label, value, correlation)
  values (go.label, answer, current_setting('app.correlation_id'))
  on conflict on constraint e5_saved_pkey do update set value = excluded.value, correlation = excluded.correlation;
  return 'ok';
exception when others then
  get stacked diagnostics failed_state = returned_sqlstate, failed_message = message_text,
    failed_detail = pg_exception_detail;
  return failed_state || ' ' || failed_message || coalesce(' ' || nullif(failed_detail, ''), '');
end
$$;
-- Readers are VOLATILE, so a check in the same statement as a call sees what the call wrote.
create function pg_temp.v(wanted text) returns jsonb language sql volatile as $$
  select saved.value from pg_temp.e5_saved saved where saved.label = wanted
$$;
create function pg_temp.q(statement text) returns text language plpgsql volatile as $$
declare
  answer text;
begin
  execute statement into answer;
  return answer;
end
$$;
create function pg_temp.corr(wanted text) returns text language sql volatile as $$
  select saved.correlation from pg_temp.e5_saved saved where saved.label = wanted
$$;
create function pg_temp.k(label text) returns text language sql immutable as $$ select 'k' || md5(label) $$;
create function pg_temp.h(label text) returns text language sql immutable as $$
  select md5(label) || md5(label || '/')
$$;
create function pg_temp.id(n integer) returns uuid language sql immutable as $$
  select ('e5000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;
create function pg_temp.s(name text) returns text language sql immutable as $$ select 'staff:e5-suite-' || name $$;
create function pg_temp.call(label text, name text, statement text) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(name), statement)
$$;
-- A member made by an admin, with invitation n (token and code HMACs from n), as identity-api would call it.
create function pg_temp.create_member(label text, admin text, body jsonb, n integer, qa_only boolean default false)
returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(admin),
    format('select partner.admin_member_create(%L::jsonb, %L, %L, %L, %L, %L, %L, %L)', body, pg_temp.id(n),
           pg_temp.h('t' || n), pg_temp.h('c' || n), 'v1', qa_only, pg_temp.k(label), pg_temp.h(label)))
$$;
-- A member's invitation n opened by its link and accepted with a new account (made first, as identity-api does).
create function pg_temp.link(label text, n integer, account integer, name text) returns text language plpgsql as $$
declare
  answer text;
begin
  insert into auth.accounts (id, subject, email, status)
  select pg_temp.id(account), pg_temp.s(name), invitation_row.email, 'active'
    from partner.invitations invitation_row where invitation_row.id = pg_temp.id(n);
  answer := pg_temp.go(label || ' open', 'system:auth',
    format('select to_jsonb(r) from partner.invitation_open(%L, %L, null, null, %L, false) r', pg_temp.id(n),
           pg_temp.h('t' || n), 'v1'));
  if answer <> 'ok' or pg_temp.v(label || ' open')->>'outcome' <> 'opened' then
    return 'open: ' || answer || ' ' || coalesce(pg_temp.v(label || ' open')::text, '');
  end if;
  return pg_temp.go(label, 'system:auth',
    format('select to_jsonb(r) from partner.invitation_accept(%L, %L, %L, false) r', pg_temp.id(n),
           pg_temp.id(account), 'new_account'));
end
$$;
create function pg_temp.member_of(account integer) returns uuid language sql as $$
  select id from partner.members where account_id = pg_temp.id(account)
$$;
create function pg_temp.member_named(name text) returns uuid language sql as $$
  select id from partner.members where full_name = name
$$;
create function pg_temp.update_member(label text, admin text, member uuid, changes jsonb) returns text
language sql as $$
  select pg_temp.go(label, pg_temp.s(admin), format('select partner.admin_member_update(%L, %L::jsonb, %s, %L, %L)',
    member, changes, (select row_version from partner.members where id = member), pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.accept(label text, name text) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(name), format('select partner.agreement_accept(''1.0'', %L, %L, %L)',
    (select body_sha256 from partner.agreement_versions where version = '1.0'), pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.audit_count() returns bigint language sql as $$
  select count(*) from audit.events where correlation_id like 'e5-suite-%'
$$;
-- Every row count a write could change: the 23 tables and the suite's audit rows.
create function pg_temp.rows() returns text language sql as $$
  select concat_ws(' ', (select count(*) from partner.payments), (select count(*) from partner.payment_allocations),
    (select count(*) from partner.payment_reversals), (select count(*) from partner.commission_adjustments),
    (select count(*) from partner.commissions), (select count(*) from partner.transactions),
    (select count(*) from partner.commission_rules), (select count(*) from partner.commission_rule_revisions),
    (select count(*) from partner.members), (select count(*) from partner.member_parent_history),
    (select count(*) from partner.invitations), (select count(*) from partner.leads),
    (select count(*) from partner.lead_services), (select count(*) from partner.lead_status_history),
    (select count(*) from partner.categories), (select count(*) from partner.services),
    (select count(*) from partner.events), (select count(*) from partner.commands), pg_temp.audit_count(),
    (select sum(row_version) from partner.services), (select sum(row_version) from partner.categories))
$$;
create function pg_temp.owner_try(statement text) returns text language plpgsql as $$
begin
  execute statement;
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
-- Days relative to Lagos today, so the suite never ages.
create function pg_temp.today(days integer default 0) returns text language sql volatile as $$
  select to_char((clock_timestamp() at time zone 'Africa/Lagos')::date + days, 'YYYY-MM-DD')
$$;
create function pg_temp.day(days integer default 0) returns date language sql volatile as $$
  select (clock_timestamp() at time zone 'Africa/Lagos')::date + days
$$;
-- The first day of the Lagos month back months ago.
create function pg_temp.month_start(back integer) returns date language sql volatile as $$
  select (date_trunc('month', (clock_timestamp() at time zone 'Africa/Lagos')::date::timestamp)
          - make_interval(months => back))::date
$$;
create function pg_temp.cat(wanted text) returns uuid language sql as $$
  select category_row.id from partner.categories category_row where category_row.name = wanted
$$;
create function pg_temp.svc(wanted text) returns uuid language sql as $$
  select service_row.id from partner.services service_row where service_row.name = wanted
$$;
-- A lead made by an admin for a member, with services, in a category, registered on a day, at a status.
create function pg_temp.admin_lead(label text, member uuid, name text, services uuid[], registered date,
  status text default 'new', category text default 'Clinic') returns text language sql as $$
  select pg_temp.go(label, pg_temp.s('padmin'), format('select partner.admin_lead_create(%L::jsonb, %L::uuid[], null, %L, %L)',
    jsonb_build_object('name', name, 'categoryId', pg_temp.cat(category), 'registeredOn', to_char(registered, 'YYYY-MM-DD'),
                       'memberId', member, 'onboardingStatus', status),
    services, pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.lid(label text) returns uuid language sql volatile as $$
  select (pg_temp.v(label)->>'id')::uuid
$$;
-- A new rule by the partner admin: member, service, scope, a percentage in basis points, from 400 days ago.
create function pg_temp.new_rule(label text, member uuid, service uuid, scope text, bp bigint) returns text
language sql as $$
  select pg_temp.go(label, pg_temp.s('padmin'), format('select partner.admin_rules_save(null, %L::jsonb, null, %L, %L)',
    jsonb_build_object('memberId', member, 'serviceId', service, 'ruleScope', scope, 'commissionType', 'percentage',
                       'commissionValue', bp, 'effectiveFrom', pg_temp.today(-400)), pg_temp.k(label), pg_temp.h(label)))
$$;
-- A sale: previewed by the finance admin, then recorded with the preview's hash.
create function pg_temp.sale(label text, lead uuid, service uuid, amount bigint, on_day date) returns text
language sql as $$
  select case when pg_temp.go(label || ' preview', pg_temp.s('pfinance'),
                              format('select partner.admin_preview(%L, %L, %L, %L)', lead, service, amount, on_day)) <> 'ok'
              then 'preview: ' || pg_temp.go(label || ' preview', pg_temp.s('pfinance'),
                                             format('select partner.admin_preview(%L, %L, %L, %L)', lead, service, amount, on_day))
              else pg_temp.go(label, pg_temp.s('pfinance'), format('select partner.admin_record_transaction(%L::jsonb, %L, %L, %L)',
                     jsonb_build_object('leadId', lead, 'serviceId', service, 'description', 'Suite sale',
                                        'amountKobo', amount, 'transactionDate', to_char(on_day, 'YYYY-MM-DD')),
                     pg_temp.v(label || ' preview')->>'previewSha256', pg_temp.k(label), pg_temp.h(label))) end
$$;
-- A sale's commission of one kind.
create function pg_temp.commission_of(label text, kind text) returns uuid language sql volatile as $$
  select (item->>'id')::uuid from jsonb_array_elements(pg_temp.v(label)->'commissions') item where item->>'earningKind' = kind
$$;
-- An owner's history row (append-only admits inserts): the member's parent from a day on.
create function pg_temp.history(member uuid, parent uuid, days integer) returns text language sql as $$
  select pg_temp.owner_try(format('insert into partner.member_parent_history (member_id, parent_member_id, valid_from) '
    || 'values (%L, %L, %L)', member, parent, pg_temp.day(days)))
$$;
-- The E5 writes, as identity-api calls them.
create function pg_temp.pay(label text, admin text, body jsonb, ids uuid[] default null) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(admin), format('select partner.admin_record_payment(%L::jsonb, %L::uuid[], %L, %L)',
    body, ids, pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.reverse(label text, admin text, payment uuid, reason text) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(admin), format('select partner.admin_reverse_payment(%L, %L, %L, %L)', payment, reason,
    pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.adjust(label text, admin text, commission uuid, kobo bigint, reason text) returns text
language sql as $$
  select pg_temp.go(label, pg_temp.s(admin), format('select partner.admin_adjust(%L, %s, %L, %L, %L)', commission,
    coalesce(kobo::text, 'null'), reason, pg_temp.k(label), pg_temp.h(label)))
$$;
-- A payment body: member, amount, Lagos today plus days, a method; extra keys merged in.
create function pg_temp.body(member uuid, amount numeric, days integer default 0, extra jsonb default '{}')
returns jsonb language sql volatile as $$
  select jsonb_build_object('memberId', member, 'amountKobo', amount, 'paymentDate', pg_temp.today(days),
                            'paymentMethod', 'Bank transfer') || extra
$$;
-- A commission's figures (commission_balance) and a member's (member_totals), as the owner reads them.
create function pg_temp.balance(commission uuid) returns text language sql volatile as $$
  select concat_ws('/', balance.earned_kobo, balance.allocated_kobo, balance.outstanding_kobo, balance.payment_status)
    from partner.commission_balance(commission) balance
$$;
create function pg_temp.totals(member uuid) returns text language sql volatile as $$
  select concat_ws('/', totals.earned_kobo, totals.paid_kobo, totals.outstanding_kobo, totals.facilities, totals.onboarded)
    from partner.member_totals(member) totals
$$;
-- An answer's allocations in one line: commission label (by the ids given) and amount.
create function pg_temp.allocations(answer jsonb, names jsonb) returns text language sql as $$
  select coalesce(string_agg(coalesce(names->>(item->>'commissionId'), item->>'commissionId') || ' ' || (item->>'amountKobo'),
                             ', ' order by position), 'none')
    from jsonb_array_elements(answer) with ordinality listed(item, position)
$$;
-- An owner's commission for a member on one of its leads (an imported transaction and its direct commission), past
-- the functions: for members a sale cannot reach (an inactive one) and amounts a rule cannot make (0).
create function pg_temp.owner_commission(n integer, member uuid, lead uuid, service uuid, kobo bigint) returns uuid
language plpgsql as $$
begin
  insert into partner.transactions (id, lead_id, service_id, member_id, description, amount_kobo, transaction_date,
    source)
  values (pg_temp.id(n), lead, service, member, 'Suite import', greatest(kobo, 1) * 10, pg_temp.day(-3), 'import');
  insert into partner.commissions (id, transaction_id, member_id, earning_kind, commission_type, commission_value,
    commission_amount_kobo, source)
  values (pg_temp.id(n + 1), pg_temp.id(n), member, 'direct', 'fixed', kobo, kobo, 'import');
  return pg_temp.id(n + 1);
end
$$;

-- The admin accounts.
insert into auth.accounts (id, subject, email, status) values
  (pg_temp.id(1), pg_temp.s('super'), 'e5-super@example.test', 'active'),
  (pg_temp.id(2), pg_temp.s('padmin'), 'e5-padmin@example.test', 'active'),
  (pg_temp.id(3), pg_temp.s('pfinance'), 'e5-pfinance@example.test', 'active'),
  (pg_temp.id(4), pg_temp.s('review'), 'e5-review@example.test', 'active');
insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason) values
  (pg_temp.id(11), pg_temp.id(1), 'platform_super_admin', 'platform', 'EARN-1 E5 suite: fictional'),
  (pg_temp.id(12), pg_temp.id(2), 'partner_admin', 'platform', 'EARN-1 E5 suite: fictional'),
  (pg_temp.id(13), pg_temp.id(3), 'partner_finance_admin', 'platform', 'EARN-1 E5 suite: fictional'),
  (pg_temp.id(14), pg_temp.id(4), 'identity_review_admin', 'platform', 'EARN-1 E5 suite: fictional');
-- 16d. The ledger and leads locks (here, before this transaction takes the ledger lock: E5's own step 0 takes it, and
-- so does every ledger write, each to the end of the transaction): while another session holds the ledger lock, each
-- E5 write waits for it (here until lock_timeout) before it reads anything, and every read answers at once; the leads
-- lock stops only admin_import. A write refused after it took the lock leaves it free (its subtransaction ends).
\if :e5_dblink_available
reset role;
select public.dblink_connect('e5_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
set local role :"e5_owner";
select public.dblink_exec('e5_blocker', 'begin') as began \gset
select count(*) as held from public.dblink('e5_blocker',
  'select pg_advisory_xact_lock_shared(hashtextextended(''hid-partner-ledger'', 0))::text') as taken(nothing text) \gset
set local lock_timeout = '1s';
savepoint ledger_lock;
select pg_temp.expect('16d another session holding the ledger lock (even shared): adjust, record, reverse and import wait for it; the reads answer at once',
  repeat('55P03 canceling statement due to lock timeout | ', 4) || 'ok | ok | ok',
  concat_ws(' | ',
    pg_temp.adjust('16d adjust', 'pfinance', pg_temp.id(999), 1, 'Corrected sale amount'),
    pg_temp.pay('16d pay', 'pfinance', pg_temp.body(pg_temp.id(999), 1)),
    pg_temp.reverse('16d reverse', 'pfinance', pg_temp.id(999), 'Recorded in error'),
    pg_temp.go('16d import', pg_temp.s('super'), format('select partner.admin_import(''{}''::jsonb, %L, %L, %L)', repeat('a', 64),
      pg_temp.k('16d import'), pg_temp.h('16d import'))),
    pg_temp.call('16d list', 'pfinance', 'select partner.admin_payments_list(null, 1, 20)'),
    pg_temp.call('16d report', 'pfinance', 'select partner.admin_report(''outstanding-balances'', null)'),
    pg_temp.call('16d overview', 'padmin', 'select partner.admin_overview(null)')));
rollback to savepoint ledger_lock;
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
select public.dblink_exec('e5_blocker', 'begin') as began \gset
select count(*) as held from public.dblink('e5_blocker',
  'select pg_advisory_xact_lock(hashtextextended(''hid-partner-leads'', 0))::text') as taken(nothing text) \gset
savepoint leads_lock;
select pg_temp.expect('16d another session holding the leads lock: admin_import waits for it (after the ledger lock); a payment, an adjustment and a reversal do not',
  '55P03 canceling statement due to lock timeout | HP404 MEMBER_NOT_FOUND | HP404 COMMISSION_NOT_FOUND | HP404 PAYMENT_NOT_FOUND',
  concat_ws(' | ',
    pg_temp.go('16d leads import', pg_temp.s('super'), format('select partner.admin_import(''{}''::jsonb, %L, %L, %L)', repeat('a', 64),
      pg_temp.k('16d leads import'), pg_temp.h('16d leads import'))),
    pg_temp.pay('16d leads pay', 'pfinance', pg_temp.body(pg_temp.id(999), 1)),
    pg_temp.adjust('16d leads adjust', 'pfinance', pg_temp.id(999), 1, 'Corrected sale amount'),
    pg_temp.reverse('16d leads reverse', 'pfinance', pg_temp.id(999), 'Recorded in error')));
rollback to savepoint leads_lock;
select public.dblink_exec('e5_blocker', 'rollback') as ended \gset
set local lock_timeout = 0;
select public.dblink_disconnect('e5_blocker') as disconnected \gset
\else
\echo 'EARN-1 E5 suite: dblink is not available, or this session is not a superuser; the lock cases (16d) are skipped'
\endif
-- 3. E5 (and everything in schema partner) taken away for this transaction and E2, E3 and E4 applied again on E1's
-- schema (none of them writes an audit row, so they apply as written): E2-E4 are as reviewed whatever came after.
select pg_temp.schema_state() as schema_before \gset
select pg_temp.take_all_away();
:runE2
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as e2_again \gset
:runE3
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as e3_again \gset
:runE4
select pg_temp.expect('3a E2, E3 and E4 apply again on E1''s schema', 'applied applied applied',
  :'e2_again' || ' ' || :'e3_again' || ' ' || pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_get_functiondef('partner.commission_balance(uuid)'::regprocedure) as e4_commission_balance,
       pg_get_functiondef('partner.member_totals(uuid)'::regprocedure) as e4_member_totals \gset
select pg_temp.expect('3a E5 taken away: nothing of it, E2-E4 as reviewed (the two bodies E5 replaces at E4''s md5s), schema partner as before, no QA row',
  :'made_none' || ' | ' || :'e234_reviewed' || ' | ' || :'schema_before' || ' | ' || :'qa_none',
  pg_temp.made() || ' | ' || pg_temp.e234_state() || ' | ' || pg_temp.schema_state() || ' | ' || pg_temp.qa_made());
savepoint half;
create table partner.payments (id uuid primary key);
:runE5
select pg_temp.expect('3b one of its tables alone (payments)', :'reviewed', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create table partner.payment_reversals (id uuid);
:runE5
select pg_temp.expect('3b another of its tables alone (payment_reversals)', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create function partner.payment_json(payment uuid, admin_view boolean) returns jsonb language sql stable
as $fn$ select null::jsonb $fn$;
:runE5
select pg_temp.expect('3c one of its helpers alone', :'reviewed', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create function partner.admin_import(requested_document jsonb, requested_document_sha256 text, requested_key text,
  requested_sha256 text) returns jsonb language sql stable as $fn$ select '{}'::jsonb $fn$;
:runE5
select pg_temp.expect('3c one of its entry points alone', :'reviewed', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create table partner.e5_suite_other (id uuid);
:runE5
select pg_temp.expect('3d another table in schema partner', :'reviewed', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create function partner.e5_suite_other() returns integer language sql as $fn$ select 1 $fn$;
:runE5
select pg_temp.expect('3d another function in schema partner', :'reviewed', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create type partner.e5_suite_kind as enum ('one');
:runE5
select pg_temp.expect('3d another type in schema partner', :'reviewed', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create sequence partner.e5_suite_sequence;
:runE5
select pg_temp.expect('3d a sequence in schema partner', :'reviewed', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop schema partner cascade;
:runE5
select pg_temp.expect('3e E1''s schema absent', '55000 earn1e: E1 is not applied (schema partner); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table partner.members rename to e5_suite_gone;
:runE5
select pg_temp.expect('3e E2''s members table renamed away',
  '55000 earn1e: E2 is not applied (the partner members, invitations and agreements tables and functions); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table partner.leads rename to e5_suite_gone;
:runE5
select pg_temp.expect('3e E3''s leads table renamed away',
  '55000 earn1e: E3 is not applied (the partner leads and catalogue tables and functions); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set e4_absent '55000 earn1e: E4 is not applied (the partner commission ledger tables and functions); nothing applied'
alter table partner.commissions rename to e5_suite_gone;
:runE5
select pg_temp.expect('3e E4''s commissions table renamed away', :'e4_absent', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop function partner.earning_json(uuid, boolean);
:runE5
select pg_temp.expect('3e one of E4''s helpers dropped (partner.earning_json)', :'e4_absent',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set e234_functions '55000 earn1e: E2, E3 or E4 is not as reviewed: these functions are not as E2, E3 and E4 left them: '
select pg_temp.touch('partner.commission_balance(uuid)');
:runE5
select pg_temp.expect('3f E4''s commission_balance changed (the stand-in this file replaces is pinned)',
  :'e234_functions' || 'partner.commission_balance(uuid); nothing applied', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select pg_temp.touch('partner.member_totals(uuid)');
:runE5
select pg_temp.expect('3f E4''s member_totals changed (the body this file replaces is pinned)',
  :'e234_functions' || 'partner.member_totals(uuid); nothing applied', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select pg_temp.touch('partner.lead_commissions(uuid,uuid)');
select pg_temp.touch('partner.member_invite(jsonb,uuid,text,text,text,text,text)');
select pg_temp.touch('partner.activity_list(integer,integer)');
:runE5
select pg_temp.expect('3f E4''s lead_commissions and member_invite (E4''s replacements) and E2''s activity_list changed: each is named',
  :'e234_functions' || 'partner.activity_list(integer,integer), partner.lead_commissions(uuid,uuid), partner.member_invite(jsonb,uuid,text,text,text,text,text); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter function partner.admin_record_transaction(jsonb,text,text,text) stable;
alter function partner.earning_json(uuid,boolean) security invoker;
alter function partner.lead_json(uuid,boolean) reset search_path;
:runE5
select pg_temp.expect('3f an E4 function made STABLE, one SECURITY INVOKER, an E3 one without its search_path',
  :'e234_functions' || 'partner.admin_record_transaction(jsonb,text,text,text), partner.earning_json(uuid,boolean), partner.lead_json(uuid,boolean); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table partner.transactions drop constraint transactions_amount_ck;
alter table partner.transactions add constraint transactions_amount_ck check (amount_kobo >= 0);
:runE5
select pg_temp.expect('3f E4''s constraints changed (transactions_amount_ck admitting 0)',
  '55000 earn1e: E2, E3 or E4 is not as reviewed: the constraints of their tables (E4); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table partner.events drop constraint events_action_ck;
alter table partner.events add constraint events_action_ck check (action <> 'payment.recorded');
:runE5
select pg_temp.expect('3f E2''s constraints changed (events_action_ck without payment.recorded)',
  '55000 earn1e: E2, E3 or E4 is not as reviewed: the constraints of their tables (E2); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop index partner.commissions_member_idx;
:runE5
select pg_temp.expect('3f E4''s indexes changed (commissions_member_idx dropped)',
  '55000 earn1e: E2, E3 or E4 is not as reviewed: the indexes of their tables (E4); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table partner.commissions disable trigger append_only;
:runE5
select pg_temp.expect('3f E4''s triggers changed (append_only on commissions disabled)',
  '55000 earn1e: E2, E3 or E4 is not as reviewed: the triggers (partner.commissions append_only); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop trigger append_only on partner.commission_adjustments;
create trigger append_only before update or delete on partner.commission_adjustments
  for each row when (old.id is not null) execute function platform.reject_mutation();
:runE5
select pg_temp.expect('3f E4''s triggers changed (append_only with a WHEN condition)',
  '55000 earn1e: E2, E3 or E4 is not as reviewed: the triggers (partner.commission_adjustments append_only); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table partner.commissions no force row level security;
:runE5
select pg_temp.expect('3f row level security not forced on partner.commissions',
  '55000 earn1e: E2, E3 or E4 is not as reviewed: row level security, the policy or the privileges of partner.commissions; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
grant select on partner.transactions to hid_identity_runtime;
:runE5
select pg_temp.expect('3f a grant on partner.transactions',
  '55000 earn1e: E2, E3 or E4 is not as reviewed: row level security, the policy or the privileges of partner.transactions; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop policy partner_owner_rows on partner.commission_adjustments;
create policy partner_owner_rows on partner.commission_adjustments for all using (true) with check (true);
:runE5
select pg_temp.expect('3f the policy on partner.commission_adjustments replaced',
  '55000 earn1e: E2, E3 or E4 is not as reviewed: row level security, the policy or the privileges of partner.commission_adjustments; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table partner.transactions alter column description drop not null;
:runE5
select pg_temp.expect('3f transactions.description made nullable',
  '55000 earn1e: E2, E3 or E4 is not as reviewed: the columns that may be null or the generated columns; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\if :e5_superuser
reset role;
update pg_index set indisvalid = false where indexrelid = 'partner.transactions_member_idx'::regclass;
set local role :"e5_owner";
:runE5
select pg_temp.expect('3f an E4 index marked invalid',
  '55000 earn1e: E2, E3 or E4 is not as reviewed: the indexes of their tables (E4); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
alter function partner.admin_commissions_list(jsonb, integer, integer) owner to hid_schema_test_runtime;
set local role :"e5_owner";
:runE5
select pg_temp.expect('3f an E4 function owned by another role',
  :'e234_functions' || 'partner.admin_commissions_list(jsonb,integer,integer); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\else
\echo 'EARN-1 E5 suite: not a superuser session; the index and owner cases of 3f are skipped'
\endif
\set functions_refusal '55000 earn1e: these functions are missing or not as 0001-0164 left them (body, SECURITY DEFINER, volatility or search_path): '
do $$
declare
  signature text;
begin
  foreach signature in array array['platform.reject_mutation()', 'platform.current_account_id()',
    'platform.current_actor_subject()', 'platform.current_correlation_id()', 'auth.account_id_for_subject(text)',
    'auth.account_has_platform_permission(uuid,text)', 'identity.sealed_qa_recipient(text)',
    'identity.sealed_qa_account(uuid)', 'identity.sealed_qa_ids(text)', 'identity.sealed_qa_members_not_demo()',
    'identity.demo_members_never_qa()', 'identity.sealed_demo_account(uuid)', 'identity.sealed_qa_facility(uuid)'] loop
    perform pg_temp.touch(signature);
  end loop;
end
$$;
:runE5
select pg_temp.expect('3g every pinned body changed: each of the thirteen is named',
  :'functions_refusal' || 'auth.account_has_platform_permission(uuid,text), auth.account_id_for_subject(text), '
  || 'identity.demo_members_never_qa(), identity.sealed_demo_account(uuid), identity.sealed_qa_account(uuid), '
  || 'identity.sealed_qa_facility(uuid), identity.sealed_qa_ids(text), identity.sealed_qa_members_not_demo(), '
  || 'identity.sealed_qa_recipient(text), platform.current_account_id(), platform.current_actor_subject(), '
  || 'platform.current_correlation_id(), platform.reject_mutation(); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter function identity.sealed_qa_account(uuid) security invoker;
alter function identity.sealed_qa_facility(uuid) reset search_path;
alter function identity.sealed_demo_account(uuid) volatile;
:runE5
select pg_temp.expect('3g a QA helper made SECURITY INVOKER, the install check without its search_path, 0098''s helper made VOLATILE',
  :'functions_refusal' || 'identity.sealed_demo_account(uuid), identity.sealed_qa_account(uuid), identity.sealed_qa_facility(uuid); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table identity.sealed_qa_members disable trigger sealed_qa_members_not_demo;
:runE5
select pg_temp.expect('3g the seal trigger disabled',
  '55000 earn1e: the seal trigger sealed_qa_members_not_demo is missing, disabled or calls another function; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set audit_refusal '55000 earn1e: the audit constraints or the platform audit trigger are not as reviewed: '
alter table audit.events drop constraint audit_actor_type_ck, drop constraint audit_actor_facility_ck,
  drop constraint audit_platform_scope_ck;
alter table audit.events add constraint audit_actor_type_ck check (true) not valid,
  add constraint audit_actor_facility_ck check (true) not valid, add constraint audit_platform_scope_ck check (true) not valid;
:runE5
select pg_temp.expect('3g each of the three named audit checks replaced: each is named',
  :'audit_refusal' || 'audit_actor_facility_ck, audit_actor_type_ck, audit_platform_scope_ck; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table audit.events drop constraint audit_actor_type_ck;
alter table audit.events add constraint audit_actor_type_ck check (actor_type is not null);
:runE5
select pg_temp.expect('3g a named audit check replaced by another one, validated: named',
  :'audit_refusal' || 'audit_actor_type_ck; nothing applied', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select conname as e5_system_check from pg_constraint
 where conrelid = 'audit.events'::regclass and md5(pg_get_constraintdef(oid)) = '00e01007dbbeaae3cbdabec2d9602933' \gset
alter table audit.events rename constraint :"e5_system_check" to e5_suite_renamed;
:runE5
select pg_temp.expect('3g the system/subject check renamed: found by its definition, E5 applies', 'applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table audit.events drop constraint :"e5_system_check";
:runE5
select pg_temp.expect('3g the system/subject check dropped', :'audit_refusal' || 'the system/subject check; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table audit.events disable trigger audit_platform_authority;
:runE5
select pg_temp.expect('3g the platform audit trigger disabled',
  :'audit_refusal' || 'audit.authorize_platform_event() or its trigger audit_platform_authority; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table auth.accounts rename column display_name to e5_suite_gone;
:runE5
select pg_temp.expect('3h auth.accounts.display_name renamed (the QA step writes it)',
  '55000 earn1e: these columns are missing or of another type: auth.accounts.display_name; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table identity.staff_invitations alter column expires_at type timestamp without time zone;
alter table audit.events rename column reason to e5_suite_gone;
:runE5
select pg_temp.expect('3h a pinned column of another type and one gone: each is named',
  '55000 earn1e: these columns are missing or of another type: audit.events.reason, identity.staff_invitations.expires_at; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set privilege_refusal ' may not lock, read or write what the functions and the QA step need: '
\if :e5_superuser
reset role;
alter schema partner owner to hid_schema_test_runtime;
set local role :"e5_owner";
:runE5
select pg_temp.expect('3i schema partner owned by another role',
  '42501 earn1e: ' || :'e5_owner' || ' must own schema partner, which hid_schema_test_runtime owns; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
-- 0151 accepted an applier that inherits the owner and may SET ROLE to it; E5 does not (contract 14).
reset role;
create role e5_suite_qa_owner nologin;
grant e5_suite_qa_owner to :"e5_owner";
alter table identity.sealed_qa_members owner to e5_suite_qa_owner;
set local role :"e5_owner";
:runE5
select pg_temp.expect('3i identity.sealed_qa_members owned by a role the applier is a member of and may SET ROLE to: refused all the same',
  '42501 earn1e: ' || :'e5_owner' || ' must own identity.sealed_qa_members, which e5_suite_qa_owner owns; nothing applied | true',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || (pg_has_role(:'e5_owner', 'e5_suite_qa_owner', 'USAGE') and pg_has_role(:'e5_owner', 'e5_suite_qa_owner', 'SET'))::text);
rollback to savepoint half;
reset role;
revoke insert on auth.accounts from :"e5_owner";
set local role :"e5_owner";
:runE5
select pg_temp.expect('3i INSERT on auth.accounts revoked',
  '42501 earn1e: ' || :'e5_owner' || :'privilege_refusal' || 'auth.accounts INSERT; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
revoke insert on audit.events from :"e5_owner";
set local role :"e5_owner";
:runE5
select pg_temp.expect('3i INSERT on audit.events revoked',
  '42501 earn1e: ' || :'e5_owner' || :'privilege_refusal' || 'audit.events INSERT; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
revoke select on identity.staff from :"e5_owner";
set local role :"e5_owner";
:runE5
select pg_temp.expect('3i SELECT on identity.staff revoked',
  '42501 earn1e: ' || :'e5_owner' || :'privilege_refusal' || 'identity.staff SELECT; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
revoke update, delete, truncate on identity.staff_invitations from :"e5_owner";
set local role :"e5_owner";
:runE5
select pg_temp.expect('3i the SHARE lock on staff invitations not allowed (no UPDATE, DELETE or TRUNCATE): refused, not skipped',
  '42501 earn1e: ' || :'e5_owner' || :'privilege_refusal' || 'identity.staff_invitations UPDATE, DELETE, TRUNCATE; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
revoke update, delete, truncate on identity.staff from :"e5_owner";
set local role :"e5_owner";
:runE5
select pg_temp.expect('3i the SHARE lock on staff records not allowed (no UPDATE, DELETE or TRUNCATE): refused, not skipped',
  '42501 earn1e: ' || :'e5_owner' || :'privilege_refusal' || 'identity.staff UPDATE, DELETE, TRUNCATE; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\else
\echo 'EARN-1 E5 suite: not a superuser session; the ownership and privilege cases of 3i are skipped'
\endif
\set id_taken '55000 earn1e: SEALED_QA_ID_TAKEN'
insert into auth.accounts (id, subject, email, status)
values ('c0a00003-0000-4000-8000-0000000000e1', 'staff:e5-suite-taken', 'e5-taken@example.test', 'active');
:runE5
select pg_temp.expect('3j an account at the master''s fixed id (another address), no tenant: SEALED_QA_ID_TAKEN', :'id_taken',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
insert into auth.accounts (id, subject, email, status)
values ('e5000000-0000-4000-8000-000000000999', 'sealed-qa:c0a00003-0000-4000-8000-0000000000e2', 'e5-taken@example.test',
        'active');
:runE5
select pg_temp.expect('3j an account with the field login''s subject at another id: SEALED_QA_ID_TAKEN', :'id_taken',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
insert into identity.sealed_qa_members (member_kind, member_id) values ('account', 'c0a00003-0000-4000-8000-0000000000e1');
:runE5
select pg_temp.expect('3j the master''s account id a sealed QA member alone: SEALED_QA_ID_TAKEN', :'id_taken',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
insert into partner.members (id, full_name, email, member_type, source)
values ('c0a0000e-0000-4000-8000-0000000000e2', 'Taken Member', 'e5-taken@example.test', 'field', 'import');
:runE5
select pg_temp.expect('3j a partner member at the field login''s fixed id: SEALED_QA_ID_TAKEN', :'id_taken',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select pg_temp.expect('3k nothing applied by any refusal', :'made_none' || ' | ' || :'e234_reviewed' || ' | ' || :'schema_before'
  || ' | ' || :'qa_none',
  pg_temp.made() || ' | ' || pg_temp.e234_state() || ' | ' || pg_temp.schema_state() || ' | ' || pg_temp.qa_made());

-- 4. E5 applies within its declared locks, without the QA tenant. The locks this transaction already holds (from 3,
-- which made every E2-E4 table in it) are read first.
create function pg_temp.locks_now() returns text language sql as $$
  select string_agg(relation.oid::regclass::text || ' ' || held.mode, ',' order by relation.oid::regclass::text, held.mode)
    from pg_locks held join pg_class relation on relation.oid = held.relation
   where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted and relation.relkind in ('r', 'p')
     and relation.relnamespace not in ('pg_catalog'::regnamespace, 'information_schema'::regnamespace)
$$;
-- The watched counters, as E5's post-check reads them.
create function pg_temp.writes() returns text language sql as $$
  select string_agg(pg_stat_get_xact_tuples_inserted(watched.name::regclass) || '/'
                    || pg_stat_get_xact_tuples_updated(watched.name::regclass) || '/'
                    || pg_stat_get_xact_tuples_deleted(watched.name::regclass), ' ' order by watched.position)
    from unnest(array['audit.events', 'auth.accounts', 'identity.sealed_qa_members', 'partner.members',
                      'partner.member_parent_history', 'partner.invitations', 'partner.services', 'partner.leads',
                      'partner.events', 'partner.commands', 'partner.commission_rules', 'partner.transactions',
                      'partner.commissions', 'partner.commission_adjustments']) with ordinality watched(name, position)
$$;
-- The declared locks of the file's Locks paragraph, at the strongest mode each may take.
create function pg_temp.declared() returns table (relation text, strongest text) language sql as $$
  values ('partner.members', 'ShareRowExclusiveLock'), ('partner.commissions', 'ShareRowExclusiveLock'),
         ('partner.member_parent_history', 'RowExclusiveLock'), ('identity.sealed_qa_members', 'RowExclusiveLock'),
         ('auth.accounts', 'RowExclusiveLock'), ('audit.events', 'RowExclusiveLock'),
         ('identity.staff_invitations', 'ShareLock'), ('identity.organization_applications', 'ShareLock'),
         ('identity.staff', 'ShareLock'), ('partner.leads', 'AccessShareLock'),
         ('partner.commission_adjustments', 'AccessShareLock'), ('identity.sealed_demo_members', 'AccessShareLock'),
         ('identity.facilities', 'AccessShareLock')
$$;
create function pg_temp.advisory_held(name text) returns boolean language sql as $$
  select exists (select 1 from pg_locks held
                  where held.pid = pg_backend_pid() and held.locktype = 'advisory' and held.granted
                    and held.mode = 'ExclusiveLock' and held.objsubid = 1
                    and held.classid::bigint = (hashtextextended(name, 0) >> 32) & 4294967295
                    and held.objid::bigint = hashtextextended(name, 0) & 4294967295)
$$;
create function pg_temp.mode_rank(mode text) returns integer language sql immutable as $$
  select array_position(array['AccessShareLock', 'RowShareLock', 'RowExclusiveLock', 'ShareUpdateExclusiveLock',
                               'ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock'], mode)
$$;
select pg_temp.locks_now() as locks_before, pg_temp.writes() as writes_before \gset
select string_agg(proname || ' ' || coalesce(proacl::text, ''), ', ' order by proname) as replaced_acl_before
  from pg_proc where pronamespace = 'partner'::regnamespace and proname in ('commission_balance', 'member_totals') \gset
:runE5
select pg_temp.expect('4a E5 applies without the tenant: no QA row; schema partner''s owner and ACL as they were',
  'applied | ' || :'qa_none' || ' | ' || :'schema_before',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.qa_made() || ' | ' || pg_temp.schema_state());
select pg_temp.expect('4b each declared lock is held at its mode or a stronger one (the QA step''s on every database), and the install and ledger locks',
  ' | true true',
  coalesce((select string_agg(declared.relation, ', ') from pg_temp.declared() declared
             where not exists (select 1 from pg_locks held
                                where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
                                  and held.relation = declared.relation::regclass
                                  and pg_temp.mode_rank(held.mode) >= pg_temp.mode_rank(declared.strongest))), '')
  || ' | ' || pg_temp.advisory_held('hid-sealed-qa-install')::text || ' ' || pg_temp.advisory_held('hid-partner-ledger')::text);
select pg_temp.expect('4c no table outside E5''s own three is locked anew but the declared ones, each at most at its declared mode', '',
  coalesce((select string_agg(relation.oid::regclass::text || ' ' || held.mode, ', ')
              from pg_locks held join pg_class relation on relation.oid = held.relation
             where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
               and relation.relkind in ('r', 'p')
               and relation.relnamespace not in ('pg_catalog'::regnamespace, 'information_schema'::regnamespace)
               and (relation.oid::regclass::text || ' ' || held.mode) <> all (string_to_array(coalesce(:'locks_before', ''), ','))
               and relation.oid::regclass::text not in ('partner.payments', 'partner.payment_allocations',
                                                        'partner.payment_reversals')
               and not exists (select 1 from pg_temp.declared() declared
                                where declared.relation = relation.oid::regclass::text
                                  and pg_temp.mode_rank(held.mode) <= pg_temp.mode_rank(declared.strongest))), ''));
select pg_temp.expect('4d what E5 made; E2-E4 untouched but the two bodies it replaces', :'made_all' || ' | 20 tables, 90 functions',
  pg_temp.made() || ' | ' || split_part(pg_temp.e234_state(), ', commission_balance', 1));
select pg_temp.expect('4e its three tables are empty', '0 0 0',
  concat_ws(' ', (select count(*) from partner.payments), (select count(*) from partner.payment_allocations),
            (select count(*) from partner.payment_reversals)));
-- Read under the fixed search_path the file reads them under, then put back.
select current_setting('search_path') as e5_path \gset
set local search_path = pg_catalog, pg_temp;
select pg_temp.expect('4f each table: row level security enabled and forced, one owner policy (its md5), the owner''s ACL only, no column grant',
  'payment_allocations 07510c40e67e2a69f0a943ad31ef0081, payment_reversals bb23e07c621b7afb46d3a480e1c6aec2, '
  || 'payments b96ee9c75216d161c59b8a8d3dbb64d3',
  (select string_agg(class_row.relname || ' ' || md5(pg_get_expr(policy_row.polqual, policy_row.polrelid)), ', '
                     order by class_row.relname)
     from pg_class class_row join pg_policy policy_row on policy_row.polrelid = class_row.oid
    where class_row.relnamespace = 'partner'::regnamespace
      and class_row.relname in ('payments', 'payment_allocations', 'payment_reversals')
      and class_row.relrowsecurity and class_row.relforcerowsecurity and class_row.relowner = :'e5_owner'::regrole
      and policy_row.polname = 'partner_owner_rows' and policy_row.polpermissive and policy_row.polcmd = '*'
      and policy_row.polroles = array[0]::oid[]
      and pg_get_expr(policy_row.polqual, policy_row.polrelid) = pg_get_expr(policy_row.polwithcheck, policy_row.polrelid)
      and not exists (select 1 from aclexplode(class_row.relacl) acl where acl.grantee <> class_row.relowner)
      and not exists (select 1 from pg_attribute attribute_row
                       where attribute_row.attrelid = class_row.oid and attribute_row.attnum > 0
                         and attribute_row.attacl is not null)
      and (select count(*) from pg_policy other where other.polrelid = class_row.oid) = 1));
select pg_temp.expect('4g the constraints of the three tables exactly as made (every CHECK, key and foreign key: the md5 the file''s post-check compares)',
  'c1d86b631f7f490eccb6da53785d9f61',
  (select md5(string_agg(constraint_row.conrelid::regclass::text || ' ' || constraint_row.conname || ' '
                         || pg_get_constraintdef(constraint_row.oid), chr(10)
                         order by constraint_row.conrelid::regclass::text collate "C", constraint_row.conname collate "C"))
     from pg_constraint constraint_row
    where constraint_row.conrelid::regclass::text in ('partner.payments', 'partner.payment_allocations',
                                                      'partner.payment_reversals')));
select pg_temp.expect('4g the foreign keys of the three tables: all inside schema partner, validated, on delete restrict, match simple',
  'payment_allocations_commission_id_fkey commissions r s t, payment_allocations_payment_id_fkey payments r s t, '
  || 'payment_reversals_payment_id_fkey payments r s t, payments_member_id_fkey members r s t',
  (select string_agg(conname || ' ' || (select relname from pg_class where oid = confrelid) || ' ' || confdeltype::text
                     || ' ' || confmatchtype::text || ' ' || left(convalidated::text, 1), ', ' order by conname)
     from pg_constraint
    where conrelid::regclass::text in ('partner.payments', 'partner.payment_allocations', 'partner.payment_reversals')
      and contype = 'f' and (select relnamespace from pg_class where oid = confrelid) = 'partner'::regnamespace));
select pg_temp.expect('4g the foreign keys leaving schema partner are still E2''s one and E3''s three',
  'leads_facility_id_organization_id_fkey, leads_organization_application_id_fkey, leads_organization_id_fkey, members_account_id_fkey',
  (select string_agg(conname, ', ' order by conname) from pg_constraint
    where connamespace = 'partner'::regnamespace and contype = 'f'
      and (select relnamespace from pg_class where oid = confrelid) <> 'partner'::regnamespace));
select pg_temp.expect('4g the columns that may be null, exactly: every other column of the three tables is NOT NULL',
  'payments.recorded_by_account_id payments.reference',
  (select string_agg(class_row.relname || '.' || attribute_row.attname, ' '
                     order by class_row.relname collate "C", attribute_row.attname collate "C")
     from pg_attribute attribute_row join pg_class class_row on class_row.oid = attribute_row.attrelid
    where class_row.relnamespace = 'partner'::regnamespace
      and class_row.relname in ('payments', 'payment_allocations', 'payment_reversals')
      and attribute_row.attnum > 0 and not attribute_row.attisdropped and not attribute_row.attnotnull));
select pg_temp.expect('4h the indexes: the partial unique one on a reference, the allocations'' key, the reversals'' unique key, the read indexes',
  'payment_allocations_payment_commission_key CREATE UNIQUE INDEX payment_allocations_payment_commission_key ON partner.payment_allocations USING btree (payment_id, commission_id) | '
  || 'payment_reversals_payment_id_key CREATE UNIQUE INDEX payment_reversals_payment_id_key ON partner.payment_reversals USING btree (payment_id) | '
  || 'payments_reference_uq CREATE UNIQUE INDEX payments_reference_uq ON partner.payments USING btree (reference) WHERE (reference IS NOT NULL) | '
  || 'payment_allocations_commission_idx (commission_id), payments_date_idx (payment_date), payments_member_idx (member_id, payment_date) | '
  || 'ec8b03900696edc37d5229eb3c9ffd81',
  (select string_agg(split_part(indexrelid::regclass::text, '.', 2) || ' ' || pg_get_indexdef(indexrelid), ' | '
                     order by indexrelid::regclass::text collate "C")
     from pg_index where indisunique and not indisprimary
      and indrelid::regclass::text in ('partner.payments', 'partner.payment_allocations', 'partner.payment_reversals'))
  || ' | ' || (select string_agg(split_part(indexrelid::regclass::text, '.', 2) || ' '
                                 || substring(pg_get_indexdef(indexrelid) from '\(.*\)$'), ', ' order by indexrelid::regclass::text)
                 from pg_index where not indisunique
                  and indrelid::regclass::text in ('partner.payments', 'partner.payment_allocations', 'partner.payment_reversals'))
  || ' | ' || (select md5(string_agg(index_row.indexrelid::regclass::text || ' ' || pg_get_indexdef(index_row.indexrelid),
                                     chr(10) order by index_row.indexrelid::regclass::text collate "C"))
                 from pg_index index_row
                where index_row.indrelid::regclass::text in ('partner.payments', 'partner.payment_allocations',
                                                             'partner.payment_reversals')));
select pg_temp.expect('4i the 6 triggers (no_truncate before truncate for each statement, append_only before update or delete for each row); 52 in schema partner; no trigger outside schema partner names an E5 table',
  'payment_allocations append_only 27 reject_mutation, payment_allocations no_truncate 34 reject_mutation, '
  || 'payment_reversals append_only 27 reject_mutation, payment_reversals no_truncate 34 reject_mutation, '
  || 'payments append_only 27 reject_mutation, payments no_truncate 34 reject_mutation | 52 | 0',
  (select string_agg(relname || ' ' || tgname || ' ' || tgtype || ' ' || (select proname from pg_proc where oid = tgfoid), ', '
                     order by relname, tgname)
     from pg_trigger join pg_class on pg_class.oid = tgrelid
    where relnamespace = 'partner'::regnamespace and not tgisinternal and tgenabled = 'O' and tgnargs = 0
      and tgqual is null and relname in ('payments', 'payment_allocations', 'payment_reversals'))
  || ' | ' || (select count(*) from pg_trigger join pg_class on pg_class.oid = tgrelid
                where relnamespace = 'partner'::regnamespace and not tgisinternal)
  || ' | ' || (select count(*) from pg_trigger trigger_row join pg_constraint constraint_row on constraint_row.oid = trigger_row.tgconstraint
                where (select relnamespace from pg_class where oid = trigger_row.tgrelid) <> 'partner'::regnamespace
                  and constraint_row.conrelid::regclass::text in ('partner.payments', 'partner.payment_allocations',
                                                                  'partner.payment_reversals')));
select pg_temp.expect('4j every function the owner''s, SECURITY DEFINER, the fixed search_path, a plain function', '106',
  (select count(*)::text from pg_proc where pronamespace = 'partner'::regnamespace and prosecdef and prokind = 'f'
      and proowner = :'e5_owner'::regrole and proconfig = array['search_path=pg_catalog, pg_temp']));
select pg_temp.expect('4j the two replaced: E5''s bodies, still language sql and STABLE, results and argument names as before, grants as before',
  'commission_balance a736b64b5fc6cd99391492eaad851103 sql s TABLE(earned_kobo bigint, allocated_kobo bigint, outstanding_kobo bigint, payment_status text) commission,earned_kobo,allocated_kobo,outstanding_kobo,payment_status | '
  || 'member_totals 52fa178e418117583de2aa49f0c78d08 sql s TABLE(earned_kobo bigint, paid_kobo bigint, outstanding_kobo bigint, facilities integer, onboarded integer) member,earned_kobo,paid_kobo,outstanding_kobo,facilities,onboarded | '
  || :'replaced_acl_before',
  (select string_agg(proname || ' ' || md5(prosrc) || ' ' || (select lanname from pg_language where oid = prolang) || ' '
                     || provolatile::text || ' ' || pg_get_function_result(oid) || ' '
                     || coalesce(array_to_string(proargnames, ','), ''), ' | ' order by proname)
     from pg_proc where pronamespace = 'partner'::regnamespace and proname in ('commission_balance', 'member_totals'))
  || ' | ' || (select string_agg(proname || ' ' || coalesce(proacl::text, ''), ', ' order by proname)
                 from pg_proc where pronamespace = 'partner'::regnamespace
                  and proname in ('commission_balance', 'member_totals')));
-- A function whose ACL is null has the default one (PUBLIC may execute it), so 4j reads that default as runtime-roles
-- does.
select pg_temp.expect('4j EXECUTE: the 66 entry points of section 6 to exactly the two runtimes, no helper to anyone, PUBLIC on none',
  'hid_identity_runtime 66 | hid_schema_test_runtime 66',
  (select string_agg(grantee || ' ' || n, ' | ' order by grantee)
     from (select pg_get_userbyid(acl.grantee) as grantee, count(*) as n
             from pg_proc proc, aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
            where proc.pronamespace = 'partner'::regnamespace and acl.grantee <> proc.proowner and not acl.is_grantable
            group by acl.grantee) granted));
select pg_temp.expect('4j E5''s 13 entry points granted, its 3 helpers to nobody; E5''s functions are plpgsql, its volatility as made',
  'admin_adjust 2 v plpgsql, admin_import 2 v plpgsql, admin_overview 2 s plpgsql, admin_payment_get 2 s plpgsql, '
  || 'admin_payments_list 2 s plpgsql, admin_record_payment 2 v plpgsql, admin_report 2 s plpgsql, '
  || 'admin_reverse_payment 2 v plpgsql, earnings_list 2 s plpgsql, overview 2 s plpgsql, payment_get 2 s plpgsql, '
  || 'payment_json 0 s plpgsql, payments_list 2 s plpgsql, registrations_json 0 s plpgsql, report 2 s plpgsql, '
  || 'report_rows 0 s plpgsql',
  (select string_agg(proname || ' ' || (select count(*) from aclexplode(coalesce(proacl, acldefault('f', proowner))) acl
                                         where acl.grantee <> proowner) || ' '
                     || provolatile::text || ' ' || (select lanname from pg_language where oid = prolang), ', '
                     order by proname)
     from pg_proc where pronamespace = 'partner'::regnamespace
      and proname in ('payment_json', 'registrations_json', 'report_rows', 'overview', 'earnings_list', 'payments_list',
                      'payment_get', 'report', 'admin_overview', 'admin_adjust', 'admin_payments_list',
                      'admin_payment_get', 'admin_record_payment', 'admin_reverse_payment', 'admin_report',
                      'admin_import')));
set local search_path to :e5_path;
select pg_temp.expect('4k no audit row, and no row of auth.accounts, the sealed QA members or of the eleven partner tables watched written by E5',
  :'writes_before', pg_temp.writes());
:runE5
select pg_temp.expect('4l a second run', :'already', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
savepoint piece;
drop function partner.admin_report(text, jsonb);
:runE5
select pg_temp.expect('4m one function dropped: not "already applied"', :'reviewed', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint piece;
drop table partner.payment_reversals;
:runE5
select pg_temp.expect('4m one table dropped: not "already applied"', :'reviewed', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint piece;
\if :e5_superuser
-- As on a new database, where runtime-grants.sql runs after the migrations: hid_schema_test_runtime absent.
select pg_temp.take_e5_away(array[:'e4_commission_balance', :'e4_member_totals']);
reset role;
alter role hid_schema_test_runtime rename to e5_suite_absent_runtime;
set local role :"e5_owner";
:runE5
select pg_temp.expect('4n E5 applies without hid_schema_test_runtime and grants its 13 to hid_identity_runtime alone',
  'applied | hid_identity_runtime 13',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || (select string_agg(grantee || ' ' || n, ' | ')
        from (select pg_get_userbyid(acl.grantee) as grantee, count(*) as n
                from pg_proc proc, aclexplode(proc.proacl) acl
               where proc.pronamespace = 'partner'::regnamespace and acl.grantee <> proc.proowner
                 and proc.proname in ('overview', 'earnings_list', 'payments_list', 'payment_get', 'report',
                                      'admin_overview', 'admin_adjust', 'admin_payments_list', 'admin_payment_get',
                                      'admin_record_payment', 'admin_reverse_payment', 'admin_report', 'admin_import')
               group by acl.grantee) granted));
rollback to savepoint piece;
\endif
select pg_temp.take_e5_away(array[:'e4_commission_balance', :'e4_member_totals']);
select pg_temp.expect('4o E5 taken away again: E2-E4 as reviewed', :'made_none' || ' | ' || :'e234_reviewed',
  pg_temp.made() || ' | ' || pg_temp.e234_state());
lock table ehr.catalog_versions in share mode;
:runE5
select pg_temp.expect('4o while this transaction holds an earlier file''s lock (the dry run''s path), E5 applies in one attempt',
  'applied | ' || :'made_all', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint piece;
select pg_temp.expect('4o back to the E5 of 4a', :'made_all' || ' | 0', pg_temp.made() || ' | ' || (select count(*) from partner.payments));

-- 5. Runtime privileges.
\if :e5_superuser
select pg_temp.expect('5a identity-api executes E5''s entry points (they answer, for no partner and no admin, 403)',
  'HP403 PARTNER_NOT_ALLOWED | HP403 PARTNER_NOT_ALLOWED | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED',
  concat_ws(' | ', pg_temp.go('5a', 'system:auth', 'select partner.payments_list(null, 1, 20)'),
            pg_temp.go('5a', 'system:auth', 'select partner.overview()'),
            pg_temp.go('5a', 'system:auth', 'select partner.admin_payments_list(null, 1, 20)'),
            pg_temp.go('5a', 'system:auth', 'select partner.admin_import(null, null, null, null)')));
select pg_temp.expect('5a identity-api executes no helper of E5 nor the two it replaces, and reads no table of E5',
  '42501 permission denied for function payment_json | 42501 permission denied for function registrations_json | '
  || '42501 permission denied for function report_rows | 42501 permission denied for function commission_balance | '
  || '42501 permission denied for function member_totals | 42501 permission denied for table payments | '
  || '42501 permission denied for table payment_allocations | 42501 permission denied for table payment_reversals',
  concat_ws(' | ',
    pg_temp.go('5a', 'system:auth', 'select partner.payment_json(null, true)'),
    pg_temp.go('5a', 'system:auth', 'select partner.registrations_json(null)'),
    pg_temp.go('5a', 'system:auth', 'select partner.report_rows(null, null, null, true)'),
    pg_temp.go('5a', 'system:auth', 'select to_jsonb(count(*)) from partner.commission_balance(null)'),
    pg_temp.go('5a', 'system:auth', 'select to_jsonb(count(*)) from partner.member_totals(null)'),
    pg_temp.go('5a', 'system:auth', 'select to_jsonb(count(*)) from partner.payments'),
    pg_temp.go('5a', 'system:auth', 'select to_jsonb(count(*)) from partner.payment_allocations'),
    pg_temp.go('5a', 'system:auth', 'select to_jsonb(count(*)) from partner.payment_reversals')));
create function pg_temp.as_role(runtime text, statement text) returns text language plpgsql as $$
declare
  answer text;
  owner_name text := current_user;
begin
  execute format('set local role %I', runtime);
  execute statement into answer;
  execute format('set local role %I', owner_name);
  return 'ok ' || coalesce(answer, 'null');
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
select pg_temp.expect('5b ehr-api and pharmacy-api execute no entry point of E5',
  '42501 permission denied for schema partner | 42501 permission denied for schema partner',
  pg_temp.as_role('hid_ehr_api_runtime', 'select partner.admin_payments_list(null, 1, 20)::text') || ' | '
  || pg_temp.as_role('hid_pharmacy_api_runtime', 'select partner.report(''recorded-payments'', null)::text'));
\else
\echo 'EARN-1 E5 suite: not a superuser session; the runtime cases (5) are skipped'
\endif

-- The matrix: members are made and linked through E2's functions, as identity-api would (the admin accounts were
-- made before 3). Invitation ids 101-199, member accounts 201-299.
select pg_temp.expect('m the partner matrix made and linked: M1 with A1 and A1b, M2 with A2, M3, F3, X, QM with QA1, DZ',
  'ok ok | ok ok | ok | ok ok | ok ok | ok ok | ok ok | ok ok | ok ok | ok ok | ok ok',
  concat_ws(' | ',
    pg_temp.create_member('m m1', 'super', '{"fullName": "Ada Okafor", "email": "e5-m1@example.test", "memberType": "master"}', 101)
      || ' ' || pg_temp.link('l m1', 101, 201, 'm1'),
    pg_temp.create_member('m a1', 'super', jsonb_build_object('fullName', 'Ike Agent', 'email', 'e5-a1@example.test',
      'memberType', 'field', 'parentMemberId', pg_temp.member_of(201)), 102) || ' ' || pg_temp.link('l a1', 102, 202, 'a1'),
    pg_temp.create_member('m a1b', 'super', jsonb_build_object('fullName', 'Uche Resting', 'email', 'e5-a1b@example.test',
      'memberType', 'field', 'parentMemberId', pg_temp.member_of(201)), 103),
    pg_temp.create_member('m m2', 'padmin', '{"fullName": "Bola Adeyemi", "email": "e5-m2@example.test", "memberType": "master"}', 104)
      || ' ' || pg_temp.link('l m2', 104, 204, 'm2'),
    pg_temp.create_member('m a2', 'super', jsonb_build_object('fullName', 'Chidi Eze', 'email', 'e5-a2@example.test',
      'memberType', 'field', 'parentMemberId', pg_temp.member_of(204)), 105) || ' ' || pg_temp.link('l a2', 105, 205, 'a2'),
    pg_temp.create_member('m m3', 'super', '{"fullName": "Ngozi Third", "email": "e5-m3@example.test", "memberType": "master"}', 110)
      || ' ' || pg_temp.link('l m3', 110, 210, 'm3'),
    pg_temp.create_member('m f3', 'super', '{"fullName": "Dayo Bello", "email": "e5-f3@example.test", "memberType": "field"}', 106)
      || ' ' || pg_temp.link('l f3', 106, 206, 'f3'),
    pg_temp.create_member('m x', 'super', '{"fullName": "Efe Inactive", "email": "e5-x@example.test", "memberType": "master"}', 107)
      || ' ' || pg_temp.link('l x', 107, 207, 'x'),
    pg_temp.create_member('m qm', 'super', '{"fullName": "QA Partner Suite", "email": "earn+e5suite1@healthidentitydirectory.com", "memberType": "master", "isQa": true}', 108, true)
      || ' ' || pg_temp.link('l qm', 108, 208, 'qm'),
    pg_temp.create_member('m qa1', 'super', jsonb_build_object('fullName', 'QA Field Suite', 'email', 'earn+e5suite2@healthidentitydirectory.com',
      'memberType', 'field', 'parentMemberId', pg_temp.member_of(208), 'isQa', true), 109, true)
      || ' ' || pg_temp.link('l qa1', 109, 209, 'qa1'),
    pg_temp.create_member('m dz', 'super', '{"fullName": "Gil Disabled", "email": "e5-dz@example.test", "memberType": "field"}', 111)
      || ' ' || pg_temp.link('l dz', 111, 212, 'dz')));
-- M4, an inactive master, and A4, its active agent, as an import leaves them (owner inserts).
insert into auth.accounts (id, subject, email, status) values
  (pg_temp.id(211), pg_temp.s('a4'), 'e5-a4@example.test', 'active');
insert into partner.members (id, full_name, email, member_type, status, source) values
  (pg_temp.id(304), 'Funmi Imported', 'e5-m4@example.test', 'master', 'inactive', 'import');
insert into partner.members (id, full_name, email, member_type, parent_member_id, status, source) values
  (pg_temp.id(305), 'Gozie Imported', 'e5-a4@example.test', 'field', pg_temp.id(304), 'active', 'import');
update partner.members set account_id = pg_temp.id(211), row_version = row_version + 1 where id = pg_temp.id(305);
-- A1's account address as the account holds it, changed since the link: capitals and spaces, and not the member
-- row's address (once linked the account's is authoritative: the payment email and the reports use it lower-cased).
update auth.accounts set email = '  E5-A1-Account@Example.TEST ' where id = pg_temp.id(202);
select pg_temp.member_of(201) as m1, pg_temp.member_of(202) as a1, pg_temp.member_named('Uche Resting') as a1b,
       pg_temp.member_of(204) as m2, pg_temp.member_of(205) as a2, pg_temp.member_of(210) as m3,
       pg_temp.member_of(206) as f3, pg_temp.member_of(207) as x, pg_temp.member_of(208) as qm,
       pg_temp.member_of(209) as qa1, pg_temp.member_of(212) as dz, pg_temp.id(304) as m4, pg_temp.id(305) as a4,
       pg_temp.svc('Hospital EMR') as emr, pg_temp.svc('Laboratory Management') as lab \gset
select pg_temp.expect('m the parents from 400 days ago (as an import brings them), so sales on past days have parents', 'ok ok ok ok ok',
  concat_ws(' ', pg_temp.history(:'a1', :'m1', -400), pg_temp.history(:'a1b', :'m1', -400),
            pg_temp.history(:'a2', :'m2', -400), pg_temp.history(:'qa1', :'qm', -400), pg_temp.history(:'a4', :'m4', -400)));
select pg_temp.expect('m the agreement activated and accepted by every linked active member', 'ok | ok ok ok ok ok ok ok ok ok ok',
  pg_temp.go('activate 1.0', pg_temp.s('super'), format('select partner.admin_agreement_activate(''1.0'', %L, %L)',
    pg_temp.k('activate 1.0'), pg_temp.h('activate 1.0')))
  || ' | ' || concat_ws(' ', pg_temp.accept('accept m1', 'm1'), pg_temp.accept('accept a1', 'a1'), pg_temp.accept('accept m2', 'm2'),
            pg_temp.accept('accept a2', 'a2'), pg_temp.accept('accept m3', 'm3'), pg_temp.accept('accept f3', 'f3'),
            pg_temp.accept('accept x', 'x'), pg_temp.accept('accept qm', 'qm'), pg_temp.accept('accept qa1', 'qa1'),
            pg_temp.accept('accept dz', 'dz')));
select pg_temp.expect('m the rates: direct 10% on EMR for A1, M1, A2, F3, X, QA1 and A4; M1''s and M2''s overrides 2.5%',
  'ok ok ok ok ok ok ok ok ok',
  concat_ws(' ', pg_temp.new_rule('rule a1', :'a1', :'emr', 'direct', 1000), pg_temp.new_rule('rule m1', :'m1', :'emr', 'direct', 1000),
            pg_temp.new_rule('rule m1 o', :'m1', :'emr', 'override', 250), pg_temp.new_rule('rule a2', :'a2', :'emr', 'direct', 1000),
            pg_temp.new_rule('rule m2 o', :'m2', :'emr', 'override', 250), pg_temp.new_rule('rule f3', :'f3', :'emr', 'direct', 1000),
            pg_temp.new_rule('rule x', :'x', :'emr', 'direct', 1000), pg_temp.new_rule('rule qa1', :'qa1', :'emr', 'direct', 1000),
            pg_temp.new_rule('rule a4', :'a4', :'emr', 'direct', 1000)));
-- Leads. M1's team: A1's lead (onboarded, today), A1's laboratory (in progress, the first day of the oldest month the
-- overview shows) and M1's own (new, the last day of the month before that, outside it). A1b has none.
select pg_temp.expect('m the leads', 'ok ok ok ok ok ok ok ok ok',
  concat_ws(' ', pg_temp.admin_lead('lead a1', :'a1', 'Ikeja Suite Clinic', array[:'emr', :'lab']::uuid[], pg_temp.day(0), 'onboarded'),
            pg_temp.admin_lead('lead a1 lab', :'a1', 'Yaba Suite Laboratory', array[:'lab']::uuid[], pg_temp.month_start(5),
                               'in_progress', 'Laboratory'),
            pg_temp.admin_lead('lead m1', :'m1', 'Surulere Suite Hospital', array[:'emr', :'lab']::uuid[], pg_temp.month_start(5) - 1),
            pg_temp.admin_lead('lead a2', :'a2', 'Lekki Suite Clinic', array[:'emr']::uuid[], pg_temp.day(-40), 'onboarded'),
            pg_temp.admin_lead('lead f3', :'f3', 'Ajah Suite Clinic', array[:'emr']::uuid[], pg_temp.day(-40)),
            pg_temp.admin_lead('lead x', :'x', 'Badagry Suite Clinic', array[:'emr']::uuid[], pg_temp.day(-40)),
            pg_temp.admin_lead('lead qa1', :'qa1', 'QA Suite Clinic', array[:'emr']::uuid[], pg_temp.day(-40)),
            pg_temp.admin_lead('lead a4', :'a4', 'Ikorodu Suite Clinic', array[:'emr']::uuid[], pg_temp.day(-40)),
            pg_temp.admin_lead('lead dz', :'dz', 'Epe Suite Clinic', array[:'emr']::uuid[], pg_temp.day(-40))));
select pg_temp.lid('lead a1') as lead_a1, pg_temp.lid('lead a1 lab') as lead_a1_lab, pg_temp.lid('lead m1') as lead_m1,
       pg_temp.lid('lead a2') as lead_a2, pg_temp.lid('lead f3') as lead_f3, pg_temp.lid('lead x') as lead_x,
       pg_temp.lid('lead qa1') as lead_qa1, pg_temp.lid('lead a4') as lead_a4, pg_temp.lid('lead dz') as lead_dz \gset
-- The sales, through the preview and the record: A1's three (C1, C2, C3, oldest first; M1's overrides O1, O2, O3),
-- M1's own (D1), A2's (and M2's override), F3's, X's, QA1's and A4's.
select pg_temp.expect('m the sales recorded', 'ok ok ok ok ok ok ok ok ok',
  concat_ws(' ', pg_temp.sale('sale c1', :'lead_a1', :'emr', 3000000, pg_temp.day(-30)),
            pg_temp.sale('sale c2', :'lead_a1', :'emr', 5000000, pg_temp.day(-20)),
            pg_temp.sale('sale c3', :'lead_a1', :'emr', 2000000, pg_temp.day(-10)),
            pg_temp.sale('sale d1', :'lead_m1', :'emr', 1000000, pg_temp.day(-5)),
            pg_temp.sale('sale a2', :'lead_a2', :'emr', 1000000, pg_temp.day(-5)),
            pg_temp.sale('sale f3', :'lead_f3', :'emr', 1000000, pg_temp.day(-5)),
            pg_temp.sale('sale x', :'lead_x', :'emr', 1000000, pg_temp.day(-5)),
            pg_temp.sale('sale qa1', :'lead_qa1', :'emr', 1000000, pg_temp.day(-5)),
            pg_temp.sale('sale a4', :'lead_a4', :'emr', 1000000, pg_temp.day(-5))));
select pg_temp.commission_of('sale c1', 'direct') as c1, pg_temp.commission_of('sale c2', 'direct') as c2,
       pg_temp.commission_of('sale c3', 'direct') as c3, pg_temp.commission_of('sale c1', 'override') as o1,
       pg_temp.commission_of('sale c2', 'override') as o2, pg_temp.commission_of('sale c3', 'override') as o3,
       pg_temp.commission_of('sale d1', 'direct') as d1, pg_temp.commission_of('sale a2', 'direct') as ca2,
       pg_temp.commission_of('sale a2', 'override') as oa2, pg_temp.commission_of('sale f3', 'direct') as cf3,
       pg_temp.commission_of('sale x', 'direct') as cx, pg_temp.commission_of('sale qa1', 'direct') as cqa1,
       pg_temp.commission_of('sale a4', 'direct') as ca4 \gset
select jsonb_build_object(:'c1', 'C1', :'c2', 'C2', :'c3', 'C3', :'o1', 'O1', :'o2', 'O2', :'o3', 'O3', :'d1', 'D1')::text
       as names \gset
select pg_temp.expect('m X, A1b and DZ''s account set aside: X and A1b inactive, DZ''s account disabled', 'ok ok ok',
  pg_temp.update_member('x off', 'super', :'x', '{"status": "inactive"}') || ' '
  || pg_temp.update_member('a1b off', 'super', :'a1b', '{"status": "inactive"}') || ' '
  || pg_temp.owner_try(format('update auth.accounts set status = ''disabled'' where id = %L', pg_temp.id(212))));
select pg_temp.expect('m the stand-in figures before any payment (E5''s bodies: allocated 0, paid 0)',
  '300000/0/300000/unpaid 500000/0/500000/unpaid 200000/0/200000/unpaid | 1000000/0/1000000/2/1 | 350000/0/350000/1/0',
  concat_ws(' ', pg_temp.balance(:'c1'), pg_temp.balance(:'c2'), pg_temp.balance(:'c3')) || ' | ' || pg_temp.totals(:'a1')
  || ' | ' || pg_temp.totals(:'m1'));

-- 6. Table rules, on owner rows in a savepoint.
savepoint rules;
insert into partner.payments (id, member_id, amount_kobo, payment_date, payment_method, reference, notes, source,
  recorded_by_account_id)
values (pg_temp.id(601), :'a1', 1000, current_date, 'Cash', 'RULE-601', '', 'manual', pg_temp.id(3)),
       (pg_temp.id(604), :'a1', 1000, current_date, 'Cash', null, '', 'import', null);
insert into partner.payment_allocations (id, payment_id, commission_id, amount_kobo, source)
values (pg_temp.id(602), pg_temp.id(601), :'c1', 1000, 'manual');
insert into partner.payment_reversals (id, payment_id, reason, reversed_by_account_id)
values (pg_temp.id(603), pg_temp.id(601), 'Recorded in error', pg_temp.id(3));
select pg_temp.expect('6a TRUNCATE refused on each of the three, even to the owner', 'refused refused refused',
  (select string_agg(case when answer like 'P0001 %' or answer like '55000 %' then 'refused' else answer end, ' ' order by position)
     from unnest(array[pg_temp.owner_try('truncate partner.payment_reversals'),
                       pg_temp.owner_try('truncate partner.payment_allocations'),
                       pg_temp.owner_try('truncate partner.payment_reversals, partner.payment_allocations, partner.payments')])
          with ordinality item(answer, position)));
select pg_temp.expect('6a the truncate triggers are E5''s no_truncate on each table', '3',
  (select count(*)::text from pg_trigger where tgname = 'no_truncate' and tgtype = 34
     and tgrelid in ('partner.payments'::regclass, 'partner.payment_allocations'::regclass, 'partner.payment_reversals'::regclass)));
select pg_temp.expect('6b UPDATE and DELETE refused on each (append-only)', repeat('refused ', 5) || 'refused',
  (select string_agg(case when answer like 'P0001 %' or answer like '55000 %' then 'refused' else answer end, ' ' order by position)
     from unnest(array[
       pg_temp.owner_try(format('update partner.payments set notes = ''x'' where id = %L', pg_temp.id(601))),
       pg_temp.owner_try(format('delete from partner.payments where id = %L', pg_temp.id(604))),
       pg_temp.owner_try(format('update partner.payment_allocations set amount_kobo = 2 where id = %L', pg_temp.id(602))),
       pg_temp.owner_try(format('delete from partner.payment_allocations where id = %L', pg_temp.id(602))),
       pg_temp.owner_try(format('update partner.payment_reversals set reason = ''Recorded twice over'' where id = %L', pg_temp.id(603))),
       pg_temp.owner_try(format('delete from partner.payment_reversals where id = %L', pg_temp.id(603)))]) with ordinality item(answer, position)));
-- A row each CHECK, key or foreign key refuses, named by it (a NOT NULL by its column).
create function pg_temp.check_name(statement text) returns text language plpgsql as $$
declare
  failed_constraint text;
  failed_column text;
begin
  execute statement;
  return 'ok';
exception when check_violation or unique_violation or foreign_key_violation or not_null_violation then
  get stacked diagnostics failed_constraint = constraint_name, failed_column = column_name;
  return sqlstate || ' ' || coalesce(nullif(failed_constraint, ''), nullif(failed_column, ''), sqlerrm);
end
$$;
-- An owner's row of a table from a map of column to SQL literal, one column set to null where nulled names it.
create function pg_temp.owner_row(table_name text, columns jsonb, nulled text default null) returns text language sql as $$
  select pg_temp.check_name(format('insert into %s (%s) values (%s)', table_name,
    (select string_agg(quote_ident(item.key), ', ' order by item.key) from jsonb_each_text(columns) item),
    (select string_agg(case when item.key = nulled then 'null' else item.value end, ', ' order by item.key)
       from jsonb_each_text(columns) item)))
$$;
select jsonb_build_object('member_id', quote_literal(:'a1'), 'amount_kobo', '1', 'payment_date', 'current_date',
         'payment_method', '''Cash''', 'reference', 'null', 'notes', '''''', 'source', '''manual''',
         'recorded_by_account_id', quote_literal(pg_temp.id(3)))::text as payment_row,
       jsonb_build_object('payment_id', quote_literal(pg_temp.id(604)), 'commission_id', quote_literal(:'c2'),
         'amount_kobo', '1', 'source', '''import''')::text as allocation_row,
       jsonb_build_object('payment_id', quote_literal(pg_temp.id(604)), 'reason', '''Recorded in error''',
         'reversed_by_account_id', quote_literal(pg_temp.id(3)))::text as reversal_row \gset
select pg_temp.expect('6c the payment CHECKs (the amount above 0; the method btrimmed, 1-60; a reference null or btrimmed, not blank, at most 200; notes btrimmed, at most 2000; the source; a recorder unless imported)',
  '23514 payments_amount_ck | 23514 payments_amount_ck | 23514 payments_payment_method_ck | 23514 payments_payment_method_ck | '
  || '23514 payments_payment_method_ck | ok | 23514 payments_reference_ck | 23514 payments_reference_ck | '
  || '23514 payments_reference_ck | 23514 payments_notes_ck | 23514 payments_notes_ck | 23514 payments_source_value_ck | '
  || '23514 payments_source_ck | ok',
  concat_ws(' | ',
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"amount_kobo": "0"}'),
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"amount_kobo": "-1"}'),
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"payment_method": "''''"}'),
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || jsonb_build_object('payment_method', quote_literal(repeat('m', 61)))),
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"payment_method": "'' Cash''"}'),
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || jsonb_build_object('payment_method', quote_literal(repeat('m', 60)),
      'reference', quote_literal(repeat('r', 200)), 'notes', quote_literal(repeat('n', 2000)))),
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"reference": "''''"}'),
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"reference": "'' REF''"}'),
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || jsonb_build_object('reference', quote_literal(repeat('r', 201)))),
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || jsonb_build_object('notes', quote_literal(repeat('n', 2001)))),
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"notes": "'' padded''"}'),
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"source": "''other''"}'),
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"recorded_by_account_id": "null"}'),
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"recorded_by_account_id": "null", "source": "''import''"}')));
select pg_temp.expect('6c the allocation and reversal CHECKs (an amount above 0, the source; a reason btrimmed, 10-1000)',
  '23514 payment_allocations_amount_ck | 23514 payment_allocations_amount_ck | 23514 payment_allocations_source_ck | '
  || '23514 payment_reversals_reason_ck | 23514 payment_reversals_reason_ck | 23514 payment_reversals_reason_ck | '
  || '23514 payment_reversals_reason_ck | ok',
  concat_ws(' | ',
    pg_temp.owner_row('partner.payment_allocations', :'allocation_row'::jsonb || '{"amount_kobo": "0"}'),
    pg_temp.owner_row('partner.payment_allocations', :'allocation_row'::jsonb || '{"amount_kobo": "-5"}'),
    pg_temp.owner_row('partner.payment_allocations', :'allocation_row'::jsonb || '{"source": "''other''"}'),
    pg_temp.owner_row('partner.payment_reversals', :'reversal_row'::jsonb || jsonb_build_object('reason', quote_literal(repeat('r', 9)))),
    pg_temp.owner_row('partner.payment_reversals', :'reversal_row'::jsonb || jsonb_build_object('reason', quote_literal(repeat('r', 1001)))),
    pg_temp.owner_row('partner.payment_reversals', :'reversal_row'::jsonb || '{"reason": "'' Recorded in error''"}'),
    pg_temp.owner_row('partner.payment_reversals', :'reversal_row'::jsonb || '{"reason": "''Recorded in error ''"}'),
    pg_temp.owner_row('partner.payment_reversals', :'reversal_row'::jsonb || jsonb_build_object('reason', quote_literal(repeat('r', 10))))));
select pg_temp.expect('6c every column that is not nullable refuses null (23502), one insert each; payments'' reference and recorder may be null',
  'amount_kobo,member_id,notes,payment_date,payment_method,source | amount_kobo,commission_id,payment_id,source | '
  || 'payment_id,reason,reversed_by_account_id | ok ok',
  (select string_agg(split_part(pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"source": "''import''"}', item.key), ' ', 2),
                     ',' order by item.key)
     from jsonb_each(:'payment_row'::jsonb) item where item.key not in ('reference', 'recorded_by_account_id'))
  || ' | ' || (select string_agg(split_part(pg_temp.owner_row('partner.payment_allocations', :'allocation_row'::jsonb, item.key), ' ', 2),
                                 ',' order by item.key) from jsonb_each(:'allocation_row'::jsonb) item)
  || ' | ' || (select string_agg(split_part(pg_temp.owner_row('partner.payment_reversals', :'reversal_row'::jsonb, item.key), ' ', 2),
                                 ',' order by item.key)
                 from jsonb_each(:'reversal_row'::jsonb) item)
  || ' | ' || pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"source": "''import''"}', 'reference')
  || ' ' || pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"source": "''import''"}', 'recorded_by_account_id'));
select pg_temp.expect('6c ids, creation times and notes are filled in when left out', 'ok',
  pg_temp.check_name(format('insert into partner.payments (member_id, amount_kobo, payment_date, payment_method, source) '
    || 'values (%L, 1, current_date, ''Cash'', ''import'') returning id', :'a1')));
select pg_temp.expect('6d the unique backstops: a payment reference twice (as stored, case counts; two nulls and a transaction''s reference allowed), an allocation of one payment to one commission twice, a second reversal of a payment',
  '23505 payments_reference_uq | ok | ok ok | ok ok | 23505 payment_allocations_payment_commission_key | 23505 payment_reversals_payment_id_key',
  concat_ws(' | ',
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"reference": "''RULE-601''"}'),
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"reference": "''rule-601''"}'),
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"reference": "null"}') || ' '
      || pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"reference": "null"}'),
    pg_temp.owner_try(format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, '
      || 'transaction_date, reference, source) values (%L, %L, %L, ''Suite sale'', 10, current_date, ''E5-SHARED'', ''import'')',
      :'lead_a1', :'emr', :'a1'))
      || ' ' || pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || '{"reference": "''E5-SHARED''"}'),
    pg_temp.owner_row('partner.payment_allocations', :'allocation_row'::jsonb || jsonb_build_object('payment_id', quote_literal(pg_temp.id(601)),
      'commission_id', quote_literal(:'c1'))),
    pg_temp.owner_row('partner.payment_reversals', :'reversal_row'::jsonb || jsonb_build_object('payment_id', quote_literal(pg_temp.id(601))))));
select pg_temp.expect('6e the foreign keys (23503): an unknown member, payment or commission',
  '23503 payments_member_id_fkey | 23503 payment_allocations_payment_id_fkey | 23503 payment_allocations_commission_id_fkey | '
  || '23503 payment_reversals_payment_id_fkey',
  concat_ws(' | ',
    pg_temp.owner_row('partner.payments', :'payment_row'::jsonb || jsonb_build_object('member_id', quote_literal(pg_temp.id(999)))),
    pg_temp.owner_row('partner.payment_allocations', :'allocation_row'::jsonb || jsonb_build_object('payment_id', quote_literal(pg_temp.id(999)))),
    pg_temp.owner_row('partner.payment_allocations', :'allocation_row'::jsonb || jsonb_build_object('commission_id', quote_literal(pg_temp.id(999)))),
    pg_temp.owner_row('partner.payment_reversals', :'reversal_row'::jsonb || jsonb_build_object('payment_id', quote_literal(pg_temp.id(999))))));
\if :e5_superuser
-- A member, commission and payment the payment tables name cannot be deleted even past their no_delete and
-- append_only triggers (ON DELETE RESTRICT): the rows made here are named by the payment rows below and by nothing
-- else.
reset role;
alter table partner.members disable trigger no_delete;
alter table partner.commissions disable trigger append_only;
alter table partner.payments disable trigger append_only;
set local role :"e5_owner";
insert into partner.members (id, full_name, email, member_type, source) values
  (pg_temp.id(641), 'Restrict Suite Master', 'e5-restrict@example.test', 'master', 'import');
select pg_temp.owner_commission(642, :'a1', :'lead_a1', :'emr', 500) as restrict_commission \gset
insert into partner.payments (id, member_id, amount_kobo, payment_date, payment_method, source) values
  (pg_temp.id(645), pg_temp.id(641), 1, current_date, 'Cash', 'import'),
  (pg_temp.id(646), :'a1', 1, current_date, 'Cash', 'import'),
  (pg_temp.id(647), :'a1', 1, current_date, 'Cash', 'import');
insert into partner.payment_allocations (payment_id, commission_id, amount_kobo, source) values
  (pg_temp.id(646), :'restrict_commission', 1, 'import');
insert into partner.payment_reversals (payment_id, reason, reversed_by_account_id) values
  (pg_temp.id(647), 'Recorded in error', pg_temp.id(3));
select pg_temp.expect('6e a member, a commission and payments the payment tables name: never deleted (on delete restrict)',
  '23503 payments_member_id_fkey | 23503 payment_allocations_commission_id_fkey | 23503 payment_allocations_payment_id_fkey | '
  || '23503 payment_reversals_payment_id_fkey',
  concat_ws(' | ',
    pg_temp.check_name(format('delete from partner.members where id = %L', pg_temp.id(641))),
    pg_temp.check_name(format('delete from partner.commissions where id = %L', :'restrict_commission')),
    pg_temp.check_name(format('delete from partner.payments where id = %L', pg_temp.id(646))),
    pg_temp.check_name(format('delete from partner.payments where id = %L', pg_temp.id(647)))));
\else
\echo 'EARN-1 E5 suite: not a superuser session; the on-delete-restrict case of 6e is skipped'
\endif
rollback to savepoint rules;

-- 8. admin_adjust (the finance admin). C2 earns 50,000 less from here on (contract 5.6's worked figures).
select pg_temp.rows() as rows_8a \gset
select pg_temp.expect('8a the first adjustment: 201 with the commission''s figures after it, exactly these keys',
  'ok | commissionId earnedKobo id outstandingKobo replayed | ' || :'c2' || ' 450000 450000 false',
  pg_temp.adjust('adjust c2', 'pfinance', :'c2', -50000, '  Corrected sale amount  ') || ' | '
  || (select string_agg(key, ' ' order by key collate "C") from jsonb_object_keys(pg_temp.v('adjust c2')) key) || ' | '
  || concat_ws(' ', pg_temp.v('adjust c2')->>'commissionId', pg_temp.v('adjust c2')->>'earnedKobo',
               pg_temp.v('adjust c2')->>'outstandingKobo', pg_temp.v('adjust c2')->>'replayed'));
select (pg_temp.v('adjust c2')->>'id') as adjustment_c2 \gset
select pg_temp.expect('8a the adjustment row: the amount, the reason btrimmed, manual, the finance admin as recorder',
  '-50000|Corrected sale amount|manual|' || pg_temp.id(3),
  (select concat_ws('|', amount_kobo, reason, source, recorded_by_account_id) from partner.commission_adjustments
    where id = :'adjustment_c2'));
select pg_temp.expect('8a one event adjustment.recorded (platform, finance, scoped to the beneficiary, the adjustment, only the commission and the amount), one audit row (ids and the amount, never the reason), one command',
  'platform ' || pg_temp.id(3) || ' finance ' || :'a1' || ' adjustment ' || :'adjustment_c2' || ' {"amountKobo": -50000, "commissionId": "' || :'c2' || '"} | '
  || 'admin.partner.adjustment.record success platform partner-adjustment ' || :'adjustment_c2'
  || ' {"amountKobo": -50000, "adjustmentId": "' || :'adjustment_c2' || '", "commissionId": "' || :'c2' || '", "partnerMemberId": "' || :'a1' || '"} 1 | '
  || 'admin.partner.adjustment.record ' || :'adjustment_c2',
  (select concat_ws(' ', actor_kind, actor_account_id, scope_kind, scope_member_id, entity_type, entity_id, details)
     from partner.events where correlation_id = pg_temp.corr('adjust c2') and action = 'adjustment.recorded')
  || ' | ' || (select concat_ws(' ', action, outcome, actor_type, resource_type, resource_id, details, count(*) over ())
                 from audit.events where correlation_id = pg_temp.corr('adjust c2'))
  || ' | ' || (select concat_ws(' ', command, resource_id) from partner.commands
                where idempotency_key = pg_temp.k('adjust c2')));
select pg_temp.rows() as rows_8b \gset
select pg_temp.expect('8b the refusals, nothing written: unknown commission 404; a reason under 5 after btrim 422 (a field error, before the commission is looked up); a null or 501-character reason, an amount of 0, null or 2^53 either way, a null commission 400',
  'HP404 COMMISSION_NOT_FOUND | HP422 REASON_TOO_SHORT {"field": "reason", "minLength": 5} | '
  || 'HP422 REASON_TOO_SHORT {"field": "reason", "minLength": 5} | HP422 REASON_TOO_SHORT {"field": "reason", "minLength": 5} | '
  || 'HP400 VALIDATION_FAILED {"field": "reason"} | HP400 VALIDATION_FAILED {"field": "reason"} | '
  || 'HP400 VALIDATION_FAILED {"field": "amountKobo"} | HP400 VALIDATION_FAILED {"field": "amountKobo"} | '
  || 'HP400 VALIDATION_FAILED {"field": "amountKobo"} | HP400 VALIDATION_FAILED {"field": "amountKobo"} | '
  || 'HP400 VALIDATION_FAILED {"field": "commissionId"} | HP422 ADJUSTMENT_BELOW_ALLOCATED {"field": "amountKobo"} | ' || :'rows_8b',
  concat_ws(' | ',
    pg_temp.adjust('8b unknown', 'pfinance', pg_temp.id(999), 100, 'Corrected sale amount'),
    pg_temp.adjust('8b four', 'pfinance', :'c3', 100, 'abcd'),
    pg_temp.adjust('8b padded', 'pfinance', :'c3', 100, '   abcd   '),
    pg_temp.adjust('8b short unknown', 'pfinance', pg_temp.id(999), 100, 'abcd'),
    pg_temp.adjust('8b null reason', 'pfinance', :'c3', 100, null),
    pg_temp.adjust('8b long reason', 'pfinance', :'c3', 100, repeat('r', 501)),
    pg_temp.adjust('8b zero', 'pfinance', :'c3', 0, 'Corrected sale amount'),
    pg_temp.adjust('8b null amount', 'pfinance', :'c3', null, 'Corrected sale amount'),
    pg_temp.adjust('8b 2^53', 'pfinance', :'c3', 9007199254740992, 'Corrected sale amount'),
    pg_temp.adjust('8b -2^53', 'pfinance', :'c3', -9007199254740992, 'Corrected sale amount'),
    pg_temp.adjust('8b null commission', 'pfinance', null, 100, 'Corrected sale amount'),
    pg_temp.adjust('8b below zero', 'pfinance', :'c3', -9007199254740991, 'Corrected sale amount'),
    pg_temp.rows()));
savepoint adjust_codes;
select pg_temp.expect('8b five characters after btrim and 500 are allowed; 8c the codes: the partner admin (no ledger code) and the review admin 403, the super admin allowed',
  'ok ok | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED | ok',
  pg_temp.adjust('8b five', 'pfinance', :'c3', 1, '  abcde  ') || ' ' || pg_temp.adjust('8b 500', 'pfinance', :'c3', 1, repeat('r', 500))
  || ' | ' || pg_temp.adjust('8c padmin', 'padmin', :'c3', 1, 'Corrected sale amount')
  || ' | ' || pg_temp.adjust('8c review', 'review', :'c3', 1, 'Corrected sale amount')
  || ' | ' || pg_temp.adjust('8c super', 'super', :'c3', 1, 'Corrected sale amount'));
rollback to savepoint adjust_codes;

-- 7. The money rules of contract 5.6, step by step (A1: C1 300,000, C2 450,000, C3 200,000, oldest first).
-- A payment's allocation.recorded events in their order, each named by its commission.
create function pg_temp.allocation_events(label text, names jsonb) returns text language sql volatile as $$
  select string_agg(coalesce(names->>(details->>'commissionId'), details->>'commissionId'), ' ' order by created_at, id)
    from partner.events where correlation_id = pg_temp.corr(label) and action = 'allocation.recorded'
$$;
savepoint one_kobo;
select pg_temp.expect('7c 1 kobo pays the oldest commission 1 kobo',
  'ok | C1 1 | 300000/1/299999/partially_paid', pg_temp.pay('7c one', 'pfinance', pg_temp.body(:'a1', 1)) || ' | '
  || pg_temp.allocations(pg_temp.v('7c one')->'body'->'allocations', :'names'::jsonb) || ' | ' || pg_temp.balance(:'c1'));
rollback to savepoint one_kobo;
select pg_temp.expect('7a P1 600,000, oldest first: C1 300,000 then C2 300,000; C3 none',
  'ok | C1 300000, C2 300000 | 300000/300000/0/paid 450000/300000/150000/partially_paid 200000/0/200000/unpaid | 950000/600000/350000/2/1',
  pg_temp.pay('p1', 'pfinance', pg_temp.body(:'a1', 600000, -1)) || ' | '
  || pg_temp.allocations(pg_temp.v('p1')->'body'->'allocations', :'names'::jsonb) || ' | '
  || concat_ws(' ', pg_temp.balance(:'c1'), pg_temp.balance(:'c2'), pg_temp.balance(:'c3')) || ' | ' || pg_temp.totals(:'a1'));
select (pg_temp.v('p1')->'body'->>'id') as p1 \gset
savepoint selected;
select pg_temp.expect('7b selected ids, oldest first whatever the array''s order: [C3, C2] with 200,000 is C2 150,000 then C3 50,000',
  'ok | C2 150000, C3 50000', pg_temp.pay('7b c3 c2', 'pfinance', pg_temp.body(:'a1', 200000), array[:'c3', :'c2']::uuid[]) || ' | '
  || pg_temp.allocations(pg_temp.v('7b c3 c2')->'body'->'allocations', :'names'::jsonb));
rollback to savepoint selected;
select pg_temp.expect('7b a selected commission the money does not reach gets no row: [C3, C2] with 100,000 is C2 100,000 only',
  'ok | C2 100000', pg_temp.pay('7b short', 'pfinance', pg_temp.body(:'a1', 100000), array[:'c3', :'c2']::uuid[]) || ' | '
  || pg_temp.allocations(pg_temp.v('7b short')->'body'->'allocations', :'names'::jsonb));
rollback to savepoint selected;
select pg_temp.rows() as rows_7b \gset
select pg_temp.expect('7b COMMISSION_NOT_ELIGIBLE, naming the first in FIFO order: C1 (nothing outstanding), an unknown id, M1''s override on A1''s payment, C1 before O1, an unknown id last (after C1); nothing written',
  'HP422 COMMISSION_NOT_ELIGIBLE {"field": "commissionIds", "commissionId": "' || :'c1' || '"} | '
  || 'HP422 COMMISSION_NOT_ELIGIBLE {"field": "commissionIds", "commissionId": "' || pg_temp.id(999) || '"} | '
  || 'HP422 COMMISSION_NOT_ELIGIBLE {"field": "commissionIds", "commissionId": "' || :'o1' || '"} | '
  || 'HP422 COMMISSION_NOT_ELIGIBLE {"field": "commissionIds", "commissionId": "' || :'c1' || '"} | '
  || 'HP422 COMMISSION_NOT_ELIGIBLE {"field": "commissionIds", "commissionId": "' || :'c1' || '"} | ' || :'rows_7b',
  concat_ws(' | ',
    pg_temp.pay('7b c1', 'pfinance', pg_temp.body(:'a1', 1), array[:'c3', :'c1']::uuid[]),
    pg_temp.pay('7b unknown', 'pfinance', pg_temp.body(:'a1', 1), array[:'c3', pg_temp.id(999)]::uuid[]),
    pg_temp.pay('7b override', 'pfinance', pg_temp.body(:'a1', 1), array[:'o1', :'c3']::uuid[]),
    pg_temp.pay('7b two', 'pfinance', pg_temp.body(:'a1', 1), array[:'o1', :'c1']::uuid[]),
    pg_temp.pay('7b unknown last', 'pfinance', pg_temp.body(:'a1', 1), array[pg_temp.id(999), :'c1']::uuid[]),
    pg_temp.rows()));
-- FIFO is commissions.created_at, then id: never the sale's day, and on equal creation the lower id first. The
-- allocation.recorded events follow the same order.
select pg_temp.expect('7b oldest first by creation, not by the sale''s day: a sale of 2 days ago (S2) recorded before one of 50 days ago (S50), [S50, S2] with 150,000 is S2 100,000 then S50 50,000',
  'ok ok | ok | S2 100000, S50 50000 | S2 S50',
  pg_temp.sale('7b s2', :'lead_a1', :'emr', 1000000, pg_temp.day(-2)) || ' '
  || pg_temp.sale('7b s50', :'lead_a1', :'emr', 2000000, pg_temp.day(-50))
  || ' | ' || pg_temp.pay('7b by creation', 'pfinance', pg_temp.body(:'a1', 150000),
                          array[pg_temp.commission_of('7b s50', 'direct'), pg_temp.commission_of('7b s2', 'direct')]::uuid[])
  || ' | ' || pg_temp.allocations(pg_temp.v('7b by creation')->'body'->'allocations',
                                  jsonb_build_object(pg_temp.commission_of('7b s2', 'direct'), 'S2',
                                                     pg_temp.commission_of('7b s50', 'direct'), 'S50'))
  || ' | ' || pg_temp.allocation_events('7b by creation', jsonb_build_object(pg_temp.commission_of('7b s2', 'direct'), 'S2',
                                                                            pg_temp.commission_of('7b s50', 'direct'), 'S50')));
rollback to savepoint selected;
-- Two commissions created at the same instant (an import can give them one createdAt), the higher id inserted first.
insert into partner.transactions (id, lead_id, service_id, member_id, description, amount_kobo, transaction_date, source)
values (pg_temp.id(731), :'lead_a1', :'emr', :'a1', 'Suite import', 10000, pg_temp.day(-3), 'import'),
       (pg_temp.id(732), :'lead_a1', :'emr', :'a1', 'Suite import', 10000, pg_temp.day(-3), 'import');
insert into partner.commissions (id, transaction_id, member_id, earning_kind, commission_type, commission_value,
  commission_amount_kobo, source, created_at)
values (pg_temp.id(734), pg_temp.id(731), :'a1', 'direct', 'fixed', 1000, 1000, 'import', '2025-03-01T09:00:00Z'),
       (pg_temp.id(733), pg_temp.id(732), :'a1', 'direct', 'fixed', 1000, 1000, 'import', '2025-03-01T09:00:00Z');
select pg_temp.expect('7b on equal creation the lower id first: [HIGH, LOW] with 1,500 is LOW 1,000 then HIGH 500',
  'ok | LOW 1000, HIGH 500 | LOW HIGH',
  pg_temp.pay('7b tie', 'pfinance', pg_temp.body(:'a1', 1500), array[pg_temp.id(734), pg_temp.id(733)]::uuid[])
  || ' | ' || pg_temp.allocations(pg_temp.v('7b tie')->'body'->'allocations',
                                  jsonb_build_object(pg_temp.id(733), 'LOW', pg_temp.id(734), 'HIGH'))
  || ' | ' || pg_temp.allocation_events('7b tie', jsonb_build_object(pg_temp.id(733), 'LOW', pg_temp.id(734), 'HIGH')));
rollback to savepoint selected;
select pg_temp.expect('7c PAYMENT_EXCEEDS_OUTSTANDING at outstanding + 1 (every commission: 350,001; C3 alone: 200,001; 2^53 - 1), and 2^53 is a 400; nothing written',
  repeat('HP422 PAYMENT_EXCEEDS_OUTSTANDING {"field": "amountKobo"} | ', 3) || 'HP400 VALIDATION_FAILED {"field": "amountKobo"} | ' || :'rows_7b',
  concat_ws(' | ',
    pg_temp.pay('7c fifo over', 'pfinance', pg_temp.body(:'a1', 350001)),
    pg_temp.pay('7c c3 over', 'pfinance', pg_temp.body(:'a1', 200001), array[:'c3']::uuid[]),
    pg_temp.pay('7c most', 'pfinance', pg_temp.body(:'a1', 9007199254740991)),
    pg_temp.pay('7c 2^53', 'pfinance', pg_temp.body(:'a1', 9007199254740992)),
    pg_temp.rows()));
select pg_temp.expect('7c equal to the outstanding is allowed: C3 alone 200,000 (C3 paid)',
  'ok | C3 200000 | 200000/200000/0/paid', pg_temp.pay('7c c3 equal', 'pfinance', pg_temp.body(:'a1', 200000), array[:'c3']::uuid[])
  || ' | ' || pg_temp.allocations(pg_temp.v('7c c3 equal')->'body'->'allocations', :'names'::jsonb) || ' | ' || pg_temp.balance(:'c3'));
rollback to savepoint selected;
select pg_temp.expect('7c equal, every commission: 350,000 is C2 150,000 and C3 200,000; A1 outstanding 0',
  'ok | C2 150000, C3 200000 | 950000/950000/0/2/1', pg_temp.pay('7c fifo equal', 'pfinance', pg_temp.body(:'a1', 350000)) || ' | '
  || pg_temp.allocations(pg_temp.v('7c fifo equal')->'body'->'allocations', :'names'::jsonb) || ' | ' || pg_temp.totals(:'a1'));
rollback to savepoint selected;
select pg_temp.expect('7e adjustments against allocations: C1 -1 refused (below its 300,000 allocated); +10,000 reopens 10,000; C3 -200,001 refused (below 0); -200,000 allowed (earned 0 reads paid)',
  'HP422 ADJUSTMENT_BELOW_ALLOCATED {"field": "amountKobo"} | ok 310000/300000/10000/partially_paid | '
  || 'HP422 ADJUSTMENT_BELOW_ALLOCATED {"field": "amountKobo"} | ok 0/0/0/paid',
  concat_ws(' | ',
    pg_temp.adjust('7e c1 -1', 'pfinance', :'c1', -1, 'Corrected sale amount'),
    pg_temp.adjust('7e c1 +10000', 'pfinance', :'c1', 10000, 'Corrected sale amount') || ' ' || pg_temp.balance(:'c1'),
    pg_temp.adjust('7e c3 -200001', 'pfinance', :'c3', -200001, 'Corrected sale amount'),
    pg_temp.adjust('7e c3 -200000', 'pfinance', :'c3', -200000, 'Corrected sale amount') || ' ' || pg_temp.balance(:'c3')));
rollback to savepoint selected;
select pg_temp.owner_commission(711, :'a1', :'lead_a1', :'emr', 0) as zero_commission,
       pg_temp.owner_commission(713, :'a1', :'lead_a1', :'emr', 100) as hundred_commission \gset
select pg_temp.expect('7d a 0-kobo commission and one adjusted to 0 read paid and are never eligible (named, or by the oldest-first loop)',
  '0/0/0/paid | ok 0/0/0/paid | HP422 COMMISSION_NOT_ELIGIBLE {"field": "commissionIds", "commissionId": "' || :'zero_commission' || '"} | '
  || 'HP422 COMMISSION_NOT_ELIGIBLE {"field": "commissionIds", "commissionId": "' || :'hundred_commission' || '"} | ok | C2 150000, C3 200000',
  concat_ws(' | ', pg_temp.balance(:'zero_commission'),
    pg_temp.adjust('7d to zero', 'pfinance', :'hundred_commission', -100, 'Corrected sale amount') || ' ' || pg_temp.balance(:'hundred_commission'),
    pg_temp.pay('7d zero', 'pfinance', pg_temp.body(:'a1', 1), array[:'zero_commission']::uuid[]),
    pg_temp.pay('7d adjusted', 'pfinance', pg_temp.body(:'a1', 1), array[:'hundred_commission']::uuid[]),
    pg_temp.pay('7d fifo', 'pfinance', pg_temp.body(:'a1', 350000)),
    pg_temp.allocations(pg_temp.v('7d fifo')->'body'->'allocations', :'names'::jsonb)));
rollback to savepoint selected;
select pg_temp.expect('7a P2 250,000, oldest first: C2 150,000 then C3 100,000',
  'ok | C2 150000, C3 100000 | 300000/300000/0/paid 450000/450000/0/paid 200000/100000/100000/partially_paid | 950000/850000/100000/2/1',
  pg_temp.pay('p2', 'pfinance', pg_temp.body(:'a1', 250000)) || ' | '
  || pg_temp.allocations(pg_temp.v('p2')->'body'->'allocations', :'names'::jsonb) || ' | '
  || concat_ws(' ', pg_temp.balance(:'c1'), pg_temp.balance(:'c2'), pg_temp.balance(:'c3')) || ' | ' || pg_temp.totals(:'a1'));
select (pg_temp.v('p2')->'body'->>'id') as p2 \gset
select pg_temp.expect('7a P1 reversed: its allocations stop counting at once',
  'ok | 300000/0/300000/unpaid 450000/150000/300000/partially_paid 200000/100000/100000/partially_paid | 950000/250000/700000/2/1',
  pg_temp.reverse('reverse p1', 'pfinance', :'p1', '  Recorded twice in error  ') || ' | '
  || concat_ws(' ', pg_temp.balance(:'c1'), pg_temp.balance(:'c2'), pg_temp.balance(:'c3')) || ' | ' || pg_temp.totals(:'a1'));
savepoint reversed;
select pg_temp.expect('7f after the reversal a new payment takes C1 first again',
  'ok | C1 1', pg_temp.pay('7f again', 'pfinance', pg_temp.body(:'a1', 1)) || ' | '
  || pg_temp.allocations(pg_temp.v('7f again')->'body'->'allocations', :'names'::jsonb));
rollback to savepoint reversed;
select pg_temp.expect('7e after the reversal C1 -300,000 is allowed (earned 0, allocated 0, paid)', 'ok 0/0/0/paid',
  pg_temp.adjust('7e c1 zero', 'pfinance', :'c1', -300000, 'Corrected sale amount') || ' ' || pg_temp.balance(:'c1'));
rollback to savepoint reversed;
-- P3: an imported payment, only partly allocated (an import can leave that; a manual payment is allocated in full).
insert into partner.payments (id, member_id, amount_kobo, payment_date, payment_method, source, created_at)
values (pg_temp.id(701), :'a1', 100000, pg_temp.day(-60), 'Hub transfer', 'import', clock_timestamp() - interval '60 days');
insert into partner.payment_allocations (payment_id, commission_id, amount_kobo, source)
values (pg_temp.id(701), :'c3', 40000, 'import');
select pg_temp.expect('7a an imported P3 of 100,000 with 40,000 allocated to C3: paid counts the payment, outstanding the allocations',
  '200000/140000/60000/partially_paid | 950000/350000/660000/2/1', pg_temp.balance(:'c3') || ' | ' || pg_temp.totals(:'a1'));
-- The scripted sequence: after each write, no commission and no member is outstanding below 0, and every member's
-- figures agree with its commissions' (outstanding = earned - allocated).
create function pg_temp.sound() returns text language sql volatile as $$
  select case when exists (select 1 from partner.commissions commission_row
                            cross join lateral partner.commission_balance(commission_row.id) balance
                           where balance.outstanding_kobo < 0 or balance.allocated_kobo < 0)
                or exists (select 1 from partner.members member_row
                            cross join lateral partner.member_totals(member_row.id) totals
                           where totals.outstanding_kobo < 0
                              or totals.earned_kobo - totals.outstanding_kobo
                                 <> (select coalesce(sum(balance.allocated_kobo), 0) from partner.commissions commission_row
                                      cross join lateral partner.commission_balance(commission_row.id) balance
                                     where commission_row.member_id = member_row.id))
              then 'unsound' else 'sound' end
$$;
savepoint sequence;
select pg_temp.expect('7e twelve writes, refused or not, and the figures stay sound after each',
  'ok sound | HP422 sound | ok sound | ok sound | HP422 sound | ok sound | ok sound | ok sound | HP422 sound | ok sound | ok sound | HP422 sound',
  concat_ws(' | ',
    split_part(pg_temp.pay('7e s1', 'pfinance', pg_temp.body(:'m1', 200000)), ' ', 1) || ' ' || pg_temp.sound(),
    split_part(pg_temp.adjust('7e s2', 'pfinance', :'o1', -75000, 'Corrected sale amount'), ' ', 1) || ' ' || pg_temp.sound(),
    split_part(pg_temp.adjust('7e s3', 'pfinance', :'o3', -50000, 'Corrected sale amount'), ' ', 1) || ' ' || pg_temp.sound(),
    split_part(pg_temp.pay('7e s4', 'pfinance', pg_temp.body(:'m1', 100000)), ' ', 1) || ' ' || pg_temp.sound(),
    split_part(pg_temp.pay('7e s5', 'pfinance', pg_temp.body(:'m1', 50001)), ' ', 1) || ' ' || pg_temp.sound(),
    split_part(pg_temp.reverse('7e s6', 'pfinance', (pg_temp.v('7e s1')->'body'->>'id')::uuid, 'Recorded in error, sorry'), ' ', 1)
      || ' ' || pg_temp.sound(),
    split_part(pg_temp.adjust('7e s7', 'pfinance', :'o1', -1, 'Corrected sale amount'), ' ', 1) || ' ' || pg_temp.sound(),
    split_part(pg_temp.pay('7e s8', 'pfinance', pg_temp.body(:'m1', 74999), array[:'o1']::uuid[]), ' ', 1) || ' ' || pg_temp.sound(),
    split_part(pg_temp.adjust('7e s9', 'pfinance', :'o1', -2, 'Corrected sale amount'), ' ', 1) || ' ' || pg_temp.sound(),
    split_part(pg_temp.pay('7e s10', 'pfinance', pg_temp.body(:'a1', 660000)), ' ', 1) || ' ' || pg_temp.sound(),
    split_part(pg_temp.adjust('7e s11', 'pfinance', :'c2', 5, 'Corrected sale amount'), ' ', 1) || ' ' || pg_temp.sound(),
    split_part(pg_temp.pay('7e s12', 'pfinance', pg_temp.body(:'a1', 6)), ' ', 1) || ' ' || pg_temp.sound()));
rollback to savepoint sequence;

-- 9. admin_record_payment and its notify envelope.
select pg_temp.rows() as rows_9a \gset
select pg_temp.expect('9a the request''s own checks, 400 with the field, nothing written',
  'payment | payment | zzz | commissionIds | memberId | memberId | amountKobo | amountKobo | amountKobo | amountKobo | amountKobo | '
  || 'paymentDate | paymentDate | paymentDate | paymentMethod | paymentMethod | paymentMethod | reference | reference | notes | notes | '
  || 'commissionIds | commissionIds | commissionIds | ' || :'rows_9a',
  concat_ws(' | ',
    (select string_agg(coalesce(substring(answer from '"field": "([^"]+)"'), answer), ' | ' order by position)
       from unnest(array[
         pg_temp.pay('9a null', 'pfinance', null),
         pg_temp.pay('9a array', 'pfinance', '[]'),
         pg_temp.pay('9a key', 'pfinance', pg_temp.body(:'a1', 1, 0, '{"zzz": 1}')),
         pg_temp.pay('9a ids in body', 'pfinance', pg_temp.body(:'a1', 1, 0, jsonb_build_object('commissionIds', jsonb_build_array(:'c3')))),
         pg_temp.pay('9a member', 'pfinance', pg_temp.body(:'a1', 1) || '{"memberId": "not-a-uuid"}'),
         pg_temp.pay('9a no member', 'pfinance', pg_temp.body(:'a1', 1) - 'memberId'),
         pg_temp.pay('9a half', 'pfinance', pg_temp.body(:'a1', 1.5)),
         pg_temp.pay('9a text', 'pfinance', pg_temp.body(:'a1', 1) || '{"amountKobo": "10"}'),
         pg_temp.pay('9a zero', 'pfinance', pg_temp.body(:'a1', 0)),
         pg_temp.pay('9a negative', 'pfinance', pg_temp.body(:'a1', -1)),
         pg_temp.pay('9a 2^53', 'pfinance', pg_temp.body(:'a1', 9007199254740992)),
         pg_temp.pay('9a no day', 'pfinance', pg_temp.body(:'a1', 1) || '{"paymentDate": "2026-02-30"}'),
         pg_temp.pay('9a day number', 'pfinance', pg_temp.body(:'a1', 1) || '{"paymentDate": 20260101}'),
         pg_temp.pay('9a day form', 'pfinance', pg_temp.body(:'a1', 1) || '{"paymentDate": "2026-1-1"}'),
         pg_temp.pay('9a blank method', 'pfinance', pg_temp.body(:'a1', 1) || '{"paymentMethod": "   "}'),
         pg_temp.pay('9a long method', 'pfinance', pg_temp.body(:'a1', 1) || jsonb_build_object('paymentMethod', repeat('m', 61))),
         pg_temp.pay('9a no method', 'pfinance', pg_temp.body(:'a1', 1) - 'paymentMethod'),
         pg_temp.pay('9a long reference', 'pfinance', pg_temp.body(:'a1', 1) || jsonb_build_object('reference', repeat('r', 201))),
         pg_temp.pay('9a reference number', 'pfinance', pg_temp.body(:'a1', 1) || '{"reference": 5}'),
         pg_temp.pay('9a long notes', 'pfinance', pg_temp.body(:'a1', 1) || jsonb_build_object('notes', repeat('n', 2001))),
         pg_temp.pay('9a null notes', 'pfinance', pg_temp.body(:'a1', 1) || '{"notes": null}'),
         pg_temp.pay('9a empty ids', 'pfinance', pg_temp.body(:'a1', 1), array[]::uuid[]),
         pg_temp.pay('9a null id', 'pfinance', pg_temp.body(:'a1', 1), array[:'c3', null]::uuid[]),
         pg_temp.pay('9a repeated id', 'pfinance', pg_temp.body(:'a1', 1), array[:'c3', :'c3']::uuid[])]) with ordinality item(answer, position)),
    pg_temp.rows()));
select pg_temp.expect('9b the state refusals: an unknown member 404; Lagos tomorrow 422 DATE_IN_FUTURE; two faults answer the first, in 6.4''s order (member, day, commissions, amount); nothing written',
  'HP404 MEMBER_NOT_FOUND | HP422 DATE_IN_FUTURE {"field": "paymentDate"} | HP404 MEMBER_NOT_FOUND | '
  || 'HP422 DATE_IN_FUTURE {"field": "paymentDate"} | HP422 COMMISSION_NOT_ELIGIBLE {"field": "commissionIds", "commissionId": "' || :'o1' || '"} | '
  || :'rows_9a',
  concat_ws(' | ',
    pg_temp.pay('9b unknown', 'pfinance', pg_temp.body(pg_temp.id(999), 1)),
    pg_temp.pay('9b tomorrow', 'pfinance', pg_temp.body(:'a1', 1, 1)),
    pg_temp.pay('9b unknown tomorrow', 'pfinance', pg_temp.body(pg_temp.id(999), 1, 1)),
    pg_temp.pay('9b tomorrow ineligible', 'pfinance', pg_temp.body(:'a1', 1, 1), array[:'o1']::uuid[]),
    pg_temp.pay('9b ineligible over', 'pfinance', pg_temp.body(:'a1', 999999999), array[:'o1']::uuid[]),
    pg_temp.rows()));
-- The day is Lagos's, whatever the session's time zone (a session far east of Lagos may be on Lagos's tomorrow, one
-- far west on Lagos's yesterday).
savepoint zones;
set local TimeZone = 'Pacific/Kiritimati';
select pg_temp.expect('9b Lagos tomorrow refused in a session at UTC+14', 'HP422 DATE_IN_FUTURE {"field": "paymentDate"}',
  pg_temp.pay('9b kiritimati', 'pfinance', pg_temp.body(:'a1', 1, 1)));
set local TimeZone = 'Pacific/Pago_Pago';
select pg_temp.expect('9b Lagos tomorrow refused, and Lagos today allowed, in a session at UTC-11',
  'HP422 DATE_IN_FUTURE {"field": "paymentDate"} | ok',
  pg_temp.pay('9b pago pago', 'pfinance', pg_temp.body(:'a1', 1, 1)) || ' | ' || pg_temp.pay('9b pago today', 'pfinance', pg_temp.body(:'a1', 1, 0)));
rollback to savepoint zones;
select pg_temp.expect('9c the first call: the payment (manual, method, reference and notes btrimmed, the finance admin as recorder) and its allocation, oldest first',
  'ok | O1 50000 | 50000|Bank transfer|E5-REF-1|Paid in person|manual|' || pg_temp.id(3),
  pg_temp.pay('pm1', 'pfinance', pg_temp.body(:'m1', 50000, -2, '{"paymentMethod": "  Bank transfer ", "reference": "  E5-REF-1  ", "notes": "  Paid in person  "}'))
  || ' | ' || pg_temp.allocations(pg_temp.v('pm1')->'body'->'allocations', :'names'::jsonb)
  || ' | ' || pg_temp.q(format('select concat_ws(''|'', amount_kobo, payment_method, reference, notes, source, recorded_by_account_id) '
                                 || 'from partner.payments where id = %L', pg_temp.v('pm1')->'body'->>'id')));
select (pg_temp.v('pm1')->'body'->>'id') as pm1 \gset
select pg_temp.expect('9c its events: payment.recorded (finance, the payee, the payment; the amount and the count) and one allocation.recorded per allocation (finance, the payee, the allocation; the payment, the commission and the amount); one audit row (ids, the amount and the count; never the method, reference or notes); one command',
  'payment.recorded platform finance ' || :'m1' || ' payment ' || :'pm1' || ' {"amountKobo": 50000, "allocations": 1} | '
  || 'allocation.recorded platform finance ' || :'m1' || ' allocation {"paymentId": "' || :'pm1' || '", "amountKobo": 50000, "commissionId": "' || :'o1' || '"} | '
  || 'admin.partner.payment.record partner-payment ' || :'pm1' || ' {"paymentId": "' || :'pm1' || '", "amountKobo": 50000, "allocations": 1, "partnerMemberId": "' || :'m1' || '"} 1 | '
  || 'admin.partner.payment.record ' || :'pm1',
  (select string_agg(concat_ws(' ', action, actor_kind, scope_kind, scope_member_id, entity_type,
                               case when action = 'payment.recorded' then entity_id::text end, details), ' | '
                     order by action desc)
     from partner.events where correlation_id = pg_temp.corr('pm1'))
  || ' | ' || (select concat_ws(' ', action, resource_type, resource_id, details, count(*) over ())
                 from audit.events where correlation_id = pg_temp.corr('pm1'))
  || ' | ' || (select concat_ws(' ', command, resource_id) from partner.commands where idempotency_key = pg_temp.k('pm1')));
select pg_temp.expect('9c the allocation.recorded event names the allocation row',
  'true', (select (entity_id = (select id from partner.payment_allocations where payment_id = :'pm1'))::text
             from partner.events where correlation_id = pg_temp.corr('pm1') and action = 'allocation.recorded'));
select pg_temp.expect('9d the envelope exactly: body {id, allocations [{commissionId, amountKobo}], replayed false}, notify {paymentId, recipient}; the recipient the payee''s account email (A1''s lower-cased and trimmed); no amount in notify',
  'body notify | allocations id replayed | amountKobo commissionId | paymentId recipient | ' || :'pm1' || ' e5-m1@example.test false | '
  || :'p2' || ' e5-a1-account@example.test',
  (select string_agg(key, ' ' order by key collate "C") from jsonb_object_keys(pg_temp.v('pm1')) key)
  || ' | ' || (select string_agg(key, ' ' order by key collate "C") from jsonb_object_keys(pg_temp.v('pm1')->'body') key)
  || ' | ' || (select string_agg(key, ' ' order by key collate "C") from jsonb_object_keys(pg_temp.v('pm1')->'body'->'allocations'->0) key)
  || ' | ' || (select string_agg(key, ' ' order by key collate "C") from jsonb_object_keys(pg_temp.v('pm1')->'notify') key)
  || ' | ' || concat_ws(' ', pg_temp.v('pm1')->'notify'->>'paymentId', pg_temp.v('pm1')->'notify'->>'recipient',
                        pg_temp.v('pm1')->'body'->>'replayed')
  || ' | ' || concat_ws(' ', pg_temp.v('p2')->'notify'->>'paymentId', pg_temp.v('p2')->'notify'->>'recipient'));
savepoint ref_cases;
select pg_temp.expect('9b REFERENCE_IN_USE for the same reference again (also padded); another case, a blank one (stored as null) and a transaction''s reference are allowed',
  'HP409 REFERENCE_IN_USE | HP409 REFERENCE_IN_USE | ok | ok null | ok ok',
  concat_ws(' | ',
    pg_temp.pay('9b ref', 'pfinance', pg_temp.body(:'m1', 1, 0, '{"reference": "E5-REF-1"}')),
    pg_temp.pay('9b ref padded', 'pfinance', pg_temp.body(:'m1', 1, 0, '{"reference": " E5-REF-1 "}')),
    pg_temp.pay('9b ref case', 'pfinance', pg_temp.body(:'m1', 1, 0, '{"reference": "e5-ref-1"}')),
    pg_temp.pay('9b ref blank', 'pfinance', pg_temp.body(:'m1', 1, 0, '{"reference": "   "}')) || ' '
      || coalesce(pg_temp.q(format('select reference from partner.payments where id = %L', pg_temp.v('9b ref blank')->'body'->>'id')), 'null'),
    pg_temp.owner_try(format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, '
      || 'transaction_date, reference, source) values (%L, %L, %L, ''Suite sale'', 10, current_date, ''E5-TXN-REF'', ''import'')',
      :'lead_m1', :'emr', :'m1'))
      || ' ' || pg_temp.pay('9b ref transaction', 'pfinance', pg_temp.body(:'m1', 1, 0, '{"reference": "E5-TXN-REF"}'))));
rollback to savepoint ref_cases;
select pg_temp.owner_commission(721, :'a1b', :'lead_m1', :'emr', 30000) as ca1b \gset
select pg_temp.expect('9e payments to an inactive master (X), an agent under an inactive master (A4), a QA agent and a member with no account are allowed (money already paid outside HID); the QA agent''s email goes to its QA address; no account, no recipient',
  'ok ok ok ok | earn+e5suite2@healthidentitydirectory.com | null | e5-x@example.test',
  concat_ws(' ', pg_temp.pay('px', 'pfinance', pg_temp.body(:'x', 100000, -3)), pg_temp.pay('pa4', 'pfinance', pg_temp.body(:'a4', 50000, -3)),
            pg_temp.pay('pqa1', 'pfinance', pg_temp.body(:'qa1', 100000, -3, '{"reference": "E5-QA-REF"}')),
            pg_temp.pay('pa1b', 'pfinance', pg_temp.body(:'a1b', 30000, -3)))
  || ' | ' || (pg_temp.v('pqa1')->'notify'->>'recipient') || ' | ' || coalesce(pg_temp.v('pa1b')->'notify'->>'recipient', 'null')
  || ' | ' || (pg_temp.v('px')->'notify'->>'recipient'));
select (pg_temp.v('pqa1')->'body'->>'id') as pqa1, (pg_temp.v('px')->'body'->>'id') as px \gset
savepoint pay_codes;
select pg_temp.expect('9f the codes: the partner admin (no ledger code) and the review admin 403, the super admin allowed',
  'HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED | ok',
  concat_ws(' | ', pg_temp.pay('9f padmin', 'padmin', pg_temp.body(:'a2', 1)), pg_temp.pay('9f review', 'review', pg_temp.body(:'a2', 1)),
            pg_temp.pay('9f super', 'super', pg_temp.body(:'a2', 1))));
rollback to savepoint pay_codes;

-- 10. admin_reverse_payment (P1 was reversed in 7).
select pg_temp.expect('10a the answer: {paymentId, reversedAt, replayed} and no notify; the reversal row (the reason btrimmed, the finance admin); payment.reversed (finance, the payee, the payment; the reversal and the amount); one audit row without the reason',
  'paymentId replayed reversedAt | ' || :'p1' || ' false true | Recorded twice in error ' || pg_temp.id(3) || ' | '
  || 'payment.reversed platform finance ' || :'a1' || ' payment ' || :'p1' || ' 600000 true | '
  || 'admin.partner.payment.reverse partner-payment ' || :'p1' || ' amountKobo partnerMemberId paymentId reversalId 1',
  (select string_agg(key, ' ' order by key collate "C") from jsonb_object_keys(pg_temp.v('reverse p1')) key)
  || ' | ' || concat_ws(' ', pg_temp.v('reverse p1')->>'paymentId', pg_temp.v('reverse p1')->>'replayed',
                        (pg_temp.v('reverse p1')->>'reversedAt' = (select to_char(created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
                                                                     from partner.payment_reversals where payment_id = :'p1'))::text)
  || ' | ' || (select concat_ws(' ', reason, reversed_by_account_id) from partner.payment_reversals where payment_id = :'p1')
  || ' | ' || (select concat_ws(' ', action, actor_kind, scope_kind, scope_member_id, entity_type, entity_id, details->>'amountKobo',
                                (details->>'reversalId' = (select id::text from partner.payment_reversals where payment_id = :'p1'))::text)
                 from partner.events where correlation_id = pg_temp.corr('reverse p1'))
  || ' | ' || (select concat_ws(' ', action, resource_type, resource_id,
                                (select string_agg(key, ' ' order by key collate "C") from jsonb_object_keys(details) key), count(*) over ())
                 from audit.events where correlation_id = pg_temp.corr('reverse p1')));
select pg_temp.rows() as rows_10b \gset
select pg_temp.expect('10b the refusals, nothing written: unknown 404; reversed already 409; a reason of 9 after btrim 422 (a field error, before the payment is looked up); null and 1001 400; a null payment 400; the codes',
  'HP404 PAYMENT_NOT_FOUND | HP409 PAYMENT_ALREADY_REVERSED | HP422 REASON_TOO_SHORT {"field": "reason", "minLength": 10} | '
  || 'HP422 REASON_TOO_SHORT {"field": "reason", "minLength": 10} | HP400 VALIDATION_FAILED {"field": "reason"} | '
  || 'HP400 VALIDATION_FAILED {"field": "reason"} | HP400 VALIDATION_FAILED {"field": "paymentId"} | HP403 PERMISSION_DENIED | '
  || 'HP403 PERMISSION_DENIED | ' || :'rows_10b',
  concat_ws(' | ',
    pg_temp.reverse('10b unknown', 'pfinance', pg_temp.id(999), 'Recorded in error'),
    pg_temp.reverse('10b again', 'pfinance', :'p1', 'Recorded in error'),
    pg_temp.reverse('10b short', 'pfinance', :'p2', '   123456789   '),
    pg_temp.reverse('10b short unknown', 'pfinance', pg_temp.id(999), '123456789'),
    pg_temp.reverse('10b null', 'pfinance', :'p2', null),
    pg_temp.reverse('10b long', 'pfinance', :'p2', repeat('r', 1001)),
    pg_temp.reverse('10b no payment', 'pfinance', null, 'Recorded in error'),
    pg_temp.reverse('10b padmin', 'padmin', :'p2', 'Recorded in error'),
    pg_temp.reverse('10b review', 'review', :'p2', 'Recorded in error'),
    pg_temp.rows()));
savepoint reverse_ten;
select pg_temp.expect('10b ten characters after btrim and 1000 are allowed (each payment once)', 'ok ok',
  pg_temp.reverse('10b ten', 'pfinance', :'p2', '  1234567890  ') || ' '
  || pg_temp.reverse('10b thousand', 'super', :'pm1', repeat('r', 1000)));
rollback to savepoint reverse_ten;

-- 11. The payment lists and reads.
-- A list's items in one line: each item's id named where it is one of names, else the id.
create function pg_temp.listed(answer jsonb, names jsonb, id_key text default 'id') returns text language sql as $$
  select coalesce(string_agg(coalesce(names->>(item->>id_key), item->>id_key), ' ' order by position), 'none')
         || ' / ' || coalesce(answer->>'total', '-')
    from jsonb_array_elements(coalesce(answer->'items', answer->'rows')) with ordinality listed(item, position)
$$;
select jsonb_build_object(:'p1', 'P1', :'p2', 'P2', pg_temp.id(701), 'P3', :'pm1', 'PM1', :'px', 'PX', :'pqa1', 'PQA1',
         pg_temp.v('pa4')->'body'->>'id', 'PA4', pg_temp.v('pa1b')->'body'->>'id', 'PA1B',
         :'c1', 'C1', :'c2', 'C2', :'c3', 'C3', :'o1', 'O1', :'o2', 'O2', :'o3', 'O3', :'d1', 'D1')::text as names \gset
select pg_temp.expect('11a payments_list: A1 its own only, newest first (a reversed one listed); M1 its own only (never its agent''s); from, to and paging; an unknown key 400',
  'ok P2 P1 P3 / 3 | ok PM1 / 1 | ok P2 P1 / 2 | ok P3 / 1 | ok P1 / 3 | HP400 VALIDATION_FAILED {"field": "memberId"} | '
  || 'HP400 VALIDATION_FAILED {"field": "from"} | HP400 VALIDATION_FAILED {"field": "pageSize"} | HP400 VALIDATION_FAILED {"field": "filters"}',
  concat_ws(' | ',
    pg_temp.call('11a a1', 'a1', 'select partner.payments_list(null, 1, 20)') || ' ' || pg_temp.listed(pg_temp.v('11a a1'), :'names'::jsonb),
    pg_temp.call('11a m1', 'm1', 'select partner.payments_list(''{}'', 1, 20)') || ' ' || pg_temp.listed(pg_temp.v('11a m1'), :'names'::jsonb),
    pg_temp.call('11a from', 'a1', format('select partner.payments_list(%L, 1, 20)', jsonb_build_object('from', pg_temp.today(-1))))
      || ' ' || pg_temp.listed(pg_temp.v('11a from'), :'names'::jsonb),
    pg_temp.call('11a to', 'a1', format('select partner.payments_list(%L, 1, 20)', jsonb_build_object('to', pg_temp.today(-2))))
      || ' ' || pg_temp.listed(pg_temp.v('11a to'), :'names'::jsonb),
    pg_temp.call('11a page', 'a1', 'select partner.payments_list(null, 2, 1)') || ' ' || pg_temp.listed(pg_temp.v('11a page'), :'names'::jsonb),
    pg_temp.call('11a key', 'a1', format('select partner.payments_list(%L, 1, 20)', jsonb_build_object('memberId', :'a1'))),
    pg_temp.call('11a day', 'a1', 'select partner.payments_list(''{"from": "2026-02-30"}'', 1, 20)'),
    pg_temp.call('11a size', 'a1', 'select partner.payments_list(null, 1, 201)'),
    pg_temp.call('11a array', 'a1', 'select partner.payments_list(''[]'', 1, 20)')));
select pg_temp.expect('11a PaymentRow exactly its seven keys, an allocation its six; P1 reversed with its allocations as recorded, oldest commission first; never the notes or the recorder',
  'allocations amountKobo id paymentDate paymentMethod reference reversed | amountKobo commissionId earningKind leadName serviceName transactionDate | '
  || 'true C1 300000 Ikeja Suite Clinic Hospital EMR direct ' || pg_temp.today(-30) || ', C2 300000 Ikeja Suite Clinic Hospital EMR direct '
  || pg_temp.today(-20) || ' | false 250000',
  (select string_agg(key, ' ' order by key collate "C") from jsonb_object_keys(pg_temp.v('11a a1')->'items'->1) key)
  || ' | ' || (select string_agg(key, ' ' order by key collate "C") from jsonb_object_keys(pg_temp.v('11a a1')->'items'->1->'allocations'->0) key)
  || ' | ' || (pg_temp.v('11a a1')->'items'->1->>'reversed') || ' '
  || (select string_agg(concat_ws(' ', :'names'::jsonb->>(item->>'commissionId'), item->>'amountKobo', item->>'leadName',
                                  item->>'serviceName', item->>'earningKind', item->>'transactionDate'), ', ' order by position)
        from jsonb_array_elements(pg_temp.v('11a a1')->'items'->1->'allocations') with ordinality listed(item, position))
  || ' | ' || (pg_temp.v('11a a1')->'items'->0->>'reversed') || ' ' || (pg_temp.v('11a a1')->'items'->0->>'amountKobo'));
select pg_temp.expect('11b payment_get: its own 200; another member''s 404 (M1 on its agent''s, M2 across networks, A1 up to its master, QA and real never cross); unknown 404; null 400',
  'ok P2 | HP404 PAYMENT_NOT_FOUND | HP404 PAYMENT_NOT_FOUND | HP404 PAYMENT_NOT_FOUND | HP404 PAYMENT_NOT_FOUND | '
  || 'HP404 PAYMENT_NOT_FOUND | HP404 PAYMENT_NOT_FOUND | HP400 VALIDATION_FAILED {"field": "paymentId"}',
  concat_ws(' | ',
    pg_temp.call('11b own', 'a1', format('select partner.payment_get(%L)', :'p2')) || ' ' || (:'names'::jsonb->>(pg_temp.v('11b own')->>'id')),
    pg_temp.call('11b master', 'm1', format('select partner.payment_get(%L)', :'p2')),
    pg_temp.call('11b other network', 'm2', format('select partner.payment_get(%L)', :'p2')),
    pg_temp.call('11b up', 'a1', format('select partner.payment_get(%L)', :'pm1')),
    pg_temp.call('11b qa on real', 'qa1', format('select partner.payment_get(%L)', :'p2')),
    pg_temp.call('11b real on qa', 'a1', format('select partner.payment_get(%L)', :'pqa1')),
    pg_temp.call('11b unknown', 'a1', format('select partner.payment_get(%L)', pg_temp.id(999))),
    pg_temp.call('11b null', 'a1', 'select partner.payment_get(null)')));
select pg_temp.expect('11b payment_get''s row is payment_json''s, the PaymentRow; the admin''s the AdminPaymentRow',
  'true true', ((pg_temp.v('11b own') = partner.payment_json(:'p2', false))
                and not (pg_temp.v('11b own') ? 'notes'))::text || ' '
               || (partner.payment_json(:'p2', true) ?& array['memberId', 'memberName', 'notes', 'source', 'recordedByAccountId', 'createdAt', 'reversal'])::text);
select pg_temp.expect('11c earnings_list: A1 its own (newest transaction first); M1 its own (never its agent''s); earningKind, paymentStatus, from and to; 400s; EarningRow''s 16 keys',
  'ok C3 C2 C1 / 3 | ok D1 O3 O2 O1 / 4 | ok O3 O2 O1 / 3 | ok C1 / 1 | ok C3 / 1 | ok C1 / 1 | ok O1 / 1 | '
  || 'HP400 VALIDATION_FAILED {"field": "earningKind"} | HP400 VALIDATION_FAILED {"field": "paymentStatus"} | HP400 VALIDATION_FAILED {"field": "q"} | 16',
  concat_ws(' | ',
    pg_temp.call('11c a1', 'a1', 'select partner.earnings_list(null, 1, 20)') || ' ' || pg_temp.listed(pg_temp.v('11c a1'), :'names'::jsonb, 'commissionId'),
    pg_temp.call('11c m1', 'm1', 'select partner.earnings_list(null, 1, 20)') || ' ' || pg_temp.listed(pg_temp.v('11c m1'), :'names'::jsonb, 'commissionId'),
    pg_temp.call('11c kind', 'm1', 'select partner.earnings_list(''{"earningKind": "override"}'', 1, 20)')
      || ' ' || pg_temp.listed(pg_temp.v('11c kind'), :'names'::jsonb, 'commissionId'),
    pg_temp.call('11c unpaid', 'a1', 'select partner.earnings_list(''{"paymentStatus": "unpaid"}'', 1, 20)')
      || ' ' || pg_temp.listed(pg_temp.v('11c unpaid'), :'names'::jsonb, 'commissionId'),
    pg_temp.call('11c from', 'a1', format('select partner.earnings_list(%L, 1, 20)', jsonb_build_object('from', pg_temp.today(-15))))
      || ' ' || pg_temp.listed(pg_temp.v('11c from'), :'names'::jsonb, 'commissionId'),
    pg_temp.call('11c to', 'a1', format('select partner.earnings_list(%L, 1, 20)', jsonb_build_object('to', pg_temp.today(-25))))
      || ' ' || pg_temp.listed(pg_temp.v('11c to'), :'names'::jsonb, 'commissionId'),
    pg_temp.call('11c partly', 'm1', 'select partner.earnings_list(''{"paymentStatus": "partially_paid"}'', 1, 20)')
      || ' ' || pg_temp.listed(pg_temp.v('11c partly'), :'names'::jsonb, 'commissionId'),
    pg_temp.call('11c bad kind', 'a1', 'select partner.earnings_list(''{"earningKind": "both"}'', 1, 20)'),
    pg_temp.call('11c bad status', 'a1', 'select partner.earnings_list(''{"paymentStatus": "settled"}'', 1, 20)'),
    pg_temp.call('11c key', 'a1', 'select partner.earnings_list(''{"q": "x"}'', 1, 20)'),
    (select count(*)::text from jsonb_object_keys(pg_temp.v('11c a1')->'items'->0))));
select pg_temp.expect('11d admin_payments_list: QA payees left out by default, in with includeQa; memberId (the payee), from and to, q (the reference or the method, any case); 400s',
  'ok P2 P1 PM1 PA1B PA4 PX P3 / 7 | ok P2 P1 PM1 PA1B PQA1 PA4 PX P3 / 8 | ok P2 P1 P3 / 3 | ok PM1 / 1 | ok P3 / 1 | ok PQA1 / 1 | ok P2 / 1 | '
  || 'HP400 VALIDATION_FAILED {"field": "status"} | HP400 VALIDATION_FAILED {"field": "includeQa"} | HP400 VALIDATION_FAILED {"field": "memberId"}',
  concat_ws(' | ',
    pg_temp.call('11d all', 'pfinance', 'select partner.admin_payments_list(null, 1, 50)') || ' ' || pg_temp.listed(pg_temp.v('11d all'), :'names'::jsonb),
    pg_temp.call('11d qa', 'padmin', 'select partner.admin_payments_list(''{"includeQa": true}'', 1, 50)')
      || ' ' || pg_temp.listed(pg_temp.v('11d qa'), :'names'::jsonb),
    pg_temp.call('11d member', 'pfinance', format('select partner.admin_payments_list(%L, 1, 50)', jsonb_build_object('memberId', :'a1')))
      || ' ' || pg_temp.listed(pg_temp.v('11d member'), :'names'::jsonb),
    pg_temp.call('11d q ref', 'pfinance', 'select partner.admin_payments_list(''{"q": "ref-1"}'', 1, 50)')
      || ' ' || pg_temp.listed(pg_temp.v('11d q ref'), :'names'::jsonb),
    pg_temp.call('11d q method', 'pfinance', 'select partner.admin_payments_list(''{"q": " HUB "}'', 1, 50)')
      || ' ' || pg_temp.listed(pg_temp.v('11d q method'), :'names'::jsonb),
    pg_temp.call('11d q qa', 'pfinance', 'select partner.admin_payments_list(''{"q": "e5-qa", "includeQa": true}'', 1, 50)')
      || ' ' || pg_temp.listed(pg_temp.v('11d q qa'), :'names'::jsonb),
    pg_temp.call('11d days', 'pfinance', format('select partner.admin_payments_list(%L, 1, 50)', jsonb_build_object('from', pg_temp.today(0), 'to', pg_temp.today(0))))
      || ' ' || pg_temp.listed(pg_temp.v('11d days'), :'names'::jsonb),
    pg_temp.call('11d status', 'pfinance', 'select partner.admin_payments_list(''{"status": "active"}'', 1, 50)'),
    pg_temp.call('11d qa text', 'pfinance', 'select partner.admin_payments_list(''{"includeQa": "yes"}'', 1, 50)'),
    pg_temp.call('11d bad member', 'pfinance', 'select partner.admin_payments_list(''{"memberId": "x"}'', 1, 50)')));
select pg_temp.expect('11d AdminPaymentRow exactly its keys: P1''s reversal with its reason, P2''s null; the notes, the source and the recorder; admin_payment_get: a QA payment found, unknown 404, null 400, the review admin 403, the partner admin (read, no ledger code) allowed',
  'allocations amountKobo createdAt id memberId memberName notes paymentDate paymentMethod recordedByAccountId reference reversal reversed source | '
  || 'createdAt reason reversedByAccountId | Recorded twice in error | null | Paid in person manual ' || pg_temp.id(3) || ' | ok PQA1 Hospital EMR | '
  || 'HP404 PAYMENT_NOT_FOUND | HP400 VALIDATION_FAILED {"field": "paymentId"} | HP403 PERMISSION_DENIED | ok P2',
  (select string_agg(key, ' ' order by key collate "C") from jsonb_object_keys(pg_temp.v('11d all')->'items'->1) key)
  || ' | ' || (select string_agg(key, ' ' order by key collate "C") from jsonb_object_keys(pg_temp.v('11d all')->'items'->1->'reversal') key)
  || ' | ' || (pg_temp.v('11d all')->'items'->1->'reversal'->>'reason')
  || ' | ' || coalesce(pg_temp.v('11d all')->'items'->0->>'reversal', 'null')
  || ' | ' || concat_ws(' ', pg_temp.v('11d all')->'items'->2->>'notes', pg_temp.v('11d all')->'items'->2->>'source',
                        pg_temp.v('11d all')->'items'->2->>'recordedByAccountId')
  || ' | ' || pg_temp.call('11d get qa', 'pfinance', format('select partner.admin_payment_get(%L)', :'pqa1')) || ' '
  || (:'names'::jsonb->>(pg_temp.v('11d get qa')->>'id')) || ' ' || (pg_temp.v('11d get qa')->'allocations'->0->>'serviceName')
  || ' | ' || pg_temp.call('11d get unknown', 'pfinance', format('select partner.admin_payment_get(%L)', pg_temp.id(999)))
  || ' | ' || pg_temp.call('11d get null', 'pfinance', 'select partner.admin_payment_get(null)')
  || ' | ' || pg_temp.call('11d get review', 'review', format('select partner.admin_payment_get(%L)', :'pqa1'))
  || ' | ' || pg_temp.call('11d get padmin', 'padmin', format('select partner.admin_payment_get(%L)', :'p2')) || ' '
  || (:'names'::jsonb->>(pg_temp.v('11d get padmin')->>'id')));

-- 7g. E2's and E4's readers follow the two replaced bodies, unchanged: EarningRow, a lead's commissions, the admin
-- commissions list's paymentStatus, MemberRow's earned, AdminMemberRow's and member_get's finance (own only) and
-- team_performance's paid (own row only).
select pg_temp.expect('7g E4''s readers: EarningRow (C2: 450,000 earned, 150,000 allocated), the lead''s commissions as A1 reads them, the admin list''s unpaid',
  '450000 150000 300000 partially_paid | ok C3 partially_paid, C2 partially_paid, C1 unpaid | ok C1 / 1',
  concat_ws(' ', partner.earning_json(:'c2', false)->>'earnedKobo', partner.earning_json(:'c2', false)->>'allocatedKobo',
            partner.earning_json(:'c2', false)->>'outstandingKobo', partner.earning_json(:'c2', false)->>'paymentStatus')
  || ' | ' || pg_temp.call('7g lead', 'a1', format('select partner.lead_get(%L)', :'lead_a1')) || ' '
  || (select string_agg((:'names'::jsonb->>(item->>'commissionId')) || ' ' || (item->>'paymentStatus'), ', ' order by position)
        from jsonb_array_elements(pg_temp.v('7g lead')->'commissions') with ordinality listed(item, position))
  || ' | ' || pg_temp.call('7g unpaid', 'pfinance', format('select partner.admin_commissions_list(%L, 1, 20)',
                jsonb_build_object('memberId', :'a1', 'paymentStatus', 'unpaid')))
  || ' ' || pg_temp.listed(pg_temp.v('7g unpaid'), :'names'::jsonb, 'commissionId'));
select pg_temp.expect('7g E2''s readers: A1''s own finance (earned, paid, outstanding), none for its master; the admin''s; earned on MemberRow; paid on the caller''s own team row only',
  'ok 950000 350000 660000 | ok null 950000 | ok 950000 350000 660000 | ok 50000 null',
  pg_temp.call('7g own', 'a1', format('select partner.member_get(%L)', :'a1')) || ' '
  || concat_ws(' ', pg_temp.v('7g own')->'finance'->>'earnedKobo', pg_temp.v('7g own')->'finance'->>'paidKobo',
               pg_temp.v('7g own')->'finance'->>'outstandingKobo')
  || ' | ' || pg_temp.call('7g master', 'm1', format('select partner.member_get(%L)', :'a1')) || ' '
  || coalesce(pg_temp.v('7g master')->>'finance', 'null') || ' ' || (pg_temp.v('7g master')->>'earnedKobo')
  || ' | ' || pg_temp.call('7g admin', 'padmin', format('select partner.admin_member_get(%L)', :'a1')) || ' '
  || concat_ws(' ', pg_temp.v('7g admin')->'finance'->>'earnedKobo', pg_temp.v('7g admin')->'finance'->>'paidKobo',
               pg_temp.v('7g admin')->'finance'->>'outstandingKobo')
  || ' | ' || pg_temp.call('7g team', 'm1', 'select partner.team_performance()') || ' '
  || (select item->>'totalPaidKobo' from jsonb_array_elements(pg_temp.v('7g team')->'items') item where item->>'memberId' = :'m1')
  || ' ' || coalesce((select item->>'totalPaidKobo' from jsonb_array_elements(pg_temp.v('7g team')->'items') item
                       where item->>'memberId' = :'a1'), 'null'));

-- 12. The overviews.
-- The six months' registrations of a set of members read straight from the leads, oldest first.
create function pg_temp.registrations_of(members uuid[]) returns text language sql volatile as $$
  select string_agg('true ' || (select count(*) from partner.leads
                                 where member_id = any (members) and registered_on >= pg_temp.month_start(back)
                                   and registered_on < (pg_temp.month_start(back) + interval '1 month')::date), ', ' order by back desc)
    from generate_series(0, 5) back
$$;
create function pg_temp.registrations(answer jsonb) returns text language sql as $$
  select string_agg((item->>'month' = to_char(pg_temp.month_start((6 - position)::integer), 'YYYY-MM'))::text || ' ' || (item->>'count'),
                    ', ' order by position)
    from jsonb_array_elements(answer) with ordinality listed(item, position)
$$;
select pg_temp.expect('12a overview as M1: its team''s leads (A1''s and its own; A1b has none), teamMembers its two agents (one inactive), conversion 1 of 3 rounded, six months of registrations oldest first (a lead on the first day of the oldest month counted, one the day before not), its own earnings only',
  'ok | facilities inProgress onboarded teamMembers | 3 1 1 2 | 3333 | true 1, true 0, true 0, true 0, true 0, true 1 | 100000 250000 300000 | conversionBasisPoints counts earnings recentActivity registrations',
  pg_temp.call('12a m1', 'm1', 'select partner.overview()')
  || ' | ' || (select string_agg(key, ' ' order by key collate "C") from jsonb_object_keys(pg_temp.v('12a m1')->'counts') key)
  || ' | ' || concat_ws(' ', pg_temp.v('12a m1')->'counts'->>'facilities', pg_temp.v('12a m1')->'counts'->>'inProgress',
                        pg_temp.v('12a m1')->'counts'->>'onboarded', pg_temp.v('12a m1')->'counts'->>'teamMembers')
  || ' | ' || (pg_temp.v('12a m1')->>'conversionBasisPoints')
  || ' | ' || pg_temp.registrations(pg_temp.v('12a m1')->'registrations')
  || ' | ' || concat_ws(' ', pg_temp.v('12a m1')->'earnings'->>'directKobo', pg_temp.v('12a m1')->'earnings'->>'overrideKobo',
                        pg_temp.v('12a m1')->'earnings'->>'outstandingKobo')
  || ' | ' || (select string_agg(key, ' ' order by key collate "C") from jsonb_object_keys(pg_temp.v('12a m1')) key));
-- Two of the three leads onboarded: 6666.67 per 10 000, rounded half away from zero (not cut).
savepoint conversion;
update partner.leads set onboarding_status = 'onboarded', row_version = row_version + 1 where id = :'lead_m1';
select pg_temp.expect('12a conversion 2 of 3: 6667 basis points (rounded, not cut)', 'ok | 6667',
  pg_temp.call('12a two of three', 'm1', 'select partner.overview()')
  || ' | ' || (pg_temp.v('12a two of three')->>'conversionBasisPoints'));
rollback to savepoint conversion;
-- A lead on the first day of a shown month (not the oldest) counts in that month only, not in the month before.
savepoint month_edge;
insert into partner.leads (name, category_id, member_id, registered_on, onboarding_status)
values ('Suite Month Edge Clinic', pg_temp.cat('Clinic'), :'m1', pg_temp.month_start(2), 'new');
select pg_temp.expect('12a a lead on the first day of a shown month counts once, in its own month (M1''s overview and the admin''s)',
  'ok true 1, true 0, true 0, true 1, true 0, true 1 | ok ' || pg_temp.registrations_of(array(select id from partner.members where not is_qa)),
  pg_temp.call('12a month edge', 'm1', 'select partner.overview()') || ' '
  || pg_temp.registrations(pg_temp.v('12a month edge')->'registrations')
  || ' | ' || pg_temp.call('12a month edge admin', 'padmin', 'select partner.admin_overview(null)') || ' '
  || pg_temp.registrations(pg_temp.v('12a month edge admin')->'registrations'));
rollback to savepoint month_edge;
-- A finance event of A1 newer than any of M1's (an adjustment of C3), so the newest eight would hold it if M1 saw it.
savepoint recent;
select pg_temp.expect('12a an agent''s finance event newer than the master''s own', 'ok',
  pg_temp.adjust('12a newer', 'pfinance', :'c3', 1, 'Corrected sale amount'));
select pg_temp.expect('12a recentActivity: the eight newest of activity_list''s scope (team events of its team, finance events of its own), as Event; its agent''s newer finance event is not among them',
  'ok | true 8 | true | true 0',
  pg_temp.call('12a recent', 'm1', 'select partner.overview()')
  || ' | ' || ((select array_agg((item->>'id')::uuid order by position)
                  from jsonb_array_elements(pg_temp.v('12a recent')->'recentActivity') with ordinality listed(item, position))
               = (select array_agg(id order by created_at desc, id desc) from (select id, created_at from partner.events
                    where (scope_kind = 'team' and scope_member_id in (:'m1'::uuid, :'a1'::uuid, :'a1b'::uuid))
                       or (scope_kind = 'finance' and scope_member_id = :'m1')
                    order by created_at desc, id desc limit 8) newest))::text
  || ' ' || jsonb_array_length(pg_temp.v('12a recent')->'recentActivity')
  || ' | ' || (pg_temp.v('12a recent')->'recentActivity'->0 = partner.event_json((select event_row from partner.events event_row
                where event_row.id = (pg_temp.v('12a recent')->'recentActivity'->0->>'id')::uuid), false))::text
  || ' | ' || ((select max(created_at) from partner.events where scope_kind = 'finance' and scope_member_id = :'a1')
               > (select max(created_at) from partner.events where scope_kind = 'finance' and scope_member_id = :'m1'))::text
  || ' ' || (select count(*) from jsonb_array_elements(pg_temp.v('12a recent')->'recentActivity') item
              join partner.events event_row on event_row.id = (item->>'id')::uuid
             where event_row.scope_kind = 'finance' and event_row.scope_member_id <> :'m1'));
rollback to savepoint recent;
select pg_temp.expect('12b as A1 (a field agent: teamMembers null), F3 (no lead onboarded), M3 (no lead at all: 0, and no agents: 0) and QM (its QA agent''s lead)',
  'ok 2 1 1 null 5000 950000 0 660000 | ok 1 0 0 null 0 100000 0 100000 | ok 0 0 0 0 0 0 0 0 | ok 1 0 0 1 0 0 0 0',
  concat_ws(' | ',
    (select pg_temp.call('12b ' || who, who, 'select partner.overview()') || ' '
            || concat_ws(' ', pg_temp.v('12b ' || who)->'counts'->>'facilities', pg_temp.v('12b ' || who)->'counts'->>'onboarded',
                         pg_temp.v('12b ' || who)->'counts'->>'inProgress', coalesce(pg_temp.v('12b ' || who)->'counts'->>'teamMembers', 'null'),
                         pg_temp.v('12b ' || who)->>'conversionBasisPoints', pg_temp.v('12b ' || who)->'earnings'->>'directKobo',
                         pg_temp.v('12b ' || who)->'earnings'->>'overrideKobo', pg_temp.v('12b ' || who)->'earnings'->>'outstandingKobo')
       from (values ('a1')) who_row(who)),
    (select pg_temp.call('12b ' || who, who, 'select partner.overview()') || ' '
            || concat_ws(' ', pg_temp.v('12b ' || who)->'counts'->>'facilities', pg_temp.v('12b ' || who)->'counts'->>'onboarded',
                         pg_temp.v('12b ' || who)->'counts'->>'inProgress', coalesce(pg_temp.v('12b ' || who)->'counts'->>'teamMembers', 'null'),
                         pg_temp.v('12b ' || who)->>'conversionBasisPoints', pg_temp.v('12b ' || who)->'earnings'->>'directKobo',
                         pg_temp.v('12b ' || who)->'earnings'->>'overrideKobo', pg_temp.v('12b ' || who)->'earnings'->>'outstandingKobo')
       from (values ('f3')) who_row(who)),
    (select pg_temp.call('12b ' || who, who, 'select partner.overview()') || ' '
            || concat_ws(' ', pg_temp.v('12b ' || who)->'counts'->>'facilities', pg_temp.v('12b ' || who)->'counts'->>'onboarded',
                         pg_temp.v('12b ' || who)->'counts'->>'inProgress', coalesce(pg_temp.v('12b ' || who)->'counts'->>'teamMembers', 'null'),
                         pg_temp.v('12b ' || who)->>'conversionBasisPoints', pg_temp.v('12b ' || who)->'earnings'->>'directKobo',
                         pg_temp.v('12b ' || who)->'earnings'->>'overrideKobo', pg_temp.v('12b ' || who)->'earnings'->>'outstandingKobo')
       from (values ('m3')) who_row(who)),
    (select pg_temp.call('12b ' || who, who, 'select partner.overview()') || ' '
            || concat_ws(' ', pg_temp.v('12b ' || who)->'counts'->>'facilities', pg_temp.v('12b ' || who)->'counts'->>'onboarded',
                         pg_temp.v('12b ' || who)->'counts'->>'inProgress', coalesce(pg_temp.v('12b ' || who)->'counts'->>'teamMembers', 'null'),
                         pg_temp.v('12b ' || who)->>'conversionBasisPoints', pg_temp.v('12b ' || who)->'earnings'->>'directKobo',
                         pg_temp.v('12b ' || who)->'earnings'->>'overrideKobo', pg_temp.v('12b ' || who)->'earnings'->>'outstandingKobo')
       from (values ('qm')) who_row(who))));
select pg_temp.expect('12b A1''s registrations: its two leads, in the oldest and the newest month', 'true 1, true 0, true 0, true 0, true 0, true 1',
  pg_temp.registrations(pg_temp.v('12b a1')->'registrations'));
-- The admin's figures read straight from the tables (QA members left out unless asked for).
create function pg_temp.admin_figures(with_qa boolean) returns text language sql volatile as $$
  with members as (select id from partner.members where with_qa or not is_qa)
  select concat_ws(' ',
    (select coalesce(sum(commission_amount_kobo), 0) from partner.commissions where member_id in (select id from members))
      + (select coalesce(sum(adjustment_row.amount_kobo), 0) from partner.commission_adjustments adjustment_row
          join partner.commissions commission_row on commission_row.id = adjustment_row.commission_id
         where commission_row.member_id in (select id from members)),
    (select coalesce(sum(amount_kobo), 0) from partner.payments payment_row
      where member_id in (select id from members)
        and not exists (select 1 from partner.payment_reversals where payment_id = payment_row.id)),
    (select coalesce(sum(commission_amount_kobo), 0) from partner.commissions where member_id in (select id from members))
      + (select coalesce(sum(adjustment_row.amount_kobo), 0) from partner.commission_adjustments adjustment_row
          join partner.commissions commission_row on commission_row.id = adjustment_row.commission_id
         where commission_row.member_id in (select id from members))
      - (select coalesce(sum(allocation_row.amount_kobo), 0) from partner.payment_allocations allocation_row
          join partner.commissions commission_row on commission_row.id = allocation_row.commission_id
         where commission_row.member_id in (select id from members)
           and not exists (select 1 from partner.payment_reversals where payment_id = allocation_row.payment_id)))
$$;
select pg_temp.expect('12c admin_overview: QA members and their leads left out, then in with includeQa; masters and field agents of any status, the active ones, the leads and those onboarded; earned, paid and outstanding summed',
  'ok 5 6 8 8 2 ' || pg_temp.admin_figures(false) || ' | ok 6 7 10 9 2 ' || pg_temp.admin_figures(true),
  (select string_agg(pg_temp.call('12c ' || flags, 'padmin', format('select partner.admin_overview(%L)', flags)) || ' '
                     || concat_ws(' ', pg_temp.v('12c ' || flags)->'counts'->>'masters', pg_temp.v('12c ' || flags)->'counts'->>'fieldAgents',
                                  pg_temp.v('12c ' || flags)->'counts'->>'activeMembers', pg_temp.v('12c ' || flags)->'counts'->>'facilities',
                                  pg_temp.v('12c ' || flags)->'counts'->>'onboarded', pg_temp.v('12c ' || flags)->'earnings'->>'earnedKobo',
                                  pg_temp.v('12c ' || flags)->'earnings'->>'paidKobo', pg_temp.v('12c ' || flags)->'earnings'->>'outstandingKobo'),
                     ' | ' order by position)
     from (values (1, '{}'), (2, '{"includeQa": true}')) flag_row(position, flags)));
select pg_temp.expect('12c aggregatorPerformance: the ten with the most earned, ties by name, then id (the eleventh left out); with includeQa the QA agent among them; registrations over every member in scope; any other filter 400',
  'Ike Agent 950000 2 1, Ada Okafor 350000 1 0, Chidi Eze 100000 1 1, Dayo Bello 100000 1 0, Efe Inactive 100000 1 0, '
  || 'Gozie Imported 100000 1 0, Uche Resting 30000 0 0, Bola Adeyemi 25000 0 0, Funmi Imported 0 0 0, Gil Disabled 0 1 0 | '
  || 'Ike Agent, Ada Okafor, Chidi Eze, Dayo Bello, Efe Inactive, Gozie Imported, QA Field Suite, Uche Resting, Bola Adeyemi, Funmi Imported | '
  || 'field memberType | ' || pg_temp.registrations_of(array(select id from partner.members where not is_qa))
  || ' | HP400 VALIDATION_FAILED {"field": "memberId"} | '
  || 'HP400 VALIDATION_FAILED {"field": "includeQa"} | HP403 PERMISSION_DENIED',
  (select string_agg(concat_ws(' ', item->>'fullName', item->>'earnedKobo', item->>'facilities', item->>'onboarded'), ', ' order by position)
     from jsonb_array_elements(pg_temp.v('12c {}')->'aggregatorPerformance') with ordinality listed(item, position))
  || ' | ' || (select string_agg(item->>'fullName', ', ' order by position)
                 from jsonb_array_elements(pg_temp.v('12c {"includeQa": true}')->'aggregatorPerformance') with ordinality listed(item, position))
  || ' | ' || (pg_temp.v('12c {}')->'aggregatorPerformance'->0->>'memberType') || ' '
  || (select string_agg(key, ' ' order by key collate "C") from jsonb_object_keys(pg_temp.v('12c {}')->'aggregatorPerformance'->0) key
       where key = 'memberType')
  || ' | ' || pg_temp.registrations(pg_temp.v('12c {}')->'registrations')
  || ' | ' || pg_temp.call('12c filter', 'padmin', format('select partner.admin_overview(%L)', jsonb_build_object('memberId', :'a1')))
  || ' | ' || pg_temp.call('12c qa text', 'padmin', 'select partner.admin_overview(''{"includeQa": 1}'')')
  || ' | ' || pg_temp.call('12c review', 'review', 'select partner.admin_overview(null)'));

-- 13. The reports (contract 9.1).
select jsonb_build_object(:'m1', 'M1', :'a1', 'A1', :'a1b', 'A1b', :'m2', 'M2', :'a2', 'A2', :'m3', 'M3', :'f3', 'F3', :'x', 'X',
         :'qm', 'QM', :'qa1', 'QA1', :'dz', 'DZ', :'m4', 'M4', :'a4', 'A4', :'lead_a1', 'L-A1', :'lead_a1_lab', 'L-A1LAB',
         :'lead_m1', 'L-M1', :'lead_a2', 'L-A2', :'lead_f3', 'L-F3', :'lead_x', 'L-X', :'lead_qa1', 'L-QA1', :'lead_a4', 'L-A4',
         :'lead_dz', 'L-DZ')::jsonb || :'names'::jsonb as names \gset
-- One report as a partner (who a member) or as the admin (who padmin): the answer, then its rows named by the key.
create function pg_temp.report(label text, who text, kind text, filters jsonb, id_key text) returns text language sql as $$
  select case when who in ('padmin', 'pfinance', 'super', 'review')
              then pg_temp.call(label, who, format('select partner.admin_report(%L, %L)', kind, filters))
              else pg_temp.call(label, who, format('select partner.report(%L, %L)', kind, filters)) end
         || ' ' || coalesce(pg_temp.v(label)->>'kind', '-') || ' ' || pg_temp.listed(pg_temp.v(label), current_setting('e5.names')::jsonb, id_key)
$$;
select set_config('e5.names', :'names', false) as names_set \gset
select pg_temp.expect('13a each kind for M1: rows of its team (the visible kinds) or its own (the finance kinds), in each kind''s order',
  'ok aggregator-list M1 A1 A1b / - | ok aggregator-performance M1 A1 A1b / - | '
  || 'ok facility-registrations L-A1 L-A1LAB L-M1 / - | ok onboarding-conversions L-A1 L-A1LAB L-M1 / - | '
  || 'ok commission-earnings D1 O3 O2 O1 / - | ok recorded-payments PM1 / - | ok outstanding-balances M1 / -',
  concat_ws(' | ', pg_temp.report('13a m1 list', 'm1', 'aggregator-list', null, 'memberId'),
            pg_temp.report('13a m1 performance', 'm1', 'aggregator-performance', '{}', 'memberId'),
            pg_temp.report('13a m1 registrations', 'm1', 'facility-registrations', null, 'leadId'),
            pg_temp.report('13a m1 conversions', 'm1', 'onboarding-conversions', null, 'leadId'),
            pg_temp.report('13a m1 earnings', 'm1', 'commission-earnings', null, 'commissionId'),
            pg_temp.report('13a m1 payments', 'm1', 'recorded-payments', null, 'paymentId'),
            pg_temp.report('13a m1 balances', 'm1', 'outstanding-balances', null, 'memberId')));
select pg_temp.expect('13a the rows'' keys, exactly 9.1''s',
  'email fullName joinedOn manager memberId memberType phone status | earnedKobo facilities fullName memberId onboarded | '
  || 'categoryName leadId linkedToCustomer memberName name onboardingStatus registeredOn | '
  || 'categoryName converted leadId linkedToCustomer memberName name onboardingStatus registeredOn | '
  || 'allocatedKobo commissionId earnedKobo earningKind memberName paymentStatus recordedOn | '
  || 'amountKobo memberName paymentDate paymentId paymentMethod reference reversed | earnedKobo memberId memberName outstandingKobo paidKobo',
  (select string_agg((select string_agg(key, ' ' order by key collate "C") from jsonb_object_keys(pg_temp.v(label)->'rows'->0) key), ' | '
                     order by position)
     from unnest(array['13a m1 list', '13a m1 performance', '13a m1 registrations', '13a m1 conversions', '13a m1 earnings',
                       '13a m1 payments', '13a m1 balances']) with ordinality item(label, position)));
select pg_temp.expect('13a the rows'' values: the list (email the account''s lower-cased, else the invitation address; manager the parent, Independent for a master), the performance (member_totals), the conversions, the earnings (allocated, the status), the payments and the balances',
  'Ada Okafor e5-m1@example.test master Independent active | Ike Agent e5-a1-account@example.test field Ada Okafor active | '
  || 'Uche Resting e5-a1b@example.test field Ada Okafor inactive | 1 0 350000, 2 1 950000, 0 0 30000 | '
  || 'Ikeja Suite Clinic Clinic Ike Agent onboarded true false, Yaba Suite Laboratory Laboratory Ike Agent in_progress false false, '
  || 'Surulere Suite Hospital Clinic Ada Okafor new false false | 100000 0 unpaid, 50000 0 unpaid, 125000 0 unpaid, 75000 50000 partially_paid | '
  || 'Ada Okafor ' || pg_temp.today(-2) || ' 50000 Bank transfer E5-REF-1 false | 350000 50000 300000',
  (select string_agg(concat_ws(' ', item->>'fullName', item->>'email', item->>'memberType', item->>'manager', item->>'status'), ' | ' order by position)
     from jsonb_array_elements(pg_temp.v('13a m1 list')->'rows') with ordinality listed(item, position))
  || ' | ' || (select string_agg(concat_ws(' ', item->>'facilities', item->>'onboarded', item->>'earnedKobo'), ', ' order by position)
                 from jsonb_array_elements(pg_temp.v('13a m1 performance')->'rows') with ordinality listed(item, position))
  || ' | ' || (select string_agg(concat_ws(' ', item->>'name', item->>'categoryName', item->>'memberName', item->>'onboardingStatus',
                                           item->>'converted', item->>'linkedToCustomer'), ', ' order by position)
                 from jsonb_array_elements(pg_temp.v('13a m1 conversions')->'rows') with ordinality listed(item, position))
  || ' | ' || (select string_agg(concat_ws(' ', item->>'earnedKobo', item->>'allocatedKobo', item->>'paymentStatus'), ', ' order by position)
                 from jsonb_array_elements(pg_temp.v('13a m1 earnings')->'rows') with ordinality listed(item, position))
  || ' | ' || (select concat_ws(' ', item->>'memberName', item->>'paymentDate', item->>'amountKobo', item->>'paymentMethod', item->>'reference',
                                item->>'reversed') from jsonb_array_elements(pg_temp.v('13a m1 payments')->'rows') item)
  || ' | ' || (select concat_ws(' ', item->>'earnedKobo', item->>'paidKobo', item->>'outstandingKobo')
                 from jsonb_array_elements(pg_temp.v('13a m1 balances')->'rows') item));
select pg_temp.expect('13a the earnings rows'' day is the Lagos day the commission was recorded (not the sale''s), the registrations'' keys their lead''s',
  pg_temp.today(0) || ' direct | ' || pg_temp.today(0) || ' false',
  (select concat_ws(' ', item->>'recordedOn', item->>'earningKind') from jsonb_array_elements(pg_temp.v('13a m1 earnings')->'rows') item limit 1)
  || ' | ' || (select concat_ws(' ', item->>'registeredOn', item->>'linkedToCustomer') from jsonb_array_elements(pg_temp.v('13a m1 registrations')->'rows') item limit 1));
select pg_temp.expect('13b the scope as A1: its own row and leads (the visible kinds), its own commissions and payments (a reversed one listed, reversed), its one balance (reversed payments count zero); as M3 its one balance at zero',
  'ok aggregator-list A1 / - | ok facility-registrations L-A1 L-A1LAB / - | ok commission-earnings C3 C2 C1 / - | '
  || 'ok recorded-payments P2 P1 P3 / - | false true false | ok outstanding-balances A1 / - 950000 350000 660000 | ok outstanding-balances M3 / - 0 0 0',
  concat_ws(' | ', pg_temp.report('13b a1 list', 'a1', 'aggregator-list', null, 'memberId'),
            pg_temp.report('13b a1 registrations', 'a1', 'facility-registrations', null, 'leadId'),
            pg_temp.report('13b a1 earnings', 'a1', 'commission-earnings', null, 'commissionId'),
            pg_temp.report('13b a1 payments', 'a1', 'recorded-payments', null, 'paymentId'),
            (select string_agg(item->>'reversed', ' ' order by position)
               from jsonb_array_elements(pg_temp.v('13b a1 payments')->'rows') with ordinality listed(item, position)),
            pg_temp.report('13b a1 balances', 'a1', 'outstanding-balances', null, 'memberId') || ' '
              || (select concat_ws(' ', item->>'earnedKobo', item->>'paidKobo', item->>'outstandingKobo')
                    from jsonb_array_elements(pg_temp.v('13b a1 balances')->'rows') item),
            pg_temp.report('13b m3 balances', 'm3', 'outstanding-balances', null, 'memberId') || ' '
              || (select concat_ws(' ', item->>'earnedKobo', item->>'paidKobo', item->>'outstandingKobo')
                    from jsonb_array_elements(pg_temp.v('13b m3 balances')->'rows') item)));
select pg_temp.expect('13c the filters each kind takes: from, to and memberId on the member kinds (an id outside the scope finds nothing); the lead filters; the earnings'' filters (from and to on the recorded day); from and to on the payment day',
  'ok aggregator-list A1 / - | ok aggregator-list none / - | ok aggregator-performance M1 A1 A1b / - | ok aggregator-list none / - | '
  || 'ok facility-registrations L-A1LAB / - | ok facility-registrations L-A1 L-A1LAB L-M1 / - | ok facility-registrations L-A1 L-M1 / - | '
  || 'ok onboarding-conversions L-A1LAB / - | ok facility-registrations L-A1 / - | ok facility-registrations L-A1LAB L-M1 / - | '
  || 'ok facility-registrations L-A1 / - | ok facility-registrations none / - | '
  || 'ok commission-earnings C1 / - | ok commission-earnings C3 C2 C1 / - | ok commission-earnings none / - | ok commission-earnings C3 C2 C1 / - | '
  || 'ok commission-earnings none / - | ok commission-earnings C3 C2 C1 / - | ok commission-earnings none / - | '
  || 'ok recorded-payments P2 P1 / - | ok recorded-payments P3 / -',
  concat_ws(' | ',
    pg_temp.report('13c list member', 'm1', 'aggregator-list', jsonb_build_object('memberId', :'a1'), 'memberId'),
    pg_temp.report('13c list outside', 'm1', 'aggregator-list', jsonb_build_object('memberId', :'m2'), 'memberId'),
    pg_temp.report('13c performance from', 'm1', 'aggregator-performance', jsonb_build_object('from', pg_temp.today(-1)), 'memberId'),
    pg_temp.report('13c list to', 'm1', 'aggregator-list', jsonb_build_object('to', pg_temp.today(-1)), 'memberId'),
    pg_temp.report('13c category', 'm1', 'facility-registrations', jsonb_build_object('categoryId', pg_temp.cat('Laboratory')), 'leadId'),
    pg_temp.report('13c lab', 'm1', 'facility-registrations', jsonb_build_object('serviceId', :'lab'), 'leadId'),
    pg_temp.report('13c emr', 'm1', 'facility-registrations', jsonb_build_object('serviceId', :'emr'), 'leadId'),
    pg_temp.report('13c status', 'm1', 'onboarding-conversions', '{"onboardingStatus": "in_progress"}', 'leadId'),
    pg_temp.report('13c from', 'm1', 'facility-registrations', jsonb_build_object('from', pg_temp.today(0)), 'leadId'),
    pg_temp.report('13c to', 'm1', 'facility-registrations', jsonb_build_object('to', pg_temp.today(-1)), 'leadId'),
    pg_temp.report('13c agent', 'm1', 'facility-registrations', jsonb_build_object('memberId', :'a1', 'onboardingStatus', 'onboarded'), 'leadId'),
    pg_temp.report('13c agent outside', 'm1', 'facility-registrations', jsonb_build_object('memberId', :'a2'), 'leadId'),
    pg_temp.report('13c unpaid', 'a1', 'commission-earnings', '{"paymentStatus": "unpaid"}', 'commissionId'),
    pg_temp.report('13c emr earnings', 'a1', 'commission-earnings', jsonb_build_object('serviceId', :'emr'), 'commissionId'),
    pg_temp.report('13c lab earnings', 'a1', 'commission-earnings', jsonb_build_object('serviceId', :'lab'), 'commissionId'),
    pg_temp.report('13c clinic earnings', 'a1', 'commission-earnings', jsonb_build_object('categoryId', pg_temp.cat('Clinic'), 'onboardingStatus', 'onboarded'), 'commissionId'),
    pg_temp.report('13c laboratory earnings', 'a1', 'commission-earnings', jsonb_build_object('categoryId', pg_temp.cat('Laboratory')), 'commissionId'),
    pg_temp.report('13c recorded today', 'a1', 'commission-earnings', jsonb_build_object('from', pg_temp.today(0), 'to', pg_temp.today(0)), 'commissionId'),
    pg_temp.report('13c recorded before', 'a1', 'commission-earnings', jsonb_build_object('to', pg_temp.today(-1)), 'commissionId'),
    pg_temp.report('13c paid days', 'a1', 'recorded-payments', jsonb_build_object('from', pg_temp.today(-1)), 'paymentId'),
    pg_temp.report('13c paid before', 'a1', 'recorded-payments', jsonb_build_object('to', pg_temp.today(-30)), 'paymentId')));
select pg_temp.expect('13c a key the kind does not take is 400 with the key (paymentStatus on the list, any key on the balances, includeQa or memberId on a partner''s finance kinds, a lead filter on the payments); a value of the wrong form 400; the filters null or an object',
  'HP400 VALIDATION_FAILED {"field": "paymentStatus"} | HP400 VALIDATION_FAILED {"field": "from"} | HP400 VALIDATION_FAILED {"field": "includeQa"} | '
  || 'HP400 VALIDATION_FAILED {"field": "memberId"} | HP400 VALIDATION_FAILED {"field": "serviceId"} | HP400 VALIDATION_FAILED {"field": "onboardingStatus"} | '
  || 'HP400 VALIDATION_FAILED {"field": "paymentStatus"} | HP400 VALIDATION_FAILED {"field": "from"} | HP400 VALIDATION_FAILED {"field": "categoryId"} | '
  || 'HP400 VALIDATION_FAILED {"field": "filters"} | HP400 VALIDATION_FAILED {"field": "memberId"} | HP400 VALIDATION_FAILED {"field": "includeQa"}',
  concat_ws(' | ',
    pg_temp.call('13c x1', 'm1', 'select partner.report(''aggregator-list'', ''{"paymentStatus": "paid"}'')'),
    pg_temp.call('13c x2', 'm1', format('select partner.report(''outstanding-balances'', %L)', jsonb_build_object('from', pg_temp.today(0)))),
    pg_temp.call('13c x3', 'm1', 'select partner.report(''aggregator-list'', ''{"includeQa": true}'')'),
    pg_temp.call('13c x4', 'm1', format('select partner.report(''commission-earnings'', %L)', jsonb_build_object('memberId', :'a1'))),
    pg_temp.call('13c x5', 'm1', format('select partner.report(''recorded-payments'', %L)', jsonb_build_object('serviceId', :'emr'))),
    pg_temp.call('13c x6', 'm1', 'select partner.report(''facility-registrations'', ''{"onboardingStatus": "signed"}'')'),
    pg_temp.call('13c x7', 'm1', 'select partner.report(''commission-earnings'', ''{"paymentStatus": "settled"}'')'),
    pg_temp.call('13c x8', 'm1', 'select partner.report(''recorded-payments'', ''{"from": "2026-13-01"}'')'),
    pg_temp.call('13c x9', 'm1', 'select partner.report(''facility-registrations'', ''{"categoryId": "Clinic"}'')'),
    pg_temp.call('13c x10', 'm1', 'select partner.report(''aggregator-list'', ''[]'')'),
    pg_temp.call('13c x11', 'padmin', format('select partner.admin_report(''recorded-payments'', %L)', jsonb_build_object('memberId', 'nope'))),
    pg_temp.call('13c x12', 'padmin', 'select partner.admin_report(''aggregator-list'', ''{"includeQa": "true"}'')')));
select pg_temp.expect('13c each kind takes exactly its own keys: a key another kind takes, with a good value, is 400 with the key',
  'HP400 VALIDATION_FAILED {"field": "paymentStatus"} | HP400 VALIDATION_FAILED {"field": "onboardingStatus"} | '
  || 'HP400 VALIDATION_FAILED {"field": "onboardingStatus"} | HP400 VALIDATION_FAILED {"field": "paymentStatus"} | '
  || 'HP400 VALIDATION_FAILED {"field": "paymentStatus"} | HP400 VALIDATION_FAILED {"field": "paymentStatus"}',
  concat_ws(' | ',
    pg_temp.call('13c y1', 'a1', 'select partner.report(''recorded-payments'', ''{"paymentStatus": "paid"}'')'),
    pg_temp.call('13c y2', 'a1', 'select partner.report(''recorded-payments'', ''{"onboardingStatus": "new"}'')'),
    pg_temp.call('13c y3', 'm1', 'select partner.report(''aggregator-performance'', ''{"onboardingStatus": "new"}'')'),
    pg_temp.call('13c y4', 'm1', 'select partner.report(''facility-registrations'', ''{"paymentStatus": "paid"}'')'),
    pg_temp.call('13c y5', 'm1', 'select partner.report(''onboarding-conversions'', ''{"paymentStatus": "paid"}'')'),
    pg_temp.call('13c y6', 'padmin', 'select partner.admin_report(''recorded-payments'', ''{"paymentStatus": "paid"}'')')));
select pg_temp.expect('13c the admin: every member, QA ones only with includeQa; memberId on the finance kinds too; the balances every member in scope, zero ones included',
  'ok aggregator-list M1 M2 A2 F3 X M4 DZ A4 A1 M3 A1b / - | ok aggregator-list M1 M2 A2 F3 X M4 DZ A4 A1 M3 QA1 QM A1b / - | '
  || 'ok recorded-payments P2 P1 P3 / - | ok commission-earnings C3 C2 C1 / - | ok outstanding-balances M1 M2 A2 F3 X M4 DZ A4 A1 M3 A1b / - | '
  || 'ok recorded-payments P2 P1 PM1 PA1B PA4 PX P3 / - | ok recorded-payments P2 P1 PM1 PA1B PQA1 PA4 PX P3 / - | ok facility-registrations L-QA1 / -',
  concat_ws(' | ',
    pg_temp.report('13c admin list', 'padmin', 'aggregator-list', null, 'memberId'),
    pg_temp.report('13c admin list qa', 'padmin', 'aggregator-list', '{"includeQa": true}', 'memberId'),
    pg_temp.report('13c admin payments a1', 'pfinance', 'recorded-payments', jsonb_build_object('memberId', :'a1'), 'paymentId'),
    pg_temp.report('13c admin earnings a1', 'pfinance', 'commission-earnings', jsonb_build_object('memberId', :'a1'), 'commissionId'),
    pg_temp.report('13c admin balances', 'pfinance', 'outstanding-balances', null, 'memberId'),
    pg_temp.report('13c admin payments', 'pfinance', 'recorded-payments', null, 'paymentId'),
    pg_temp.report('13c admin payments qa', 'pfinance', 'recorded-payments', '{"includeQa": true}', 'paymentId'),
    pg_temp.report('13c admin qa leads', 'padmin', 'facility-registrations', jsonb_build_object('includeQa', true, 'memberId', :'qa1'), 'leadId')));
-- An admin report without filters and with includeQa: whether the QA row is in each, and how many rows more.
create function pg_temp.qa_split(label text, who text, kind text, id_key text, qa_id uuid) returns text language sql as $$
  select pg_temp.call(label, who, format('select partner.admin_report(%L, null)', kind)) || ' '
    || pg_temp.call(label || ' qa', who, format('select partner.admin_report(%L, ''{"includeQa": true}'')', kind)) || ' '
    || (pg_temp.v(label)->'rows' @> jsonb_build_array(jsonb_build_object(id_key, qa_id)))::text || ' '
    || (pg_temp.v(label || ' qa')->'rows' @> jsonb_build_array(jsonb_build_object(id_key, qa_id)))::text || ' '
    || (jsonb_array_length(pg_temp.v(label || ' qa')->'rows') - jsonb_array_length(pg_temp.v(label)->'rows'))::text
$$;
select pg_temp.expect('13c the admin''s earnings, registrations and conversions leave QA members'' rows out by default (CQA1, L-QA1) and take them with includeQa; the list shows a linked member''s account address, lower-cased, not its row''s',
  'ok ok false true 1 | ok ok false true 1 | ok ok false true 1 | e5-a1-account@example.test e5-a1@example.test',
  concat_ws(' | ',
    pg_temp.qa_split('13c admin all earnings', 'pfinance', 'commission-earnings', 'commissionId', :'cqa1'),
    pg_temp.qa_split('13c admin all registrations', 'padmin', 'facility-registrations', 'leadId', :'lead_qa1'),
    pg_temp.qa_split('13c admin all conversions', 'padmin', 'onboarding-conversions', 'leadId', :'lead_qa1'),
    (select item->>'email' from jsonb_array_elements(pg_temp.v('13c admin list')->'rows') item where item->>'memberId' = :'a1')
      || ' ' || (select email from partner.members where id = :'a1')));
select pg_temp.expect('13e the admin''s balances count a reversed payment as zero: A1 950,000 earned, 350,000 paid, 660,000 outstanding; X''s paid in full',
  '950000 350000 660000 | 100000 100000 0',
  (select concat_ws(' ', item->>'earnedKobo', item->>'paidKobo', item->>'outstandingKobo')
     from jsonb_array_elements(pg_temp.v('13c admin balances')->'rows') item where item->>'memberId' = :'a1')
  || ' | ' || (select concat_ws(' ', item->>'earnedKobo', item->>'paidKobo', item->>'outstandingKobo')
                 from jsonb_array_elements(pg_temp.v('13c admin balances')->'rows') item where item->>'memberId' = :'x'));
savepoint large;
insert into partner.leads (name, category_id, member_id, registered_on, onboarding_status)
select 'Suite Bulk ' || n, pg_temp.cat('Clinic'), :'m3', pg_temp.day(-1), case when n = 1 then 'contacted' else 'new' end
  from generate_series(1, 10001) n;
select pg_temp.expect('13d an unknown kind 404; more than 10,000 rows 422 REPORT_TOO_LARGE (as the partner and the admin); exactly 10,000 answered',
  'HP404 REPORT_NOT_FOUND | HP404 REPORT_NOT_FOUND | HP422 REPORT_TOO_LARGE {"limit": 10000} | HP422 REPORT_TOO_LARGE {"limit": 10000} | ok 10000',
  concat_ws(' | ', pg_temp.call('13d unknown', 'm1', 'select partner.report(''team-payouts'', null)'),
            pg_temp.call('13d unknown admin', 'padmin', 'select partner.admin_report(''team-payouts'', ''{"zzz": 1}'')'),
            pg_temp.call('13d large', 'm3', 'select partner.report(''facility-registrations'', null)'),
            pg_temp.call('13d large admin', 'padmin', format('select partner.admin_report(''onboarding-conversions'', %L)', jsonb_build_object('memberId', :'m3'))),
            pg_temp.call('13d limit', 'm3', 'select partner.report(''facility-registrations'', ''{"onboardingStatus": "new"}'')')
              || ' ' || jsonb_array_length(pg_temp.v('13d limit')->'rows')));
rollback to savepoint large;

-- 14. The partner caller matrix: an inactive member, an agent under an inactive master, a platform admin with no
-- member and a member whose account is disabled are refused every partner function; the gate closed is 428.
select pg_temp.expect('14a refused: 403 PARTNER_NOT_ALLOWED on each of the five, for each of X, A4, the super admin and DZ',
  repeat('HP403 PARTNER_NOT_ALLOWED ', 19) || 'HP403 PARTNER_NOT_ALLOWED',
  (select string_agg(pg_temp.call('14a ' || who || ' ' || position, who, statement), ' ' order by who, position)
     from unnest(array['x', 'a4', 'super', 'dz']) who
    cross join unnest(array['select partner.overview()', 'select partner.earnings_list(null, 1, 20)',
                            'select partner.payments_list(null, 1, 20)', format('select partner.payment_get(%L)', :'p2'),
                            'select partner.report(''outstanding-balances'', null)']) with ordinality statements(statement, position)));
savepoint gate;
insert into partner.agreement_versions (version, sequence, title, effective_on, body_markdown, requires_reacceptance)
values ('9.0', 99, 'Suite terms', current_date, 'Suite terms body.', true);
update partner.agreement_versions set is_active = true where version = '9.0';
select pg_temp.expect('14a a version that needs accepting again closes the gate: 428 with the reason on each of the five',
  repeat('HP428 PARTNER_AGREEMENT_REQUIRED {"reason": "NOT_ACCEPTED"} ', 4) || 'HP428 PARTNER_AGREEMENT_REQUIRED {"reason": "NOT_ACCEPTED"}',
  (select string_agg(pg_temp.call('14a gate ' || position, 'a1', statement), ' ' order by position)
     from unnest(array['select partner.overview()', 'select partner.earnings_list(null, 1, 20)',
                       'select partner.payments_list(null, 1, 20)', format('select partner.payment_get(%L)', :'p2'),
                       'select partner.report(''outstanding-balances'', null)']) with ordinality statements(statement, position)));
rollback to savepoint gate;

-- 15a. admin_import while any member that is not QA exists: 409, nothing written (the rest of 15 runs on a schema
-- with QA members only, below).
select pg_temp.rows() as rows_15a \gset
select pg_temp.expect('15a IMPORT_NOT_ALLOWED while a member that is not QA exists, nothing written',
  'HP409 IMPORT_NOT_ALLOWED | ' || :'rows_15a',
  pg_temp.go('15a', pg_temp.s('super'), format('select partner.admin_import(%L::jsonb, %L, %L, %L)', '{}', repeat('a', 64),
    pg_temp.k('15a'), pg_temp.h('15a'))) || ' | ' || pg_temp.rows());
savepoint all_inactive;
update partner.members set status = 'inactive', row_version = row_version + 1
 where not is_qa and member_type = 'field' and status = 'active';
update partner.members set status = 'inactive', row_version = row_version + 1 where not is_qa and status = 'active';
select pg_temp.rows() as rows_15a_inactive \gset
select pg_temp.expect('15a still IMPORT_NOT_ALLOWED once every member that is not QA is inactive (any non-QA member, whatever its status), nothing written',
  'HP409 IMPORT_NOT_ALLOWED | 0 ' || (select count(*) from partner.members where not is_qa) || ' | ' || :'rows_15a_inactive',
  pg_temp.go('15a inactive', pg_temp.s('super'), format('select partner.admin_import(%L::jsonb, %L, %L, %L)', '{}',
    repeat('a', 64), pg_temp.k('15a inactive'), pg_temp.h('15a inactive')))
  || ' | ' || (select count(*) filter (where status = 'active') || ' ' || count(*) from partner.members where not is_qa)
  || ' | ' || pg_temp.rows());
rollback to savepoint all_inactive;

-- 16. Idempotency, the audit rows and events, the ledger and leads locks and the lock clauses.
select pg_temp.rows() as rows_16a \gset
savepoint later_adjustment;
select pg_temp.expect('16a a replay of admin_adjust writes nothing and answers replayed, the first call''s ids and the figures now (after a later adjustment)',
  'ok | ok true ' || :'adjustment_c2' || ' ' || :'c2' || ' 450001 300001',
  pg_temp.adjust('16a later', 'pfinance', :'c2', 1, 'Corrected sale amount') || ' | '
  || pg_temp.adjust('adjust c2', 'pfinance', :'c2', 999, 'anything else') || ' '
  || concat_ws(' ', pg_temp.v('adjust c2')->>'replayed', pg_temp.v('adjust c2')->>'id', pg_temp.v('adjust c2')->>'commissionId',
               pg_temp.v('adjust c2')->>'earnedKobo', pg_temp.v('adjust c2')->>'outstandingKobo'));
rollback to savepoint later_adjustment;
select pg_temp.expect('16a a replay of admin_record_payment writes nothing and answers replayed, the first call''s id, the allocations as recorded and the notify rebuilt (also after a reversal); of admin_reverse_payment its reversal',
  'ok true PM1 O1 50000 PM1 e5-m1@example.test | ok true P1 C1 300000, C2 300000 P1 e5-a1-account@example.test | ok true P1 | ' || :'rows_16a',
  concat_ws(' | ',
    pg_temp.pay('pm1', 'pfinance', '{"anything": "else"}') || ' ' || (pg_temp.v('pm1')->'body'->>'replayed') || ' '
      || (:'names'::jsonb->>(pg_temp.v('pm1')->'body'->>'id')) || ' ' || pg_temp.allocations(pg_temp.v('pm1')->'body'->'allocations', :'names'::jsonb)
      || ' ' || (:'names'::jsonb->>(pg_temp.v('pm1')->'notify'->>'paymentId')) || ' ' || (pg_temp.v('pm1')->'notify'->>'recipient'),
    pg_temp.pay('p1', 'pfinance', null) || ' ' || (pg_temp.v('p1')->'body'->>'replayed') || ' '
      || (:'names'::jsonb->>(pg_temp.v('p1')->'body'->>'id')) || ' ' || pg_temp.allocations(pg_temp.v('p1')->'body'->'allocations', :'names'::jsonb)
      || ' ' || (:'names'::jsonb->>(pg_temp.v('p1')->'notify'->>'paymentId')) || ' ' || (pg_temp.v('p1')->'notify'->>'recipient'),
    pg_temp.reverse('reverse p1', 'pfinance', null, null) || ' ' || (pg_temp.v('reverse p1')->>'replayed') || ' '
      || (:'names'::jsonb->>(pg_temp.v('reverse p1')->>'paymentId')),
    pg_temp.rows()));
create function pg_temp.reuse(label text, who text, statement text, hash_label text) returns text language sql as $$
  select pg_temp.go(label || ' reuse', pg_temp.s(who),
    replace(replace(statement, '<key>', quote_literal(pg_temp.k(label))), '<hash>', quote_literal(pg_temp.h(hash_label))))
$$;
select pg_temp.expect('16a a key reused with another hash, or with its hash for another command: 409; a malformed key or hash: 400; nothing written',
  repeat('HP409 IDEMPOTENCY_KEY_REUSED | ', 4) || 'HP400 IDEMPOTENCY_KEY_REQUIRED | HP400 IDEMPOTENCY_KEY_REQUIRED | ' || :'rows_16a',
  concat_ws(' | ',
    pg_temp.reuse('pm1', 'pfinance', 'select partner.admin_record_payment(''{}''::jsonb, null, <key>, <hash>)', 'other'),
    pg_temp.reuse('adjust c2', 'pfinance', format('select partner.admin_adjust(%L, 1, ''Corrected sale amount'', <key>, <hash>)', :'c2'), 'other'),
    pg_temp.reuse('reverse p1', 'pfinance', format('select partner.admin_reverse_payment(%L, ''Recorded in error'', <key>, <hash>)', :'p2'), 'other'),
    pg_temp.reuse('pm1', 'pfinance', format('select partner.admin_reverse_payment(%L, ''Recorded in error'', <key>, <hash>)', :'p2'), 'pm1'),
    pg_temp.call('16a key', 'pfinance', format('select partner.admin_reverse_payment(%L, ''Recorded in error'', ''short'', %L)', :'p2', pg_temp.h('x'))),
    pg_temp.call('16a hash', 'pfinance', format('select partner.admin_adjust(%L, 1, ''Corrected sale amount'', %L, ''not-a-hash'')', :'c2', pg_temp.k('16a hash'))),
    pg_temp.rows()));
-- A replay whose resource no longer exists (only after E5's undo, which keeps partner.commands) answers that
-- resource's 404: commands made here name a resource id that is no row.
savepoint gone;
insert into partner.commands (account_id, idempotency_key, request_sha256, command, resource_id)
select pg_temp.id(3), pg_temp.k('16b gone ' || command), pg_temp.h('16b gone ' || command), command, pg_temp.id(996)
  from unnest(array['admin.partner.payment.record', 'admin.partner.payment.reverse', 'admin.partner.adjustment.record']) command;
select pg_temp.rows() as rows_gone \gset
create function pg_temp.gone(command text, statement text) returns text language sql as $$
  select pg_temp.call('16b gone ' || command, 'pfinance', replace(replace(statement, '<key>', quote_literal(pg_temp.k('16b gone ' || command))),
                                                                  '<hash>', quote_literal(pg_temp.h('16b gone ' || command))))
$$;
select pg_temp.expect('16b a replay whose resource no longer exists: 404 PAYMENT_NOT_FOUND for a payment record or reversal, COMMISSION_NOT_FOUND for an adjustment; nothing written',
  'HP404 PAYMENT_NOT_FOUND | HP404 PAYMENT_NOT_FOUND | HP404 COMMISSION_NOT_FOUND | ' || :'rows_gone',
  concat_ws(' | ',
    pg_temp.gone('admin.partner.payment.record', 'select partner.admin_record_payment(''{}''::jsonb, null, <key>, <hash>)'),
    pg_temp.gone('admin.partner.payment.reverse', 'select partner.admin_reverse_payment(null, null, <key>, <hash>)'),
    pg_temp.gone('admin.partner.adjustment.record', 'select partner.admin_adjust(null, null, null, <key>, <hash>)'),
    pg_temp.rows()));
rollback to savepoint gone;
select pg_temp.expect('16c one audit row per E5 command (outcome success); none for a list, a read, an overview or a report',
  'true | 0 0 0 0 0 0 0',
  ((select count(*) from partner.commands where command in ('admin.partner.adjustment.record', 'admin.partner.payment.record',
                                                            'admin.partner.payment.reverse'))
   = (select count(*) from audit.events where correlation_id like 'e5-suite-%' and outcome = 'success'
       and action in ('admin.partner.adjustment.record', 'admin.partner.payment.record', 'admin.partner.payment.reverse')))::text
  || ' | ' || concat_ws(' ', (select count(*) from audit.events where correlation_id = pg_temp.corr('11a a1')),
                       (select count(*) from audit.events where correlation_id = pg_temp.corr('11d all')),
                       (select count(*) from audit.events where correlation_id = pg_temp.corr('11b own')),
                       (select count(*) from audit.events where correlation_id = pg_temp.corr('12a m1')),
                       (select count(*) from audit.events where correlation_id = pg_temp.corr('12c {}')),
                       (select count(*) from audit.events where correlation_id = pg_temp.corr('13a m1 list')),
                       (select count(*) from audit.events where correlation_id = pg_temp.corr('13c admin balances'))));
select pg_temp.expect('16c no audit row or event holds a payment''s method, reference or notes, a reversal''s or an adjustment''s reason, or a name', '0',
  (select count(*)::text from (select details::text as body from audit.events where correlation_id like 'e5-suite-%'
                               union all select details::text from partner.events) written,
          unnest(array['Bank transfer', 'E5-REF-1', 'Paid in person', 'Recorded twice', 'Corrected sale', 'Hub transfer',
                       'Ada Okafor', 'Ike Agent', 'E5-QA-REF']) needle
    where strpos(written.body, needle) > 0));
select pg_temp.expect('16c E5''s events: details flat; payment.recorded, allocation.recorded, payment.reversed and adjustment.recorded finance, scoped to the payee or the beneficiary, with exactly their keys; no team event has a Kobo key',
  'true | 0 0 0 0 0 0',
  ((select count(*) from partner.events where action in ('payment.recorded', 'allocation.recorded', 'payment.reversed', 'adjustment.recorded')) >= 10)::text
  || ' | ' || concat_ws(' ',
    (select count(*) from partner.events
      where action in ('payment.recorded', 'allocation.recorded', 'payment.reversed', 'adjustment.recorded')
        and (scope_kind <> 'finance' or exists (select 1 from jsonb_each(details) entry where jsonb_typeof(entry.value) in ('object', 'array')))),
    (select count(*) from partner.events event_row
      where event_row.action = 'payment.recorded'
        and ((select array_agg(key order by key collate "C") from jsonb_object_keys(event_row.details) key) <> array['allocations', 'amountKobo']
             or not exists (select 1 from partner.payments payment_row
                             where payment_row.id = event_row.entity_id and payment_row.member_id = event_row.scope_member_id
                               and payment_row.amount_kobo = (event_row.details->>'amountKobo')::bigint
                               and (select count(*) from partner.payment_allocations where payment_id = payment_row.id)
                                   = (event_row.details->>'allocations')::bigint))),
    (select count(*) from partner.events event_row
      where event_row.action = 'allocation.recorded'
        and ((select array_agg(key order by key collate "C") from jsonb_object_keys(event_row.details) key)
             <> array['amountKobo', 'commissionId', 'paymentId']
             or not exists (select 1 from partner.payment_allocations allocation_row
                              join partner.payments payment_row on payment_row.id = allocation_row.payment_id
                             where allocation_row.id = event_row.entity_id and payment_row.member_id = event_row.scope_member_id
                               and allocation_row.payment_id = (event_row.details->>'paymentId')::uuid
                               and allocation_row.commission_id = (event_row.details->>'commissionId')::uuid
                               and allocation_row.amount_kobo = (event_row.details->>'amountKobo')::bigint))),
    (select count(*) from partner.events event_row
      where event_row.action = 'payment.reversed'
        and ((select array_agg(key order by key collate "C") from jsonb_object_keys(event_row.details) key) <> array['amountKobo', 'reversalId']
             or not exists (select 1 from partner.payment_reversals reversal_row
                              join partner.payments payment_row on payment_row.id = reversal_row.payment_id
                             where reversal_row.id = (event_row.details->>'reversalId')::uuid and payment_row.id = event_row.entity_id
                               and payment_row.member_id = event_row.scope_member_id
                               and payment_row.amount_kobo = (event_row.details->>'amountKobo')::bigint))),
    (select count(*) from partner.events event_row
      where event_row.action = 'adjustment.recorded'
        and ((select array_agg(key order by key collate "C") from jsonb_object_keys(event_row.details) key) <> array['amountKobo', 'commissionId']
             or not exists (select 1 from partner.commission_adjustments adjustment_row
                              join partner.commissions commission_row on commission_row.id = adjustment_row.commission_id
                             where adjustment_row.id = event_row.entity_id and commission_row.member_id = event_row.scope_member_id
                               and adjustment_row.commission_id = (event_row.details->>'commissionId')::uuid
                               and adjustment_row.amount_kobo = (event_row.details->>'amountKobo')::bigint))),
    (select count(*) from partner.events
      where scope_kind = 'team' and exists (select 1 from jsonb_object_keys(details) key where key like '%Kobo'))));
select pg_temp.expect('16c each E5 command''s audit row: the platform actor, the resource of its kind, the member it is about; the payment record''s counts its allocations',
  'true true true',
  (select bool_and(audit_row.actor_type = 'platform' and audit_row.resource_type = 'partner-payment'
                   and audit_row.details->>'partnerMemberId' = (select member_id::text from partner.payments where id::text = audit_row.resource_id)
                   and (audit_row.details->>'allocations')::bigint = (select count(*) from partner.payment_allocations where payment_id::text = audit_row.resource_id))::text
     from audit.events audit_row where audit_row.action = 'admin.partner.payment.record' and audit_row.correlation_id like 'e5-suite-%')
  || ' ' || (select bool_and(audit_row.actor_type = 'platform' and audit_row.resource_type = 'partner-payment')::text
               from audit.events audit_row where audit_row.action = 'admin.partner.payment.reverse' and audit_row.correlation_id like 'e5-suite-%')
  || ' ' || (select bool_and(audit_row.actor_type = 'platform' and audit_row.resource_type = 'partner-adjustment'
                             and audit_row.details->>'partnerMemberId' = (select commission_row.member_id::text from partner.commission_adjustments adjustment_row
                                                                          join partner.commissions commission_row on commission_row.id = adjustment_row.commission_id
                                                                         where adjustment_row.id::text = audit_row.resource_id))::text
               from audit.events audit_row where audit_row.action = 'admin.partner.adjustment.record' and audit_row.correlation_id like 'e5-suite-%'));
create function pg_temp.without_correlation(subject text, statement text) returns text language plpgsql as $$
begin
  perform pg_temp.as_actor(subject);
  perform set_config('app.correlation_id', '', true);
  execute statement;
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
select pg_temp.rows() as rows_16c \gset
select pg_temp.expect('16c a write without a correlation id is refused (403), so an event and its audit row always share one; nothing written',
  'HP403 PARTNER_NOT_ALLOWED | HP403 PARTNER_NOT_ALLOWED | HP403 PARTNER_NOT_ALLOWED | ' || :'rows_16c',
  concat_ws(' | ',
    pg_temp.without_correlation(pg_temp.s('pfinance'), format('select partner.admin_record_payment(%L::jsonb, null, %L, %L)',
      pg_temp.body(:'a2', 1), pg_temp.k('16c pay'), pg_temp.h('16c pay'))),
    pg_temp.without_correlation(pg_temp.s('pfinance'), format('select partner.admin_adjust(%L, 1, ''Corrected sale amount'', %L, %L)',
      :'c3', pg_temp.k('16c adjust'), pg_temp.h('16c adjust'))),
    pg_temp.without_correlation(pg_temp.s('pfinance'), format('select partner.admin_reverse_payment(%L, ''Recorded in error'', %L, %L)',
      :'p2', pg_temp.k('16c reverse'), pg_temp.h('16c reverse'))),
    pg_temp.rows()));
select pg_temp.expect('16e the lock clauses: no E5 body says FOR UPDATE; the import locks a matched category and service FOR NO KEY UPDATE; each write takes the ledger lock (exclusive, for the transaction) once, before its first read of the ledger; the import takes the leads lock after it',
  '0 | 2 | admin_adjust 1 true, admin_import 1 true, admin_record_payment 1 true, admin_reverse_payment 1 true | true',
  (select count(*) from pg_proc where pronamespace = 'partner'::regnamespace and prosrc ~* '\mfor update\M'
      and proname in ('payment_json', 'registrations_json', 'report_rows', 'overview', 'earnings_list', 'payments_list', 'payment_get',
                      'report', 'admin_overview', 'admin_adjust', 'admin_payments_list', 'admin_payment_get', 'admin_record_payment',
                      'admin_reverse_payment', 'admin_report', 'admin_import', 'commission_balance', 'member_totals'))
  || ' | ' || (select (length(prosrc) - length(replace(prosrc, 'for no key update of', ''))) / length('for no key update of')
                 from pg_proc where oid = 'partner.admin_import(jsonb,text,text,text)'::regprocedure)
  || ' | ' || (select string_agg(proname || ' '
                                 || (length(prosrc) - length(replace(prosrc, 'perform pg_advisory_xact_lock(hashtextextended(''hid-partner-ledger'', 0));', '')))
                                    / length('perform pg_advisory_xact_lock(hashtextextended(''hid-partner-ledger'', 0));')
                                 || ' ' || (strpos(prosrc, 'hid-partner-ledger')
                                            < strpos(prosrc, case proname when 'admin_adjust' then 'from partner.commissions commission_row where commission_row.id = $1'
                                                                          when 'admin_record_payment' then 'from partner.members member_row where member_row.id = v_member'
                                                                          when 'admin_reverse_payment' then 'select payment_row.* into v_payment'
                                                                          else 'from partner.members member_row where not member_row.is_qa' end))::text,
                                 ', ' order by proname)
                 from pg_proc where pronamespace = 'partner'::regnamespace
                  and proname in ('admin_adjust', 'admin_record_payment', 'admin_reverse_payment', 'admin_import'))
  || ' | ' || (select (strpos(prosrc, 'hid-partner-ledger') between 1 and strpos(prosrc, 'hid-partner-leads'))::text
                 from pg_proc where oid = 'partner.admin_import(jsonb,text,text,text)'::regprocedure));
\if :e5_superuser
reset role;
create role e5_suite_owner_member nologin;
grant :"e5_owner" to e5_suite_owner_member;
set local role e5_suite_owner_member;
select pg_temp.expect('16f a member of the owner reads no row of any E5 table (exact equality)', '0 0 0',
  concat_ws(' ', (select count(*) from partner.payments), (select count(*) from partner.payment_allocations),
            (select count(*) from partner.payment_reversals)));
set local role :"e5_owner";
select pg_temp.expect('16f the owner reads them all', 'true',
  ((select count(*) from partner.payments) > 0 and (select count(*) from partner.payment_allocations) > 0
   and (select count(*) from partner.payment_reversals) > 0)::text);
\else
\echo 'EARN-1 E5 suite: not a superuser session; the owner-member case (16f) is skipped'
\endif

-- 15. admin_import, on a schema whose members are QA ones only: everything in schema partner taken away and E2-E5
-- applied again in this transaction (none writes an audit row here, no QA tenant), then a QA member made, which never
-- blocks the import.
select pg_temp.take_all_away();
:runE2
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as e2_again \gset
:runE3
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as e3_again \gset
:runE4
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as e4_again \gset
:runE5
select pg_temp.expect('15 E2-E5 apply again on E1''s schema; a QA master made', 'applied applied applied applied | ok',
  :'e2_again' || ' ' || :'e3_again' || ' ' || :'e4_again' || ' ' || pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE')
  || ' | ' || pg_temp.create_member('15 qa', 'super', '{"fullName": "QA Import Suite", "email": "earn+e5suite3@healthidentitydirectory.com", "memberType": "master", "isQa": true}', 151, true));
select (pg_temp.v('15 qa')->'body'->>'id') as qa_import_master \gset
-- The document: two masters (one inactive), four field members (one under the inactive master, one independent),
-- listed with a field member first; a category and a service matched by name in another case, and one new each;
-- leads, rules, a sale, its two commissions, an adjustment, two payments (one partly allocated) and three events.
create function pg_temp.doc() returns jsonb language sql as $$
  select jsonb_build_object(
    'format', 'hid-partner-hub-import/1', 'exportedAt', '2025-06-30T12:00:00Z',
    'categories', jsonb_build_array(jsonb_build_object('name', 'clinic', 'status', 'inactive'),
                                    jsonb_build_object('name', 'Suite Category', 'status', 'active')),
    'services', jsonb_build_array(
      jsonb_build_object('name', 'HOSPITAL EMR', 'commissionType', 'percentage', 'defaultCommissionValue', 1000, 'status', 'active'),
      jsonb_build_object('name', 'Suite Service', 'commissionType', 'fixed', 'defaultCommissionValue', 5000, 'status', 'active')),
    'members', jsonb_build_array(
      jsonb_build_object('id', pg_temp.id(803), 'fullName', 'Femi Import', 'email', 'e5-import-fa1@example.test', 'phone', '0800',
                         'memberType', 'field', 'parentMemberId', pg_temp.id(801), 'state', 'Lagos', 'city', 'Ikeja', 'address', '',
                         'notes', '', 'status', 'active', 'joinedOn', '2025-01-12'),
      jsonb_build_object('id', pg_temp.id(801), 'fullName', 'Amaka Import', 'email', ' E5-Import-MA@Example.Test ', 'phone', '',
                         'memberType', 'master', 'parentMemberId', null, 'state', '', 'city', '', 'address', '', 'notes', '',
                         'status', 'active', 'joinedOn', '2025-01-10'),
      jsonb_build_object('id', pg_temp.id(805), 'fullName', 'Funke Import', 'email', 'e5-import-fb1@example.test', 'phone', '',
                         'memberType', 'field', 'parentMemberId', pg_temp.id(802), 'state', '', 'city', '', 'address', '',
                         'notes', '', 'status', 'active', 'joinedOn', '2025-01-12'),
      jsonb_build_object('id', pg_temp.id(802), 'fullName', 'Bayo Import', 'email', 'e5-import-mb@example.test', 'phone', '',
                         'memberType', 'master', 'parentMemberId', null, 'state', '', 'city', '', 'address', '', 'notes', '',
                         'status', 'inactive', 'joinedOn', '2025-01-10'),
      jsonb_build_object('id', pg_temp.id(804), 'fullName', 'Fola Import', 'email', 'e5-import-fa2@example.test', 'phone', '',
                         'memberType', 'field', 'parentMemberId', pg_temp.id(801), 'state', '', 'city', '', 'address', '',
                         'notes', '', 'status', 'inactive', 'joinedOn', '2025-01-12'),
      jsonb_build_object('id', pg_temp.id(806), 'fullName', 'Fisayo Import', 'email', 'e5-import-fi@example.test', 'phone', '',
                         'memberType', 'field', 'parentMemberId', null, 'state', '', 'city', '', 'address', '', 'notes', '',
                         'status', 'active', 'joinedOn', '2025-01-12')),
    'parentHistory', jsonb_build_array(
      jsonb_build_object('memberId', pg_temp.id(803), 'parentMemberId', pg_temp.id(801), 'validFrom', '2025-01-12'),
      jsonb_build_object('memberId', pg_temp.id(801), 'parentMemberId', null, 'validFrom', '2025-01-10'),
      jsonb_build_object('memberId', pg_temp.id(805), 'parentMemberId', pg_temp.id(802), 'validFrom', '2025-01-12'),
      jsonb_build_object('memberId', pg_temp.id(802), 'parentMemberId', null, 'validFrom', '2025-01-10'),
      jsonb_build_object('memberId', pg_temp.id(804), 'parentMemberId', pg_temp.id(801), 'validFrom', '2025-01-12'),
      jsonb_build_object('memberId', pg_temp.id(806), 'parentMemberId', null, 'validFrom', '2025-01-12')),
    'leads', jsonb_build_array(
      jsonb_build_object('id', pg_temp.id(811), 'name', 'Import Clinic One', 'categoryName', 'CLINIC', 'contactPerson', 'Kunle',
                         'contactEmail', ' Import@Example.Test ', 'contactPhone', '0801', 'state', 'Lagos', 'city', 'Ikeja',
                         'address', '', 'memberId', pg_temp.id(803), 'onboardingStatus', 'onboarded', 'registeredOn', '2025-02-01',
                         'notes', '', 'serviceNames', jsonb_build_array('Hospital EMR', 'suite service'),
                         'createdAt', '2025-02-01T10:00:00Z'),
      jsonb_build_object('id', pg_temp.id(812), 'name', 'Import Clinic Two', 'categoryName', 'Suite Category', 'contactPerson', '',
                         'contactEmail', null, 'contactPhone', '', 'state', '', 'city', '', 'address', '',
                         'memberId', pg_temp.id(806), 'onboardingStatus', 'new', 'registeredOn', '2025-02-02', 'notes', '',
                         'serviceNames', '[]'::jsonb, 'createdAt', '2025-02-02T10:00:00+01:00')),
    'rules', jsonb_build_array(
      jsonb_build_object('id', pg_temp.id(821), 'memberId', pg_temp.id(803), 'serviceName', 'Hospital EMR', 'ruleScope', 'direct',
                         'commissionType', 'percentage', 'commissionValue', 1000, 'effectiveFrom', '2025-01-12', 'status', 'active'),
      jsonb_build_object('id', pg_temp.id(822), 'memberId', pg_temp.id(801), 'serviceName', 'Hospital EMR', 'ruleScope', 'override',
                         'commissionType', 'percentage', 'commissionValue', 250, 'effectiveFrom', '2025-01-10', 'status', 'active')),
    'transactions', jsonb_build_array(
      jsonb_build_object('id', pg_temp.id(831), 'leadId', pg_temp.id(811), 'serviceName', 'Hospital EMR', 'memberId', pg_temp.id(803),
                         'description', 'Imported sale', 'amountKobo', 1000000, 'transactionDate', '2025-03-01',
                         'reference', 'HUB-T1', 'notes', '', 'createdAt', '2025-03-01T09:00:00Z')),
    'commissions', jsonb_build_array(
      jsonb_build_object('id', pg_temp.id(841), 'transactionId', pg_temp.id(831), 'memberId', pg_temp.id(803), 'earningKind', 'direct',
                         'commissionType', 'percentage', 'commissionValue', 1000, 'commissionAmountKobo', 100000,
                         'createdAt', '2025-03-01T09:00:00Z'),
      jsonb_build_object('id', pg_temp.id(842), 'transactionId', pg_temp.id(831), 'memberId', pg_temp.id(801), 'earningKind', 'override',
                         'commissionType', 'percentage', 'commissionValue', 250, 'commissionAmountKobo', 25000,
                         'createdAt', '2025-03-01T09:00:01Z')),
    'adjustments', jsonb_build_array(
      jsonb_build_object('id', pg_temp.id(851), 'commissionId', pg_temp.id(841), 'amountKobo', -10000, 'reason', 'Imported correction',
                         'createdAt', '2025-03-05T09:00:00Z')),
    'payments', jsonb_build_array(
      jsonb_build_object('id', pg_temp.id(861), 'memberId', pg_temp.id(803), 'amountKobo', 60000, 'paymentDate', '2025-04-01',
                         'paymentMethod', 'Hub transfer', 'reference', 'HUB-1', 'notes', '', 'createdAt', '2025-04-01T09:00:00Z'),
      jsonb_build_object('id', pg_temp.id(862), 'memberId', pg_temp.id(801), 'amountKobo', 30000, 'paymentDate', '2025-04-02',
                         'paymentMethod', 'Hub transfer', 'reference', null, 'notes', '', 'createdAt', '2025-04-02T09:00:00Z')),
    'allocations', jsonb_build_array(
      jsonb_build_object('paymentId', pg_temp.id(861), 'commissionId', pg_temp.id(841), 'amountKobo', 60000),
      jsonb_build_object('paymentId', pg_temp.id(862), 'commissionId', pg_temp.id(842), 'amountKobo', 20000)),
    'events', jsonb_build_array(
      jsonb_build_object('action', 'lead.created', 'entityType', 'lead', 'entityId', pg_temp.id(811), 'scopeMemberId', pg_temp.id(803),
                         'createdAt', '2025-02-01T10:00:00Z'),
      jsonb_build_object('action', 'commission.created', 'entityType', 'commission', 'entityId', pg_temp.id(841),
                         'scopeMemberId', pg_temp.id(803), 'createdAt', '2025-03-01T09:00:00Z'),
      jsonb_build_object('action', 'settings.updated', 'entityType', 'settings', 'entityId', null, 'scopeMemberId', null,
                         'createdAt', '2025-05-01T09:00:00Z')))
$$;
create function pg_temp.import(label text, who text, document jsonb, sha text default repeat('ab', 32)) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(who), format('select partner.admin_import(%L::jsonb, %L, %L, %L)', document, sha,
    pg_temp.k(label), pg_temp.h(label)))
$$;
-- A description the import must keep (it takes a matched service's status and rate only).
update partner.services set description = 'Kept by the import', row_version = row_version + 1 where name = 'Hospital EMR';
select pg_temp.rows() as rows_15c \gset
select pg_temp.expect('15c every fault is 422 IMPORT_INVALID at the first failing path (dotted, zero-based), nothing written',
  'document.leads.0.categoryName | document.leads.0.serviceNames.1 | document.transactions.0.description | document.members.5.email | '
  || 'document.payments.1.reference | document.leads.0.memberId | document.members.2.parentMemberId | document.members.5.parentMemberId | '
  || 'document.rules.0.ruleScope | document.members.5.joinedOn | document.members.0.parentMemberId | document.payments.0 | '
  || 'document.commissions.0 | document.allocations.1.commissionId | document.events.2 | document.events.0.action | document.format | '
  || 'document.extra | document.events | document.members.1.zzz | document.payments.0.amountKobo | document.members.1.joinedOn | '
  || 'document.members.1.fullName | document | document.exportedAt | document.parentHistory.0.memberId | document.services.0.commissionType | '
  || 'document.leads.1.contactEmail | document.leads.0.serviceNames.1 | document.members.5.id | ' || :'rows_15c',
  (select string_agg(coalesce(substring(answer from '^HP422 IMPORT_INVALID \{"field": "([^"]+)"\}$'), answer), ' | ' order by position)
     from unnest(array[
       pg_temp.import('15c category', 'super', jsonb_set(pg_temp.doc(), '{leads,0,categoryName}', '"Nowhere"')),
       pg_temp.import('15c service', 'super', jsonb_set(pg_temp.doc(), '{leads,0,serviceNames,1}', '"No Such Service"')),
       pg_temp.import('15c description', 'super', jsonb_set(pg_temp.doc(), '{transactions,0,description}', '""')),
       pg_temp.import('15c email', 'super', jsonb_set(pg_temp.doc(), '{members,5,email}', '"e5-import-fa1@example.test"')),
       pg_temp.import('15c reference', 'super', jsonb_set(pg_temp.doc(), '{payments,1,reference}', '"HUB-1"')),
       pg_temp.import('15c lead member', 'super', jsonb_set(pg_temp.doc(), '{leads,0,memberId}', to_jsonb(pg_temp.id(899)))),
       pg_temp.import('15c field parent', 'super', jsonb_set(jsonb_set(pg_temp.doc(), '{members,2,parentMemberId}', to_jsonb(pg_temp.id(803))),
         '{parentHistory,2,parentMemberId}', to_jsonb(pg_temp.id(803)))),
       pg_temp.import('15c qa parent', 'super', jsonb_set(pg_temp.doc(), '{members,5,parentMemberId}', to_jsonb(:'qa_import_master'::uuid))),
       pg_temp.import('15c override', 'super', jsonb_set(pg_temp.doc(), '{rules,0,ruleScope}', '"override"')),
       pg_temp.import('15c no history', 'super', pg_temp.doc() #- '{parentHistory,5}'),
       pg_temp.import('15c latest', 'super', jsonb_set(pg_temp.doc(), '{parentHistory}', (pg_temp.doc()->'parentHistory')
         || jsonb_build_array(jsonb_build_object('memberId', pg_temp.id(803), 'parentMemberId', pg_temp.id(802), 'validFrom', '2025-06-01')))),
       pg_temp.import('15c over payment', 'super', jsonb_set(pg_temp.doc(), '{payments,0,amountKobo}', '50000')),
       pg_temp.import('15c below allocated', 'super', jsonb_set(pg_temp.doc(), '{adjustments,0,amountKobo}', '-50000')),
       pg_temp.import('15c cross member', 'super', jsonb_set(pg_temp.doc(), '{allocations,1,commissionId}', to_jsonb(pg_temp.id(841)))),
       pg_temp.import('15c admin event', 'super', jsonb_set(pg_temp.doc(), '{events,2,scopeMemberId}', to_jsonb(pg_temp.id(803)))),
       pg_temp.import('15c action', 'super', jsonb_set(pg_temp.doc(), '{events,0,action}', '"lead.vanished"')),
       pg_temp.import('15c format', 'super', jsonb_set(pg_temp.doc(), '{format}', '"hid-partner-hub-import/2"')),
       pg_temp.import('15c extra', 'super', pg_temp.doc() || '{"extra": []}'),
       pg_temp.import('15c missing', 'super', pg_temp.doc() - 'events'),
       pg_temp.import('15c element key', 'super', jsonb_set(pg_temp.doc(), '{members,1,zzz}', '1')),
       pg_temp.import('15c type', 'super', jsonb_set(pg_temp.doc(), '{payments,0,amountKobo}', '"60000"')),
       pg_temp.import('15c day', 'super', jsonb_set(pg_temp.doc(), '{members,1,joinedOn}', '"2025-02-30"')),
       pg_temp.import('15c name', 'super', jsonb_set(pg_temp.doc(), '{members,1,fullName}', '"  "')),
       pg_temp.import('15c not object', 'super', '[]'),
       pg_temp.import('15c instant', 'super', jsonb_set(pg_temp.doc(), '{exportedAt}', '"yesterday"')),
       pg_temp.import('15c qa history', 'super', jsonb_set(pg_temp.doc(), '{parentHistory,0,memberId}', to_jsonb(:'qa_import_master'::uuid))),
       pg_temp.import('15c rate', 'super', jsonb_set(pg_temp.doc(), '{services,0,commissionType}', '"split"')),
       pg_temp.import('15c contact', 'super', jsonb_set(pg_temp.doc(), '{leads,1,contactEmail}', '"no address"')),
       pg_temp.import('15c repeated service', 'super', jsonb_set(pg_temp.doc(), '{leads,0,serviceNames,1}', '" hospital emr"')),
       pg_temp.import('15c repeated id', 'super', jsonb_set(pg_temp.doc(), '{members,5,id}', to_jsonb(pg_temp.id(803))))])
          with ordinality item(answer, position))
  || ' | ' || pg_temp.rows());
select pg_temp.rows() as rows_15c_own \gset
select pg_temp.expect('15c an imported row names the document''s own members only, never one already in the schema (the QA master): 422 at that reference, nothing written',
  'HP422 IMPORT_INVALID {"field": "document.leads.0.memberId"} | HP422 IMPORT_INVALID {"field": "document.payments.0.memberId"} | ' || :'rows_15c_own',
  pg_temp.import('15c lead qa member', 'super', jsonb_set(pg_temp.doc(), '{leads,0,memberId}', to_jsonb(:'qa_import_master'::uuid)))
  || ' | ' || pg_temp.import('15c payment qa member', 'super', jsonb_set(pg_temp.doc(), '{payments,0,memberId}', to_jsonb(:'qa_import_master'::uuid)))
  || ' | ' || pg_temp.rows());
-- An imported event: its action's entity type, the document's own row of that type or none, and when it names one
-- the scope 12.3 gives from that row.
create function pg_temp.event(action text, entity_type text, entity uuid, scope uuid) returns jsonb language sql as $$
  select jsonb_build_object('action', action, 'entityType', entity_type, 'entityId', entity, 'scopeMemberId', scope,
                            'createdAt', '2025-05-02T09:00:00Z')
$$;
select pg_temp.rows() as rows_15c_events \gset
select pg_temp.expect('15c an imported event names its action''s entity type, the document''s own row of that type or none (never a row already in the schema, the QA master), and when it names one the scope 12.3 gives from that row: 422 at that field, nothing written',
  'document.events.0.entityType | document.events.0.entityId | document.events.0.entityId | document.events.0.entityId | '
  || 'document.events.0.entityId | document.events.0.entityId | document.events.0.scopeMemberId | document.events.1.scopeMemberId | '
  || 'document.events.0.scopeMemberId | document.events.0.scopeMemberId | document.events.0.scopeMemberId | '
  || 'document.events.0.scopeMemberId | ' || :'rows_15c_events',
  (select string_agg(coalesce(substring(answer from '^HP422 IMPORT_INVALID \{"field": "([^"]+)"\}$'), answer), ' | ' order by position)
     from unnest(array[
       pg_temp.import('15c event type', 'super', jsonb_set(pg_temp.doc(), '{events,0,entityType}', '"member"')),
       pg_temp.import('15c event qa member', 'super', jsonb_set(pg_temp.doc(), '{events,0}',
         pg_temp.event('member.updated', 'member', :'qa_import_master', pg_temp.id(803)))),
       pg_temp.import('15c event other type', 'super', jsonb_set(pg_temp.doc(), '{events,0,entityId}', to_jsonb(pg_temp.id(841)))),
       pg_temp.import('15c event member names a lead', 'super', jsonb_set(pg_temp.doc(), '{events,0}',
         pg_temp.event('member.updated', 'member', pg_temp.id(811), pg_temp.id(803)))),
       pg_temp.import('15c event no document id', 'super', jsonb_set(pg_temp.doc(), '{events,0}',
         pg_temp.event('allocation.recorded', 'allocation', pg_temp.id(861), pg_temp.id(803)))),
       pg_temp.import('15c event invitation id', 'super', jsonb_set(pg_temp.doc(), '{events,0}',
         pg_temp.event('invitation.issued', 'invitation', pg_temp.id(803), pg_temp.id(803)))),
       pg_temp.import('15c event lead scope', 'super', jsonb_set(pg_temp.doc(), '{events,0,scopeMemberId}', to_jsonb(pg_temp.id(806)))),
       pg_temp.import('15c event commission scope', 'super', jsonb_set(pg_temp.doc(), '{events,1,entityId}', to_jsonb(pg_temp.id(842)))),
       pg_temp.import('15c event member scope', 'super', jsonb_set(pg_temp.doc(), '{events,0}',
         pg_temp.event('member.created', 'member', pg_temp.id(801), pg_temp.id(803)))),
       pg_temp.import('15c event transaction scope', 'super', jsonb_set(pg_temp.doc(), '{events,0}',
         pg_temp.event('transaction.recorded', 'transaction', pg_temp.id(831), pg_temp.id(801)))),
       pg_temp.import('15c event adjustment scope', 'super', jsonb_set(pg_temp.doc(), '{events,0}',
         pg_temp.event('adjustment.recorded', 'adjustment', pg_temp.id(851), pg_temp.id(801)))),
       pg_temp.import('15c event payment scope', 'super', jsonb_set(pg_temp.doc(), '{events,0}',
         pg_temp.event('payment.recorded', 'payment', pg_temp.id(862), pg_temp.id(803))))])
          with ordinality item(answer, position))
  || ' | ' || pg_temp.rows());
-- The document with its text padded, its blank references as '', names padded in another case (new ones and matched
-- ones), and an event of each other entity type with the scope 12.3 gives. Lead 811 is Fisayo's now (806), so its
-- lead.created is scoped to 806, while its sale stays Femi's (803): transaction.recorded is scoped to the sale's member.
create function pg_temp.padded() returns jsonb language sql as $$
  select jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(
    pg_temp.doc(),
    '{categories,1,name}', '" Suite Category "'),
    '{services,1,name}', '"Suite Service "'),
    '{members,1}', (pg_temp.doc()->'members'->1) || '{"fullName": " Amaka Import ", "phone": " 0801 ", "state": " Lagos ", "city": " Ikeja ", "address": " 1 Suite Road ", "notes": " Imported "}'),
    '{leads,0}', (pg_temp.doc()->'leads'->0) || jsonb_build_object('memberId', pg_temp.id(806)) || '{"name": " Import Clinic One ", "contactPerson": " Kunle ", "contactPhone": " 0801 ", "state": " Lagos ", "city": " Ikeja ", "address": " 2 Suite Road ", "notes": " Lead note ", "serviceNames": ["Hospital EMR", " suite service "]}'),
    '{leads,1,categoryName}', '" suite category "'),
    '{rules,0,serviceName}', '" hospital emr "'),
    '{transactions,0}', (pg_temp.doc()->'transactions'->0) || '{"serviceName": " Hospital EMR ", "description": " Imported sale ", "reference": "   ", "notes": " Sale note "}'),
    '{adjustments,0,reason}', '" Imported correction "'),
    '{payments,0}', (pg_temp.doc()->'payments'->0) || '{"paymentMethod": " Hub transfer ", "reference": " HUB-1 ", "notes": " Paid note "}'),
    '{payments,1,reference}', '""'),
    '{events}', jsonb_set(pg_temp.doc()->'events', '{0,scopeMemberId}', to_jsonb(pg_temp.id(806))) || jsonb_build_array(
      pg_temp.event('member.created', 'member', pg_temp.id(801), pg_temp.id(801)),
      pg_temp.event('transaction.recorded', 'transaction', pg_temp.id(831), pg_temp.id(803)),
      pg_temp.event('adjustment.recorded', 'adjustment', pg_temp.id(851), pg_temp.id(803)),
      pg_temp.event('payment.recorded', 'payment', pg_temp.id(862), pg_temp.id(801)),
      pg_temp.event('rule.saved', 'rule', pg_temp.id(821), null),
      pg_temp.event('allocation.recorded', 'allocation', null, pg_temp.id(803)),
      pg_temp.event('invitation.issued', 'invitation', null, pg_temp.id(805)),
      pg_temp.event('agreement.accepted', 'agreement-acceptance', null, pg_temp.id(801))))
$$;
savepoint padded;
select pg_temp.import('15b padded', 'super', pg_temp.padded()) || ' '
       || coalesce(pg_temp.v('15b padded')->'imported'->>'events', '-') as padded_import \gset
select pg_temp.expect('15b every text value btrimmed and a blank transaction or payment reference stored as null, as the record functions do; padded names match by lower(btrim(name)), new or not; an event of each entity type with its scope',
  'ok 11 2 2 | Suite Category Suite Service | Amaka Import|0801|Lagos|Ikeja|1 Suite Road|Imported | '
  || 'Import Clinic One|Kunle|0801|Lagos|Ikeja|2 Suite Road|Lead note|2|Suite Category | Imported sale|null|Sale note | Imported correction | '
  || 'Hub transfer|HUB-1|Paid note, Hub transfer|null| | '
  || 'adjustment.recorded adjustment ' || pg_temp.id(803) || ', agreement.accepted agreement-acceptance ' || pg_temp.id(801)
  || ', allocation.recorded allocation ' || pg_temp.id(803) || ', invitation.issued invitation ' || pg_temp.id(805)
  || ', member.created member ' || pg_temp.id(801) || ', payment.recorded payment ' || pg_temp.id(801)
  || ', rule.saved rule , transaction.recorded transaction ' || pg_temp.id(803),
  :'padded_import' || ' ' || (select count(*) from partner.categories where lower(name) in ('clinic', 'suite category')) || ' '
  || (select count(*) from partner.services where lower(name) in ('hospital emr', 'suite service'))
  || ' | ' || (select name from partner.categories where lower(name) = 'suite category')
  || ' ' || (select name from partner.services where lower(name) = 'suite service')
  || ' | ' || (select concat_ws('|', full_name, phone, state, city, address, notes) from partner.members where id = pg_temp.id(801))
  || ' | ' || (select concat_ws('|', lead_row.name, contact_person, contact_phone, state, city, address, notes,
                                (select count(*) from partner.lead_services where lead_id = lead_row.id),
                                (select category_row.name from partner.leads other_lead
                                   join partner.categories category_row on category_row.id = other_lead.category_id
                                  where other_lead.id = pg_temp.id(812)))
                 from partner.leads lead_row where lead_row.id = pg_temp.id(811))
  || ' | ' || (select concat_ws('|', description, coalesce(reference, 'null'), notes) from partner.transactions where id = pg_temp.id(831))
  || ' | ' || (select reason from partner.commission_adjustments where id = pg_temp.id(851))
  || ' | ' || (select string_agg(concat_ws('|', payment_method, coalesce(reference, 'null'), notes), ', ' order by id)
                 from partner.payments where source = 'import')
  || ' | ' || (select string_agg(concat_ws(' ', action, entity_type, coalesce(scope_member_id::text, '')), ', ' order by action)
                 from partner.events where details = '{"imported": true}' and created_at = '2025-05-02T09:00:00Z'));
rollback to savepoint padded;
select pg_temp.expect('15d the rates are checked over the result (validate_rates refuses as for any save); a document hash not lowercase hex 400; the two codes each needed, nothing written',
  'HP422 RATE_TOTAL_EXCEEDS_100 | HP400 VALIDATION_FAILED {"field": "documentSha256"} | HP400 VALIDATION_FAILED {"field": "documentSha256"} | '
  || 'HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED | ' || :'rows_15c',
  concat_ws(' | ',
    split_part(pg_temp.import('15d rates', 'super', jsonb_set(jsonb_set(pg_temp.doc(), '{rules,0,commissionValue}', '9000'),
      '{rules,1,commissionValue}', '2000')), ' {', 1),
    pg_temp.import('15d capitals', 'super', pg_temp.doc(), repeat('AB', 32)),
    pg_temp.import('15d short', 'super', pg_temp.doc(), repeat('a', 63)),
    pg_temp.import('15d ledger only', 'pfinance', pg_temp.doc()),
    pg_temp.import('15d manage only', 'padmin', pg_temp.doc()),
    pg_temp.import('15d review', 'review', pg_temp.doc()),
    pg_temp.rows()));
select pg_temp.expect('15b the import: 201 with the counts (categories and services inserted or updated), every imported member''s totals to the kobo, the active agent whose master is inactive',
  'ok | {"leads": 2, "rules": 2, "events": 3, "members": 6, "payments": 2, "services": 2, "categories": 2, "adjustments": 1, "allocations": 2, "commissions": 2, "transactions": 1} | '
  || pg_temp.id(801) || ' 25000 30000 5000 0 0, ' || pg_temp.id(802) || ' 0 0 0 0 0, ' || pg_temp.id(803) || ' 90000 60000 30000 1 1, '
  || pg_temp.id(804) || ' 0 0 0 0 0, ' || pg_temp.id(805) || ' 0 0 0 0 0, ' || pg_temp.id(806) || ' 0 0 0 1 0 | ["' || pg_temp.id(805) || '"] | false',
  pg_temp.import('15b import', 'super', pg_temp.doc())
  || ' | ' || (pg_temp.v('15b import')->'imported')::text
  || ' | ' || (select string_agg(concat_ws(' ', item->>'memberId', item->>'earnedKobo', item->>'paidKobo', item->>'outstandingKobo',
                                           item->>'facilities', item->>'onboarded'), ', ' order by position)
                 from jsonb_array_elements(pg_temp.v('15b import')->'totals') with ordinality listed(item, position))
  || ' | ' || (pg_temp.v('15b import')->'agentsUnderInactiveMaster')::text || ' | ' || (pg_temp.v('15b import')->>'replayed'));
select pg_temp.expect('15b categories and services: matched by name in any case (status, rate and version taken; name and description kept), new ones inserted',
  'Clinic inactive 2 | Suite Category active 1 | Hospital EMR percentage 1000 active 3 Kept by the import | Suite Service fixed 5000 active 1  null',
  (select concat_ws(' ', name, status, row_version) from partner.categories where lower(name) = 'clinic')
  || ' | ' || (select concat_ws(' ', name, status, row_version) from partner.categories where name = 'Suite Category')
  || ' | ' || (select concat_ws(' ', name, commission_type, default_commission_value, status, row_version, description)
                 from partner.services where lower(name) = 'hospital emr')
  || ' | ' || (select concat_ws(' ', name, commission_type, default_commission_value, status, row_version, description,
                                coalesce(product_code, 'null')) from partner.services where name = 'Suite Service'));
select pg_temp.expect('15b members: their document ids and statuses, the address lower-cased, no account, not QA, imported, no creator; the history as given',
  'Amaka Import e5-import-ma@example.test master  active 2025-01-10 | Bayo Import e5-import-mb@example.test master  inactive 2025-01-10 | '
  || 'Femi Import e5-import-fa1@example.test field ' || pg_temp.id(801) || ' active 2025-01-12 | '
  || 'Fola Import e5-import-fa2@example.test field ' || pg_temp.id(801) || ' inactive 2025-01-12 | '
  || 'Funke Import e5-import-fb1@example.test field ' || pg_temp.id(802) || ' active 2025-01-12 | '
  || 'Fisayo Import e5-import-fi@example.test field  active 2025-01-12 | 6 6 6 6 | 6',
  (select string_agg(concat_ws(' ', full_name, email, member_type, coalesce(parent_member_id::text, ''), status, joined_on), ' | ' order by id)
     from partner.members where source = 'import')
  || ' | ' || concat_ws(' ', (select count(*) from partner.members where source = 'import' and account_id is null),
                        (select count(*) from partner.members where source = 'import' and not is_qa),
                        (select count(*) from partner.members where source = 'import' and created_by_account_id is null),
                        (select count(*) from partner.member_parent_history history_row
                           join partner.members member_row on member_row.id = history_row.member_id
                          where member_row.source = 'import' and history_row.valid_from = member_row.joined_on
                            and history_row.recorded_by_account_id is null))
  || ' | ' || (select count(*) from partner.member_parent_history history_row
                 join partner.members member_row on member_row.id = history_row.member_id where member_row.source = 'import'));
select pg_temp.expect('15b leads (created and updated at createdAt, no creator, the contact address lower-cased), their services and one status row each; rules with revision 1',
  'Import Clinic One Clinic import@example.test onboarded 2025-02-01 true 2 onboarded | Import Clinic Two Suite Category null new 2025-02-02 true 0 new | '
  || '1 null t {"status": "active", "ruleScope": "direct", "effectiveFrom": "2025-01-12", "commissionType": "percentage", "commissionValue": 1000} | 2 2',
  (select string_agg(concat_ws(' ', lead_row.name, category_row.name, coalesce(lead_row.contact_email, 'null'), lead_row.onboarding_status,
                               lead_row.registered_on, (lead_row.created_at = lead_row.updated_at and lead_row.created_by_account_id is null)::text,
                               (select count(*) from partner.lead_services where lead_id = lead_row.id),
                               (select string_agg(coalesce(from_status, '') || to_status, ',') from partner.lead_status_history history_row
                                 where history_row.lead_id = lead_row.id and history_row.changed_by_account_id is null
                                   and history_row.changed_at = lead_row.created_at)), ' | ' order by lead_row.id)
     from partner.leads lead_row join partner.categories category_row on category_row.id = lead_row.category_id)
  || ' | ' || (select concat_ws(' ', revision_row.revision, coalesce(revision_row.before::text, 'null'), revision_row.changed_by_account_id is null,
                                revision_row.after) from partner.commission_rule_revisions revision_row where revision_row.rule_id = pg_temp.id(821))
  || ' | ' || (select count(*) from partner.commission_rules where created_by_account_id is null)
  || ' ' || (select count(*) from partner.commission_rule_revisions where revision = 1 and before is null));
select pg_temp.expect('15b the ledger rows as given: imported, no recorder, no preview hash, created at createdAt (allocations at their payment''s)',
  'true true | true true | true | 90000/60000/30000/partially_paid 25000/20000/5000/partially_paid | 1 2',
  ((select source = 'import' and recorded_by_account_id is null and preview_sha256 is null and created_at = '2025-03-01T09:00:00Z'
     from partner.transactions where id = pg_temp.id(831)))::text
  || ' ' || ((select count(*) from partner.commissions where source = 'import' and created_at in ('2025-03-01T09:00:00Z', '2025-03-01T09:00:01Z')) = 2)::text
  || ' | ' || ((select source = 'import' and recorded_by_account_id is null and created_at = '2025-03-05T09:00:00Z' and reason = 'Imported correction'
                  from partner.commission_adjustments where id = pg_temp.id(851)))::text
  || ' ' || ((select count(*) from partner.payments where source = 'import' and recorded_by_account_id is null) = 2)::text
  || ' | ' || ((select bool_and(allocation_row.source = 'import' and allocation_row.created_at = payment_row.created_at)
                  from partner.payment_allocations allocation_row join partner.payments payment_row on payment_row.id = allocation_row.payment_id))::text
  || ' | ' || pg_temp.balance(pg_temp.id(841)) || ' ' || pg_temp.balance(pg_temp.id(842))
  || ' | ' || (select count(*) from partner.transactions) || ' ' || (select count(*) from partner.commissions));
select pg_temp.expect('15b the events: system, no actor, scoped by 12.3 (finance for the finance actions), {"imported": true}, no correlation, at createdAt; import.loaded (platform, finance, no scope, the hash and the counts), one audit row with the same, one command naming the event',
  'commission.created system finance ' || pg_temp.id(803) || ' {"imported": true} | lead.created system team ' || pg_temp.id(803) || ' {"imported": true} | '
  || 'settings.updated system team  {"imported": true} | true | import.loaded platform finance import ' || repeat('ab', 32) || ' 11 | '
  || 'admin.partner.import.load partner-import true true | true',
  (select string_agg(concat_ws(' ', action, actor_kind, scope_kind, coalesce(scope_member_id::text, ''), details), ' | ' order by action)
     from partner.events where details = '{"imported": true}')
  || ' | ' || ((select bool_and(actor_account_id is null and actor_member_id is null and correlation_id is null) from partner.events
                 where details = '{"imported": true}') and (select count(*) from partner.events where details = '{"imported": true}'
                                                                                and created_at = '2025-02-01T10:00:00Z') = 1)::text
  || ' | ' || (select concat_ws(' ', action, actor_kind, scope_kind, entity_type, details->>'documentSha256',
                                (select count(*) from jsonb_object_keys(details - 'documentSha256')))
                 from partner.events where action = 'import.loaded' and scope_member_id is null and entity_id is null)
  || ' | ' || (select concat_ws(' ', audit_row.action, audit_row.resource_type,
                                (audit_row.resource_id = (select id::text from partner.events where action = 'import.loaded'))::text,
                                (audit_row.details = (select details from partner.events where action = 'import.loaded'))::text)
                 from audit.events audit_row where audit_row.correlation_id = pg_temp.corr('15b import'))
  || ' | ' || (select (resource_id = (select id from partner.events where action = 'import.loaded'))::text from partner.commands
                where idempotency_key = pg_temp.k('15b import')));
select pg_temp.expect('15e a second import: 409 (members now exist); a payment made since', 'HP409 IMPORT_NOT_ALLOWED | ok',
  pg_temp.import('15e again', 'super', pg_temp.doc()) || ' | ' || pg_temp.pay('15e pay', 'pfinance', pg_temp.body(pg_temp.id(803), 30000)));
-- A member with source import made since (as the owner can): the replay still answers the counts as loaded.
insert into partner.members (id, full_name, email, member_type, status, joined_on, is_qa, source)
values (pg_temp.id(898), 'Later Import Suite', 'e5-later-import@example.test', 'master', 'active', current_date, false, 'import');
select pg_temp.rows() as rows_15e \gset
select pg_temp.expect('15e a replay: the counts as loaded (from the event), the totals now, replayed, nothing written',
  'ok true {"leads": 2, "rules": 2, "events": 3, "members": 6, "payments": 2, "services": 2, "categories": 2, "adjustments": 1, "allocations": 2, "commissions": 2, "transactions": 1} 90000 90000 0 ["' || pg_temp.id(805) || '"] | ' || :'rows_15e',
  pg_temp.import('15b import', 'super', '{"anything": "else"}') || ' ' || (pg_temp.v('15b import')->>'replayed') || ' '
  || (pg_temp.v('15b import')->'imported')::text || ' '
  || (select concat_ws(' ', item->>'earnedKobo', item->>'paidKobo', item->>'outstandingKobo')
        from jsonb_array_elements(pg_temp.v('15b import')->'totals') item where item->>'memberId' = pg_temp.id(803)::text)
  || ' ' || (pg_temp.v('15b import')->'agentsUnderInactiveMaster')::text || ' | ' || pg_temp.rows());

-- 17. The sealed QA step with the tenant installed (0123's install, as 0151's suite calls it): E5 taken away (E4's
-- two bodies back), the tenant installed, then E5 applied.
select pg_temp.take_e5_away(array[:'e4_commission_balance', :'e4_member_totals']);
update platform.control_settings set enabled = true where control_key = 'outreach_organiser_signup_enabled';
select identity.sealed_qa_install() is not null as e5_tenant \gset
select pg_temp.expect('17 the tenant installed: QA Hospital a QA facility; E5 absent; no QA row of E5',
  'true | ' || :'made_none' || ' | ' || :'qa_none',
  identity.sealed_qa_facility('c0a00002-0000-4000-8000-000000000001')::text || ' | ' || pg_temp.made() || ' | ' || pg_temp.qa_made());
-- What else of the tenant there is: the rows the QA step must not touch.
create function pg_temp.tenant_print() returns text language sql volatile as $$
  select concat_ws(' ', (select count(*) from auth.accounts where source_system = 'hid-sealed-qa'),
    (select count(*) from identity.sealed_qa_members), (select count(*) from identity.staff),
    (select count(*) from identity.staff_facility_memberships), (select count(*) from auth.account_roles),
    (select count(*) from audit.events), (select count(*) from partner.members), (select count(*) from partner.member_parent_history),
    (select count(*) from partner.events), (select count(*) from partner.invitations))
$$;
select pg_temp.tenant_print() as tenant_before, pg_temp.locks_now() as qa_locks_before \gset
savepoint qa_base;
-- 17d. An address held elsewhere, and a fixed id held, refuse with the tenant (55000, nothing written).
insert into identity.organizations (id, name, slug) values
  ('e5000001-0000-4000-8000-000000000002', 'Real Test Organization E5', 'real-test-organization-e5-suite');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('e5000002-0000-4000-8000-000000000002', 'e5000001-0000-4000-8000-000000000002', 'Real Test Clinic E5',
   'REAL-TEST-E5-SUITE', 'Africa/Lagos', true, 'verified');
insert into auth.accounts (id, subject, email, display_name, status) values
  ('e5000003-0000-4000-8000-000000000001', 'staff:e5000003-0000-4000-8000-000000000001', 'e5-inviter@example.invalid',
   'Test Inviter', 'active');
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active) values
  ('e5000004-0000-4000-8000-000000000001', 'e5000003-0000-4000-8000-000000000001', 'Test Inviter',
   'e5-inviter@example.invalid', 'verified', 'org_admin', true);
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active) values
  ('e5000005-0000-4000-8000-000000000001', 'e5000004-0000-4000-8000-000000000001', 'e5000003-0000-4000-8000-000000000001',
   'e5000001-0000-4000-8000-000000000002', 'e5000002-0000-4000-8000-000000000002', 'org_admin', 'org_admin', true, true);
create function pg_temp.staff_invite(address text, expires timestamptz) returns void language sql as $$
  insert into identity.staff_invitations (id, organization_id, facility_id, invited_by_account_id,
    invited_by_membership_id, invitee_name, invitee_email, role_code, licence_body, licence_number, attestation_version,
    attested_at, link_token_hmac, email_code_hmac, key_version, last_sent_at, last_send_id, expires_at, idempotency_key,
    request_sha256, correlation_id)
  values (gen_random_uuid(), 'e5000001-0000-4000-8000-000000000002', 'e5000002-0000-4000-8000-000000000002',
    'e5000003-0000-4000-8000-000000000001', 'e5000005-0000-4000-8000-000000000001', 'Invited Person', address,
    'receptionist', null, null, 'facility-staff-attestation-v1', clock_timestamp() - interval '1 hour', repeat('1', 64),
    repeat('2', 64), 'v1', clock_timestamp() - interval '1 hour', gen_random_uuid(), expires, 'e5-suite-invite-01',
    repeat('c', 64), 'e5-suite-invite-01');
$$;
create function pg_temp.application(address text, status text) returns void language sql as $$
  insert into identity.organization_applications (id, product_code, organization_name, organization_type,
    cac_registration_number, administrator_name, administrator_email, status)
  values (gen_random_uuid(), 'ehr', 'Applicant Clinic Ltd', 'hospital', 'RC5000001', 'Applicant Admin', address, status);
$$;
savepoint taken;
\set taken '55000 earn1e: SEALED_QA_ADDRESS_TAKEN | 0 rows, 0 audit rows'
\set free 'applied | 8 rows, 2 audit rows'
insert into auth.accounts (id, subject, email, display_name, status) values
  ('e5000003-0000-4000-8000-000000000002', 'staff:e5000003-0000-4000-8000-000000000002', 'EARN@HealthIdentityDirectory.com',
   'Someone Else', 'active');
:runE5
select pg_temp.expect('17d earn@ held by another account (any case)', :'taken',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.qa_made());
rollback to savepoint taken;
insert into auth.accounts (id, subject, email, display_name, status) values
  ('e5000003-0000-4000-8000-000000000002', 'staff:e5000003-0000-4000-8000-000000000002', 'earn2@healthidentitydirectory.com',
   'Someone Locked', 'locked');
:runE5
select pg_temp.expect('17d earn2@ held by a locked account', :'taken', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.qa_made());
rollback to savepoint taken;
insert into auth.accounts (id, subject, email, display_name, status) values
  ('e5000003-0000-4000-8000-000000000003', 'staff:e5000003-0000-4000-8000-000000000003', 'e5-staff@example.invalid',
   'Someone Else', 'active');
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active) values
  ('e5000004-0000-4000-8000-000000000002', 'e5000003-0000-4000-8000-000000000003', 'Someone Else',
   'earn2@healthidentitydirectory.com', 'verified', 'nurse', true);
:runE5
select pg_temp.expect('17d earn2@ held by a staff record', :'taken', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.qa_made());
rollback to savepoint taken;
select pg_temp.application('earn@healthidentitydirectory.com', 'pending_verification');
:runE5
select pg_temp.expect('17d earn@ the first administrator of an open organization application', :'taken',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.qa_made());
rollback to savepoint taken;
select pg_temp.staff_invite('earn2@healthidentitydirectory.com', clock_timestamp() + interval '2 days');
:runE5
select pg_temp.expect('17d earn2@ invited by a pending staff invitation', :'taken',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.qa_made());
rollback to savepoint taken;
select pg_temp.expect('17d a QA member made with earn2@ (a partner member that is not the step''s)', 'ok',
  pg_temp.create_member('17d member', 'super', '{"fullName": "QA Taken Suite", "email": "earn2@healthidentitydirectory.com", "memberType": "master", "isQa": true}', 152, true));
:runE5
select pg_temp.expect('17d earn2@ held by a partner member', :'taken', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.qa_made());
rollback to savepoint taken;
insert into auth.accounts (id, subject, email, display_name, status) values
  ('e5000003-0000-4000-8000-000000000002', 'staff:e5000003-0000-4000-8000-000000000002', 'earn@healthidentitydirectory.com',
   'Someone Deleted', 'deleted');
:runE5
select pg_temp.expect('17d a deleted account does not hold the address', :'free', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.qa_made());
rollback to savepoint taken;
select pg_temp.staff_invite('earn2@healthidentitydirectory.com', clock_timestamp() - interval '1 minute');
:runE5
select pg_temp.expect('17d an expired pending invitation does not hold it', :'free', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.qa_made());
rollback to savepoint taken;
insert into auth.accounts (id, subject, email, display_name, status) values
  ('c0a00003-0000-4000-8000-0000000000e2', 'staff:e5-suite-not-qa', 'e5-someone@example.invalid', 'Not The QA Field', 'active');
:runE5
select pg_temp.expect('17d a fixed id held by a real account, with the tenant: SEALED_QA_ID_TAKEN, nothing written',
  '55000 earn1e: SEALED_QA_ID_TAKEN | 1 rows, 0 audit rows', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.qa_made());
rollback to savepoint taken;
rollback to savepoint qa_base;

-- 17b. E5 applies with the tenant: the two logins, exactly as contract 14 and 0151 say.
:runE5
select pg_temp.expect('17b applied; 8 rows (2 accounts, 2 sealed members, 2 members, 2 history rows) and 2 audit rows', 'applied | ' || :'qa_all',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.qa_made());
select pg_temp.expect('17b the accounts: subject, address, name, pending_reset, no password, the email verified, hid-sealed-qa, QA accounts',
  'c0a00003-0000-4000-8000-0000000000e1 sealed-qa:c0a00003-0000-4000-8000-0000000000e1 earn@healthidentitydirectory.com QA Partner Master pending_reset t t t hid-sealed-qa t | '
  || 'c0a00003-0000-4000-8000-0000000000e2 sealed-qa:c0a00003-0000-4000-8000-0000000000e2 earn2@healthidentitydirectory.com QA Partner Field pending_reset t t t hid-sealed-qa t',
  (select string_agg(concat_ws(' ', id, subject, email, display_name, status, password_hash is null, password_algorithm is null,
                               email_verified_at is not null, source_system, identity.sealed_qa_account(id)), ' | ' order by id)
     from auth.accounts where id in ('c0a00003-0000-4000-8000-0000000000e1', 'c0a00003-0000-4000-8000-0000000000e2')));
select pg_temp.expect('17b the members: linked, the master and the field member under it, QA, qa_seed, active, no creator, joined today, no invitation; one history row each from the joined day',
  'c0a0000e-0000-4000-8000-0000000000e1 c0a00003-0000-4000-8000-0000000000e1 QA Partner Master earn@healthidentitydirectory.com master  active t qa_seed t ' || pg_temp.today() || ' 0 | '
  || 'c0a0000e-0000-4000-8000-0000000000e2 c0a00003-0000-4000-8000-0000000000e2 QA Partner Field earn2@healthidentitydirectory.com field c0a0000e-0000-4000-8000-0000000000e1 active t qa_seed t ' || pg_temp.today() || ' 0 | '
  || 'c0a0000e-0000-4000-8000-0000000000e1  ' || pg_temp.today() || ' t, c0a0000e-0000-4000-8000-0000000000e2 c0a0000e-0000-4000-8000-0000000000e1 ' || pg_temp.today() || ' t',
  (select string_agg(concat_ws(' ', id, account_id, full_name, email, member_type, coalesce(parent_member_id::text, ''), status, is_qa, source,
                               created_by_account_id is null, joined_on, (select count(*) from partner.invitations where member_id = member_row.id)),
                     ' | ' order by id)
     from partner.members member_row where id in ('c0a0000e-0000-4000-8000-0000000000e1', 'c0a0000e-0000-4000-8000-0000000000e2'))
  || ' | ' || (select string_agg(concat_ws(' ', member_id, coalesce(parent_member_id::text, ''), valid_from, recorded_by_account_id is null),
                                 ', ' order by member_id)
                 from partner.member_parent_history where member_id in ('c0a0000e-0000-4000-8000-0000000000e1', 'c0a0000e-0000-4000-8000-0000000000e2')));
select pg_temp.expect('17b the audit rows: the system actor, no subject, account, membership, facility, organization or patient; the member as resource; ids and the decision only',
  'system identity.sealed-qa.partner-login-add success partner-member c0a0000e-0000-4000-8000-0000000000e1 healthcare-operations migration hid-sealed-qa Owner decision Q-O10: the sealed QA partner logins t {"decision": "Q-O10", "memberId": "c0a0000e-0000-4000-8000-0000000000e1", "accountId": "c0a00003-0000-4000-8000-0000000000e1", "memberType": "master"} | '
  || 'system identity.sealed-qa.partner-login-add success partner-member c0a0000e-0000-4000-8000-0000000000e2 healthcare-operations migration hid-sealed-qa Owner decision Q-O10: the sealed QA partner logins t {"decision": "Q-O10", "memberId": "c0a0000e-0000-4000-8000-0000000000e2", "accountId": "c0a00003-0000-4000-8000-0000000000e2", "memberType": "field"}',
  (select string_agg(concat_ws(' ', actor_type, action, outcome, resource_type, resource_id, purpose_of_use, provenance, source_system, reason,
                               actor_subject is null and actor_account_id is null and actor_membership_id is null and facility_id is null
                               and organization_id is null and patient_id is null, details), ' | ' order by resource_id)
     from audit.events where correlation_id = 'earn1-sealed-qa-partner-logins'));
select pg_temp.expect('17b nothing else of the tenant changed: two accounts, two sealed members, two members, two history rows and two audit rows more; no staff record, membership, role, event or invitation',
  'true', (pg_temp.tenant_print() = (select concat_ws(' ', parts[1]::integer + 2, parts[2]::integer + 2, parts[3], parts[4], parts[5],
                                                      parts[6]::integer + 2, parts[7]::integer + 2, parts[8]::integer + 2, parts[9], parts[10])
                                       from (select string_to_array(:'tenant_before', ' ') as parts) split))::text);
select pg_temp.expect('17b the step''s locks stay within the declared ones', '',
  coalesce((select string_agg(relation.oid::regclass::text || ' ' || held.mode, ', ')
              from pg_locks held join pg_class relation on relation.oid = held.relation
             where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted and relation.relkind in ('r', 'p')
               and relation.relnamespace not in ('pg_catalog'::regnamespace, 'information_schema'::regnamespace)
               and (relation.oid::regclass::text || ' ' || held.mode) <> all (string_to_array(coalesce(:'qa_locks_before', ''), ','))
               and relation.oid::regclass::text not in ('partner.payments', 'partner.payment_allocations', 'partner.payment_reversals')
               and not exists (select 1 from pg_temp.declared() declared
                                where declared.relation = relation.oid::regclass::text
                                  and pg_temp.mode_rank(held.mode) <= pg_temp.mode_rank(declared.strongest))), ''));
-- 17c. The logins: no partner while pending_reset; once the owner sets a password (active), the partner session.
select pg_temp.expect('17c no session member while pending_reset (an account the partner product knows all the same)', '0 0 | true',
  (select count(*) from partner.session_member('c0a00003-0000-4000-8000-0000000000e1')) || ' '
  || (select count(*) from partner.session_member('c0a00003-0000-4000-8000-0000000000e2')) || ' | '
  || partner.account_is_partner('c0a00003-0000-4000-8000-0000000000e1')::text);
update auth.accounts set status = 'active', row_version = row_version + 1
 where id in ('c0a00003-0000-4000-8000-0000000000e1', 'c0a00003-0000-4000-8000-0000000000e2');
select pg_temp.expect('17c once active: the master''s 10 codes, the agent''s 7 and its reporting master, QA; a partner account',
  'master 10 t  | field 7 t QA Partner Master | true',
  (select concat_ws(' ', member_type, cardinality(permissions), is_qa, coalesce(reporting_master_name, ''))
     from partner.session_member('c0a00003-0000-4000-8000-0000000000e1'))
  || ' | ' || (select concat_ws(' ', member_type, cardinality(permissions), is_qa, coalesce(reporting_master_name, ''))
                 from partner.session_member('c0a00003-0000-4000-8000-0000000000e2'))
  || ' | ' || partner.account_is_partner('c0a00003-0000-4000-8000-0000000000e1')::text);
\set qa_master_subject 'sealed-qa:c0a00003-0000-4000-8000-0000000000e1'
select pg_temp.expect('17c the gate holds them until an agreement is active and accepted; then the master invites a QA agent (an address of the owner''s domain), never another address',
  'HP428 PARTNER_AGREEMENT_REQUIRED {"reason": "NO_ACTIVE_AGREEMENT"} | ok | ok | ok | HP422 QA_ADDRESS_REQUIRED | ok 0 2',
  concat_ws(' | ',
    pg_temp.go('17c gate', :'qa_master_subject', 'select partner.overview()'),
    pg_temp.go('17c activate', pg_temp.s('super'), format('select partner.admin_agreement_activate(''1.0'', %L, %L)',
      pg_temp.k('17c activate'), pg_temp.h('17c activate'))),
    pg_temp.go('17c accept', :'qa_master_subject', format('select partner.agreement_accept(''1.0'', %L, %L, %L)',
      (select body_sha256 from partner.agreement_versions where version = '1.0'), pg_temp.k('17c accept'), pg_temp.h('17c accept'))),
    pg_temp.go('17c invite qa', :'qa_master_subject', format('select partner.member_invite(%L::jsonb, %L, %L, %L, ''v1'', %L, %L)',
      '{"fullName": "QA Agent Suite", "email": "earn+e5suite1@healthidentitydirectory.com", "phone": "", "state": "", "city": "", "address": ""}',
      pg_temp.id(161), pg_temp.h('t161'), pg_temp.h('c161'), pg_temp.k('17c invite qa'), pg_temp.h('17c invite qa'))),
    pg_temp.go('17c invite real', :'qa_master_subject', format('select partner.member_invite(%L::jsonb, %L, %L, %L, ''v1'', %L, %L)',
      '{"fullName": "Real Agent Suite", "email": "e5-real-agent@example.test", "phone": "", "state": "", "city": "", "address": ""}',
      pg_temp.id(162), pg_temp.h('t162'), pg_temp.h('c162'), pg_temp.k('17c invite real'), pg_temp.h('17c invite real'))),
    pg_temp.go('17c overview', :'qa_master_subject', 'select partner.overview()') || ' '
      || (pg_temp.v('17c overview')->'counts'->>'facilities') || ' ' || (pg_temp.v('17c overview')->'counts'->>'teamMembers')));
select pg_temp.expect('17c the QA logins and the agent they invite are QA; the admin lists and reports leave them out without includeQa',
  'true | 0 | 3 | 0 | 2',
  (select bool_and(is_qa)::text from partner.members where id in ('c0a0000e-0000-4000-8000-0000000000e1', 'c0a0000e-0000-4000-8000-0000000000e2')
      or email = 'earn+e5suite1@healthidentitydirectory.com')
  || ' | ' || (select count(*) from jsonb_array_elements(partner.report_rows('aggregator-list', null, null, true)->'rows') item
                where item->>'memberId' like 'c0a0000e-%')
  || ' | ' || (select count(*) from jsonb_array_elements(partner.report_rows('aggregator-list', '{"includeQa": true}', null, true)->'rows') item
                where item->>'memberId' like 'c0a0000e-%' or item->>'fullName' = 'QA Agent Suite')
  || ' | ' || (select count(*) from jsonb_array_elements(partner.report_rows('outstanding-balances', null, null, true)->'rows') item
                where item->>'memberId' like 'c0a0000e-%')
  || ' | ' || (select count(*) from jsonb_array_elements(partner.report_rows('outstanding-balances', '{"includeQa": true}', null, true)->'rows') item
                where item->>'memberId' like 'c0a0000e-%'));
-- 17e. A second run.
select pg_temp.qa_made() as qa_after_17b \gset
:runE5
select pg_temp.expect('17e a second run: already applied, the QA rows as they were', :'already' || ' | ' || :'qa_all',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.qa_made());
-- 17f. The redo after the undo: the undo document's steps (the three tables and the 16 functions dropped, E4's two
-- bodies back, then its member and account statements exactly as the document has them: every active member whose
-- parent is one of the two (the field member and the agent the QA master invited in 17c), the field member, the master,
-- both accounts disabled), then E5 again: it applies and writes no second QA row; any other holder of a fixed id is
-- still refused.
select pg_temp.expect('17f before the undo: the QA master has two active members under it, the field member and the agent it invited',
  'QA Agent Suite active, QA Partner Field active',
  (select string_agg(full_name || ' ' || status, ', ' order by full_name) from partner.members
    where parent_member_id = 'c0a0000e-0000-4000-8000-0000000000e1'));
select pg_temp.take_e5_away(array[:'e4_commission_balance', :'e4_member_totals']);
update partner.members set status = 'inactive', row_version = row_version + 1, updated_at = clock_timestamp()
 where parent_member_id in ('c0a0000e-0000-4000-8000-0000000000e1', 'c0a0000e-0000-4000-8000-0000000000e2')
   and status = 'active';
update partner.members set status = 'inactive', row_version = row_version + 1, updated_at = clock_timestamp()
 where id = 'c0a0000e-0000-4000-8000-0000000000e2' and status = 'active';
update partner.members set status = 'inactive', row_version = row_version + 1, updated_at = clock_timestamp()
 where id = 'c0a0000e-0000-4000-8000-0000000000e1' and status = 'active';
update auth.accounts set status = 'disabled', row_version = row_version + 1, updated_at = clock_timestamp()
 where id in ('c0a00003-0000-4000-8000-0000000000e1', 'c0a00003-0000-4000-8000-0000000000e2')
   and status <> 'disabled';
select pg_temp.expect('17f the undo''s member and account statements leave the master, the field member and the agent inactive and both accounts disabled',
  'QA Agent Suite inactive, QA Partner Field inactive, QA Partner Master inactive | disabled disabled',
  (select string_agg(full_name || ' ' || status, ', ' order by full_name) from partner.members
    where id = 'c0a0000e-0000-4000-8000-0000000000e1' or parent_member_id = 'c0a0000e-0000-4000-8000-0000000000e1')
  || ' | ' || (select string_agg(status, ' ' order by id) from auth.accounts
                where id in ('c0a00003-0000-4000-8000-0000000000e1', 'c0a00003-0000-4000-8000-0000000000e2')));
savepoint redo;
select pg_temp.audit_count() as audit_before_redo \gset
:runE5
select pg_temp.expect('17f E5 applies again after its undo: no second QA row, the logins left inactive and disabled',
  'applied | ' || :'made_all' || ' | ' || :'qa_all' || ' | inactive inactive disabled disabled | ' || :'audit_before_redo',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made() || ' | ' || pg_temp.qa_made()
  || ' | ' || (select string_agg(status, ' ' order by id) from partner.members
                where id in ('c0a0000e-0000-4000-8000-0000000000e1', 'c0a0000e-0000-4000-8000-0000000000e2'))
  || ' ' || (select string_agg(status, ' ' order by id) from auth.accounts
                where id in ('c0a00003-0000-4000-8000-0000000000e1', 'c0a00003-0000-4000-8000-0000000000e2'))
  || ' | ' || pg_temp.audit_count());
rollback to savepoint redo;
update auth.accounts set subject = 'staff:e5-suite-moved', row_version = row_version + 1 where id = 'c0a00003-0000-4000-8000-0000000000e2';
:runE5
select pg_temp.expect('17f one of the rows no longer exactly the step''s (an account''s subject changed): SEALED_QA_ID_TAKEN',
  '55000 earn1e: SEALED_QA_ID_TAKEN | ' || :'made_none', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint redo;
alter table partner.members disable trigger members_guard;
update partner.members set is_qa = false, row_version = row_version + 1 where id = 'c0a0000e-0000-4000-8000-0000000000e2';
alter table partner.members enable trigger members_guard;
:runE5
select pg_temp.expect('17f a member at a fixed id that is no longer QA (all else the step''s): SEALED_QA_ID_TAKEN',
  '55000 earn1e: SEALED_QA_ID_TAKEN | ' || :'made_none', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint redo;

rollback;

\if :e5_dblink_available
\if :e5_dblink_create
drop extension dblink;
\endif
\endif
\echo 'EARN-1 E5 migration suite passed'
