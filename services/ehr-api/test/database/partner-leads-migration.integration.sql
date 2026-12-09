\set ON_ERROR_STOP on
-- EARN-1 E3 (provisional 0212): the partner leads and catalogue, the file
-- itself, run as written (psql \ir) the way the runner runs it inside its
-- transaction, and then its functions as identity-api calls them.
-- Rollback-only, apart from the dblink extension below. On a migrated
-- database E3 has run already. E3 is run as the owner of schema partner (a
-- superuser session takes that role for the suite; the runtime, ownership and
-- concurrency cases need a superuser session and are skipped otherwise):
--   1. busy refusals, first, before this transaction locks any table: a
--      second session (dblink) writes identity.organizations,
--      identity.organization_applications, identity.facilities or
--      partner.members (ROW EXCLUSIVE), or holds an identity table as vacuum
--      or analyze does (SHARE UPDATE EXCLUSIVE) or an identity table or
--      partner.members as an index build does (SHARE): E3 tries for about 5
--      seconds and refuses with 55P03 "earn1c: ... stayed busy for 5 seconds;
--      nothing applied; run the release again at a quieter time"; while this
--      transaction holds another file's strong lock it refuses at once ("...
--      so it does not wait; ..."), but the runner's own ledger table altered
--      in it is no such lock; readers and row locks do not stop it;
--   2. a second run answers "earn1c: already applied", also after a later
--      file's replacements and with a later file's table beside it;
--   3. E3 (and anything after it) taken away and E2 applied again for this
--      transaction: the half states and the preconditions (E1 and E2 absent
--      by their objects, E2 not as reviewed, every pinned body, SECURITY
--      DEFINER and search_path, E2's grants, indexes, triggers and owners,
--      each audit pin, every pinned column and its type, key and check, row
--      level security on an identity table, each ownership and privilege
--      check, an LC_CTYPE or locale provider outside the accepted list)
--      refuse, nothing applied, and each accepted LC_CTYPE applies;
--   4. E3 applies within its four declared locks, makes exactly its objects,
--      seeds, policies, constraints (NOT NULL among them), triggers, functions
--      and grants, leaves schema partner's ACL as it was, replaces
--      member_totals, writes no shared row, answers "already applied" again,
--      and a missing piece (a function, a seeded category) is not "already
--      applied"; without hid_schema_test_runtime it grants to
--      hid_identity_runtime alone; while this transaction holds an earlier
--      file's lock it applies in one attempt;
--   5. the runtimes: identity-api's login role executes an entry point and
--      nothing else of E3; ehr-api's and pharmacy-api's execute nothing; a
--      member of the owner reads no row;
--   6. the table rules: truncate, update and delete refused,
--      lead_services_guard, the CHECKs, the unique backstops, the foreign
--      keys, the generated columns;
--   7. the catalogue functions;
--   8. the partner lead functions over a matrix of callers (masters, their
--      agents, an independent agent, an inactive member, an agent of an
--      inactive master, a QA master and agent, a platform admin with no
--      member);
--   9. the admin lead functions: lists, reads, creates with duplicate reviews,
--      reassignment, the customer link and its refusals, the admin roles;
--  10. idempotency of every write: a replay is built as its first answer
--      (a partner's LeadRow, an admin's AdminLeadRow), and a replay whose
--      resource no longer exists answers 404;
--  11. the audit rows' actors, no name, contact, address, note or reason in
--      any audit row or event, no other network's ids in an event a partner
--      reads, and no write without a correlation id;
--  12. the helpers, member_totals as replaced, the leads lock and the lock
--      clauses.
-- Fictional people, places and addresses only; ids start e3.
set plpgsql.variable_conflict = error;

-- dblink is created before the transaction (creating it inside would lock its result type at ACCESS EXCLUSIVE,
-- which E3 reads as "this transaction holds an earlier migration's locks") and dropped again at the end.
select exists (select 1 from pg_available_extensions where name = 'dblink')
         and current_setting('is_superuser') = 'on' as e3_dblink_available,
       not exists (select 1 from pg_extension where extname = 'dblink') as e3_dblink_create,
       current_setting('is_superuser') = 'on' as e3_superuser \gset
\if :e3_dblink_available
\if :e3_dblink_create
create extension dblink with schema public;
\endif
\endif

begin;

-- The second session is opened before this session takes the owner's role (dblink needs a superuser or a password).
\if :e3_dblink_available
select public.dblink_connect('e3_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
\endif
-- E3 runs as the owner of schema partner (contract 5.1: equality). A superuser session takes that role.
select pg_get_userbyid(nspowner) as e3_owner from pg_namespace where nspname = 'partner' \gset
set local role :"e3_owner";

\set runE3 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0212_partner_leads_and_catalogue.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'
\set runE2 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0211_partner_members_and_agreements.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'

-- A case: stops the suite at once when it fails. (Functions only until 1 is done: a temporary table or sequence
-- would be a relation this transaction holds at ACCESS EXCLUSIVE.)
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception 'EARN-1 E3 migration suite failed: %: expected [%] got [%]', case_name, expected,
      coalesce(actual, 'null');
  end if;
  raise notice 'EARN-1 E3 suite: % passed', case_name;
end
$$;
-- The runner's test for a file's own busy refusal (dry-run-attempts.mjs: E3's tag), or the answer.
create function pg_temp.answer(sqlstate text, message text) returns text language sql immutable as $$
  select case when sqlstate = '55P03' and message ~ '^earn1c: '
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              when sqlstate = '00000' then 'applied'
              else sqlstate || ' ' || message end;
$$;
-- What E3 makes, in one line, counted by name (a later file's objects are not counted): tables, functions,
-- categories, services (counted only where the table is there, so by dynamic statements).
create function pg_temp.made() returns text language plpgsql as $$
declare
  counted bigint[] := array[]::bigint[];
  table_name text;
  n bigint;
begin
  foreach table_name in array array['partner.categories', 'partner.services'] loop
    n := 0;
    if to_regclass(table_name) is not null then
      execute 'select count(*) from ' || table_name into n;
    end if;
    counted := counted || n;
  end loop;
  return (select count(*) from pg_class where relnamespace = 'partner'::regnamespace and relkind = 'r'
            and relname in ('categories', 'services', 'leads', 'lead_services', 'lead_status_history',
                            'duplicate_reviews')) || ' tables, '
    || (select count(*) from pg_proc where pronamespace = 'partner'::regnamespace
          and proname = any (array['normalize_name_key', 'normalize_phone_digits', 'duplicate_matches',
                                   'identity_name_match', 'lead_json', 'lead_commissions', 'lead_services_guard',
                                   'leads_list', 'lead_get', 'lead_create', 'lead_update', 'services_list',
                                   'categories_list', 'admin_services_list', 'admin_services_save',
                                   'admin_categories_list', 'admin_categories_save', 'admin_leads_list',
                                   'admin_lead_get', 'admin_lead_create', 'admin_lead_update', 'admin_lead_link',
                                   'admin_lead_unlink'])) || ' functions, '
    || counted[1] || ' categories, ' || counted[2] || ' services';
end
$$;
-- E2's objects, counted by name, and member_totals' body md5.
create function pg_temp.e2_state() returns text language sql as $$
  select (select count(*) from pg_class where relnamespace = 'partner'::regnamespace and relkind = 'r'
            and relname in ('settings', 'members', 'member_parent_history', 'invitations', 'role_grants',
                            'agreement_versions', 'agreement_acceptances', 'events', 'commands')) || ' tables, '
    || (select count(*) from pg_proc where pronamespace = 'partner'::regnamespace
          and proname not in ('normalize_name_key', 'normalize_phone_digits', 'duplicate_matches',
                              'identity_name_match', 'lead_json', 'lead_commissions', 'lead_services_guard',
                              'leads_list', 'lead_get', 'lead_create', 'lead_update', 'services_list',
                              'categories_list', 'admin_services_list', 'admin_services_save', 'admin_categories_list',
                              'admin_categories_save', 'admin_leads_list', 'admin_lead_get', 'admin_lead_create',
                              'admin_lead_update', 'admin_lead_link', 'admin_lead_unlink')) || ' functions, '
    || 'member_totals ' || (select md5(prosrc) from pg_proc where oid = 'partner.member_totals(uuid)'::regprocedure);
$$;
-- Schema partner's owner and ACL.
create function pg_temp.schema_state() returns text language sql as $$
  select pg_get_userbyid(nspowner) || ' ' || coalesce(nspacl::text, '') from pg_namespace where nspname = 'partner';
$$;
-- Every table and function in schema partner taken away (E2, E3 and any later file).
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
-- E3 alone taken away: its six tables, its 23 functions, and E2's member_totals put back (its definition as E2
-- left it, read in 3).
create function pg_temp.take_e3_away(e2_member_totals text) returns void language plpgsql as $$
declare
  item text;
begin
  drop table partner.duplicate_reviews, partner.lead_status_history, partner.lead_services, partner.leads,
    partner.services, partner.categories;
  for item in select oid::regprocedure::text from pg_proc
               where pronamespace = 'partner'::regnamespace
                 and proname = any (array['normalize_name_key', 'normalize_phone_digits', 'duplicate_matches',
                                          'identity_name_match', 'lead_json', 'lead_commissions', 'lead_services_guard',
                                          'leads_list', 'lead_get', 'lead_create', 'lead_update', 'services_list',
                                          'categories_list', 'admin_services_list', 'admin_services_save',
                                          'admin_categories_list', 'admin_categories_save', 'admin_leads_list',
                                          'admin_lead_get', 'admin_lead_create', 'admin_lead_update',
                                          'admin_lead_link', 'admin_lead_unlink']) loop
    execute 'drop function ' || item;
  end loop;
  execute e2_member_totals;
end
$$;
-- Each pinned body changed by a comment at its end (CREATE OR REPLACE keeps everything else).
create function pg_temp.touch(signature text) returns void language plpgsql as $$
begin
  execute regexp_replace(pg_get_functiondef(signature::regprocedure), '\$function\$\s*$',
    '-- changed' || chr(10) || '$function$');
end
$$;
\set made_all '6 tables, 23 functions, 8 categories, 8 services'
\set made_none '0 tables, 0 functions, 0 categories, 0 services'
\set already '55000 earn1c: already applied'
\set reviewed '55000 earn1c: schema partner is not in the reviewed state (part of this file, or another object, is there); nothing applied'

-- 1. Busy refusals. Each run is timed: a busy refusal waits about 5 seconds (50 tries 100 ms apart) unless this
-- transaction holds an earlier file's lock, when it refuses at once. lock_timeout is 1 s, so a lock E3 did not take
-- NOWAIT would take at least 50 s, and anything from 6.5 s is 'too long', which no case expects (E1's form).
\if :e3_dblink_available
set local lock_timeout = '1s';
create function pg_temp.elapsed(started double precision) returns text language sql as $$
  select case when extract(epoch from clock_timestamp()) - started >= 6.5 then 'too long'
              when extract(epoch from clock_timestamp()) - started >= 4.5 then 'waited'
              when extract(epoch from clock_timestamp()) - started < 1 then 'at once'
              else round((extract(epoch from clock_timestamp()) - started)::numeric, 1)::text || ' s' end;
$$;
select pg_temp.expect('1a this transaction holds no strong table lock yet', '0',
  (select count(*)::text from pg_locks held
    where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
      and held.mode in ('ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock')));
select pg_temp.made() as made_before_busy \gset
select public.dblink_exec('e3_blocker', 'begin') as began \gset
select public.dblink_exec('e3_blocker', 'lock table identity.organizations in row exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE3
select pg_temp.expect('1b identity.organizations written by another session: E3 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e3_blocker', 'rollback') as ended \gset
select public.dblink_exec('e3_blocker', 'begin') as began \gset
select public.dblink_exec('e3_blocker', 'lock table identity.facilities in row exclusive mode') as blocked \gset
savepoint holding;
lock table ehr.catalog_versions in share mode;
select extract(epoch from clock_timestamp()) as started \gset
:runE3
select pg_temp.elapsed(:started) as elapsed_holding \gset
select pg_temp.made() as made_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1c identity.facilities written while this transaction holds an earlier file''s lock: E3 refuses at once',
  'busy refusal: so it does not wait | at once | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'elapsed_holding' || ' | '
  || :'made_holding');
select extract(epoch from clock_timestamp()) as started \gset
:runE3
select pg_temp.expect('1c identity.facilities written by another session: E3 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e3_blocker', 'rollback') as ended \gset
select public.dblink_exec('e3_blocker', 'begin') as began \gset
select public.dblink_exec('e3_blocker', 'lock table identity.organization_applications in row exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE3
select pg_temp.expect('1d identity.organization_applications written by another session: E3 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e3_blocker', 'rollback') as ended \gset
select public.dblink_exec('e3_blocker', 'begin') as began \gset
select public.dblink_exec('e3_blocker', 'lock table identity.facilities in share update exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE3
select pg_temp.expect('1e identity.facilities held as vacuum or analyze holds it: E3 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e3_blocker', 'rollback') as ended \gset
-- SHARE conflicts with E3's SHARE ROW EXCLUSIVE but not with SHARE: this case holds the lock mode itself.
select public.dblink_exec('e3_blocker', 'begin') as began \gset
select public.dblink_exec('e3_blocker', 'lock table identity.organizations in share mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE3
select pg_temp.expect('1e identity.organizations held as an index build holds it (SHARE): E3 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e3_blocker', 'rollback') as ended \gset
select public.dblink_exec('e3_blocker', 'begin') as began \gset
select public.dblink_exec('e3_blocker', 'lock table partner.members in row exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE3
select pg_temp.expect('1f partner.members written by another session: E3 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e3_blocker', 'rollback') as ended \gset
-- SHARE on partner.members (an index build on it) conflicts with SHARE ROW EXCLUSIVE but not with SHARE: E3 takes the
-- mode CREATE TABLE of leads needs, NOWAIT, or that CREATE TABLE would queue for it.
select public.dblink_exec('e3_blocker', 'begin') as began \gset
select public.dblink_exec('e3_blocker', 'lock table partner.members in share mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE3
select pg_temp.expect('1f partner.members held as an index build holds it (SHARE): E3 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e3_blocker', 'rollback') as ended \gset
select public.dblink_exec('e3_blocker', 'begin') as began \gset
select public.dblink_exec('e3_blocker', 'lock table identity.organizations, identity.facilities, '
  || 'identity.organization_applications, partner.members in access share mode') as blocked \gset
select count(*) as blocked from public.dblink('e3_blocker', 'select 1 from identity.organizations limit 1 for update')
  as locked_row(one integer) \gset
select count(*) as blocked from public.dblink('e3_blocker', 'select 1 from identity.facilities limit 1 for key share')
  as locked_row(one integer) \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE3
select pg_temp.expect('1g readers and row locks (as a foreign key check takes) do not stop E3: it answers at once',
  :'already' || ' | at once', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || pg_temp.elapsed(:started));
select public.dblink_exec('e3_blocker', 'rollback') as ended \gset
-- The runner's dry run alters its own ledger table in the transaction before the first file (apply-migrations.mjs,
-- its bootstrap): that lock is no earlier file's, so E3 still tries for 5 seconds and the runner can retry it.
select to_regclass('migration.schema_migrations') is not null as e3_ledger_table \gset
\if :e3_ledger_table
select public.dblink_exec('e3_blocker', 'begin') as began \gset
select public.dblink_exec('e3_blocker', 'lock table identity.organizations in row exclusive mode') as blocked \gset
savepoint ledger;
reset role;
alter table migration.schema_migrations add column if not exists effective_checksum_sha256 char(64);
set local role :"e3_owner";
select extract(epoch from clock_timestamp()) as started \gset
:runE3
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
       || pg_temp.made() as answer_ledger \gset
rollback to savepoint ledger;
select pg_temp.expect('1h the runner''s ledger table altered in this transaction (as its bootstrap does) is no earlier file''s lock: E3 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy', :'answer_ledger');
select public.dblink_exec('e3_blocker', 'rollback') as ended \gset
\else
\echo 'EARN-1 E3 suite: no migration.schema_migrations here; case 1h is skipped'
\endif
select public.dblink_disconnect('e3_blocker') as disconnected \gset
set local lock_timeout = 0;
\else
\echo 'EARN-1 E3 suite: dblink is not available, or this session is not a superuser; the busy refusals (1) are skipped'
\endif

-- 2. Already applied, whatever later files replace or add.
:runE3
select pg_temp.expect('2a a second run', :'already', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.expect('2a what E3 made', :'made_all', pg_temp.made());
savepoint later;
create or replace function partner.member_totals(member uuid)
returns table (earned_kobo bigint, paid_kobo bigint, outstanding_kobo bigint, facilities integer, onboarded integer)
language sql stable security definer set search_path = pg_catalog, pg_temp
as $fn$ select 1::bigint, 0::bigint, 1::bigint, 0::integer, 0::integer $fn$;
create or replace function partner.lead_commissions(lead uuid, member uuid) returns jsonb language sql stable
security definer set search_path = pg_catalog, pg_temp as $fn$ select '[{"later": true}]'::jsonb $fn$;
create or replace function partner.validate_rates() returns void language plpgsql stable security definer
set search_path = pg_catalog, pg_temp as $fn$ begin perform 1; end $fn$;
:runE3
select pg_temp.expect('2b after a later file''s replacements', :'already',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
create table partner.e3_suite_later (id uuid);
:runE3
select pg_temp.expect('2c with a later file''s table beside it', :'already',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint later;

-- 3. E3 (and anything after it) taken away for this transaction and E2 applied again on E1's schema (E2 and E3
-- write no audit row, so E2 applies as written), so E2 is as reviewed whatever later files did.
select pg_temp.schema_state() as schema_before \gset
select pg_temp.take_all_away();
:runE2
select pg_temp.expect('3a E2 applies again on E1''s schema', 'applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_get_functiondef('partner.member_totals(uuid)'::regprocedure) as e2_member_totals \gset
select pg_temp.expect('3a E3 taken away: nothing of it, E2 as reviewed (member_totals at E2''s md5), schema partner as before',
  :'made_none' || ' | 9 tables, 52 functions, member_totals 9693c2a083a9cecc34ff5c2543f2fa18 | ' || :'schema_before',
  pg_temp.made() || ' | ' || pg_temp.e2_state() || ' | ' || pg_temp.schema_state());
savepoint half;
create table partner.categories (id uuid primary key);
:runE3
select pg_temp.expect('3b one of its tables alone', :'reviewed', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create function partner.normalize_name_key(text) returns text language sql immutable as $fn$ select $1 $fn$;
:runE3
select pg_temp.expect('3c one of its functions alone', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create table partner.commission_rules (id uuid);
:runE3
select pg_temp.expect('3d another table in schema partner', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create function partner.e3_suite_other() returns integer language sql as $fn$ select 1 $fn$;
:runE3
select pg_temp.expect('3d another function in schema partner', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create type partner.e3_suite_kind as enum ('one');
:runE3
select pg_temp.expect('3d another type in schema partner', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create sequence partner.e3_suite_sequence;
:runE3
select pg_temp.expect('3d a sequence in schema partner', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop schema partner cascade;
:runE3
select pg_temp.expect('3e E1''s schema absent', '55000 earn1c: E1 is not applied (schema partner); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set e2_absent '55000 earn1c: E2 is not applied (the partner members, invitations and agreements tables and functions); nothing applied'
alter table partner.members rename to e3_suite_gone;
:runE3
select pg_temp.expect('3e E2''s members table renamed away', :'e2_absent',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop table partner.commands;
:runE3
select pg_temp.expect('3e E2''s commands table dropped', :'e2_absent',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop function partner.me();
:runE3
select pg_temp.expect('3e one of E2''s entry points dropped', :'e2_absent',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop function partner.validate_rates();
:runE3
select pg_temp.expect('3e one of E2''s helpers dropped', :'e2_absent',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set e2_functions '55000 earn1c: E2 is not as reviewed: these functions are not as E2 made them: '
select pg_temp.touch('partner.member_totals(uuid)');
:runE3
select pg_temp.expect('3f E2''s member_totals changed (the body this file replaces is pinned)',
  :'e2_functions' || 'partner.member_totals(uuid); nothing applied', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select pg_temp.touch('partner.validate_rates()');
select pg_temp.touch('partner.caller(text,boolean)');
select pg_temp.touch('partner.event_json(partner.events,boolean)');
:runE3
select pg_temp.expect('3f E2''s validate_rates, caller and event_json changed: each is named',
  :'e2_functions' || 'partner.caller(text,boolean), partner.event_json(partner.events,boolean), partner.validate_rates(); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter function partner.record_event(text,uuid,uuid,uuid,text,text,text,uuid,jsonb) stable;
alter function partner.audit(text,text,text,uuid,jsonb) security invoker;
alter function partner.visible_members(uuid) reset search_path;
:runE3
select pg_temp.expect('3f an E2 function made STABLE, one SECURITY INVOKER, one without its search_path',
  :'e2_functions' || 'partner.audit(text,text,text,uuid,jsonb), partner.record_event(text,uuid,uuid,uuid,text,text,text,uuid,jsonb), partner.visible_members(uuid); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table partner.events drop constraint events_action_ck;
alter table partner.events add constraint events_action_ck check (action <> 'lead.linked');
:runE3
select pg_temp.expect('3f E2''s constraints changed (events_action_ck without lead.linked)',
  '55000 earn1c: E2 is not as reviewed: the constraints of its tables; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop index partner.events_scope_idx;
:runE3
select pg_temp.expect('3f E2''s indexes changed (events_scope_idx dropped)',
  '55000 earn1c: E2 is not as reviewed: the indexes of its tables; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table partner.members disable trigger members_guard;
:runE3
select pg_temp.expect('3f E2''s triggers changed (members_guard disabled)',
  '55000 earn1c: E2 is not as reviewed: the triggers (partner.members members_guard); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table partner.members no force row level security;
:runE3
select pg_temp.expect('3f row level security not forced on partner.members',
  '55000 earn1c: E2 is not as reviewed: row level security, the policy or the privileges of partner.members; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop policy partner_owner_rows on partner.settings;
create policy partner_owner_rows on partner.settings for all using (true) with check (true);
:runE3
select pg_temp.expect('3f a policy of E2 replaced',
  '55000 earn1c: E2 is not as reviewed: row level security, the policy or the privileges of partner.settings; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
grant select on partner.members to hid_identity_runtime;
:runE3
select pg_temp.expect('3f a grant on an E2 table (SELECT on partner.members to identity-api''s runtime)',
  '55000 earn1c: E2 is not as reviewed: row level security, the policy or the privileges of partner.members; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop trigger members_guard on partner.members;
create trigger members_guard before update on partner.members for each row when (old.id is not null)
  execute function partner.members_guard();
drop trigger invitations_guard on partner.invitations;
create trigger invitations_guard before update on partner.invitations for each row
  execute function partner.invitations_guard('e3-suite');
:runE3
select pg_temp.expect('3f E2''s triggers changed (members_guard with a WHEN condition, invitations_guard with an argument)',
  '55000 earn1c: E2 is not as reviewed: the triggers (partner.invitations invitations_guard, partner.members members_guard); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\if :e3_superuser
reset role;
update pg_index set indisvalid = false where indexrelid = 'partner.events_scope_idx'::regclass;
set local role :"e3_owner";
:runE3
select pg_temp.expect('3f an E2 index marked invalid (as a failed concurrent build leaves it)',
  '55000 earn1c: E2 is not as reviewed: the indexes of its tables; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
alter function partner.members_list(jsonb, integer, integer) owner to hid_schema_test_runtime;
set local role :"e3_owner";
:runE3
select pg_temp.expect('3f an E2 function owned by another role',
  '55000 earn1c: E2 is not as reviewed: these functions are not as E2 made them: partner.members_list(jsonb,integer,integer); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\else
\echo 'EARN-1 E3 suite: not a superuser session; the index and owner cases of 3f are skipped'
\endif
\set functions_refusal '55000 earn1c: these functions are missing or not as 0001-0164 left them (body, SECURITY DEFINER, volatility or search_path): '
select pg_temp.touch('identity.sealed_qa_ids(text)');
:runE3
select pg_temp.expect('3g identity.sealed_qa_ids changed (admin_lead_link calls it)',
  :'functions_refusal' || 'identity.sealed_qa_ids(text); nothing applied', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
do $$
declare
  signature text;
begin
  foreach signature in array array['platform.reject_mutation()', 'platform.current_account_id()',
    'platform.current_actor_subject()', 'platform.current_correlation_id()', 'auth.account_id_for_subject(text)',
    'auth.account_has_platform_permission(uuid,text)', 'identity.sealed_qa_account(uuid)', 'identity.sealed_qa_ids(text)',
    'identity.sealed_qa_recipient(text)', 'identity.sealed_qa_members_not_demo()', 'identity.demo_members_never_qa()',
    'identity.sealed_demo_account(uuid)'] loop
    perform pg_temp.touch(signature);
  end loop;
end
$$;
:runE3
select pg_temp.expect('3g every pinned body changed: each of the twelve is named',
  :'functions_refusal' || 'auth.account_has_platform_permission(uuid,text), auth.account_id_for_subject(text), '
  || 'identity.demo_members_never_qa(), identity.sealed_demo_account(uuid), identity.sealed_qa_account(uuid), '
  || 'identity.sealed_qa_ids(text), identity.sealed_qa_members_not_demo(), identity.sealed_qa_recipient(text), '
  || 'platform.current_account_id(), platform.current_actor_subject(), platform.current_correlation_id(), '
  || 'platform.reject_mutation(); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter function identity.sealed_qa_ids(text) security invoker;
alter function auth.account_has_platform_permission(uuid,text) reset search_path;
alter function platform.current_correlation_id() set search_path = pg_catalog, pg_temp;
alter function identity.sealed_qa_recipient(text) stable;
:runE3
select pg_temp.expect('3g a helper made SECURITY INVOKER, a search_path taken away, one added, a volatility changed',
  :'functions_refusal' || 'auth.account_has_platform_permission(uuid,text), identity.sealed_qa_ids(text), identity.sealed_qa_recipient(text), platform.current_correlation_id(); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table identity.sealed_qa_members disable trigger sealed_qa_members_not_demo;
:runE3
select pg_temp.expect('3g the QA seal''s demo trigger disabled',
  :'functions_refusal' || 'the trigger of identity.sealed_qa_members_not_demo(); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set audit_refusal '55000 earn1c: the audit constraints or the platform audit trigger are not as reviewed: '
alter table audit.events drop constraint audit_actor_type_ck, drop constraint audit_actor_facility_ck,
  drop constraint audit_platform_scope_ck;
alter table audit.events add constraint audit_actor_type_ck check (true) not valid,
  add constraint audit_actor_facility_ck check (true) not valid, add constraint audit_platform_scope_ck check (true) not valid;
:runE3
select pg_temp.expect('3g each of the three named audit checks replaced: each is named',
  :'audit_refusal' || 'audit_actor_facility_ck, audit_actor_type_ck, audit_platform_scope_ck; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select conname as e3_system_check from pg_constraint
 where conrelid = 'audit.events'::regclass and md5(pg_get_constraintdef(oid)) = '00e01007dbbeaae3cbdabec2d9602933' \gset
alter table audit.events rename constraint :"e3_system_check" to e3_suite_renamed;
:runE3
select pg_temp.expect('3g the system/subject check renamed: found by its definition, E3 applies', 'applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table audit.events drop constraint :"e3_system_check";
:runE3
select pg_temp.expect('3g the system/subject check dropped', :'audit_refusal' || 'the system/subject check; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table audit.events disable trigger audit_platform_authority;
:runE3
select pg_temp.expect('3g the platform audit trigger disabled',
  :'audit_refusal' || 'audit.authorize_platform_event() or its trigger audit_platform_authority; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select pg_temp.touch('audit.authorize_platform_event()');
:runE3
select pg_temp.expect('3g audit.authorize_platform_event changed',
  :'audit_refusal' || 'audit.authorize_platform_event() or its trigger audit_platform_authority; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table identity.facilities rename column name to e3_suite_gone;
:runE3
select pg_temp.expect('3h identity.facilities.name renamed (identity_name_match reads it)',
  '55000 earn1c: these columns are missing or of another type: identity.facilities.name; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
do $$
declare
  item text[];
begin
  foreach item slice 1 in array array[['identity.organization_applications', 'status'],
    ['identity.organization_applications', 'organization_id'], ['identity.organization_applications', 'facility_id'],
    ['identity.sealed_qa_members', 'member_kind'], ['identity.sealed_qa_members', 'member_id'],
    ['audit.events', 'correlation_id'], ['audit.events', 'details']] loop
    execute format('alter table %s rename column %I to %I', item[1], item[2], 'e3_suite_gone_' || item[2]);
  end loop;
end
$$;
:runE3
select pg_temp.expect('3h pinned columns gone: each is named',
  '55000 earn1c: these columns are missing or of another type: audit.events.correlation_id, audit.events.details, '
  || 'identity.organization_applications.facility_id, identity.organization_applications.organization_id, '
  || 'identity.organization_applications.status, identity.sealed_qa_members.member_id, '
  || 'identity.sealed_qa_members.member_kind; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table identity.facilities alter column name type varchar(500);
:runE3
select pg_temp.expect('3h a pinned column of another type (identity.facilities.name as varchar)',
  '55000 earn1c: these columns are missing or of another type: identity.facilities.name; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set keys_refusal '55000 earn1c: these keys or checks are missing or not as 0001-0164 left them: '
alter table identity.facilities rename constraint facilities_id_organization_id_key to e3_suite_key;
:runE3
select pg_temp.expect('3h the facility key renamed (the composite foreign key''s target)',
  :'keys_refusal' || 'identity.facilities.facilities_id_organization_id_key; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table identity.organizations rename constraint organizations_pkey to e3_suite_pkey;
alter table identity.organization_applications rename constraint organization_applications_pkey to e3_suite_application_pkey;
:runE3
select pg_temp.expect('3h the two primary keys renamed',
  :'keys_refusal' || 'identity.organization_applications.organization_applications_pkey, identity.organizations.organizations_pkey; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table identity.organization_applications drop constraint organization_applications_status_check;
alter table identity.organization_applications add constraint organization_applications_status_check
  check (status in ('pending_verification', 'ready_for_review', 'accepted', 'rejected')) not valid;
:runE3
select pg_temp.expect('3h the application status check with another value list',
  :'keys_refusal' || 'identity.organization_applications.organization_applications_status_check; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table identity.organizations enable row level security;
alter table identity.organization_applications enable row level security;
:runE3
select pg_temp.expect('3h row level security enabled on two identity tables',
  '55000 earn1c: row level security is enabled on identity.organization_applications, identity.organizations (the partner functions read every row of it); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set privilege_refusal ' may not read or reference identity.organizations, identity.facilities or identity.organization_applications, execute identity.sealed_qa_ids or insert into audit.events; nothing applied'
revoke references on identity.facilities from :"e3_owner";
:runE3
select pg_temp.expect('3i the applier may not reference identity.facilities',
  '42501 earn1c: ' || :'e3_owner' || :'privilege_refusal', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
revoke select on identity.organization_applications from :"e3_owner";
:runE3
select pg_temp.expect('3i the applier may not read identity.organization_applications',
  '42501 earn1c: ' || :'e3_owner' || :'privilege_refusal', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
revoke references on identity.organizations from :"e3_owner";
:runE3
select pg_temp.expect('3i the applier may not reference identity.organizations',
  '42501 earn1c: ' || :'e3_owner' || :'privilege_refusal', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
revoke execute on function identity.sealed_qa_ids(text) from :"e3_owner";
:runE3
select pg_temp.expect('3i the applier may not execute identity.sealed_qa_ids',
  '42501 earn1c: ' || :'e3_owner' || :'privilege_refusal', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
revoke select on identity.organizations from :"e3_owner";
:runE3
select pg_temp.expect('3i the applier may not read identity.organizations',
  '42501 earn1c: ' || :'e3_owner' || :'privilege_refusal', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
revoke select on identity.facilities from :"e3_owner";
:runE3
select pg_temp.expect('3i the applier may not read identity.facilities',
  '42501 earn1c: ' || :'e3_owner' || :'privilege_refusal', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
revoke references on identity.organization_applications from :"e3_owner";
:runE3
select pg_temp.expect('3i the applier may not reference identity.organization_applications',
  '42501 earn1c: ' || :'e3_owner' || :'privilege_refusal', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\if :e3_superuser
reset role;
alter schema partner owner to hid_schema_test_runtime;
set local role :"e3_owner";
:runE3
select pg_temp.expect('3i schema partner owned by another role',
  '42501 earn1c: ' || :'e3_owner' || ' must own schema partner, which hid_schema_test_runtime owns; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
alter table identity.sealed_qa_members owner to hid_schema_test_runtime;
set local role :"e3_owner";
:runE3
select pg_temp.expect('3i identity.sealed_qa_members owned by another role',
  '42501 earn1c: ' || :'e3_owner' || ' must own identity.sealed_qa_members, which hid_schema_test_runtime owns (contract 6.2: the file that creates admin_lead_link); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
revoke insert on audit.events from :"e3_owner";
set local role :"e3_owner";
:runE3
select pg_temp.expect('3i the applier may not insert into audit.events',
  '42501 earn1c: ' || :'e3_owner' || :'privilege_refusal', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
-- The database's character type (contract 5.3: name_key is computed under a known libc ctype). pg_database is changed
-- in this transaction only (a superuser's catalog update, rolled back at the savepoint); E3 reads it from there. An
-- accepted ctype lets E3 apply (rolled back at once); any other, and the ICU provider, is refused, naming the ctype.
select datctype || ' ' || datlocprovider::text as ctype_here from pg_database where datname = current_database() \gset
select pg_temp.expect('3i the database''s LC_CTYPE here is one E3 accepts, with the libc provider', 'true',
  (:'ctype_here' = any (array['C c', 'POSIX c', 'C.UTF-8 c', 'C.utf8 c', 'en_US.UTF-8 c', 'en_US.utf8 c']))::text);
\set ctype_refusal ' not one E3 accepts (C, POSIX, C.UTF-8, C.utf8, en_US.UTF-8 or en_US.utf8, with libc), so name_key would be computed under an unknown character type; nothing applied'
reset role;
update pg_catalog.pg_database set datctype = 'C' where datname = current_database();
set local role :"e3_owner";
:runE3
select pg_temp.expect('3i the database''s LC_CTYPE is C (libc): E3 applies',
  'applied | ' || :'made_all', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint half;
reset role;
update pg_catalog.pg_database set datctype = 'POSIX' where datname = current_database();
set local role :"e3_owner";
:runE3
select pg_temp.expect('3i the database''s LC_CTYPE is POSIX (libc): E3 applies',
  'applied | ' || :'made_all', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint half;
reset role;
update pg_catalog.pg_database set datctype = 'C.UTF-8' where datname = current_database();
set local role :"e3_owner";
:runE3
select pg_temp.expect('3i the database''s LC_CTYPE is C.UTF-8 (libc): E3 applies',
  'applied | ' || :'made_all', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint half;
reset role;
update pg_catalog.pg_database set datctype = 'C.utf8' where datname = current_database();
set local role :"e3_owner";
:runE3
select pg_temp.expect('3i the database''s LC_CTYPE is C.utf8 (libc): E3 applies',
  'applied | ' || :'made_all', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint half;
reset role;
update pg_catalog.pg_database set datctype = 'en_US.UTF-8' where datname = current_database();
set local role :"e3_owner";
:runE3
select pg_temp.expect('3i the database''s LC_CTYPE is en_US.UTF-8 (libc, RDS''s expected default): E3 applies',
  'applied | ' || :'made_all', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint half;
reset role;
update pg_catalog.pg_database set datctype = 'en_US.utf8' where datname = current_database();
set local role :"e3_owner";
:runE3
select pg_temp.expect('3i the database''s LC_CTYPE is en_US.utf8 (libc): E3 applies',
  'applied | ' || :'made_all', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint half;
reset role;
update pg_catalog.pg_database set datctype = 'en_GB.UTF-8' where datname = current_database();
set local role :"e3_owner";
:runE3
select pg_temp.expect('3i the database''s LC_CTYPE is en_GB.UTF-8 (libc): refused, nothing applied',
  '55000 earn1c: the database''s LC_CTYPE is en_GB.UTF-8 (locale provider libc),' || :'ctype_refusal' || ' | ' || :'made_none',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint half;
reset role;
update pg_catalog.pg_database set datctype = 'en_US' where datname = current_database();
set local role :"e3_owner";
:runE3
select pg_temp.expect('3i the database''s LC_CTYPE is en_US (libc, not UTF-8): refused',
  '55000 earn1c: the database''s LC_CTYPE is en_US (locale provider libc),' || :'ctype_refusal',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
update pg_catalog.pg_database set datctype = 'c.utf8' where datname = current_database();
set local role :"e3_owner";
:runE3
select pg_temp.expect('3i the database''s LC_CTYPE is c.utf8 (libc; the list is compared exactly): refused',
  '55000 earn1c: the database''s LC_CTYPE is c.utf8 (locale provider libc),' || :'ctype_refusal',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
update pg_catalog.pg_database set datctype = 'C', datlocprovider = 'i' where datname = current_database();
set local role :"e3_owner";
:runE3
select pg_temp.expect('3i the database''s locale provider is ICU (LC_CTYPE C): refused',
  '55000 earn1c: the database''s LC_CTYPE is C (locale provider icu),' || :'ctype_refusal',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
update pg_catalog.pg_database set datctype = 'en_US.UTF-8', datlocprovider = 'i' where datname = current_database();
set local role :"e3_owner";
:runE3
select pg_temp.expect('3i the database''s locale provider is ICU (LC_CTYPE en_US.UTF-8): refused',
  '55000 earn1c: the database''s LC_CTYPE is en_US.UTF-8 (locale provider icu),' || :'ctype_refusal',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select pg_temp.expect('3i the database''s LC_CTYPE and provider are as before after each case', :'ctype_here',
  (select datctype || ' ' || datlocprovider::text from pg_database where datname = current_database()));
\else
\echo 'EARN-1 E3 suite: not a superuser session; the ownership and LC_CTYPE cases of 3i are skipped'
\endif
select pg_temp.expect('3j nothing applied by any refusal', :'made_none' || ' | 9 tables, 52 functions, member_totals 9693c2a083a9cecc34ff5c2543f2fa18 | ' || :'schema_before',
  pg_temp.made() || ' | ' || pg_temp.e2_state() || ' | ' || pg_temp.schema_state());

-- 4. E3 applies within its declared locks. The locks this transaction already holds (from 3) are read first.
select string_agg(relation.oid::regclass::text || ' ' || held.mode, ',' order by relation.oid::regclass::text, held.mode)
         as locks_before
  from pg_locks held join pg_class relation on relation.oid = held.relation
 where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted and relation.relkind in ('r', 'p')
   and relation.relnamespace not in ('pg_catalog'::regnamespace, 'information_schema'::regnamespace)
\gset
select string_agg(pg_stat_get_xact_tuples_inserted(watched.name::regclass) || '/'
                  || pg_stat_get_xact_tuples_updated(watched.name::regclass) || '/'
                  || pg_stat_get_xact_tuples_deleted(watched.name::regclass), ' ' order by watched.position) as writes_before
  from unnest(array['audit.events', 'identity.organizations', 'identity.facilities', 'identity.organization_applications',
                    'identity.sealed_qa_members', 'partner.members', 'partner.events', 'partner.commands'])
       with ordinality watched(name, position) \gset
select string_agg(count::text, ' ' order by relation) as identity_triggers_before
  from (select tgrelid::regclass::text as relation, count(*) from pg_trigger
         where tgrelid in ('identity.organizations'::regclass, 'identity.facilities'::regclass,
                           'identity.organization_applications'::regclass)
         group by tgrelid) counted \gset
:runE3
select pg_temp.expect('4a E3 applies', 'applied', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.expect('4a schema partner''s owner and ACL as they were (E3 grants nothing on the schema)', :'schema_before',
  pg_temp.schema_state());
select pg_temp.expect('4b its four declared locks are held', '',
  coalesce((select string_agg(wanted.name, ', ')
              from (values ('identity.organizations'), ('identity.facilities'), ('identity.organization_applications'),
                           ('partner.members')) wanted(name)
             where not exists (select 1 from pg_locks held
                                where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
                                  and held.relation = wanted.name::regclass and held.mode = 'ShareRowExclusiveLock')), ''));
select pg_temp.expect('4c no other existing table is locked', '',
  coalesce((select string_agg(relation.oid::regclass::text || ' ' || held.mode, ', ')
              from pg_locks held join pg_class relation on relation.oid = held.relation
             where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
               and relation.relkind in ('r', 'p')
               and relation.relnamespace not in ('pg_catalog'::regnamespace, 'information_schema'::regnamespace,
                                                 'partner'::regnamespace)
               and relation.oid::regclass::text not in ('identity.organizations', 'identity.facilities',
                                                        'identity.organization_applications')
               and (relation.oid::regclass::text || ' ' || held.mode) <> all (string_to_array(coalesce(:'locks_before', ''), ','))),
           ''));
select pg_temp.expect('4d what E3 made', :'made_all', pg_temp.made());
select pg_temp.expect('4e the eight categories of contract 5.3, active, version 1',
  'Clinic active 1, Diagnostic Centre active 1, Hospital active 1, Laboratory active 1, Medical Outreach Organization active 1, Other Eligible Customer active 1, Other Healthcare Organization active 1, Pharmacy active 1',
  (select string_agg(concat_ws(' ', name, status, row_version), ', ' order by name collate "C") from partner.categories));
select pg_temp.expect('4f the eight services of contract 5.3 with their product codes, no rates, the hub''s descriptions, active',
  'HID Migrate migrate - - [Migration into the Health ID ecosystem] active 1, '
  || 'Health ID API Integration api - - [Integrations with Health ID] active 1, '
  || 'Health ID Patient Identity - - - [Connected patient identification] active 1, '
  || 'Hospital EMR ehr - - [Electronic medical records for hospitals] active 1, '
  || 'Laboratory Management laboratory - - [Laboratory workflows and results] active 1, '
  || 'Medical Outreach outreach - - [Community health outreach] active 1, '
  || 'Other Services - - - [Other eligible Health ID services] active 1, '
  || 'Pharmacy Management pharmacy - - [Pharmacy operations] active 1',
  (select string_agg(concat_ws(' ', name, coalesce(product_code, '-'), coalesce(commission_type, '-'),
                               coalesce(default_commission_value::text, '-'), '[' || description || ']', status, row_version),
                     ', ' order by name collate "C") from partner.services));
select pg_temp.expect('4g the four other tables are empty', '0 0 0 0',
  concat_ws(' ', (select count(*) from partner.leads), (select count(*) from partner.lead_services),
            (select count(*) from partner.lead_status_history), (select count(*) from partner.duplicate_reviews)));
-- Read under the fixed search_path the file reads them under, then put back.
select current_setting('search_path') as e3_path \gset
set local search_path = pg_catalog, pg_temp;
select pg_temp.expect('4h each table: row level security enabled and forced, one owner policy (its md5), the owner''s ACL only, no column grant',
  'categories 34b331850ffdc5064f3a5ec56a1b90b4, duplicate_reviews 2a85f6df0783b262e0f4798a1f01d974, '
  || 'lead_services e65d843788d16602b591393d232b10bb, lead_status_history b9396535e2e8f29286c83002930dd727, '
  || 'leads 8d5295012116b0936850d61d1bb869f4, services b48d684ceaf6b9b75679b1a069793076',
  (select string_agg(class_row.relname || ' ' || md5(pg_get_expr(policy_row.polqual, policy_row.polrelid)), ', '
                     order by class_row.relname)
     from pg_class class_row join pg_policy policy_row on policy_row.polrelid = class_row.oid
    where class_row.relnamespace = 'partner'::regnamespace
      and class_row.relname in ('categories', 'services', 'leads', 'lead_services', 'lead_status_history', 'duplicate_reviews')
      and class_row.relrowsecurity and class_row.relforcerowsecurity and class_row.relowner = :'e3_owner'::regrole
      and policy_row.polname = 'partner_owner_rows' and policy_row.polpermissive and policy_row.polcmd = '*'
      and policy_row.polroles = array[0]::oid[]
      and pg_get_expr(policy_row.polqual, policy_row.polrelid) = pg_get_expr(policy_row.polwithcheck, policy_row.polrelid)
      and not exists (select 1 from aclexplode(class_row.relacl) acl where acl.grantee <> class_row.relowner)
      and not exists (select 1 from pg_attribute attribute_row
                       where attribute_row.attrelid = class_row.oid and attribute_row.attnum > 0
                         and attribute_row.attacl is not null)
      and (select count(*) from pg_policy other where other.polrelid = class_row.oid) = 1));
select pg_temp.expect('4i the three foreign keys leaving the schema: inline, validated, on delete restrict, match simple; the composite one to facilities(id, organization_id)',
  'leads_facility_id_organization_id_fkey FOREIGN KEY (facility_id, organization_id) REFERENCES identity.facilities(id, organization_id) ON DELETE RESTRICT r s t, '
  || 'leads_organization_application_id_fkey FOREIGN KEY (organization_application_id) REFERENCES identity.organization_applications(id) ON DELETE RESTRICT r s t, '
  || 'leads_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES identity.organizations(id) ON DELETE RESTRICT r s t',
  (select string_agg(conname || ' ' || pg_get_constraintdef(oid) || ' ' || confdeltype::text || ' ' || confmatchtype::text || ' '
                     || left(convalidated::text, 1), ', ' order by conname)
     from pg_constraint where connamespace = 'partner'::regnamespace and contype = 'f'
      and confrelid::regclass::text like 'identity.%'));
select pg_temp.expect('4i every foreign key of the six tables is on delete restrict', '0',
  (select count(*)::text from pg_constraint
    where conrelid::regclass::text in ('partner.categories', 'partner.services', 'partner.leads', 'partner.lead_services',
                                       'partner.lead_status_history', 'partner.duplicate_reviews')
      and contype = 'f' and confdeltype <> 'r'));
select pg_temp.expect('4i each identity table gained exactly two internal triggers, both of E3''s foreign keys',
  '2 2 2 | ' || (select string_agg((split_part(before_count, ' ', 1)::integer + 2)::text, ' ')
                   from unnest(string_to_array(:'identity_triggers_before', ' ')) before_count),
  (select string_agg(count::text, ' ' order by relation)
     from (select tgrelid::regclass::text as relation, count(*) from pg_trigger trigger_row
             join pg_constraint constraint_row on constraint_row.oid = trigger_row.tgconstraint
            where tgrelid in ('identity.organizations'::regclass, 'identity.facilities'::regclass,
                              'identity.organization_applications'::regclass)
              and constraint_row.conrelid = 'partner.leads'::regclass and trigger_row.tgisinternal
            group by tgrelid) counted)
  || ' | ' || (select string_agg(count::text, ' ' order by relation)
                 from (select tgrelid::regclass::text as relation, count(*) from pg_trigger
                        where tgrelid in ('identity.organizations'::regclass, 'identity.facilities'::regclass,
                                          'identity.organization_applications'::regclass)
                        group by tgrelid) counted));
select pg_temp.expect('4i the constraints of the six tables exactly as made (every CHECK, key and foreign key: the md5 the file''s post-check compares)',
  '4249a053ec553412586ec24027aae462',
  (select md5(string_agg(constraint_row.conrelid::regclass::text || ' ' || constraint_row.conname || ' '
                         || pg_get_constraintdef(constraint_row.oid), chr(10)
                         order by constraint_row.conrelid::regclass::text collate "C", constraint_row.conname collate "C"))
     from pg_constraint constraint_row
    where constraint_row.conrelid::regclass::text in ('partner.categories', 'partner.services', 'partner.leads',
                                                      'partner.lead_services', 'partner.lead_status_history',
                                                      'partner.duplicate_reviews')));
select pg_temp.expect('4j the columns that may be null, exactly: every other column of the six tables is NOT NULL',
  'lead_status_history.changed_by_account_id lead_status_history.from_status leads.contact_email '
  || 'leads.created_by_account_id leads.facility_id leads.linked_at leads.linked_by_account_id leads.name_key '
  || 'leads.organization_application_id leads.organization_id leads.phone_digits services.commission_type '
  || 'services.default_commission_value services.product_code',
  (select string_agg(class_row.relname || '.' || attribute_row.attname, ' '
                     order by class_row.relname collate "C", attribute_row.attname collate "C")
     from pg_attribute attribute_row join pg_class class_row on class_row.oid = attribute_row.attrelid
    where class_row.relnamespace = 'partner'::regnamespace
      and class_row.relname in ('categories', 'services', 'leads', 'lead_services', 'lead_status_history',
                                'duplicate_reviews')
      and attribute_row.attnum > 0 and not attribute_row.attisdropped and not attribute_row.attnotnull));
select pg_temp.expect('4j the generated columns: name_key and phone_digits with the contract''s expressions',
  'name_key lower(regexp_replace(name, ''[^[:alnum:]]''::text, ''''::text, ''g''::text)) | phone_digits regexp_replace(contact_phone, ''[^0-9]''::text, ''''::text, ''g''::text)',
  (select string_agg(attname || ' ' || pg_get_expr(adbin, adrelid), ' | ' order by attname)
     from pg_attribute join pg_attrdef on adrelid = attrelid and adnum = attnum
    where attrelid = 'partner.leads'::regclass and attgenerated = 's'));
select pg_temp.expect('4j the indexes: the partial unique one on organization_id, the unique lower(name) ones, the lookups',
  'categories_name_uq CREATE UNIQUE INDEX categories_name_uq ON partner.categories USING btree (lower(name)) | '
  || 'leads_organization_uq CREATE UNIQUE INDEX leads_organization_uq ON partner.leads USING btree (organization_id) WHERE (organization_id IS NOT NULL) | '
  || 'services_name_uq CREATE UNIQUE INDEX services_name_uq ON partner.services USING btree (lower(name)) | '
  || 'duplicate_reviews_lead_idx, lead_status_history_lead_idx, leads_member_idx, leads_name_key_idx, leads_phone_digits_idx, leads_registered_on_idx',
  (select string_agg(split_part(indexrelid::regclass::text, '.', 2) || ' ' || pg_get_indexdef(indexrelid), ' | '
                     order by indexrelid::regclass::text)
     from pg_index where indisunique and not indisprimary
      and indrelid::regclass::text in ('partner.categories', 'partner.services', 'partner.leads'))
  || ' | ' || (select string_agg(split_part(indexrelid::regclass::text, '.', 2), ', ' order by indexrelid::regclass::text)
                 from pg_index where not indisunique
                  and indrelid::regclass::text in ('partner.categories', 'partner.services', 'partner.leads',
                                                   'partner.lead_services', 'partner.lead_status_history',
                                                   'partner.duplicate_reviews')));
select pg_temp.expect('4k the 12 triggers, lead_services_guard before update or delete for each row',
  'categories no_delete 11, categories no_truncate 34, duplicate_reviews append_only 27, duplicate_reviews no_truncate 34, '
  || 'lead_services lead_services_guard 27, lead_services no_truncate 34, lead_status_history append_only 27, '
  || 'lead_status_history no_truncate 34, leads no_delete 11, leads no_truncate 34, services no_delete 11, services no_truncate 34',
  (select string_agg(relname || ' ' || tgname || ' ' || tgtype, ', ' order by relname, tgname)
     from pg_trigger join pg_class on pg_class.oid = tgrelid
    where relnamespace = 'partner'::regnamespace and not tgisinternal and tgenabled = 'O'
      and relname in ('categories', 'services', 'leads', 'lead_services', 'lead_status_history', 'duplicate_reviews')));
select pg_temp.expect('4l every function the owner''s, SECURITY DEFINER, the fixed search_path', '75',
  (select count(*)::text from pg_proc where pronamespace = 'partner'::regnamespace and prosecdef
      and proowner = :'e3_owner'::regrole and proconfig = array['search_path=pg_catalog, pg_temp']));
select pg_temp.expect('4l member_totals replaced: E3''s body, its argument and columns, granted to nobody',
  'a92ad8ab86bc55eb0bb25ca96b2370ad member TABLE(earned_kobo bigint, paid_kobo bigint, outstanding_kobo bigint, facilities integer, onboarded integer) 0',
  (select md5(prosrc) || ' ' || proargnames[1] || ' ' || pg_get_function_result(oid) || ' '
          || (select count(*) from aclexplode(proacl) acl where acl.grantee <> proowner)
     from pg_proc where oid = 'partner.member_totals(uuid)'::regprocedure));
select pg_temp.expect('4l EXECUTE: the 45 entry points to exactly the two runtimes, no helper to anyone, PUBLIC on none',
  'hid_identity_runtime 45 | hid_schema_test_runtime 45',
  (select string_agg(grantee || ' ' || n, ' | ' order by grantee)
     from (select pg_get_userbyid(acl.grantee) as grantee, count(*) as n
             from pg_proc proc, aclexplode(proc.proacl) acl
            where proc.pronamespace = 'partner'::regnamespace and acl.grantee <> proc.proowner and not acl.is_grantable
            group by acl.grantee) granted));
select pg_temp.expect('4l E3''s seven helpers granted to nobody', '0',
  (select count(*)::text from pg_proc proc, aclexplode(proc.proacl) acl
    where proc.pronamespace = 'partner'::regnamespace and acl.grantee <> proc.proowner
      and proc.proname in ('normalize_name_key', 'normalize_phone_digits', 'duplicate_matches', 'identity_name_match',
                           'lead_json', 'lead_commissions', 'lead_services_guard')));
set local search_path to :e3_path;
select pg_temp.expect('4m no audit row, and no row of the identity tables, identity.sealed_qa_members, partner.members, partner.events or partner.commands written by E3',
  :'writes_before',
  (select string_agg(pg_stat_get_xact_tuples_inserted(watched.name::regclass) || '/'
                     || pg_stat_get_xact_tuples_updated(watched.name::regclass) || '/'
                     || pg_stat_get_xact_tuples_deleted(watched.name::regclass), ' ' order by watched.position)
     from unnest(array['audit.events', 'identity.organizations', 'identity.facilities',
                       'identity.organization_applications', 'identity.sealed_qa_members', 'partner.members',
                       'partner.events', 'partner.commands']) with ordinality watched(name, position)));
:runE3
select pg_temp.expect('4n a second run', :'already', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
savepoint piece;
drop function partner.admin_lead_unlink(uuid, bigint, text, text);
:runE3
select pg_temp.expect('4o one function dropped: not "already applied"', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint piece;
drop table partner.duplicate_reviews;
:runE3
select pg_temp.expect('4o one table dropped: not "already applied"', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint piece;
\if :e3_superuser
reset role;
set local session_replication_role = replica;
delete from partner.categories where name = 'Other Eligible Customer';
set local session_replication_role = origin;
set local role :"e3_owner";
:runE3
select pg_temp.expect('4p one seeded category deleted: not "already applied"', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint piece;
reset role;
set local session_replication_role = replica;
delete from partner.services where name = 'Other Services';
set local session_replication_role = origin;
set local role :"e3_owner";
:runE3
select pg_temp.expect('4p one seeded service deleted: not "already applied"', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint piece;
-- As on a new database, where runtime-grants.sql runs after the migrations: hid_schema_test_runtime absent.
select pg_temp.take_e3_away(:'e2_member_totals');
reset role;
alter role hid_schema_test_runtime rename to e3_suite_absent_runtime;
set local role :"e3_owner";
:runE3
select pg_temp.expect('4q E3 applies without hid_schema_test_runtime and grants its 16 to hid_identity_runtime alone',
  'applied | hid_identity_runtime 16',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || (select string_agg(grantee || ' ' || n, ' | ')
        from (select pg_get_userbyid(acl.grantee) as grantee, count(*) as n
                from pg_proc proc, aclexplode(proc.proacl) acl
               where proc.pronamespace = 'partner'::regnamespace and acl.grantee <> proc.proowner
                 and proc.proname in ('leads_list', 'lead_get', 'lead_create', 'lead_update', 'services_list',
                                      'categories_list', 'admin_services_list', 'admin_services_save',
                                      'admin_categories_list', 'admin_categories_save', 'admin_leads_list',
                                      'admin_lead_get', 'admin_lead_create', 'admin_lead_update', 'admin_lead_link',
                                      'admin_lead_unlink')
               group by acl.grantee) granted));
rollback to savepoint piece;
\endif
select pg_temp.take_e3_away(:'e2_member_totals');
lock table ehr.catalog_versions in share mode;
select extract(epoch from clock_timestamp()) as started \gset
:runE3
select pg_temp.expect('4r while this transaction holds an earlier file''s lock (the dry run''s path), E3 applies in one attempt',
  'applied | ' || :'made_all', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint piece;
select pg_temp.expect('4r back to the E3 of 4a', :'made_all' || ' | 0',
  pg_temp.made() || ' | ' || (select count(*) from partner.leads));


-- From here on: the table for saved answers, and the functions as identity-api calls them.
create temporary table e3_saved (label text primary key, value jsonb, correlation text) on commit drop;
-- Whether this session may act as identity-api's login role (a superuser session may).
create function pg_temp.runtime_ok() returns boolean language sql as $$
  select pg_has_role(session_user, 'hid_identity_api_runtime', 'SET')
$$;
create function pg_temp.as_actor(subject text) returns void language sql as $$
  select set_config('app.actor_subject', coalesce(subject, ''), true),
         set_config('app.correlation_id', 'e3-suite-' || replace(gen_random_uuid()::text, '-', ''), true),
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
  insert into pg_temp.e3_saved as saved (label, value, correlation)
  values (go.label, answer, current_setting('app.correlation_id'))
  on conflict on constraint e3_saved_pkey do update set value = excluded.value, correlation = excluded.correlation;
  return 'ok';
exception when others then
  get stacked diagnostics failed_state = returned_sqlstate, failed_message = message_text,
    failed_detail = pg_exception_detail;
  return failed_state || ' ' || failed_message || coalesce(' ' || nullif(failed_detail, ''), '');
end
$$;
-- Readers are VOLATILE, so a check in the same statement as a call sees what the call wrote.
create function pg_temp.v(wanted text) returns jsonb language sql volatile as $$
  select saved.value from pg_temp.e3_saved saved where saved.label = wanted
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
  select saved.correlation from pg_temp.e3_saved saved where saved.label = wanted
$$;
create function pg_temp.k(label text) returns text language sql immutable as $$ select 'k' || md5(label) $$;
create function pg_temp.h(label text) returns text language sql immutable as $$
  select md5(label) || md5(label || '/')
$$;
create function pg_temp.id(n integer) returns uuid language sql immutable as $$
  select ('e3000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;
create function pg_temp.s(name text) returns text language sql immutable as $$ select 'staff:e3-suite-' || name $$;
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
  select count(*) from audit.events where correlation_id like 'e3-suite-%'
$$;
create function pg_temp.rows() returns text language sql as $$
  select concat_ws(' ', (select count(*) from partner.categories), (select count(*) from partner.services),
    (select count(*) from partner.leads), (select count(*) from partner.lead_services),
    (select count(*) from partner.lead_status_history), (select count(*) from partner.duplicate_reviews),
    (select count(*) from partner.events), (select count(*) from partner.commands), pg_temp.audit_count(),
    (select sum(row_version) from partner.leads), (select sum(row_version) from partner.services),
    (select sum(row_version) from partner.categories))
$$;
create function pg_temp.owner_try(statement text) returns text language plpgsql as $$
begin
  execute statement;
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
-- The lead helpers. Bodies name the Clinic category and Lagos today unless they say otherwise.
create function pg_temp.today(days integer default 0) returns text language sql volatile as $$
  select to_char((clock_timestamp() at time zone 'Africa/Lagos')::date + days, 'YYYY-MM-DD')
$$;
create function pg_temp.cat(wanted text) returns uuid language sql as $$
  select category_row.id from partner.categories category_row where category_row.name = wanted
$$;
create function pg_temp.svc(wanted text) returns uuid language sql as $$
  select service_row.id from partner.services service_row where service_row.name = wanted
$$;
create function pg_temp.body(name text, phone text default '', email text default null, extra jsonb default '{}')
returns jsonb language sql volatile as $$
  select jsonb_build_object('name', name, 'categoryId', pg_temp.cat('Clinic'), 'contactPhone', phone,
                            'registeredOn', pg_temp.today())
         || case when email is null then '{}'::jsonb else jsonb_build_object('contactEmail', email) end || extra
$$;
create function pg_temp.lead(label text, name text, body jsonb, services uuid[] default '{}') returns text
language sql as $$
  select pg_temp.go(label, pg_temp.s(name), format('select partner.lead_create(%L::jsonb, %L::uuid[], %L, %L)', body,
    services, pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.lid(label text) returns uuid language sql volatile as $$
  select (pg_temp.v(label)->>'id')::uuid
$$;
create function pg_temp.version_of(lead uuid) returns bigint language sql volatile as $$
  select lead_row.row_version from partner.leads lead_row where lead_row.id = lead
$$;
create function pg_temp.edit(label text, name text, lead uuid, changes jsonb, services uuid[] default null,
  version bigint default null) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(name), format('select partner.lead_update(%L, %L::jsonb, %L::uuid[], %s, %L, %L)',
    lead, changes, services, coalesce(version, pg_temp.version_of(lead), 1), pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.admin_lead(label text, admin text, body jsonb, services uuid[] default '{}',
  reason text default null) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(admin), format('select partner.admin_lead_create(%L::jsonb, %L::uuid[], %L, %L, %L)',
    body, services, reason, pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.admin_edit(label text, admin text, lead uuid, changes jsonb, services uuid[] default null,
  reason text default null, version bigint default null) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(admin),
    format('select partner.admin_lead_update(%L, %L::jsonb, %L::uuid[], %L, %s, %L, %L)', lead, changes, services, reason,
           coalesce(version, pg_temp.version_of(lead), 1), pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.link_lead(label text, admin text, lead uuid, organization uuid, facility uuid default null,
  application uuid default null, version bigint default null) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(admin),
    format('select partner.admin_lead_link(%L, %L, %L, %L, %s, %L, %L)', lead, organization, facility, application,
           coalesce(version, pg_temp.version_of(lead), 1), pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.unlink_lead(label text, admin text, lead uuid, version bigint default null) returns text
language sql as $$
  select pg_temp.go(label, pg_temp.s(admin), format('select partner.admin_lead_unlink(%L, %s, %L, %L)', lead,
    coalesce(version, pg_temp.version_of(lead), 1), pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.save_service(label text, admin text, service uuid, body jsonb, version bigint default null)
returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(admin), format('select partner.admin_services_save(%L, %L::jsonb, %L, %L, %L)',
    service, body, version, pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.save_category(label text, admin text, category uuid, body jsonb, version bigint default null)
returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(admin), format('select partner.admin_categories_save(%L, %L::jsonb, %L, %L, %L)',
    category, body, version, pg_temp.k(label), pg_temp.h(label)))
$$;
-- A lead's events, oldest first: action, scope member's full name, details.
create function pg_temp.events_of(lead uuid) returns text language sql volatile as $$
  select coalesce(string_agg(event_row.action || ' ' || coalesce(member_row.full_name, '-') || ' ' || event_row.details::text,
                             ' | ' order by event_row.created_at, event_row.id), 'none')
    from partner.events event_row left join partner.members member_row on member_row.id = event_row.scope_member_id
   where event_row.entity_type = 'lead' and event_row.entity_id = lead
$$;
create function pg_temp.services_of(lead uuid) returns text language sql volatile as $$
  select coalesce(string_agg(service_row.name, ', ' order by service_row.name), 'none')
    from partner.lead_services link_row join partner.services service_row on service_row.id = link_row.service_id
   where link_row.lead_id = lead
$$;

-- 5. Runtime privileges and row level security.
\if :e3_superuser
select pg_temp.expect('5a identity-api executes an entry point (it answers, for no partner, 403)', 'HP403 PARTNER_NOT_ALLOWED',
  pg_temp.go('5a', 'system:auth', 'select partner.services_list()'));
select pg_temp.expect('5a identity-api executes no helper of E3 and reads no table of E3',
  '42501 permission denied for function normalize_name_key | 42501 permission denied for function duplicate_matches | '
  || '42501 permission denied for function lead_json | 42501 permission denied for table leads | '
  || '42501 permission denied for table categories',
  concat_ws(' | ', pg_temp.go('5a', 'system:auth', 'select to_jsonb(partner.normalize_name_key(''A b''))'),
            pg_temp.go('5a', 'system:auth', 'select to_jsonb(count(*)) from partner.duplicate_matches(''a'', ''1'', null, null, false)'),
            pg_temp.go('5a', 'system:auth', 'select partner.lead_json(null, true)'),
            pg_temp.go('5a', 'system:auth', 'select to_jsonb(count(*)) from partner.leads'),
            pg_temp.go('5a', 'system:auth', 'select to_jsonb(count(*)) from partner.categories')));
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
select pg_temp.expect('5b ehr-api and pharmacy-api execute no entry point of E3',
  '42501 permission denied for schema partner | 42501 permission denied for schema partner',
  pg_temp.as_role('hid_ehr_api_runtime', 'select partner.categories_list()::text') || ' | '
  || pg_temp.as_role('hid_pharmacy_api_runtime', 'select partner.services_list()::text'));
reset role;
create role e3_suite_owner_member nologin;
grant :"e3_owner" to e3_suite_owner_member;
set local role e3_suite_owner_member;
select pg_temp.expect('5c a member of the owner reads no row of any E3 table (exact equality)', '0 0 0 0 0 0',
  concat_ws(' ', (select count(*) from partner.categories), (select count(*) from partner.services),
            (select count(*) from partner.leads), (select count(*) from partner.lead_services),
            (select count(*) from partner.lead_status_history), (select count(*) from partner.duplicate_reviews)));
set local role :"e3_owner";
\else
\echo 'EARN-1 E3 suite: not a superuser session; the runtime cases (5) are skipped'
\endif

-- The matrix. Admin accounts (platform roles); members are made and linked through E2's functions, as identity-api
-- would. Invitation ids 101-199, member accounts 201-299; identity rows 801-899.
insert into auth.accounts (id, subject, email, status) values
  (pg_temp.id(1), pg_temp.s('super'), 'e3-super@example.test', 'active'),
  (pg_temp.id(2), pg_temp.s('padmin'), 'e3-padmin@example.test', 'active'),
  (pg_temp.id(3), pg_temp.s('pfinance'), 'e3-pfinance@example.test', 'active'),
  (pg_temp.id(4), pg_temp.s('review'), 'e3-review@example.test', 'active'),
  (pg_temp.id(900), pg_temp.s('reviewer'), 'e3-reviewer@example.test', 'active');
insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason) values
  (pg_temp.id(11), pg_temp.id(1), 'platform_super_admin', 'platform', 'EARN-1 E3 suite: fictional'),
  (pg_temp.id(12), pg_temp.id(2), 'partner_admin', 'platform', 'EARN-1 E3 suite: fictional'),
  (pg_temp.id(13), pg_temp.id(3), 'partner_finance_admin', 'platform', 'EARN-1 E3 suite: fictional'),
  (pg_temp.id(14), pg_temp.id(4), 'identity_review_admin', 'platform', 'EARN-1 E3 suite: fictional');
select pg_temp.expect('m the partner matrix made and linked: M1 with A1 and A1b, M2 with A2, F3, X, QM with QA1',
  'ok ok | ok ok | ok | ok ok | ok ok | ok ok | ok ok | ok ok | ok ok',
  concat_ws(' | ',
    pg_temp.create_member('m m1', 'super', '{"fullName": "Ada Okafor", "email": "e3-m1@example.test", "memberType": "master"}', 101)
      || ' ' || pg_temp.link('l m1', 101, 201, 'm1'),
    pg_temp.create_member('m a1', 'super', jsonb_build_object('fullName', 'Ike Agent', 'email', 'e3-a1@example.test',
      'memberType', 'field', 'parentMemberId', pg_temp.member_of(201)), 102) || ' ' || pg_temp.link('l a1', 102, 202, 'a1'),
    pg_temp.create_member('m a1b', 'super', jsonb_build_object('fullName', 'Uche Resting', 'email', 'e3-a1b@example.test',
      'memberType', 'field', 'parentMemberId', pg_temp.member_of(201)), 103),
    pg_temp.create_member('m m2', 'padmin', '{"fullName": "Bola Adeyemi", "email": "e3-m2@example.test", "memberType": "master"}', 104)
      || ' ' || pg_temp.link('l m2', 104, 204, 'm2'),
    pg_temp.create_member('m a2', 'super', jsonb_build_object('fullName', 'Chidi Eze', 'email', 'e3-a2@example.test',
      'memberType', 'field', 'parentMemberId', pg_temp.member_of(204)), 105) || ' ' || pg_temp.link('l a2', 105, 205, 'a2'),
    pg_temp.create_member('m f3', 'super', '{"fullName": "Dayo Bello", "email": "e3-f3@example.test", "memberType": "field"}', 106)
      || ' ' || pg_temp.link('l f3', 106, 206, 'f3'),
    pg_temp.create_member('m x', 'super', '{"fullName": "Efe Inactive", "email": "e3-x@example.test", "memberType": "master"}', 107)
      || ' ' || pg_temp.link('l x', 107, 207, 'x'),
    pg_temp.create_member('m qm', 'super', '{"fullName": "QA Partner Suite", "email": "earn+e3suite1@healthidentitydirectory.com", "memberType": "master", "isQa": true}', 108, true)
      || ' ' || pg_temp.link('l qm', 108, 208, 'qm'),
    pg_temp.create_member('m qa1', 'super', jsonb_build_object('fullName', 'QA Field Suite', 'email', 'earn+e3suite2@healthidentitydirectory.com',
      'memberType', 'field', 'parentMemberId', pg_temp.member_of(208), 'isQa', true), 109, true)
      || ' ' || pg_temp.link('l qa1', 109, 209, 'qa1')));
select pg_temp.expect('m X and A1b set inactive', 'ok ok',
  pg_temp.update_member('x off', 'super', pg_temp.member_of(207), '{"status": "inactive"}') || ' '
  || pg_temp.update_member('a1b off', 'super', pg_temp.member_named('Uche Resting'), '{"status": "inactive"}'));
-- M4, an inactive master, and A4, its active agent: a state no function reaches since the import was dropped
-- (Q-O8 A), made by owner inserts with the hierarchy trigger off. The parent-active checks must still refuse it.
insert into auth.accounts (id, subject, email, status) values
  (pg_temp.id(210), pg_temp.s('a4'), 'e3-a4@example.test', 'active');
alter table partner.members disable trigger members_hierarchy;
insert into partner.members (id, full_name, email, member_type, status, source, created_by_account_id) values
  (pg_temp.id(304), 'Funmi Imported', 'e3-m4@example.test', 'master', 'inactive', 'manual', pg_temp.id(1));
insert into partner.members (id, full_name, email, member_type, parent_member_id, status, source,
  created_by_account_id) values
  (pg_temp.id(305), 'Gozie Imported', 'e3-a4@example.test', 'field', pg_temp.id(304), 'active', 'manual', pg_temp.id(1));
alter table partner.members enable trigger members_hierarchy;
update partner.members set account_id = pg_temp.id(210), row_version = row_version + 1 where id = pg_temp.id(305);
-- Health ID customers (owner inserts, as Health ID's approval makes them): O1 with three facilities, an approved
-- application on its first and another on its second, and a pending application; O2 with a facility and an
-- approved application; a QA organization and facility (sealed); a real organization with a sealed QA facility;
-- a spare organization.
insert into identity.organizations (id, name, slug, source_system) values
  (pg_temp.id(801), 'E3 Suite Health Group', 'e3-suite-health-group', 'hid'),
  (pg_temp.id(821), 'E3 Suite Lekki Group', 'e3-suite-lekki-group', 'hid'),
  (pg_temp.id(831), 'E3 Suite QA Group', 'e3-suite-qa-group', 'hid'),
  (pg_temp.id(841), 'E3 Suite Mixed Group', 'e3-suite-mixed-group', 'hid'),
  (pg_temp.id(851), 'E3 Suite Spare Group', 'e3-suite-spare-group', 'hid');
insert into identity.facilities (id, organization_id, name, code, active, timezone, source_system, lifecycle_status)
values (pg_temp.id(802), pg_temp.id(801), 'Ikeja Suite Clinic', 'E3-SUITE-802', true, 'Africa/Lagos', 'hid', 'verified'),
       (pg_temp.id(803), pg_temp.id(801), 'Yaba Suite Annex', 'E3-SUITE-803', true, 'Africa/Lagos', 'hid', 'verified'),
       (pg_temp.id(804), pg_temp.id(801), 'Surulere Suite Point', 'E3-SUITE-804', true, 'Africa/Lagos', 'hid', 'verified'),
       (pg_temp.id(822), pg_temp.id(821), 'Lekki Suite Hospital', 'E3-SUITE-822', true, 'Africa/Lagos', 'hid', 'verified'),
       (pg_temp.id(832), pg_temp.id(831), 'QA Suite Clinic', 'E3-SUITE-832', true, 'Africa/Lagos', 'hid', 'verified'),
       (pg_temp.id(842), pg_temp.id(841), 'Mixed Suite Ward', 'E3-SUITE-842', true, 'Africa/Lagos', 'hid', 'verified');
insert into identity.organization_applications (id, product_code, organization_name, organization_type,
  cac_registration_number, administrator_name, administrator_email, status, verification_result, verified_at,
  verified_organization_name, organization_id, facility_id, reviewed_by_account_id, review_reason, reviewed_at)
select pg_temp.id(item.n), 'ehr', item.name, 'clinic', 'RC300' || item.n, 'Ada Example', 'e3-app' || item.n || '@example.test',
       'approved', 'verified', clock_timestamp(), item.name || ' Ltd', pg_temp.id(item.organization),
       pg_temp.id(item.facility), pg_temp.id(900), 'approved in the suite', clock_timestamp()
  from (values (811, 'E3 Suite Health Group', 801, 802), (813, 'E3 Suite Health Annex', 801, 803),
               (823, 'E3 Suite Lekki Group', 821, 822)) item(n, name, organization, facility);
insert into identity.organization_applications (id, product_code, organization_name, organization_type,
  cac_registration_number, administrator_name, administrator_email)
values (pg_temp.id(812), 'ehr', 'E3 Suite Pending Group', 'clinic', 'RC300812', 'Ada Example', 'e3-app812@example.test');
insert into identity.sealed_qa_members (member_kind, member_id) values
  ('organization', pg_temp.id(831)), ('facility', pg_temp.id(832)), ('facility', pg_temp.id(842));
select pg_temp.expect('m the identity rows: O1''s applications approved, approved and pending; the QA rows sealed',
  'approved pending_verification approved approved | 1 2',
  (select string_agg(status, ' ' order by id) from identity.organization_applications
    where id in (pg_temp.id(811), pg_temp.id(812), pg_temp.id(813), pg_temp.id(823)))
  || ' | ' || (select count(*) from identity.sealed_qa_members where member_kind = 'organization' and member_id = pg_temp.id(831))
  || ' ' || (select count(*) from identity.sealed_qa_members where member_kind = 'facility'
               and member_id in (pg_temp.id(832), pg_temp.id(842))));

-- 6. Table rules, on owner rows in a savepoint.
savepoint rules;
insert into partner.leads (id, name, category_id, member_id, registered_on, contact_phone) values
  (pg_temp.id(601), 'Rule Suite Clinic', pg_temp.cat('Clinic'), pg_temp.member_of(201), current_date, '0803 555 0601'),
  (pg_temp.id(602), 'Rule Suite Annex', pg_temp.cat('Clinic'), pg_temp.member_of(201), current_date, '0803 555 0602');
insert into partner.lead_services (lead_id, service_id) values
  (pg_temp.id(601), pg_temp.svc('Hospital EMR')), (pg_temp.id(601), pg_temp.svc('Laboratory Management'));
insert into partner.lead_status_history (lead_id, to_status) values (pg_temp.id(601), 'new');
insert into partner.duplicate_reviews (lead_id, matched_lead_id, reason, reviewed_by_account_id)
values (pg_temp.id(602), pg_temp.id(601), 'Kept after review in the suite', pg_temp.id(1));
select pg_temp.expect('6a TRUNCATE refused on each E3 table, even to the owner',
  'categories duplicate_reviews lead_services lead_status_history leads services',
  (select string_agg(relname, ' ' order by relname) from pg_class
    where relnamespace = 'partner'::regnamespace and relkind = 'r'
      and relname in ('categories', 'services', 'leads', 'lead_services', 'lead_status_history', 'duplicate_reviews')
      and pg_temp.owner_try(format('truncate partner.%I cascade', relname)) like '55000 partner.% is append-only'));
select pg_temp.expect('6b UPDATE and DELETE refused on the append-only tables, DELETE on categories, services and leads',
  'duplicate_reviews lead_status_history | categories leads services',
  (select string_agg(table_name, ' ' order by table_name)
     from unnest(array['lead_status_history', 'duplicate_reviews']) table_name
    where pg_temp.owner_try(format('update partner.%I set %s', table_name,
            case table_name when 'lead_status_history' then 'to_status = to_status' else 'reason = reason' end)) ~ '^55000'
      and pg_temp.owner_try(format('delete from partner.%I', table_name)) ~ '^55000')
  || ' | ' || (select string_agg(table_name, ' ' order by table_name)
                 from unnest(array['categories', 'services', 'leads']) table_name
                where pg_temp.owner_try(format('delete from partner.%I', table_name)) ~ '^55000'));
select pg_temp.expect('6c lead_services_guard: no update (even for the lead named), no delete unless the save functions name the lead',
  repeat('55000 PARTNER_LEAD_SERVICES_IMMUTABLE | ', 3) || '55000 PARTNER_LEAD_SERVICES_IMMUTABLE',
  concat_ws(' | ',
    pg_temp.owner_try(format('update partner.lead_services set service_id = %L where lead_id = %L and service_id = %L',
      pg_temp.svc('Pharmacy Management'), pg_temp.id(601), pg_temp.svc('Hospital EMR'))),
    pg_temp.owner_try(format('delete from partner.lead_services where lead_id = %L', pg_temp.id(601))),
    (select pg_temp.owner_try(format('delete from partner.lead_services where lead_id = %L', pg_temp.id(601)))
       from (select set_config('partner.lead_services_replace', pg_temp.id(602)::text, true)) named),
    (select pg_temp.owner_try(format('update partner.lead_services set service_id = service_id where lead_id = %L', pg_temp.id(601)))
       from (select set_config('partner.lead_services_replace', pg_temp.id(601)::text, true)) named)));
select pg_temp.expect('6c the lead named: its rows deleted', 'ok',
  pg_temp.owner_try(format('delete from partner.lead_services where lead_id = %L', pg_temp.id(601))));
select pg_temp.expect('6c the lead named: none left', '0',
  (select count(*)::text from partner.lead_services where lead_id = pg_temp.id(601)));
select set_config('partner.lead_services_replace', '', true) as cleared \gset
select pg_temp.expect('6d the CHECKs (23514), each named',
  'leads_link_ck leads_link_ck leads_link_ck leads_linked_by_ck leads_contact_email_ck leads_contact_email_ck '
  || 'leads_onboarding_status_ck leads_name_ck leads_name_ck leads_contact_phone_ck leads_notes_ck leads_state_ck '
  || 'leads_row_version_ck services_rate_ck services_rate_ck services_rate_ck services_rate_ck services_product_code_ck '
  || 'services_description_ck categories_name_ck categories_status_ck lead_status_history_change_ck '
  || 'lead_status_history_to_ck duplicate_reviews_reason_ck duplicate_reviews_reason_ck duplicate_reviews_self_ck',
  (select string_agg(substring(pg_temp.owner_try(statement) from '^23514 .*constraint "([^"]+)"'), ' ' order by position)
     from unnest(array[
       format('update partner.leads set linked_at = clock_timestamp() where id = %L', pg_temp.id(601)),
       format('update partner.leads set facility_id = %L where id = %L', pg_temp.id(802), pg_temp.id(601)),
       format('update partner.leads set organization_application_id = %L where id = %L', pg_temp.id(811), pg_temp.id(601)),
       format('update partner.leads set organization_id = %L, linked_at = clock_timestamp() where id = %L', pg_temp.id(801), pg_temp.id(601)),
       format('update partner.leads set contact_email = ''Desk@example.test'' where id = %L', pg_temp.id(601)),
       format('update partner.leads set contact_email = '' desk@example.test'' where id = %L', pg_temp.id(601)),
       format('update partner.leads set onboarding_status = ''lost'' where id = %L', pg_temp.id(601)),
       format('update partner.leads set name = ''  '' where id = %L', pg_temp.id(601)),
       format('update partner.leads set name = repeat(''n'', 201) where id = %L', pg_temp.id(601)),
       format('update partner.leads set contact_phone = repeat(''1'', 41) where id = %L', pg_temp.id(601)),
       format('update partner.leads set notes = repeat(''n'', 2001) where id = %L', pg_temp.id(601)),
       format('update partner.leads set state = ''Lagos '' where id = %L', pg_temp.id(601)),
       format('update partner.leads set row_version = 0 where id = %L', pg_temp.id(601)),
       'insert into partner.services (name, commission_type, default_commission_value) values (''Rate One'', ''percentage'', 10001)',
       'insert into partner.services (name, commission_type) values (''Rate Two'', ''fixed'')',
       'insert into partner.services (name, commission_type, default_commission_value) values (''Rate Three'', ''fixed'', -1)',
       'insert into partner.services (name, default_commission_value) values (''Rate Four'', 100)',
       'insert into partner.services (name, product_code) values (''Code One'', ''billing'')',
       'insert into partner.services (name, description) values (''Text One'', repeat(''d'', 501))',
       'insert into partner.categories (name) values (''Spa '')',
       'insert into partner.categories (name, status) values (''Spa'', ''closed'')',
       format('insert into partner.lead_status_history (lead_id, from_status, to_status) values (%L, ''new'', ''new'')', pg_temp.id(601)),
       format('insert into partner.lead_status_history (lead_id, from_status, to_status) values (%L, ''new'', ''won'')', pg_temp.id(601)),
       format('insert into partner.duplicate_reviews (lead_id, matched_lead_id, reason, reviewed_by_account_id) values (%L, %L, repeat(''r'', 9), %L)', pg_temp.id(602), pg_temp.id(601), pg_temp.id(1)),
       format('insert into partner.duplicate_reviews (lead_id, matched_lead_id, reason, reviewed_by_account_id) values (%L, %L, repeat(''r'', 1001), %L)', pg_temp.id(602), pg_temp.id(601), pg_temp.id(1)),
       format('insert into partner.duplicate_reviews (lead_id, matched_lead_id, reason, reviewed_by_account_id) values (%L, %L, ''Reviewed in the suite'', %L)', pg_temp.id(602), pg_temp.id(602), pg_temp.id(1))])
          with ordinality item(statement, position)));
select pg_temp.expect('6d a percentage of 10000 and a fixed rate above it are admitted', 'ok | ok',
  pg_temp.owner_try('insert into partner.services (name, commission_type, default_commission_value) values (''Rate Five'', ''percentage'', 10000)')
  || ' | ' || pg_temp.owner_try('insert into partner.services (name, commission_type, default_commission_value) values (''Rate Six'', ''fixed'', 2500000)'));
select pg_temp.expect('6e the unique backstops (23505): a category and a service name in another case, a second lead on one organization',
  'categories_name_uq services_name_uq leads_organization_uq',
  concat_ws(' ',
    substring(pg_temp.owner_try('insert into partner.categories (name) values (''clinic'')') from '^23505 .*constraint "([^"]+)"'),
    substring(pg_temp.owner_try('insert into partner.services (name) values (''hospital emr'')') from '^23505 .*constraint "([^"]+)"'),
    (select substring(pg_temp.owner_try(format('update partner.leads set organization_id = %L, linked_at = clock_timestamp(), linked_by_account_id = %L where id = %L',
                        pg_temp.id(851), pg_temp.id(1), pg_temp.id(602))) from '^23505 .*constraint "([^"]+)"')
       from (select pg_temp.owner_try(format('update partner.leads set organization_id = %L, linked_at = clock_timestamp(), linked_by_account_id = %L where id = %L',
                     pg_temp.id(851), pg_temp.id(1), pg_temp.id(601))) as first_link) linked)));
select pg_temp.expect('6f the foreign keys (23503): another organization''s facility, an unknown application; a linked organization and facility are never deleted',
  'leads_facility_id_organization_id_fkey leads_organization_application_id_fkey leads_organization_id_fkey leads_facility_id_organization_id_fkey',
  concat_ws(' ',
    substring(pg_temp.owner_try(format('update partner.leads set organization_id = %L, facility_id = %L, linked_at = clock_timestamp(), linked_by_account_id = %L where id = %L',
                pg_temp.id(821), pg_temp.id(802), pg_temp.id(1), pg_temp.id(602))) from '^23503 .*constraint "([^"]+)"'),
    substring(pg_temp.owner_try(format('update partner.leads set organization_id = %L, organization_application_id = %L, linked_at = clock_timestamp(), linked_by_account_id = %L where id = %L',
                pg_temp.id(821), pg_temp.id(899), pg_temp.id(1), pg_temp.id(602))) from '^23503 .*constraint "([^"]+)"'),
    substring(pg_temp.owner_try(format('delete from identity.organizations where id = %L', pg_temp.id(851))) from '^23503 .*constraint "([^"]+)"'),
    (select substring(pg_temp.owner_try(format('delete from identity.facilities where id = %L', pg_temp.id(804))) from '^23503 .*constraint "([^"]+)"')
       from (select pg_temp.owner_try(format('update partner.leads set organization_id = %L, facility_id = %L, linked_at = clock_timestamp(), linked_by_account_id = %L where id = %L',
                     pg_temp.id(801), pg_temp.id(804), pg_temp.id(1), pg_temp.id(602))) as linked) facility_linked)));
select pg_temp.expect('6f a facility with no organization would pass the composite key (match simple): leads_link_ck refuses it', 'leads_link_ck',
  substring(pg_temp.owner_try(format('update partner.leads set organization_id = null, linked_at = null, linked_by_account_id = null, facility_id = %L where id = %L',
    pg_temp.id(822), pg_temp.id(601))) from '^23514 .*constraint "([^"]+)"'));
insert into partner.leads (id, name, category_id, member_id, registered_on, contact_phone) values
  (pg_temp.id(603), 'St. Mary''s Clinic', pg_temp.cat('Clinic'), pg_temp.member_of(201), current_date, '+234 (0) 803-555 0101'),
  (pg_temp.id(604), 'Clínica Ébutè-Metta', pg_temp.cat('Clinic'), pg_temp.member_of(201), current_date, '');
select pg_temp.expect('6g the generated columns: the name key and the phone digits; every stored lead''s keys are the normalisers''',
  'stmarysclinic 23408035550101 | 0',
  (select name_key || ' ' || phone_digits from partner.leads where id = pg_temp.id(603)) || ' | '
  || (select count(*) from partner.leads
       where name_key is distinct from partner.normalize_name_key(name)
          or phone_digits is distinct from partner.normalize_phone_digits(contact_phone)));
-- The key follows the database's LC_CTYPE, which never changes (step 1f): run on a C or POSIX database (as this
-- repository makes them) and on a UTF-8 one (C.utf8, by hand), both branches are measured.
select pg_temp.expect('6g a name with letters outside ASCII: under C and POSIX they drop out of the key, under the UTF-8 '
  || 'ctypes they are kept (lower case); the stored key is the normaliser''s',
  case when (select datctype from pg_database where datname = current_database()) in ('C', 'POSIX')
       then 'clnicabutmetta true' else 'cl' || chr(237) || 'nica' || chr(233) || 'but' || chr(232) || 'metta true' end,
  (select name_key || ' ' || (name_key = partner.normalize_name_key(name))::text from partner.leads
    where id = pg_temp.id(604)));
rollback to savepoint rules;

-- 7. The agreement gate on E3's partner functions, then the catalogue functions.
select pg_temp.expect('7a the gate closed (no active version): 428 on the lead and catalogue functions',
  repeat('HP428 PARTNER_AGREEMENT_REQUIRED {"reason": "NO_ACTIVE_AGREEMENT"} | ', 2) || 'HP428 PARTNER_AGREEMENT_REQUIRED {"reason": "NO_ACTIVE_AGREEMENT"}',
  concat_ws(' | ', pg_temp.call('7a', 'm1', 'select partner.leads_list(null, 1, 20)'),
            pg_temp.call('7a', 'm1', 'select partner.categories_list()'), pg_temp.call('7a', 'm1', 'select partner.services_list()')));
select pg_temp.expect('7a version 1.0 activated, not accepted yet: 428 on every one of E3''s partner functions',
  'ok | ' || repeat('HP428 PARTNER_AGREEMENT_REQUIRED {"reason": "NOT_ACCEPTED"} | ', 5) || 'HP428 PARTNER_AGREEMENT_REQUIRED {"reason": "NOT_ACCEPTED"}',
  concat_ws(' | ',
    pg_temp.go('activate 1.0', pg_temp.s('super'), format('select partner.admin_agreement_activate(''1.0'', %L, %L)',
      pg_temp.k('activate 1.0'), pg_temp.h('activate 1.0'))),
    pg_temp.call('7a', 'm1', 'select partner.leads_list(null, 1, 20)'),
    pg_temp.call('7a', 'm1', format('select partner.lead_get(%L)', pg_temp.id(999))),
    pg_temp.lead('7a create', 'm1', pg_temp.body('Gate Suite Clinic')),
    pg_temp.edit('7a update', 'm1', pg_temp.id(999), '{"notes": "x"}', null, 1),
    pg_temp.call('7a', 'm1', 'select partner.services_list()'), pg_temp.call('7a', 'm1', 'select partner.categories_list()')));
select pg_temp.expect('7a the members accept 1.0', 'ok ok ok ok ok ok ok',
  concat_ws(' ', pg_temp.accept('accept m1', 'm1'), pg_temp.accept('accept a1', 'a1'), pg_temp.accept('accept m2', 'm2'),
            pg_temp.accept('accept a2', 'a2'), pg_temp.accept('accept f3', 'f3'), pg_temp.accept('accept qm', 'qm'),
            pg_temp.accept('accept qa1', 'qa1')));
select pg_temp.expect('7a services_list: the active services by name, as {id, name, description, productCode}',
  'ok Health ID API Integration, Health ID Patient Identity, HID Migrate, Hospital EMR, Laboratory Management, Medical Outreach, Other Services, Pharmacy Management | description id name productCode | ehr',
  pg_temp.call('services m1', 'm1', 'select partner.services_list()') || ' '
  || (select string_agg(item->>'name', ', ' order by ordinal)
        from jsonb_array_elements(pg_temp.v('services m1')->'items') with ordinality listed(item, ordinal))
  || ' | ' || (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('services m1')->'items'->0) key)
  || ' | ' || (select item->>'productCode' from jsonb_array_elements(pg_temp.v('services m1')->'items') item
                where item->>'name' = 'Hospital EMR'));
select pg_temp.expect('7a categories_list: the active categories by name, as {id, name}; an agent reads it too',
  'ok Clinic, Diagnostic Centre, Hospital, Laboratory, Medical Outreach Organization, Other Eligible Customer, Other Healthcare Organization, Pharmacy | id name',
  pg_temp.call('categories a1', 'a1', 'select partner.categories_list()') || ' '
  || (select string_agg(item->>'name', ', ' order by ordinal)
        from jsonb_array_elements(pg_temp.v('categories a1')->'items') with ordinality listed(item, ordinal))
  || ' | ' || (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('categories a1')->'items'->0) key));
select pg_temp.expect('7a X (inactive), A4 (master inactive), a platform admin with no member: 403',
  repeat('HP403 PARTNER_NOT_ALLOWED | ', 5) || 'HP403 PARTNER_NOT_ALLOWED',
  concat_ws(' | ', pg_temp.call('7a', 'x', 'select partner.services_list()'), pg_temp.call('7a', 'a4', 'select partner.services_list()'),
            pg_temp.call('7a', 'super', 'select partner.services_list()'), pg_temp.call('7a', 'x', 'select partner.categories_list()'),
            pg_temp.call('7a', 'a4', 'select partner.categories_list()'), pg_temp.call('7a', 'super', 'select partner.categories_list()')));
select pg_temp.expect('7b admin_services_list and admin_categories_list: every row with its rate, status and version; the finance admin reads them',
  'ok 8 commissionType defaultCommissionValue description id name productCode rowVersion status | ok 8 id name rowVersion status',
  pg_temp.call('admin services', 'pfinance', 'select partner.admin_services_list()') || ' '
  || jsonb_array_length(pg_temp.v('admin services')->'items') || ' '
  || (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('admin services')->'items'->0) key)
  || ' | ' || pg_temp.call('admin categories', 'padmin', 'select partner.admin_categories_list()') || ' '
  || jsonb_array_length(pg_temp.v('admin categories')->'items') || ' '
  || (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('admin categories')->'items'->0) key));
select pg_temp.expect('7b identity_review_admin and a partner account: 403',
  repeat('HP403 PERMISSION_DENIED | ', 3) || 'HP403 PERMISSION_DENIED',
  concat_ws(' | ', pg_temp.call('7b', 'review', 'select partner.admin_services_list()'),
            pg_temp.call('7b', 'review', 'select partner.admin_categories_list()'),
            pg_temp.call('7b', 'm1', 'select partner.admin_services_list()'),
            pg_temp.call('7b', 'm1', 'select partner.admin_categories_list()')));
select pg_temp.expect('7c admin_services_save creates: 201 the service, trimmed, version 1, not a replay',
  'ok Telemedicine Suite | Remote consults | ehr percentage 500 active 1 false',
  pg_temp.save_service('svc new', 'padmin', null, '{"name": " Telemedicine Suite ", "description": " Remote consults ", "productCode": "ehr", "commissionType": "percentage", "defaultCommissionValue": 500}')
  || ' ' || (pg_temp.v('svc new')->>'name') || ' | ' || (pg_temp.v('svc new')->>'description') || ' | '
  || concat_ws(' ', pg_temp.v('svc new')->>'productCode', pg_temp.v('svc new')->>'commissionType',
               pg_temp.v('svc new')->>'defaultCommissionValue', pg_temp.v('svc new')->>'status',
               pg_temp.v('svc new')->>'rowVersion', pg_temp.v('svc new')->>'replayed'));
select pg_temp.expect('7c its event (team, no scope member, the platform actor, no rate) and its audit row',
  'service.saved team - platform {"status": "active", "created": true} | platform admin.partner.service.create partner-service success {"status": "active", "created": true}',
  (select concat_ws(' ', action, scope_kind, coalesce(scope_member_id::text, '-'), actor_kind, details::text) from partner.events
    where entity_type = 'service' and entity_id = pg_temp.lid('svc new'))
  || ' | ' || (select concat_ws(' ', actor_type, action, resource_type, outcome, details::text) from audit.events
                where correlation_id = pg_temp.corr('svc new')));
select pg_temp.expect('7c refusals: blank name, unknown product code, a type without a value, 10001 basis points, a value without a type, a fraction, a negative value, a name in use in another case, the finance admin, a create with a version, an unknown key, no name, an unknown status, a body that is no object',
  'HP400 VALIDATION_FAILED {"field": "name"} | HP400 VALIDATION_FAILED {"field": "productCode"} | '
  || repeat('HP400 VALIDATION_FAILED {"field": "defaultCommissionValue"} | ', 5)
  || 'HP409 NAME_IN_USE | HP403 PERMISSION_DENIED | HP400 VALIDATION_FAILED {"field": "rowVersion"} | '
  || 'HP400 VALIDATION_FAILED {"field": "price"} | HP400 VALIDATION_FAILED {"field": "name"} | '
  || 'HP400 VALIDATION_FAILED {"field": "status"} | HP400 VALIDATION_FAILED {"field": "service"}',
  concat_ws(' | ',
    pg_temp.save_service('7c 1', 'padmin', null, '{"name": "  "}'),
    pg_temp.save_service('7c 2', 'padmin', null, '{"name": "Code Suite", "productCode": "billing"}'),
    pg_temp.save_service('7c 3', 'padmin', null, '{"name": "Rate Suite", "commissionType": "fixed"}'),
    pg_temp.save_service('7c 4', 'padmin', null, '{"name": "Rate Suite", "commissionType": "percentage", "defaultCommissionValue": 10001}'),
    pg_temp.save_service('7c 5', 'padmin', null, '{"name": "Rate Suite", "defaultCommissionValue": 100}'),
    pg_temp.save_service('7c 6', 'padmin', null, '{"name": "Rate Suite", "commissionType": "fixed", "defaultCommissionValue": 1.5}'),
    pg_temp.save_service('7c 7', 'padmin', null, '{"name": "Rate Suite", "commissionType": "fixed", "defaultCommissionValue": -1}'),
    pg_temp.save_service('7c 8', 'padmin', null, '{"name": "TELEMEDICINE suite"}'),
    pg_temp.save_service('7c 9', 'pfinance', null, '{"name": "Finance Suite"}'),
    pg_temp.save_service('7c 10', 'padmin', null, '{"name": "Versioned Suite"}', 1),
    pg_temp.save_service('7c 11', 'padmin', null, '{"name": "Priced Suite", "price": 1}'),
    pg_temp.save_service('7c 12', 'padmin', null, '{"description": "No name"}'),
    pg_temp.save_service('7c 13', 'padmin', null, '{"name": "Retired Suite", "status": "retired"}'),
    pg_temp.save_service('7c 14', 'padmin', null, '[]')));
select pg_temp.expect('7c a percentage of 10000 and a fixed rate of any size are admitted', 'ok 10000 | ok 2500000',
  pg_temp.save_service('7c full', 'padmin', null, '{"name": "Full Share Suite", "commissionType": "percentage", "defaultCommissionValue": 10000}')
  || ' ' || (pg_temp.v('7c full')->>'defaultCommissionValue') || ' | '
  || pg_temp.save_service('7c fixed', 'padmin', null, '{"name": "Fixed Fee Suite", "commissionType": "fixed", "defaultCommissionValue": 2500000}')
  || ' ' || (pg_temp.v('7c fixed')->>'defaultCommissionValue'));
select pg_temp.expect('7d updates: a rename, its own name in another case, a rate set, a merged pair that breaks the rate rule, the rate cleared, a deactivation',
  'ok Telehealth Suite 2 | ok TELEHEALTH SUITE 3 | ok fixed 250000 4 | HP400 VALIDATION_FAILED {"field": "defaultCommissionValue"} | ok null null 5 | ok inactive 6',
  concat_ws(' | ',
    pg_temp.save_service('svc rename', 'padmin', pg_temp.lid('svc new'), '{"name": "Telehealth Suite"}', 1)
      || ' ' || (pg_temp.v('svc rename')->>'name') || ' ' || (pg_temp.v('svc rename')->>'rowVersion'),
    pg_temp.save_service('svc case', 'padmin', pg_temp.lid('svc new'), '{"name": "TELEHEALTH SUITE"}', 2)
      || ' ' || (pg_temp.v('svc case')->>'name') || ' ' || (pg_temp.v('svc case')->>'rowVersion'),
    pg_temp.save_service('svc rate', 'padmin', pg_temp.lid('svc new'), '{"commissionType": "fixed", "defaultCommissionValue": 250000}', 3)
      || ' ' || (pg_temp.v('svc rate')->>'commissionType') || ' ' || (pg_temp.v('svc rate')->>'defaultCommissionValue')
      || ' ' || (pg_temp.v('svc rate')->>'rowVersion'),
    pg_temp.save_service('7d pair', 'padmin', pg_temp.lid('svc new'), '{"commissionType": "percentage"}', 4),
    pg_temp.save_service('svc clear', 'padmin', pg_temp.lid('svc new'), '{"commissionType": null, "defaultCommissionValue": null}', 4)
      || ' ' || coalesce(pg_temp.v('svc clear')->>'commissionType', 'null') || ' '
      || coalesce(pg_temp.v('svc clear')->>'defaultCommissionValue', 'null') || ' ' || (pg_temp.v('svc clear')->>'rowVersion'),
    pg_temp.save_service('svc off', 'padmin', pg_temp.lid('svc new'), '{"status": "inactive", "name": "Telehealth Suite"}', 5)
      || ' ' || (pg_temp.v('svc off')->>'status') || ' ' || (pg_temp.v('svc off')->>'rowVersion')));
select pg_temp.expect('7d refusals: a stale version, no version, an unknown service, an empty change, another service''s name',
  'HP412 VERSION_CONFLICT | HP412 VERSION_CONFLICT | HP404 SERVICE_NOT_FOUND | HP400 VALIDATION_FAILED {"field": "service"} | HP409 NAME_IN_USE',
  concat_ws(' | ',
    pg_temp.save_service('7d 1', 'padmin', pg_temp.lid('svc new'), '{"description": "Stale"}', 5),
    pg_temp.save_service('7d 2', 'padmin', pg_temp.lid('svc new'), '{"description": "None"}'),
    pg_temp.save_service('7d 3', 'padmin', pg_temp.id(999), '{"description": "Unknown"}', 1),
    pg_temp.save_service('7d 4', 'padmin', pg_temp.lid('svc new'), '{}', 6),
    pg_temp.save_service('7d 5', 'padmin', pg_temp.lid('svc new'), '{"name": "hospital emr"}', 6)));
savepoint rates;
create or replace function partner.validate_rates() returns void language plpgsql stable security definer
set search_path = pg_catalog, pg_temp as $fn$
begin
  raise exception using errcode = 'HP422', message = 'RATE_TOTAL_EXCEEDS_100';
end
$fn$;
select pg_temp.expect('7d admin_services_save ends with validate_rates (made to refuse here): the save is refused with its error',
  'HP422 RATE_TOTAL_EXCEEDS_100 | HP422 RATE_TOTAL_EXCEEDS_100',
  pg_temp.save_service('7d rates', 'padmin', pg_temp.svc('Hospital EMR'), '{"commissionType": "percentage", "defaultCommissionValue": 700}', 1)
  || ' | ' || pg_temp.save_service('7d rates new', 'padmin', null, '{"name": "Checked Suite"}'));
rollback to savepoint rates;
select pg_temp.expect('7e admin_categories_save: create, rename in its own case, deactivate',
  'ok Maternity Home active 1 false | ok MATERNITY HOME 2 | ok inactive 3',
  concat_ws(' | ',
    pg_temp.save_category('cat new', 'padmin', null, '{"name": " Maternity Home "}')
      || ' ' || concat_ws(' ', pg_temp.v('cat new')->>'name', pg_temp.v('cat new')->>'status', pg_temp.v('cat new')->>'rowVersion',
                          pg_temp.v('cat new')->>'replayed'),
    pg_temp.save_category('cat case', 'padmin', pg_temp.lid('cat new'), '{"name": "MATERNITY HOME"}', 1)
      || ' ' || (pg_temp.v('cat case')->>'name') || ' ' || (pg_temp.v('cat case')->>'rowVersion'),
    pg_temp.save_category('cat off', 'padmin', pg_temp.lid('cat new'), '{"name": "Maternity Home", "status": "inactive"}', 2)
      || ' ' || (pg_temp.v('cat off')->>'status') || ' ' || (pg_temp.v('cat off')->>'rowVersion')));
select pg_temp.expect('7e its events (team, no scope member) and audit rows',
  'category.saved team - {"status": "active", "created": true} | admin.partner.category.update {"status": "inactive", "created": false}',
  concat_ws(' | ',
    (select concat_ws(' ', action, scope_kind, coalesce(scope_member_id::text, '-'), details::text) from partner.events
      where entity_type = 'category' and entity_id = pg_temp.lid('cat new') order by created_at limit 1),
    (select concat_ws(' ', action, details::text) from audit.events where correlation_id = pg_temp.corr('cat off'))));
select pg_temp.expect('7e refusals: a name in use in another case, an unknown status, an unknown category, a stale version, the finance admin, a create with a version, a blank name, an unknown key',
  'HP409 NAME_IN_USE | HP400 VALIDATION_FAILED {"field": "status"} | HP404 CATEGORY_NOT_FOUND | HP412 VERSION_CONFLICT | HP403 PERMISSION_DENIED | HP400 VALIDATION_FAILED {"field": "rowVersion"} | HP400 VALIDATION_FAILED {"field": "name"} | HP400 VALIDATION_FAILED {"field": "colour"}',
  concat_ws(' | ',
    pg_temp.save_category('7e 1', 'padmin', null, '{"name": "CLINIC"}'),
    pg_temp.save_category('7e 2', 'padmin', null, '{"name": "Spa Suite", "status": "closed"}'),
    pg_temp.save_category('7e 3', 'padmin', pg_temp.id(999), '{"name": "Unknown Suite"}', 1),
    pg_temp.save_category('7e 4', 'padmin', pg_temp.lid('cat new'), '{"name": "Stale Suite"}', 1),
    pg_temp.save_category('7e 5', 'pfinance', null, '{"name": "Finance Suite"}'),
    pg_temp.save_category('7e 6', 'padmin', null, '{"name": "Versioned Suite"}', 1),
    pg_temp.save_category('7e 7', 'padmin', null, '{"name": " "}'),
    pg_temp.save_category('7e 8', 'padmin', null, '{"name": "Colour Suite", "colour": "red"}')));
select pg_temp.expect('7f a deactivated service and category leave the partner lists and stay in the admin lists',
  'false false | true true',
  (select (pg_temp.call('7f services', 'm1', 'select partner.services_list()') = 'ok'
           and exists (select 1 from jsonb_array_elements(pg_temp.v('7f services')->'items') item where item->>'name' = 'Telehealth Suite'))::text)
  || ' ' || (select (pg_temp.call('7f categories', 'm1', 'select partner.categories_list()') = 'ok'
           and exists (select 1 from jsonb_array_elements(pg_temp.v('7f categories')->'items') item where item->>'name' = 'Maternity Home'))::text)
  || ' | ' || (select (pg_temp.call('7f admin services', 'padmin', 'select partner.admin_services_list()') = 'ok'
           and exists (select 1 from jsonb_array_elements(pg_temp.v('7f admin services')->'items') item
                        where item->>'name' = 'Telehealth Suite' and item->>'status' = 'inactive'))::text)
  || ' ' || (select (pg_temp.call('7f admin categories', 'padmin', 'select partner.admin_categories_list()') = 'ok'
           and exists (select 1 from jsonb_array_elements(pg_temp.v('7f admin categories')->'items') item
                        where item->>'name' = 'Maternity Home' and item->>'status' = 'inactive'))::text));


-- The leads lock (12e, here because this transaction takes it with its first lead write and keeps it to the end):
-- while another session holds it, every lead write waits for it (here until lock_timeout), so the duplicate check
-- and the attribution check are exact across sessions; the catalogue writes do not take it.
\if :e3_dblink_available
reset role;
select public.dblink_connect('e3_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
set local role :"e3_owner";
select public.dblink_exec('e3_blocker', 'begin') as began \gset
select count(*) as held from public.dblink('e3_blocker',
  'select pg_advisory_xact_lock(hashtextextended(''hid-partner-leads'', 0))::text') as taken(nothing text) \gset
set local lock_timeout = '1s';
savepoint leads_lock;
select pg_temp.expect('12e another session holding the leads lock: each lead write waits for it, before it reads the lead; the catalogue writes do not',
  repeat('55P03 canceling statement due to lock timeout | ', 6) || 'ok | ok',
  concat_ws(' | ',
    pg_temp.lead('12e 1', 'm1', pg_temp.body('Waiting Suite Clinic')),
    pg_temp.edit('12e 2', 'm1', pg_temp.id(999), '{"notes": "Waiting"}', null, 1),
    pg_temp.admin_lead('12e 3', 'padmin', pg_temp.body('Waiting Suite Clinic', '', null, jsonb_build_object('memberId', pg_temp.member_of(201)))),
    pg_temp.admin_edit('12e 4', 'padmin', pg_temp.id(999), '{"notes": "Waiting"}', null, null, 1),
    pg_temp.link_lead('12e 5', 'padmin', pg_temp.id(999), pg_temp.id(821), null, null, 1),
    pg_temp.unlink_lead('12e 6', 'padmin', pg_temp.id(999), 1),
    pg_temp.save_service('12e 7', 'padmin', null, '{"name": "Waiting Suite Service"}'),
    pg_temp.save_category('12e 8', 'padmin', null, '{"name": "Waiting Suite Category"}')));
rollback to savepoint leads_lock;
set local lock_timeout = 0;
select public.dblink_exec('e3_blocker', 'rollback') as ended \gset
select public.dblink_disconnect('e3_blocker') as disconnected \gset
\else
\echo 'EARN-1 E3 suite: dblink is not available, or this session is not a superuser; the leads lock case (12e) is skipped'
\endif

-- 8. The partner lead functions over the caller matrix (gate open).
savepoint disabled;
update auth.accounts set status = 'disabled' where id = pg_temp.id(206);
select pg_temp.expect('8a caller refusals on the four lead functions: X (inactive), A4 (master inactive), a platform admin with no member, a disabled account',
  'HP403 PARTNER_NOT_ALLOWED',
  (select string_agg(distinct answer, ' / ')
     from (select pg_temp.call('8a', who, statement) as answer
             from unnest(array['x', 'a4', 'super', 'f3']) who,
                  unnest(array['select partner.leads_list(null, 1, 20)',
                               format('select partner.lead_get(%L)', pg_temp.id(999)),
                               format('select partner.lead_create(%L::jsonb, ''{}''::uuid[], %L, %L)',
                                      pg_temp.body('Refused Suite Clinic'), pg_temp.k('8a create'), pg_temp.h('8a create')),
                               format('select partner.lead_update(%L, ''{"notes": "x"}'', null, 1, %L, %L)', pg_temp.id(999),
                                      pg_temp.k('8a update'), pg_temp.h('8a update'))]) statement) answers));
rollback to savepoint disabled;
select pg_temp.expect('8b M1 for itself (memberId by default), with two services: {id, replayed false}, stored trimmed and normalised',
  'ok false | ' || pg_temp.member_of(201)
  || ' | St Mary''s Clinic|Ngozi Example|clinic.desk@example.test|+234 (0) 803-555 0101|23408035550101|stmarysclinic|new|3 Suite Crescent|Met at the suite fair|1 | Hospital EMR, Laboratory Management | 2',
  pg_temp.lead('lead m1', 'm1', pg_temp.body(' St Mary''s Clinic ', ' +234 (0) 803-555 0101 ', ' Clinic.Desk@Example.test ',
    '{"contactPerson": " Ngozi Example ", "state": "Lagos", "city": "Ikeja", "address": " 3 Suite Crescent ", "notes": " Met at the suite fair "}'),
    array[pg_temp.svc('Hospital EMR'), pg_temp.svc('Laboratory Management')])
  || ' ' || (pg_temp.v('lead m1')->>'replayed')
  || ' | ' || pg_temp.q(format('select member_id from partner.leads where id = %L', pg_temp.lid('lead m1')))
  || ' | ' || pg_temp.q(format('select concat_ws(''|'', name, contact_person, contact_email, contact_phone, phone_digits, name_key, onboarding_status, address, notes, row_version) from partner.leads where id = %L', pg_temp.lid('lead m1')))
  || ' | ' || pg_temp.services_of(pg_temp.lid('lead m1'))
  || ' | ' || (select count(*) from jsonb_object_keys(pg_temp.v('lead m1')) key));
select pg_temp.expect('8b its history row (none to new, by M1''s account), its event and its audit row (the system actor, M1''s account)',
  'null new t | lead.created team partner t t t | system t t t success',
  (select concat_ws(' ', coalesce(from_status, 'null'), to_status, changed_by_account_id = pg_temp.id(201))
     from partner.lead_status_history where lead_id = pg_temp.lid('lead m1'))
  || ' | ' || (select concat_ws(' ', action, scope_kind, actor_kind, scope_member_id = pg_temp.member_of(201),
                                actor_member_id = pg_temp.member_of(201),
                                details = jsonb_build_object('memberId', pg_temp.member_of(201), 'categoryId', pg_temp.cat('Clinic'),
                                                             'onboardingStatus', 'new'))
                 from partner.events where entity_type = 'lead' and entity_id = pg_temp.lid('lead m1'))
  || ' | ' || (select concat_ws(' ', actor_type, actor_subject is null and actor_account_id = pg_temp.id(201),
                                resource_type = 'partner-lead' and resource_id = pg_temp.lid('lead m1')::text,
                                details = jsonb_build_object('partnerMemberId', pg_temp.member_of(201), 'leadId', pg_temp.lid('lead m1'),
                                                             'memberId', pg_temp.member_of(201)), outcome)
                 from audit.events where correlation_id = pg_temp.corr('lead m1')));
select pg_temp.expect('8b M1 for its agent A1; A1 for itself; F3 for itself with a status; QM for its QA agent',
  'ok ok ok ok',
  concat_ws(' ',
    pg_temp.lead('lead m1 a1', 'm1', pg_temp.body('Bright Star Clinic', '0802 555 0102', null,
      jsonb_build_object('memberId', pg_temp.member_of(202)))),
    pg_temp.lead('lead a1', 'a1', pg_temp.body('Harbour View Laboratory', '0802 555 0103', null,
      jsonb_build_object('categoryId', pg_temp.cat('Laboratory'))), array[pg_temp.svc('Laboratory Management')]),
    pg_temp.lead('lead f3', 'f3', pg_temp.body('Palm Grove Pharmacy', '0802 555 0104', null,
      jsonb_build_object('categoryId', pg_temp.cat('Pharmacy'), 'onboardingStatus', 'contacted'))),
    pg_temp.lead('lead qm', 'qm', pg_temp.body('QA Suite Lead One', '0802 555 0199', null,
      jsonb_build_object('memberId', pg_temp.member_of(209))))));
select pg_temp.expect('8b each lead''s member, its maker, its first history row and the scope of its event',
  'Ike Agent 201 null>new Ike Agent | Ike Agent 202 null>new Ike Agent | Dayo Bello 206 null>contacted Dayo Bello | QA Field Suite 208 null>new QA Field Suite',
  (select string_agg(concat_ws(' ', member_row.full_name, right(lead_row.created_by_account_id::text, 3),
                               coalesce(history_row.from_status, 'null') || '>' || history_row.to_status, scope_row.full_name), ' | '
                     order by labels.position)
     from unnest(array['lead m1 a1', 'lead a1', 'lead f3', 'lead qm']) with ordinality labels(label, position)
     join partner.leads lead_row on lead_row.id = pg_temp.lid(labels.label)
     join partner.members member_row on member_row.id = lead_row.member_id
     join partner.lead_status_history history_row on history_row.lead_id = lead_row.id
     join partner.events event_row on event_row.entity_id = lead_row.id and event_row.action = 'lead.created'
     join partner.members scope_row on scope_row.id = event_row.scope_member_id));
select pg_temp.expect('8c out of scope is MEMBER_NOT_FOUND (A1 for M1, M1 for A2, for F3, for QA1, F3 for A1, an unknown id); an inactive agent of M1 is MEMBER_INACTIVE',
  repeat('HP404 MEMBER_NOT_FOUND | ', 6) || 'HP422 MEMBER_INACTIVE',
  concat_ws(' | ',
    pg_temp.lead('8c 1', 'a1', pg_temp.body('Scope Suite Clinic', '', null, jsonb_build_object('memberId', pg_temp.member_of(201)))),
    pg_temp.lead('8c 2', 'm1', pg_temp.body('Scope Suite Clinic', '', null, jsonb_build_object('memberId', pg_temp.member_of(205)))),
    pg_temp.lead('8c 3', 'm1', pg_temp.body('Scope Suite Clinic', '', null, jsonb_build_object('memberId', pg_temp.member_of(206)))),
    pg_temp.lead('8c 4', 'm1', pg_temp.body('Scope Suite Clinic', '', null, jsonb_build_object('memberId', pg_temp.member_of(209)))),
    pg_temp.lead('8c 5', 'f3', pg_temp.body('Scope Suite Clinic', '', null, jsonb_build_object('memberId', pg_temp.member_of(202)))),
    pg_temp.lead('8c 6', 'm1', pg_temp.body('Scope Suite Clinic', '', null, jsonb_build_object('memberId', pg_temp.id(999)))),
    pg_temp.lead('8c 7', 'm1', pg_temp.body('Scope Suite Clinic', '', null,
      jsonb_build_object('memberId', pg_temp.member_named('Uche Resting'))))));
select pg_temp.expect('8d validation, the field named: an unknown key, serviceIds in the body, a blank or long name, a bad email, a bad or missing day, a bad or missing category, a bad status, a long phone, notes not text, a bad memberId, the service list null, duplicated or with a null, a body that is no object',
  'colour serviceIds name name contactEmail contactEmail registeredOn registeredOn registeredOn categoryId categoryId onboardingStatus contactPhone notes memberId serviceIds serviceIds serviceIds lead lead',
  (select string_agg(substring(answer from '^HP400 VALIDATION_FAILED \{"field": "([A-Za-z]+)"\}$'), ' ' order by position)
     from unnest(array[
       pg_temp.lead('8d 1', 'm1', pg_temp.body('Valid Suite Clinic') || '{"colour": "blue"}'),
       pg_temp.lead('8d 2', 'm1', pg_temp.body('Valid Suite Clinic') || '{"serviceIds": []}'),
       pg_temp.lead('8d 3', 'm1', pg_temp.body('  ')),
       pg_temp.lead('8d 4', 'm1', pg_temp.body(repeat('n', 201))),
       pg_temp.lead('8d 5', 'm1', pg_temp.body('Valid Suite Clinic', '', 'not-an-email')),
       pg_temp.lead('8d 6', 'm1', pg_temp.body('Valid Suite Clinic') || '{"contactEmail": 5}'),
       pg_temp.lead('8d 7', 'm1', pg_temp.body('Valid Suite Clinic') || '{"registeredOn": "2026-02-30"}'),
       pg_temp.lead('8d 8', 'm1', pg_temp.body('Valid Suite Clinic') || '{"registeredOn": "05/12/2026"}'),
       pg_temp.lead('8d 9', 'm1', pg_temp.body('Valid Suite Clinic') - 'registeredOn'),
       pg_temp.lead('8d 10', 'm1', pg_temp.body('Valid Suite Clinic') - 'categoryId'),
       pg_temp.lead('8d 11', 'm1', pg_temp.body('Valid Suite Clinic') || '{"categoryId": "abc"}'),
       pg_temp.lead('8d 12', 'm1', pg_temp.body('Valid Suite Clinic') || '{"onboardingStatus": "won"}'),
       pg_temp.lead('8d 13', 'm1', pg_temp.body('Valid Suite Clinic', repeat('1', 41))),
       pg_temp.lead('8d 14', 'm1', pg_temp.body('Valid Suite Clinic') || '{"notes": 5}'),
       pg_temp.lead('8d 15', 'm1', pg_temp.body('Valid Suite Clinic') || '{"memberId": "not-a-uuid"}'),
       pg_temp.lead('8d 16', 'm1', pg_temp.body('Valid Suite Clinic'), null),
       pg_temp.lead('8d 17', 'm1', pg_temp.body('Valid Suite Clinic'), array[pg_temp.svc('Hospital EMR'), pg_temp.svc('Hospital EMR')]),
       pg_temp.lead('8d 18', 'm1', pg_temp.body('Valid Suite Clinic'), array[pg_temp.svc('Hospital EMR'), null]),
       pg_temp.lead('8d 19', 'm1', null),
       pg_temp.lead('8d 20', 'm1', '[]')]) with ordinality answers(answer, position)));
select pg_temp.expect('8d an inactive or unknown category, an inactive or unknown service: 422 with the field',
  'HP422 CATEGORY_INACTIVE {"field": "categoryId"} | HP422 CATEGORY_INACTIVE {"field": "categoryId"} | HP422 SERVICE_INACTIVE {"field": "serviceIds"} | HP422 SERVICE_INACTIVE {"field": "serviceIds"}',
  concat_ws(' | ',
    pg_temp.lead('8d 21', 'm1', pg_temp.body('Valid Suite Clinic') || jsonb_build_object('categoryId', pg_temp.cat('Maternity Home'))),
    pg_temp.lead('8d 22', 'm1', pg_temp.body('Valid Suite Clinic') || jsonb_build_object('categoryId', pg_temp.id(999))),
    pg_temp.lead('8d 23', 'm1', pg_temp.body('Valid Suite Clinic'), array[pg_temp.svc('Telehealth Suite')]),
    pg_temp.lead('8d 24', 'm1', pg_temp.body('Valid Suite Clinic'), array[pg_temp.svc('Hospital EMR'), pg_temp.id(998)])));
-- The Lagos day, whatever the session's time zone: a day a session at UTC+14 or UTC-11 calls today is not the test.
select current_setting('TimeZone') as e3_zone \gset
set local timezone = 'Pacific/Kiritimati';
select pg_temp.expect('8d Lagos tomorrow is DATE_IN_FUTURE in a session at UTC+14', 'HP422 DATE_IN_FUTURE {"field": "registeredOn"}',
  pg_temp.lead('8d future 1', 'm1', pg_temp.body('Future Suite Clinic') || jsonb_build_object('registeredOn', pg_temp.today(1))));
set local timezone = 'Pacific/Pago_Pago';
select pg_temp.expect('8d in a session at UTC-11, Lagos tomorrow is refused and Lagos today admitted',
  'HP422 DATE_IN_FUTURE {"field": "registeredOn"} | ok',
  pg_temp.lead('8d future 2', 'm1', pg_temp.body('Future Suite Clinic') || jsonb_build_object('registeredOn', pg_temp.today(1)))
  || ' | ' || pg_temp.lead('lead today', 'm1', pg_temp.body('Today Suite Clinic', '0802 555 0105')));
set local timezone to :'e3_zone';
select pg_temp.expect('8e duplicates (POTENTIAL_DUPLICATE, no detail): M1''s lead by another network with the phone written another way, or the email in capitals; a copy in M1''s own network; QA1 copying QM''s lead',
  repeat('HP409 POTENTIAL_DUPLICATE | ', 3) || 'HP409 POTENTIAL_DUPLICATE',
  concat_ws(' | ',
    pg_temp.lead('dup phone', 'm2', pg_temp.body('ST MARY''S CLINIC', '234-0-803-555-0101')),
    pg_temp.lead('dup email', 'm2', pg_temp.body('St. Marys Clinic', '0809 555 0999', 'CLINIC.DESK@EXAMPLE.TEST')),
    pg_temp.lead('dup net', 'm1', pg_temp.body('Harbour View Laboratory', '0802-555-0103', null,
      jsonb_build_object('memberId', pg_temp.member_of(202)))),
    pg_temp.lead('qa1 dup', 'qa1', pg_temp.body('qa suite lead one', '08025550199'))));
select pg_temp.expect('8e not duplicates: the same name with another phone and no email, the same phone with another name, two leads with no phone or email, a copy on the other side (both ways), a name of punctuation only',
  'ok ok ok ok ok ok ok ok',
  concat_ws(' ',
    pg_temp.lead('same name', 'm2', pg_temp.body('St Mary''s Clinic', '0809 555 0998')),
    pg_temp.lead('same phone', 'm2', pg_temp.body('Gold Coast Clinic', '+234 (0) 803-555 0101')),
    pg_temp.lead('quiet 1', 'm2', pg_temp.body('Quiet Suite Clinic')),
    pg_temp.lead('quiet 2', 'f3', pg_temp.body('Quiet Suite Clinic')),
    pg_temp.lead('qm copy', 'qm', pg_temp.body('St Mary''s Clinic', '+234 (0) 803-555 0101', 'clinic.desk@example.test')),
    pg_temp.lead('m1 copy of qm', 'm1', pg_temp.body('QA Suite Lead One', '0802 555 0199')),
    pg_temp.lead('p1', 'm1', pg_temp.body('!!!', '0802 555 0177')),
    pg_temp.lead('p2', 'm2', pg_temp.body('???', '0802 555 0177'))));
select pg_temp.expect('8f lead_update: M1 edits its own lead and its agents'' (trimmed; version up by 1, not a replay)',
  'ok 2 false Second visit booked | ok Yaba | ok',
  pg_temp.edit('e1', 'm1', pg_temp.lid('lead m1'), '{"notes": " Second visit booked "}')
  || ' ' || (pg_temp.v('e1')->>'rowVersion') || ' ' || (pg_temp.v('e1')->>'replayed') || ' ' || (pg_temp.v('e1')->>'notes')
  || ' | ' || pg_temp.edit('e2', 'm1', pg_temp.lid('lead a1'), '{"city": "Yaba"}') || ' ' || (pg_temp.v('e2')->>'city')
  || ' | ' || pg_temp.edit('e2b', 'm1', pg_temp.lid('lead m1 a1'), '{"notes": "Visited with Ike"}'));
select pg_temp.expect('8f out of scope or unknown: 404 (A1 on M1''s lead, M1 on M2''s, on QA1''s, F3 on A1''s, an unknown id)',
  repeat('HP404 LEAD_NOT_FOUND | ', 4) || 'HP404 LEAD_NOT_FOUND',
  concat_ws(' | ', pg_temp.edit('8f 1', 'a1', pg_temp.lid('lead m1'), '{"notes": "x"}'),
            pg_temp.edit('8f 2', 'm1', pg_temp.lid('same name'), '{"notes": "x"}'),
            pg_temp.edit('8f 3', 'm1', pg_temp.lid('lead qm'), '{"notes": "x"}'),
            pg_temp.edit('8f 4', 'f3', pg_temp.lid('lead a1'), '{"notes": "x"}'),
            pg_temp.edit('8f 5', 'm1', pg_temp.id(999), '{"notes": "x"}', null, 1)));
select pg_temp.expect('8f refusals: memberId (a partner never moves a lead), no change at all, changes that are no object, a stale version',
  'HP400 VALIDATION_FAILED {"field": "memberId"} | HP400 VALIDATION_FAILED {"field": "changes"} | HP400 VALIDATION_FAILED {"field": "changes"} | HP412 VERSION_CONFLICT',
  concat_ws(' | ', pg_temp.edit('8f 6', 'm1', pg_temp.lid('lead m1'), jsonb_build_object('memberId', pg_temp.member_of(202))),
            pg_temp.edit('8f 7', 'm1', pg_temp.lid('lead m1'), '{}'),
            pg_temp.edit('8f 8', 'm1', pg_temp.lid('lead m1'), '[]', array[pg_temp.svc('Hospital EMR')]),
            pg_temp.edit('8f 9', 'm1', pg_temp.lid('lead m1'), '{"notes": "x"}', null, 1)));
savepoint inactive_agent;
select pg_temp.expect('8f the lead of an inactive member: MEMBER_INACTIVE', 'ok | HP422 MEMBER_INACTIVE',
  pg_temp.update_member('a1 off', 'super', pg_temp.member_of(202), '{"status": "inactive"}')
  || ' | ' || pg_temp.edit('8f 10', 'm1', pg_temp.lid('lead a1'), '{"notes": "x"}'));
rollback to savepoint inactive_agent;
select pg_temp.expect('8f a status change: one history row, the event lead.status-changed and no lead.updated',
  'ok | null>new new>contacted | lead.created, lead.updated {"servicesChanged": false}, lead.status-changed {"toStatus": "contacted", "fromStatus": "new"}',
  pg_temp.edit('e status', 'm1', pg_temp.lid('lead m1'), '{"onboardingStatus": "contacted"}')
  || ' | ' || pg_temp.q(format('select string_agg(coalesce(from_status, ''null'') || ''>'' || to_status, '' '' order by changed_at, id) from partner.lead_status_history where lead_id = %L', pg_temp.lid('lead m1')))
  || ' | ' || pg_temp.q(format('select string_agg(action || case when action = ''lead.created'' then '''' else '' '' || details::text end, '', '' order by created_at, id) from partner.events where entity_id = %L', pg_temp.lid('lead m1'))));
select pg_temp.expect('8f services replaced in full by an array, emptied by [], kept by null; an unchanged set is not a change',
  'Pharmacy Management | none | none Ogun | Hospital EMR, Laboratory Management | 3 2',
  concat_ws(' | ',
    (select pg_temp.services_of(pg_temp.lid('lead m1'))
       from (select pg_temp.edit('e services', 'm1', pg_temp.lid('lead m1'), '{}', array[pg_temp.svc('Pharmacy Management')])) called),
    (select pg_temp.services_of(pg_temp.lid('lead m1'))
       from (select pg_temp.edit('e services empty', 'm1', pg_temp.lid('lead m1'), '{}', '{}')) called),
    (select pg_temp.services_of(pg_temp.lid('lead m1')) || ' ' || (pg_temp.v('e services keep')->>'state')
       from (select pg_temp.edit('e services keep', 'm1', pg_temp.lid('lead m1'), '{"state": "Ogun"}')) called),
    (select pg_temp.services_of(pg_temp.lid('lead m1'))
       from (select pg_temp.edit('e services back', 'm1', pg_temp.lid('lead m1'), '{}',
                                 array[pg_temp.svc('Laboratory Management'), pg_temp.svc('Hospital EMR')])) called),
    (select pg_temp.q(format('select count(*) filter (where details = ''{"servicesChanged": true}'') || '' '' || count(*) filter (where action = ''lead.updated'' and details = ''{"servicesChanged": false}'') from partner.events where entity_id = %L', pg_temp.lid('lead m1')))
       from (select pg_temp.edit('e services same', 'm1', pg_temp.lid('lead m1'), '{}',
                                 array[pg_temp.svc('Hospital EMR'), pg_temp.svc('Laboratory Management')])) called)));
select pg_temp.expect('8f once lead_update has replaced a lead''s services, partner.lead_services_replace names no lead', '',
  coalesce(current_setting('partner.lead_services_replace', true), ''));
savepoint inactive_catalogue;
select pg_temp.expect('8f a service or category made inactive while on the lead may stay; a new inactive one may not',
  'ok ok | ok | HP422 SERVICE_INACTIVE {"field": "serviceIds"} | ok | HP422 CATEGORY_INACTIVE {"field": "categoryId"}',
  concat_ws(' | ',
    pg_temp.save_service('lab off', 'padmin', pg_temp.svc('Laboratory Management'), '{"status": "inactive"}', 1)
      || ' ' || pg_temp.save_category('clinic off', 'padmin', pg_temp.cat('Clinic'), '{"status": "inactive"}', 1),
    pg_temp.edit('8f 11', 'm1', pg_temp.lid('lead m1'), '{"notes": "Still a clinic"}',
                 array[pg_temp.svc('Hospital EMR'), pg_temp.svc('Laboratory Management'), pg_temp.svc('Pharmacy Management')]),
    pg_temp.edit('8f 12', 'm1', pg_temp.lid('lead m1'), '{}',
                 array[pg_temp.svc('Hospital EMR'), pg_temp.svc('Laboratory Management'), pg_temp.svc('Telehealth Suite')]),
    pg_temp.edit('8f 13', 'm1', pg_temp.lid('lead m1'), jsonb_build_object('categoryId', pg_temp.cat('Clinic'), 'notes', 'Same category')),
    pg_temp.edit('8f 14', 'm1', pg_temp.lid('lead m1'), jsonb_build_object('categoryId', pg_temp.cat('Maternity Home')))));
rollback to savepoint inactive_catalogue;
select pg_temp.expect('8f the duplicate check runs only when the name, phone or email changes: a lead an admin kept as a duplicate has its notes edited by its partner, but not its name and phone changed to another duplicate',
  'ok | ok | HP409 POTENTIAL_DUPLICATE',
  concat_ws(' | ',
    pg_temp.admin_lead('dup kept', 'padmin', pg_temp.body('St Mary''s Clinic', '+234 (0) 803-555 0101', null,
      jsonb_build_object('memberId', pg_temp.member_of(204))), '{}', 'Two branches of one clinic group'),
    pg_temp.edit('e dup notes', 'm2', pg_temp.lid('dup kept'), '{"notes": "Branch two"}'),
    pg_temp.edit('e dup name', 'm2', pg_temp.lid('dup kept'), '{"name": "Bright Star Clinic", "contactPhone": "0802 555 0102"}')));
savepoint changed_contact;
select pg_temp.expect('8f three leads of one name, with other phones (the first with an email)', 'ok ok ok',
  concat_ws(' ', pg_temp.lead('gate a', 'm2', pg_temp.body('Second Gate Clinic', '0809 555 0001', 'gate.desk@example.test')),
            pg_temp.lead('gate b', 'm2', pg_temp.body('Second Gate Clinic', '0809 555 0002')),
            pg_temp.lead('gate c', 'm2', pg_temp.body('Second Gate Clinic', '0809 555 0003'))));
select pg_temp.expect('8f the duplicate check runs on a change of the phone alone, and of the email alone',
  'HP409 POTENTIAL_DUPLICATE | HP409 POTENTIAL_DUPLICATE',
  concat_ws(' | ', pg_temp.edit('gate phone', 'm2', pg_temp.lid('gate b'), '{"contactPhone": "0809-555-0001"}'),
            pg_temp.edit('gate email', 'm2', pg_temp.lid('gate c'), '{"contactEmail": "GATE.DESK@example.test"}')));
rollback to savepoint changed_contact;
select pg_temp.expect('8f a change that runs the check never matches the lead itself (a new phone; the name and email still its own)',
  'ok 08035550111', pg_temp.edit('e own phone', 'm1', pg_temp.lid('lead m1'), '{"contactPhone": "0803 555 0111"}')
  || ' ' || pg_temp.q(format('select phone_digits from partner.leads where id = %L', pg_temp.lid('lead m1'))));
select pg_temp.expect('8g leads_list: M1 sees its own and its agents'' leads, A1 its own, F3 its own, QM its network''s; newest first, then by name',
  'true Ada Okafor, Ike Agent | true Ike Agent | true Dayo Bello | true QA Field Suite, QA Partner Suite | true',
  (select concat_ws(' | ',
     (select (pg_temp.call('list m1', 'm1', 'select partner.leads_list(null, 1, 200)') = 'ok'
              and (pg_temp.v('list m1')->>'total')::bigint = (select count(*) from partner.leads
                                                                where member_id in (pg_temp.member_of(201), pg_temp.member_of(202),
                                                                                    pg_temp.member_named('Uche Resting'))))::text
             || ' ' || (select string_agg(distinct item->>'memberName', ', ') from jsonb_array_elements(pg_temp.v('list m1')->'items') item)),
     (select (pg_temp.call('list a1', 'a1', 'select partner.leads_list(null, 1, 200)') = 'ok'
              and (pg_temp.v('list a1')->>'total')::bigint = (select count(*) from partner.leads where member_id = pg_temp.member_of(202)))::text
             || ' ' || (select string_agg(distinct item->>'memberName', ', ') from jsonb_array_elements(pg_temp.v('list a1')->'items') item)),
     (select (pg_temp.call('list f3', 'f3', 'select partner.leads_list(null, 1, 200)') = 'ok'
              and (pg_temp.v('list f3')->>'total')::bigint = (select count(*) from partner.leads where member_id = pg_temp.member_of(206)))::text
             || ' ' || (select string_agg(distinct item->>'memberName', ', ') from jsonb_array_elements(pg_temp.v('list f3')->'items') item)),
     (select (pg_temp.call('list qm', 'qm', 'select partner.leads_list(null, 1, 200)') = 'ok'
              and (pg_temp.v('list qm')->>'total')::bigint = (select count(*) from partner.leads
                                                                where member_id in (pg_temp.member_of(208), pg_temp.member_of(209))))::text
             || ' ' || (select string_agg(distinct item->>'memberName', ', ') from jsonb_array_elements(pg_temp.v('list qm')->'items') item)),
     ((select array_agg(item->>'id' order by ordinal) from jsonb_array_elements(pg_temp.v('list m1')->'items') with ordinality listed(item, ordinal))
      = (select array_agg(id::text order by registered_on desc, lower(name), id) from partner.leads
          where member_id in (pg_temp.member_of(201), pg_temp.member_of(202), pg_temp.member_named('Uche Resting'))))::text)));
select pg_temp.expect('8g LeadRow exactly; a master reads its agent''s contact fields (Q-D5); serviceIds sorted; not linked',
  'address categoryId categoryName city contactEmail contactPerson contactPhone createdAt id linkedToCustomer memberId memberName name notes onboardingStatus registeredOn rowVersion serviceIds state updatedAt | 0802 555 0103 Ike Agent Laboratory | true false',
  (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('list m1')->'items'->0) key)
  || ' | ' || (select concat_ws(' ', item->>'contactPhone', item->>'memberName', item->>'categoryName')
                 from jsonb_array_elements(pg_temp.v('list m1')->'items') item where item->>'name' = 'Harbour View Laboratory')
  || ' | ' || (select ((item->'serviceIds') = (select jsonb_agg(service_id order by service_id::text collate "C")
                                                 from partner.lead_services where lead_id = pg_temp.lid('lead m1')))::text
                      || ' ' || (item->>'linkedToCustomer')
                 from jsonb_array_elements(pg_temp.v('list m1')->'items') item where item->>'id' = pg_temp.lid('lead m1')::text));
-- A list call and what it found: the total and the names (byte order), or the refusal.
create function pg_temp.listed(label text, who text, filters jsonb, admin boolean default false,
  page integer default 1, page_size integer default 200) returns text language plpgsql as $$
declare
  answer text;
begin
  answer := pg_temp.go(label, pg_temp.s(who), format('select partner.%s(%L::jsonb, %s, %s)',
    case when admin then 'admin_leads_list' else 'leads_list' end, filters, coalesce(page::text, 'null'),
    coalesce(page_size::text, 'null')));
  if answer <> 'ok' then
    return answer;
  end if;
  return (pg_temp.v(label)->>'total') || coalesce(' ' || (select string_agg(item->>'name', ', ' order by item->>'name' collate "C")
                                                           from jsonb_array_elements(pg_temp.v(label)->'items') item), '');
end
$$;
select pg_temp.expect('8g filters: onboardingStatus, categoryId, serviceId, memberId (an agent; another network''s finds nothing), from and to, q on name, contact person and email',
  '1 St Mary''s Clinic | 1 Harbour View Laboratory | 2 Harbour View Laboratory, St Mary''s Clinic | 2 Bright Star Clinic, Harbour View Laboratory | 0 | '
  || '6 !!!, Bright Star Clinic, Harbour View Laboratory, QA Suite Lead One, St Mary''s Clinic, Today Suite Clinic | 0 | 0 | '
  || '1 Harbour View Laboratory | 1 St Mary''s Clinic | 1 St Mary''s Clinic',
  concat_ws(' | ',
    pg_temp.listed('8g 1', 'm1', jsonb_build_object('onboardingStatus', 'contacted')),
    pg_temp.listed('8g 2', 'm1', jsonb_build_object('categoryId', pg_temp.cat('Laboratory'))),
    pg_temp.listed('8g 3', 'm1', jsonb_build_object('serviceId', pg_temp.svc('Laboratory Management'))),
    pg_temp.listed('8g 4', 'm1', jsonb_build_object('memberId', pg_temp.member_of(202))),
    pg_temp.listed('8g 5', 'm1', jsonb_build_object('memberId', pg_temp.member_of(204))),
    pg_temp.listed('8g 6', 'm1', jsonb_build_object('from', pg_temp.today(), 'to', pg_temp.today())),
    pg_temp.listed('8g 7', 'm1', jsonb_build_object('from', pg_temp.today(1))),
    pg_temp.listed('8g 8', 'm1', jsonb_build_object('to', pg_temp.today(-1))),
    pg_temp.listed('8g 9', 'm1', jsonb_build_object('q', ' HARBOUR ')),
    pg_temp.listed('8g 10', 'm1', jsonb_build_object('q', 'clinic.desk')),
    pg_temp.listed('8g 11', 'm1', jsonb_build_object('q', 'ngozi'))));
select pg_temp.expect('8g paging: page 2 of size 2 is the third and fourth of the list, with the total',
  'true 6 2 2',
  (select (pg_temp.listed('8g page', 'm1', '{}', false, 2, 2) like '6 %'
           and (select array_agg(item->>'id' order by ordinal) from jsonb_array_elements(pg_temp.v('8g page')->'items') with ordinality listed(item, ordinal))
               = (select array_agg(item->>'id' order by ordinal) from jsonb_array_elements(pg_temp.v('list m1')->'items') with ordinality listed(item, ordinal)
                   where ordinal in (3, 4)))::text
          || ' ' || (pg_temp.v('8g page')->>'total') || ' ' || (pg_temp.v('8g page')->>'page') || ' ' || (pg_temp.v('8g page')->>'pageSize')));
select pg_temp.expect('8g refusals, the field named: an unknown key (status is not a lead filter), a bad status, a bad id, a bad day, a long q, filters that are no object, page 0, a page size of 201',
  'status onboardingStatus categoryId serviceId from q filters page pageSize',
  (select string_agg(substring(answer from '^HP400 VALIDATION_FAILED \{"field": "([A-Za-z]+)"\}$'), ' ' order by position)
     from unnest(array[
       pg_temp.listed('8g r', 'm1', '{"status": "new"}'),
       pg_temp.listed('8g r', 'm1', '{"onboardingStatus": "won"}'),
       pg_temp.listed('8g r', 'm1', '{"categoryId": "x"}'),
       pg_temp.listed('8g r', 'm1', '{"serviceId": 5}'),
       pg_temp.listed('8g r', 'm1', '{"from": "2026-13-01"}'),
       pg_temp.listed('8g r', 'm1', jsonb_build_object('q', repeat('q', 201))),
       pg_temp.listed('8g r', 'm1', '[]'),
       pg_temp.listed('8g r', 'm1', '{}', false, 0),
       pg_temp.listed('8g r', 'm1', '{}', false, 1, 201)]) with ordinality answers(answer, position)));
select pg_temp.expect('8h lead_get out of scope or unknown: 404 (M1 on M2''s lead, A1 on M1''s, F3 on A1''s, M1 on QA1''s, an unknown id, none)',
  repeat('HP404 LEAD_NOT_FOUND | ', 5) || 'HP404 LEAD_NOT_FOUND',
  concat_ws(' | ', pg_temp.call('8h', 'm1', format('select partner.lead_get(%L)', pg_temp.lid('same name'))),
            pg_temp.call('8h', 'a1', format('select partner.lead_get(%L)', pg_temp.lid('lead m1'))),
            pg_temp.call('8h', 'f3', format('select partner.lead_get(%L)', pg_temp.lid('lead a1'))),
            pg_temp.call('8h', 'm1', format('select partner.lead_get(%L)', pg_temp.lid('lead qm'))),
            pg_temp.call('8h', 'm1', format('select partner.lead_get(%L)', pg_temp.id(999))),
            pg_temp.call('8h', 'm1', 'select partner.lead_get(null)')));
select pg_temp.expect('8h lead_get: LeadRow with its status history, the caller''s commissions (none yet) and its activity, newest first',
  'ok activity address categoryId categoryName city commissions contactEmail contactPerson contactPhone createdAt id linkedToCustomer memberId memberName name notes onboardingStatus registeredOn rowVersion serviceIds state statusHistory updatedAt | null>new new>contacted | [] | true',
  pg_temp.call('get m1', 'm1', format('select partner.lead_get(%L)', pg_temp.lid('lead m1'))) || ' '
  || (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('get m1')) key)
  || ' | ' || (select string_agg(coalesce(item->>'fromStatus', 'null') || '>' || (item->>'toStatus'), ' ' order by ordinal)
                 from jsonb_array_elements(pg_temp.v('get m1')->'statusHistory') with ordinality listed(item, ordinal))
  || ' | ' || (pg_temp.v('get m1')->'commissions')::text
  || ' | ' || ((select array_agg(item->>'id' order by ordinal)
                  from jsonb_array_elements(pg_temp.v('get m1')->'activity') with ordinality listed(item, ordinal))
               = (select array_agg(id::text order by created_at desc, id desc) from partner.events
                   where entity_type = 'lead' and entity_id = pg_temp.lid('lead m1')))::text);
savepoint later_event;
select count(*) as recorded
  from (select pg_temp.as_actor(pg_temp.s('padmin'))) acting,
       lateral (values (partner.record_event('platform', pg_temp.id(2), null, pg_temp.member_of(202), 'team',
                          'transaction.recorded', 'transaction', pg_temp.id(990), jsonb_build_object('leadId', pg_temp.lid('lead a1')))),
                       (partner.record_event('platform', pg_temp.id(2), null, pg_temp.member_of(204), 'team',
                          'transaction.recorded', 'transaction', pg_temp.id(991), jsonb_build_object('leadId', pg_temp.lid('lead a1')))))
               recorded(id) \gset
select pg_temp.expect('8h activity also holds an event that names the lead in details.leadId (E4''s transaction.recorded), in the caller''s scope only; the admin''s holds both',
  'ok true false | ok true true',
  pg_temp.call('8h later', 'm1', format('select partner.lead_get(%L)', pg_temp.lid('lead a1')))
  || ' ' || exists (select 1 from jsonb_array_elements(pg_temp.v('8h later')->'activity') item
                     where item->>'entityId' = pg_temp.id(990)::text)::text
  || ' ' || exists (select 1 from jsonb_array_elements(pg_temp.v('8h later')->'activity') item
                     where item->>'entityId' = pg_temp.id(991)::text)::text
  || ' | ' || pg_temp.call('8h later admin', 'padmin', format('select partner.admin_lead_get(%L)', pg_temp.lid('lead a1')))
  || ' ' || exists (select 1 from jsonb_array_elements(pg_temp.v('8h later admin')->'activity') item
                     where item->>'entityId' = pg_temp.id(990)::text)::text
  || ' ' || exists (select 1 from jsonb_array_elements(pg_temp.v('8h later admin')->'activity') item
                     where item->>'entityId' = pg_temp.id(991)::text)::text);
rollback to savepoint later_event;
select pg_temp.rows() as rows_before \gset
select pg_temp.expect('8i replays: lead_create answers the first call''s id, lead_update the current row; nothing written',
  'ok true true | ok true true | ' || :'rows_before',
  pg_temp.lead('lead m1', 'm1', pg_temp.body('Another Body Entirely')) || ' ' || (pg_temp.v('lead m1')->>'replayed') || ' '
  || ((pg_temp.v('lead m1')->>'id') = pg_temp.q(format('select id from partner.leads where name = %L and member_id = %L', 'St Mary''s Clinic', pg_temp.member_of(201))))::text
  || ' | ' || pg_temp.edit('e1', 'm1', pg_temp.lid('lead m1'), '{"notes": "replayed"}') || ' ' || (pg_temp.v('e1')->>'replayed') || ' '
  || ((pg_temp.v('e1')->>'rowVersion')::bigint = pg_temp.version_of(pg_temp.lid('lead m1'))
      and pg_temp.v('e1')->>'notes' = 'Second visit booked')::text
  || ' | ' || pg_temp.rows());

-- 9. The admin lead functions.
select pg_temp.expect('9a an admin lead for F3 named like a Health ID facility (Ikeja Suite Clinic): identityNameMatch true in the answer',
  'ok true false id identityNameMatch replayed',
  pg_temp.admin_lead('lead ikeja', 'padmin', pg_temp.body('IKEJA-SUITE clinic', '0801 555 0200', null,
    jsonb_build_object('memberId', pg_temp.member_of(206))))
  || ' ' || (pg_temp.v('lead ikeja')->>'identityNameMatch') || ' ' || (pg_temp.v('lead ikeja')->>'replayed') || ' '
  || (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('lead ikeja')) key));
select pg_temp.expect('9a admin_leads_list: every lead but QA members'' unless includeQa; AdminLeadRow; identityNameMatch per row; the finance admin reads it',
  'true true | address categoryId categoryName city contactEmail contactPerson contactPhone createdAt facilityId id identityNameMatch linkedAt linkedToCustomer memberId memberName name notes onboardingStatus organizationApplicationId organizationId registeredOn rowVersion serviceIds state updatedAt | true false',
  ((pg_temp.listed('admin list', 'pfinance', '{}', true) like
      (select count(*) from partner.leads lead_row join partner.members member_row on member_row.id = lead_row.member_id
        where not member_row.is_qa) || ' %')
   and (pg_temp.listed('admin list qa', 'padmin', '{"includeQa": true}', true) like (select count(*) from partner.leads) || ' %'))::text
  || ' ' || (not exists (select 1 from jsonb_array_elements(pg_temp.v('admin list')->'items') item
                          where (item->>'memberId')::uuid in (pg_temp.member_of(208), pg_temp.member_of(209))))::text
  || ' | ' || (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('admin list')->'items'->0) key)
  || ' | ' || (select item->>'identityNameMatch' from jsonb_array_elements(pg_temp.v('admin list')->'items') item
                where item->>'name' = 'IKEJA-SUITE clinic')
  || ' ' || (select item->>'identityNameMatch' from jsonb_array_elements(pg_temp.v('admin list')->'items') item
                where item->>'id' = pg_temp.lid('lead m1')::text));
select pg_temp.expect('9a filters: memberId (the attributed member only; a QA member''s leads need includeQa), q; refusals: status is not a lead filter, includeQa not a boolean; the review admin and a partner: 403',
  '0 | 1 St Mary''s Clinic | 1 IKEJA-SUITE clinic | HP400 VALIDATION_FAILED {"field": "status"} | HP400 VALIDATION_FAILED {"field": "includeQa"} | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED',
  concat_ws(' | ',
    pg_temp.listed('9a 1', 'padmin', jsonb_build_object('memberId', pg_temp.member_of(208)), true),
    pg_temp.listed('9a 2', 'padmin', jsonb_build_object('memberId', pg_temp.member_of(208), 'includeQa', true), true),
    pg_temp.listed('9a 3', 'padmin', '{"q": "ikeja"}', true),
    pg_temp.listed('9a 4', 'padmin', '{"status": "new"}', true),
    pg_temp.listed('9a 5', 'padmin', '{"includeQa": "yes"}', true),
    pg_temp.listed('9a 6', 'review', '{}', true),
    pg_temp.listed('9a 7', 'm1', '{}', true)));
select pg_temp.expect('9b admin_lead_get: an unknown lead 404; a QA lead served; the review kept on a duplicate, its commissions (none yet) and every event of it',
  'HP404 LEAD_NOT_FOUND | ok QA Suite Lead One | ok activity address categoryId categoryName city commissions contactEmail contactPerson contactPhone createdAt duplicateReviews facilityId id identityNameMatch linkedAt linkedToCustomer memberId memberName name notes onboardingStatus organizationApplicationId organizationId registeredOn rowVersion serviceIds state statusHistory updatedAt | true Two branches of one clinic group | [] | lead.updated lead.duplicate-reviewed lead.created',
  concat_ws(' | ',
    pg_temp.call('9b', 'padmin', format('select partner.admin_lead_get(%L)', pg_temp.id(999))),
    pg_temp.call('9b qa', 'pfinance', format('select partner.admin_lead_get(%L)', pg_temp.lid('lead qm'))) || ' '
      || (pg_temp.v('9b qa')->>'name'),
    pg_temp.call('9b kept', 'padmin', format('select partner.admin_lead_get(%L)', pg_temp.lid('dup kept'))) || ' '
      || (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('9b kept')) key),
    (select ((item->>'matchedLeadId') = pg_temp.lid('lead m1')::text)::text || ' ' || (item->>'reason')
       from jsonb_array_elements(pg_temp.v('9b kept')->'duplicateReviews') item),
    (pg_temp.v('9b kept')->'commissions')::text,
    (select string_agg(item->>'action', ' ' order by ordinal)
       from jsonb_array_elements(pg_temp.v('9b kept')->'activity') with ordinality listed(item, ordinal))));
select pg_temp.expect('9c admin_lead_create refusals: no memberId, an unknown member, an inactive master or agent',
  'HP400 VALIDATION_FAILED {"field": "memberId"} | HP404 MEMBER_NOT_FOUND | HP422 MEMBER_INACTIVE | HP422 MEMBER_INACTIVE',
  concat_ws(' | ',
    pg_temp.admin_lead('9c 1', 'padmin', pg_temp.body('Twin Palms Clinic')),
    pg_temp.admin_lead('9c 2', 'padmin', pg_temp.body('Twin Palms Clinic', '', null, jsonb_build_object('memberId', pg_temp.id(999)))),
    pg_temp.admin_lead('9c 3', 'padmin', pg_temp.body('Twin Palms Clinic', '', null, jsonb_build_object('memberId', pg_temp.member_of(207)))),
    pg_temp.admin_lead('9c 4', 'padmin', pg_temp.body('Twin Palms Clinic', '', null,
      jsonb_build_object('memberId', pg_temp.member_named('Uche Resting'))))));
select pg_temp.expect('9c two leads of other networks, one matching by phone and one by email', 'ok ok',
  pg_temp.lead('twin a', 'f3', pg_temp.body('Twin Palms Clinic', '0801 555 0300')) || ' '
  || pg_temp.lead('twin b', 'm2', pg_temp.body('Twin-Palms Clinic', '0801 555 0301', 'twin@example.test')));
select pg_temp.rows() as rows_before \gset
select pg_temp.expect('9c a lead matching both: without a reason, or with one under 10 characters after trimming, 409 with the matched ids (admins only); a reason over 1000 characters, 400; nothing written',
  repeat('HP409 POTENTIAL_DUPLICATE ' || (select jsonb_build_object('matchedLeadIds', jsonb_agg(matched order by matched))::text
                                           from unnest(array[pg_temp.lid('twin a'), pg_temp.lid('twin b')]) matched) || ' | ', 3)
  || 'HP400 VALIDATION_FAILED {"field": "duplicateReviewReason"} | ' || :'rows_before',
  concat_ws(' | ',
    pg_temp.admin_lead('twin c', 'padmin', pg_temp.body('Twin Palms Clinic', '0801 555 0300', 'twin@example.test',
      jsonb_build_object('memberId', pg_temp.member_of(201)))),
    pg_temp.admin_lead('twin c', 'padmin', pg_temp.body('Twin Palms Clinic', '0801 555 0300', 'twin@example.test',
      jsonb_build_object('memberId', pg_temp.member_of(201))), '{}', 'Too short'),
    pg_temp.admin_lead('twin c', 'padmin', pg_temp.body('Twin Palms Clinic', '0801 555 0300', 'twin@example.test',
      jsonb_build_object('memberId', pg_temp.member_of(201))), '{}', '   Too short   '),
    pg_temp.admin_lead('twin c', 'padmin', pg_temp.body('Twin Palms Clinic', '0801 555 0300', 'twin@example.test',
      jsonb_build_object('memberId', pg_temp.member_of(201))), '{}', repeat('r', 1001)),
    pg_temp.rows()));
select pg_temp.expect('9c with a reason of 10 characters or more: created, one review per match with the trimmed reason and the admin, one lead.duplicate-reviewed event; the answer {id, identityNameMatch, replayed}',
  'ok false false | 2 Same owner | lead.created Ada Okafor, lead.duplicate-reviewed Ada Okafor {"reviewCount": 2} | 2 true',
  pg_temp.admin_lead('twin c', 'padmin', pg_temp.body('Twin Palms Clinic', '0801 555 0300', 'twin@example.test',
      jsonb_build_object('memberId', pg_temp.member_of(201))), '{}', ' Same owner ')
  || ' ' || (pg_temp.v('twin c')->>'identityNameMatch') || ' ' || (pg_temp.v('twin c')->>'replayed')
  || ' | ' || pg_temp.q(format('select count(*) || '' '' || min(reason) from partner.duplicate_reviews where lead_id = %L and reviewed_by_account_id = %L', pg_temp.lid('twin c'), pg_temp.id(2)))
  || ' | ' || pg_temp.q(format('select string_agg(event_row.action || '' '' || member_row.full_name || case when event_row.action = ''lead.created'' then '''' else '' '' || event_row.details::text end, '', '' order by event_row.created_at, event_row.id) from partner.events event_row join partner.members member_row on member_row.id = event_row.scope_member_id where event_row.entity_id = %L', pg_temp.lid('twin c')))
  || ' | ' || pg_temp.q(format('select (details->>''duplicateReviews'') || '' '' || (actor_type = ''platform'')::text from audit.events where correlation_id = %L', pg_temp.corr('twin c'))));
select pg_temp.expect('9c a reason with no match writes no review; the same lead on the QA side matches nothing there; made by the admin''s account',
  'ok 0 lead.created | ok | ' || pg_temp.id(2),
  pg_temp.admin_lead('lone', 'padmin', pg_temp.body('Lone Suite Clinic', '0801 555 0400', null,
      jsonb_build_object('memberId', pg_temp.member_of(201))), '{}', 'No match expected here')
  || ' ' || pg_temp.q(format('select count(*) from partner.duplicate_reviews where lead_id = %L', pg_temp.lid('lone')))
  || ' ' || pg_temp.q(format('select string_agg(action, '' '') from partner.events where entity_id = %L', pg_temp.lid('lone')))
  || ' | ' || pg_temp.admin_lead('twin qa', 'padmin', pg_temp.body('Twin Palms Clinic', '0801 555 0300', 'twin@example.test',
      jsonb_build_object('memberId', pg_temp.member_of(208))))
  || ' | ' || pg_temp.q(format('select created_by_account_id from partner.leads where id = %L', pg_temp.lid('twin c'))));
select pg_temp.member_of(202) as a1_member, pg_temp.member_of(204) as m2_member \gset
select facilities as a1_facilities_before from partner.member_totals(:'a1_member') \gset
select facilities as m2_facilities_before from partner.member_totals(:'m2_member') \gset
select pg_temp.expect('9d a reassignment of A1''s lead to M2: the answer, lead.reassigned scoped to M2 with no detail, member_totals moved',
  'ok Bola Adeyemi false | lead.reassigned Bola Adeyemi {} | ' || (:a1_facilities_before - 1) || ' ' || (:m2_facilities_before + 1),
  pg_temp.admin_edit('move', 'padmin', pg_temp.lid('lead m1 a1'), jsonb_build_object('memberId', pg_temp.member_of(204)))
  || ' ' || (pg_temp.v('move')->>'memberName') || ' ' || (pg_temp.v('move')->>'replayed')
  || ' | ' || pg_temp.q(format('select event_row.action || '' '' || member_row.full_name || '' '' || event_row.details::text from partner.events event_row join partner.members member_row on member_row.id = event_row.scope_member_id where event_row.entity_id = %L order by event_row.created_at desc, event_row.id desc limit 1', pg_temp.lid('lead m1 a1')))
  || ' | ' || pg_temp.q(format('select facilities from partner.member_totals(%L)', pg_temp.member_of(202)))
  || ' ' || pg_temp.q(format('select facilities from partner.member_totals(%L)', pg_temp.member_of(204))));
select pg_temp.expect('9d after the move: M1 and A1 get 404, and M1''s replays of its create and its edit of it answer 404; M2 reads it, with only the activity of its own network',
  'HP404 LEAD_NOT_FOUND | HP404 LEAD_NOT_FOUND | HP404 LEAD_NOT_FOUND | HP404 LEAD_NOT_FOUND | ok lead.reassigned',
  concat_ws(' | ',
    pg_temp.call('9d', 'm1', format('select partner.lead_get(%L)', pg_temp.lid('lead m1 a1'))),
    pg_temp.call('9d', 'a1', format('select partner.lead_get(%L)', pg_temp.lid('lead m1 a1'))),
    pg_temp.lead('lead m1 a1', 'm1', pg_temp.body('Bright Star Clinic')),
    pg_temp.edit('e2b', 'm1', pg_temp.lid('move'), '{"notes": "Visited with Ike"}'),
    pg_temp.call('9d m2', 'm2', format('select partner.lead_get(%L)', pg_temp.lid('move'))) || ' '
      || (select string_agg(item->>'action', ' ' order by ordinal)
            from jsonb_array_elements(pg_temp.v('9d m2')->'activity') with ordinality listed(item, ordinal))));
select pg_temp.expect('9d refusals: to a QA member, a QA lead to a real member, to an inactive master or agent, to an unknown member, a stale version, an unknown lead, no change, a reason over 1000',
  'HP422 QA_SIDE_MISMATCH | HP422 QA_SIDE_MISMATCH | HP422 MEMBER_INACTIVE | HP422 MEMBER_INACTIVE | HP404 MEMBER_NOT_FOUND | HP412 VERSION_CONFLICT | HP404 LEAD_NOT_FOUND | HP400 VALIDATION_FAILED {"field": "changes"} | HP400 VALIDATION_FAILED {"field": "duplicateReviewReason"}',
  concat_ws(' | ',
    pg_temp.admin_edit('9d 1', 'padmin', pg_temp.lid('lead a1'), jsonb_build_object('memberId', pg_temp.member_of(208))),
    pg_temp.admin_edit('9d 2', 'padmin', pg_temp.lid('lead qm'), jsonb_build_object('memberId', pg_temp.member_of(201))),
    pg_temp.admin_edit('9d 3', 'padmin', pg_temp.lid('lead a1'), jsonb_build_object('memberId', pg_temp.member_of(207))),
    pg_temp.admin_edit('9d 4', 'padmin', pg_temp.lid('lead a1'), jsonb_build_object('memberId', pg_temp.member_named('Uche Resting'))),
    pg_temp.admin_edit('9d 5', 'padmin', pg_temp.lid('lead a1'), jsonb_build_object('memberId', pg_temp.id(999))),
    pg_temp.admin_edit('9d 6', 'padmin', pg_temp.lid('lead a1'), '{"notes": "x"}', null, null, 1),
    pg_temp.admin_edit('9d 7', 'padmin', pg_temp.id(999), '{"notes": "x"}', null, null, 1),
    pg_temp.admin_edit('9d 8', 'padmin', pg_temp.lid('lead a1'), '{}'),
    pg_temp.admin_edit('9d 9', 'padmin', pg_temp.lid('lead a1'), '{"name": "Harbour View Lab"}', null, repeat('r', 1001))));
savepoint inactive_agent;
select pg_temp.expect('9d without a reassignment the member''s status is not checked: an inactive agent''s lead is annotated; its own member named again is no move',
  'ok | ok Agent away | none',
  pg_temp.update_member('a1 off', 'super', pg_temp.member_of(202), '{"status": "inactive"}')
  || ' | ' || pg_temp.admin_edit('9d inactive', 'padmin', pg_temp.lid('lead a1'),
                jsonb_build_object('notes', 'Agent away', 'memberId', pg_temp.member_of(202)))
  || ' ' || (pg_temp.v('9d inactive')->>'notes')
  || ' | ' || pg_temp.q(format('select coalesce(string_agg(action, '' ''), ''none'') from partner.events where entity_id = %L and action = ''lead.reassigned''', pg_temp.lid('lead a1'))));
rollback to savepoint inactive_agent;
select pg_temp.expect('9d a name change on the same side matching another lead: 409 with the match without a reason, kept with one (one review)',
  'HP409 POTENTIAL_DUPLICATE ' || jsonb_build_object('matchedLeadIds', jsonb_build_array(pg_temp.lid('dup kept')))::text
  || ' | ok 1 lead.duplicate-reviewed {"reviewCount": 1}',
  pg_temp.admin_edit('9d dup', 'padmin', pg_temp.lid('same phone'), '{"name": "St Mary''s Clinic"}')
  || ' | ' || pg_temp.admin_edit('9d dup ok', 'padmin', pg_temp.lid('same phone'), '{"name": "St Mary''s Clinic"}', null,
                                 'Owner confirmed two sites')
  || ' ' || pg_temp.q(format('select count(*) from partner.duplicate_reviews where lead_id = %L', pg_temp.lid('same phone')))
  || ' ' || pg_temp.q(format('select action || '' '' || details::text from partner.events where entity_id = %L order by created_at desc, id desc limit 1', pg_temp.lid('same phone'))));
savepoint review_moves;
select pg_temp.expect('9d an admin lead for A2, moved to F3 with a status and a note in the same PATCH', 'ok ok',
  pg_temp.admin_lead('move all', 'padmin', pg_temp.body('Third Gate Clinic', '0809 444 0001', null,
    jsonb_build_object('memberId', pg_temp.member_of(205))))
  || ' ' || pg_temp.admin_edit('move all edit', 'padmin', pg_temp.lid('move all'),
              jsonb_build_object('memberId', pg_temp.member_of(206), 'onboardingStatus', 'contacted', 'notes', 'Moved with its status')));
select pg_temp.expect('9d every event of that PATCH is scoped to the new member (none to the old network)',
  'lead.reassigned Dayo Bello | lead.status-changed Dayo Bello | lead.updated Dayo Bello',
  (select string_agg(event_row.action || ' ' || member_row.full_name, ' | ' order by event_row.action)
     from partner.events event_row join partner.members member_row on member_row.id = event_row.scope_member_id
    where event_row.correlation_id = pg_temp.corr('move all edit')));
select pg_temp.expect('9d two QA leads of one name with other phones', 'ok ok',
  pg_temp.lead('qa side a', 'qa1', pg_temp.body('Fourth Gate Clinic', '0809 666 0001'))
  || ' ' || pg_temp.lead('qa side b', 'qa1', pg_temp.body('Fourth Gate Clinic', '0809 666 0002')));
select pg_temp.expect('9d on the QA side, an update that matches another QA lead is a duplicate: the partner''s 409, and the admin''s with the match',
  'HP409 POTENTIAL_DUPLICATE | HP409 POTENTIAL_DUPLICATE ' || jsonb_build_object('matchedLeadIds', jsonb_build_array(pg_temp.lid('qa side a')))::text,
  pg_temp.edit('qa side edit', 'qa1', pg_temp.lid('qa side b'), '{"contactPhone": "0809 666 0001"}')
  || ' | ' || pg_temp.admin_edit('qa side admin', 'padmin', pg_temp.lid('qa side b'), '{"contactPhone": "0809 666 0001"}'));
select pg_temp.admin_edit('replaced by the admin', 'padmin', pg_temp.lid('lead a1'), '{}',
  array[pg_temp.svc('Hospital EMR')]) as replaced_by_admin \gset
select pg_temp.expect('9d once admin_lead_update has replaced a lead''s services, partner.lead_services_replace names no lead',
  'ok []', :'replaced_by_admin' || ' [' || coalesce(current_setting('partner.lead_services_replace', true), '') || ']');
rollback to savepoint review_moves;
select pg_temp.expect('9e admin_lead_link refusals in order: no organization, an unknown one, another organization''s or an unknown facility, a pending application, another organization''s or an unknown application, an application of another facility of the organization, a stale version, an unknown lead',
  'HP400 VALIDATION_FAILED {"field": "organizationId"} | HP404 ORGANIZATION_NOT_FOUND | HP422 LINK_MISMATCH {"field": "facilityId"} | HP422 LINK_MISMATCH {"field": "facilityId"} | HP422 APPLICATION_NOT_APPROVED | HP422 LINK_MISMATCH {"field": "applicationId"} | HP422 LINK_MISMATCH {"field": "applicationId"} | HP422 LINK_MISMATCH {"field": "applicationId"} | HP412 VERSION_CONFLICT | HP404 LEAD_NOT_FOUND',
  concat_ws(' | ',
    pg_temp.link_lead('9e 1', 'padmin', pg_temp.lid('lead f3'), null),
    pg_temp.link_lead('9e 2', 'padmin', pg_temp.lid('lead f3'), pg_temp.id(899)),
    pg_temp.link_lead('9e 3', 'padmin', pg_temp.lid('lead f3'), pg_temp.id(801), pg_temp.id(822)),
    pg_temp.link_lead('9e 4', 'padmin', pg_temp.lid('lead f3'), pg_temp.id(801), pg_temp.id(898)),
    pg_temp.link_lead('9e 5', 'padmin', pg_temp.lid('lead f3'), pg_temp.id(801), null, pg_temp.id(812)),
    pg_temp.link_lead('9e 6', 'padmin', pg_temp.lid('lead f3'), pg_temp.id(801), null, pg_temp.id(823)),
    pg_temp.link_lead('9e 7', 'padmin', pg_temp.lid('lead f3'), pg_temp.id(801), null, pg_temp.id(897)),
    pg_temp.link_lead('9e 8', 'padmin', pg_temp.lid('lead f3'), pg_temp.id(801), pg_temp.id(802), pg_temp.id(813)),
    pg_temp.link_lead('9e 9', 'padmin', pg_temp.lid('lead f3'), pg_temp.id(801), null, null, 99),
    pg_temp.link_lead('9e 10', 'padmin', pg_temp.id(999), pg_temp.id(801), null, null, 1)));
select pg_temp.version_of(pg_temp.lid('lead f3')) as f3_version \gset
select pg_temp.expect('9e F3''s lead linked to O1, its facility and its approved application: the five columns, version up by 1, AdminLeadRow',
  'ok ' || pg_temp.id(801) || ' ' || pg_temp.id(802) || ' ' || pg_temp.id(811) || ' true true ' || (:f3_version + 1) || ' false | ' || pg_temp.id(2),
  pg_temp.link_lead('link f3', 'padmin', pg_temp.lid('lead f3'), pg_temp.id(801), pg_temp.id(802), pg_temp.id(811))
  || ' ' || concat_ws(' ', pg_temp.v('link f3')->>'organizationId', pg_temp.v('link f3')->>'facilityId',
                      pg_temp.v('link f3')->>'organizationApplicationId', (pg_temp.v('link f3')->>'linkedAt' is not null)::text,
                      pg_temp.v('link f3')->>'linkedToCustomer', pg_temp.v('link f3')->>'rowVersion', pg_temp.v('link f3')->>'replayed')
  || ' | ' || pg_temp.q(format('select linked_by_account_id from partner.leads where id = %L', pg_temp.lid('lead f3'))));
select pg_temp.expect('9e its event (lead.linked, F3''s scope, no detail) and audit row (the ids); F3 sees the lead linked and no Health ID id',
  'lead.linked Dayo Bello {} platform | true | ok true false',
  (select concat_ws(' ', event_row.action, member_row.full_name, event_row.details::text, event_row.actor_kind)
     from partner.events event_row join partner.members member_row on member_row.id = event_row.scope_member_id
    where event_row.entity_id = pg_temp.lid('lead f3') and event_row.action = 'lead.linked')
  || ' | ' || (select (details = jsonb_build_object('partnerMemberId', pg_temp.member_of(206), 'leadId', pg_temp.lid('lead f3'),
                                                   'organizationId', pg_temp.id(801), 'facilityId', pg_temp.id(802),
                                                   'applicationId', pg_temp.id(811)))::text
                 from audit.events where correlation_id = pg_temp.corr('link f3'))
  || ' | ' || pg_temp.call('9e f3', 'f3', format('select partner.lead_get(%L)', pg_temp.lid('lead f3'))) || ' '
  || (pg_temp.v('9e f3')->>'linkedToCustomer') || ' ' || (pg_temp.v('9e f3') ? 'organizationId')::text);
select pg_temp.expect('9e the organization of another lead: 409; the sides (Q-R6): a real lead to the QA organization, a QA lead to a real one, a real lead to a QA facility of a real organization',
  'HP409 ORGANIZATION_ALREADY_ATTRIBUTED | HP422 QA_SIDE_MISMATCH | HP422 QA_SIDE_MISMATCH | HP422 QA_SIDE_MISMATCH',
  concat_ws(' | ',
    pg_temp.link_lead('9e 11', 'padmin', pg_temp.lid('lead a1'), pg_temp.id(801)),
    pg_temp.link_lead('9e 12', 'padmin', pg_temp.lid('lead a1'), pg_temp.id(831)),
    pg_temp.link_lead('9e 13', 'padmin', pg_temp.lid('lead qm'), pg_temp.id(821)),
    pg_temp.link_lead('9e 14', 'padmin', pg_temp.lid('lead a1'), pg_temp.id(841), pg_temp.id(842))));
select pg_temp.expect('9e admitted: a QA lead to the QA organization and its facility; a real lead to the real organization alone; a relink in place (another facility, no application)',
  'ok | ok | ok ' || pg_temp.id(801) || ' ' || pg_temp.id(803) || ' null ' || (:f3_version + 2),
  concat_ws(' | ',
    pg_temp.link_lead('link qm', 'padmin', pg_temp.lid('lead qm'), pg_temp.id(831), pg_temp.id(832)),
    pg_temp.link_lead('link a1', 'padmin', pg_temp.lid('lead a1'), pg_temp.id(841)),
    pg_temp.link_lead('relink f3', 'padmin', pg_temp.lid('lead f3'), pg_temp.id(801), pg_temp.id(803))
      || ' ' || concat_ws(' ', pg_temp.v('relink f3')->>'organizationId', pg_temp.v('relink f3')->>'facilityId',
                          coalesce(pg_temp.v('relink f3')->>'organizationApplicationId', 'null'),
                          pg_temp.v('relink f3')->>'rowVersion')));
savepoint sealed_organization;
insert into identity.organizations (id, name, slug, source_system) values
  (pg_temp.id(861), 'E3 Suite Sealed Group', 'e3-suite-sealed-group', 'hid');
insert into identity.facilities (id, organization_id, name, code, active, timezone, source_system, lifecycle_status)
values (pg_temp.id(862), pg_temp.id(861), 'Sealed Group Open Ward', 'E3-SUITE-862', true, 'Africa/Lagos', 'hid', 'verified');
insert into identity.sealed_qa_members (member_kind, member_id) values ('organization', pg_temp.id(861));
select pg_temp.expect('9e a QA lead and a facility that is not sealed, in a sealed organization: QA_SIDE_MISMATCH; the organization alone links',
  'HP422 QA_SIDE_MISMATCH | ok',
  concat_ws(' | ', pg_temp.link_lead('9e 15', 'padmin', pg_temp.lid('lead qm'), pg_temp.id(861), pg_temp.id(862)),
            pg_temp.link_lead('9e 16', 'padmin', pg_temp.lid('lead qm'), pg_temp.id(861))));
rollback to savepoint sealed_organization;
select pg_temp.expect('9f admin_lead_unlink: the five columns cleared, version up by 1, lead.unlinked with no detail, the audit row naming the organization; the organization free for another lead',
  'ok null null null null false ' || (:f3_version + 3) || ' | null | lead.unlinked {} | true | ok',
  pg_temp.unlink_lead('unlink f3', 'padmin', pg_temp.lid('lead f3'))
  || ' ' || concat_ws(' ', coalesce(pg_temp.v('unlink f3')->>'organizationId', 'null'), coalesce(pg_temp.v('unlink f3')->>'facilityId', 'null'),
                      coalesce(pg_temp.v('unlink f3')->>'organizationApplicationId', 'null'), coalesce(pg_temp.v('unlink f3')->>'linkedAt', 'null'),
                      pg_temp.v('unlink f3')->>'linkedToCustomer', pg_temp.v('unlink f3')->>'rowVersion')
  || ' | ' || pg_temp.q(format('select coalesce(linked_by_account_id::text, ''null'') from partner.leads where id = %L', pg_temp.lid('lead f3')))
  || ' | ' || pg_temp.q(format('select action || '' '' || details::text from partner.events where entity_id = %L order by created_at desc, id desc limit 1', pg_temp.lid('lead f3')))
  || ' | ' || pg_temp.q(format('select (details = %L::jsonb)::text from audit.events where correlation_id = %L',
       jsonb_build_object('partnerMemberId', pg_temp.member_of(206), 'leadId', pg_temp.lid('lead f3'), 'organizationId', pg_temp.id(801), 'changed', true),
       pg_temp.corr('unlink f3')))
  || ' | ' || pg_temp.link_lead('link m1', 'padmin', pg_temp.lid('lead m1'), pg_temp.id(801), pg_temp.id(802), pg_temp.id(811)));
select pg_temp.expect('9f a lead with no link: its row unchanged, no event, the command and its audit row recorded (changed false); a stale version; an unknown lead',
  'ok ' || (:f3_version + 3) || ' 1 | false | HP412 VERSION_CONFLICT | HP404 LEAD_NOT_FOUND',
  pg_temp.unlink_lead('unlink none', 'padmin', pg_temp.lid('lead f3'))
  || ' ' || (pg_temp.v('unlink none')->>'rowVersion')
  || ' ' || pg_temp.q(format('select count(*) from partner.events where entity_id = %L and action = ''lead.unlinked''', pg_temp.lid('lead f3')))
  || ' | ' || pg_temp.q(format('select details->>''changed'' from audit.events where correlation_id = %L', pg_temp.corr('unlink none')))
  || ' | ' || pg_temp.unlink_lead('9f 1', 'padmin', pg_temp.lid('lead f3'), 99)
  || ' | ' || pg_temp.unlink_lead('9f 2', 'padmin', pg_temp.id(999), 1));
select pg_temp.expect('9f no row version (no If-Match) on a lead write that takes one: 412 from lead_update, admin_lead_update, admin_lead_link and admin_lead_unlink',
  repeat('HP412 VERSION_CONFLICT | ', 3) || 'HP412 VERSION_CONFLICT',
  concat_ws(' | ',
    pg_temp.call('9f v1', 'm1', format('select partner.lead_update(%L, ''{"notes": "No version"}'', null, null, %L, %L)',
      pg_temp.lid('lead m1'), pg_temp.k('9f v1'), pg_temp.h('9f v1'))),
    pg_temp.call('9f v2', 'padmin', format('select partner.admin_lead_update(%L, ''{"notes": "No version"}'', null, null, null, %L, %L)',
      pg_temp.lid('lead m1'), pg_temp.k('9f v2'), pg_temp.h('9f v2'))),
    pg_temp.call('9f v3', 'padmin', format('select partner.admin_lead_link(%L, %L, null, null, null, %L, %L)',
      pg_temp.lid('lead f3'), pg_temp.id(851), pg_temp.k('9f v3'), pg_temp.h('9f v3'))),
    pg_temp.call('9f v4', 'padmin', format('select partner.admin_lead_unlink(%L, null, %L, %L)',
      pg_temp.lid('lead m1'), pg_temp.k('9f v4'), pg_temp.h('9f v4')))));
select pg_temp.expect('9g the codes: the finance admin reads but writes no lead; the review admin does nothing',
  'ok ok | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED',
  pg_temp.call('9g', 'pfinance', format('select partner.admin_lead_get(%L)', pg_temp.lid('lead m1'))) || ' '
  || pg_temp.call('9g', 'pfinance', 'select partner.admin_leads_list(null, 1, 20)')
  || ' | ' || concat_ws(' | ',
    pg_temp.admin_lead('9g 1', 'pfinance', pg_temp.body('Finance Suite Clinic', '', null, jsonb_build_object('memberId', pg_temp.member_of(201)))),
    pg_temp.admin_edit('9g 2', 'pfinance', pg_temp.lid('lead m1'), '{"notes": "x"}'),
    pg_temp.link_lead('9g 3', 'pfinance', pg_temp.lid('lead f3'), pg_temp.id(821)),
    pg_temp.unlink_lead('9g 4', 'pfinance', pg_temp.lid('lead m1')),
    pg_temp.call('9g', 'review', format('select partner.admin_lead_get(%L)', pg_temp.lid('lead m1'))),
    pg_temp.admin_lead('9g 5', 'review', pg_temp.body('Review Suite Clinic', '', null, jsonb_build_object('memberId', pg_temp.member_of(201))))));

-- 10. Idempotency: a replay writes nothing anywhere and answers replayed, with the first call's ids and the current
-- state; a key reused with another hash or for another command is 409; a malformed key or hash is 400.
select pg_temp.v('lead a1')->>'id' as first_lead_a1, pg_temp.v('twin c')->>'id' as first_twin_c,
       pg_temp.v('svc new')->>'id' as first_service, pg_temp.v('cat new')->>'id' as first_category \gset
select pg_temp.rows() as rows_before \gset
select pg_temp.expect('10a every E3 write replayed: lead_create, lead_update, admin_services_save (create, update), admin_categories_save (create, update), admin_lead_create, admin_lead_update, admin_lead_link, admin_lead_unlink',
  'ok true true | ok true true | ok true true | ok true true | ok true true | ok true true | ok true true | ok true true | ok true true | ok true true | ' || :'rows_before',
  concat_ws(' | ',
    pg_temp.lead('lead a1', 'a1', pg_temp.body('Another Body')) || ' ' || (pg_temp.v('lead a1')->>'replayed') || ' '
      || ((pg_temp.v('lead a1')->>'id') = :'first_lead_a1')::text,
    pg_temp.edit('e2', 'm1', pg_temp.lid('lead a1'), '{"city": "Elsewhere"}') || ' ' || (pg_temp.v('e2')->>'replayed') || ' '
      || ((pg_temp.v('e2')->>'rowVersion')::bigint = pg_temp.version_of(pg_temp.lid('lead a1')) and pg_temp.v('e2')->>'city' = 'Yaba')::text,
    pg_temp.save_service('svc new', 'padmin', null, '{"name": "Something Else"}') || ' ' || (pg_temp.v('svc new')->>'replayed') || ' '
      || ((pg_temp.v('svc new')->>'id') = :'first_service' and pg_temp.v('svc new')->>'name' = 'Telehealth Suite'
          and pg_temp.v('svc new')->>'rowVersion' = '6')::text,
    pg_temp.save_service('svc rename', 'padmin', :'first_service'::uuid, '{"name": "Something Else"}', 1) || ' '
      || (pg_temp.v('svc rename')->>'replayed') || ' ' || (pg_temp.v('svc rename')->>'status' = 'inactive')::text,
    pg_temp.save_category('cat new', 'padmin', null, '{"name": "Something Else"}') || ' ' || (pg_temp.v('cat new')->>'replayed') || ' '
      || ((pg_temp.v('cat new')->>'id') = :'first_category' and pg_temp.v('cat new')->>'rowVersion' = '3')::text,
    pg_temp.save_category('cat case', 'padmin', :'first_category'::uuid, '{"name": "Something Else"}', 1) || ' '
      || (pg_temp.v('cat case')->>'replayed') || ' ' || (pg_temp.v('cat case')->>'name' = 'Maternity Home')::text,
    pg_temp.admin_lead('twin c', 'padmin', pg_temp.body('Another Body', '', null, jsonb_build_object('memberId', pg_temp.member_of(201))))
      || ' ' || (pg_temp.v('twin c')->>'replayed') || ' ' || ((pg_temp.v('twin c')->>'id') = :'first_twin_c'
                                                             and pg_temp.v('twin c') ? 'identityNameMatch')::text,
    pg_temp.admin_edit('9d dup ok', 'padmin', pg_temp.lid('same phone'), '{"notes": "Another"}') || ' '
      || (pg_temp.v('9d dup ok')->>'replayed') || ' ' || (pg_temp.v('9d dup ok')->>'name' = 'St Mary''s Clinic')::text,
    pg_temp.link_lead('link f3', 'padmin', pg_temp.lid('lead f3'), pg_temp.id(821)) || ' ' || (pg_temp.v('link f3')->>'replayed') || ' '
      || (pg_temp.v('link f3')->>'organizationId' is null)::text,
    pg_temp.unlink_lead('unlink f3', 'padmin', pg_temp.lid('lead f3')) || ' ' || (pg_temp.v('unlink f3')->>'replayed') || ' '
      || (pg_temp.v('unlink f3')->>'id' = pg_temp.lid('lead f3')::text)::text,
    pg_temp.rows()));
select pg_temp.expect('10a each lead replay is built as its first answer: the partner''s LeadRow (no Health ID id, on a linked lead), the admin''s AdminLeadRow; admin_lead_create''s identityNameMatch is the lead''s',
  'true | true | true | true | ok true true',
  concat_ws(' | ',
    (pg_temp.v('e2') = partner.lead_json(pg_temp.lid('lead a1'), false) || '{"replayed": true}'::jsonb
     and pg_temp.q(format('select organization_id from partner.leads where id = %L', pg_temp.lid('lead a1'))) is not null)::text,
    (pg_temp.v('9d dup ok') = partner.lead_json(pg_temp.lid('same phone'), true) || '{"replayed": true}'::jsonb)::text,
    (pg_temp.v('link f3') = partner.lead_json(pg_temp.lid('lead f3'), true) || '{"replayed": true}'::jsonb)::text,
    (pg_temp.v('unlink f3') = partner.lead_json(pg_temp.lid('lead f3'), true) || '{"replayed": true}'::jsonb)::text,
    pg_temp.admin_lead('lead ikeja', 'padmin', pg_temp.body('Another Body', '', null,
      jsonb_build_object('memberId', pg_temp.member_of(201))))
    || ' ' || (pg_temp.v('lead ikeja')->>'replayed') || ' ' || (pg_temp.v('lead ikeja')->>'identityNameMatch')));
create function pg_temp.reuse(label text, who text, statement text, hash_label text) returns text language sql as $$
  select pg_temp.go(label || ' reuse', pg_temp.s(who),
    replace(replace(statement, '<key>', quote_literal(pg_temp.k(label))), '<hash>', quote_literal(pg_temp.h(hash_label))))
$$;
select pg_temp.expect('10b a key reused with another hash: 409 on every E3 write; nothing written',
  repeat('HP409 IDEMPOTENCY_KEY_REUSED | ', 10) || :'rows_before',
  concat_ws(' | ',
    pg_temp.reuse('lead a1', 'a1', format('select partner.lead_create(%L::jsonb, ''{}''::uuid[], <key>, <hash>)',
      pg_temp.body('Reuse Suite Clinic')), 'other'),
    pg_temp.reuse('e2', 'm1', format('select partner.lead_update(%L, ''{"notes": "reuse"}'', null, %s, <key>, <hash>)',
      pg_temp.lid('lead a1'), pg_temp.version_of(pg_temp.lid('lead a1'))), 'other'),
    pg_temp.reuse('svc new', 'padmin', 'select partner.admin_services_save(null, ''{"name": "Reuse Suite"}'', null, <key>, <hash>)', 'other'),
    pg_temp.reuse('svc rename', 'padmin', format('select partner.admin_services_save(%L, ''{"description": "Reuse"}'', 6, <key>, <hash>)',
      :'first_service'), 'other'),
    pg_temp.reuse('cat new', 'padmin', 'select partner.admin_categories_save(null, ''{"name": "Reuse Suite"}'', null, <key>, <hash>)', 'other'),
    pg_temp.reuse('cat case', 'padmin', format('select partner.admin_categories_save(%L, ''{"name": "Reuse Suite"}'', 3, <key>, <hash>)',
      :'first_category'), 'other'),
    pg_temp.reuse('twin c', 'padmin', format('select partner.admin_lead_create(%L::jsonb, ''{}''::uuid[], null, <key>, <hash>)',
      pg_temp.body('Reuse Suite Clinic', '', null, jsonb_build_object('memberId', pg_temp.member_of(201)))), 'other'),
    pg_temp.reuse('9d dup ok', 'padmin', format('select partner.admin_lead_update(%L, ''{"notes": "reuse"}'', null, null, %s, <key>, <hash>)',
      pg_temp.lid('same phone'), pg_temp.version_of(pg_temp.lid('same phone'))), 'other'),
    pg_temp.reuse('link f3', 'padmin', format('select partner.admin_lead_link(%L, %L, null, null, %s, <key>, <hash>)',
      pg_temp.lid('lead f3'), pg_temp.id(821), pg_temp.version_of(pg_temp.lid('lead f3'))), 'other'),
    pg_temp.reuse('unlink f3', 'padmin', format('select partner.admin_lead_unlink(%L, %s, <key>, <hash>)',
      pg_temp.lid('lead m1'), pg_temp.version_of(pg_temp.lid('lead m1'))), 'other'),
    pg_temp.rows()));
select pg_temp.expect('10b a key reused, with its hash, for another command (create and update of one function among them): 409; a malformed key or hash: 400',
  repeat('HP409 IDEMPOTENCY_KEY_REUSED | ', 4) || 'HP400 IDEMPOTENCY_KEY_REQUIRED | HP400 IDEMPOTENCY_KEY_REQUIRED | ' || :'rows_before',
  concat_ws(' | ',
    pg_temp.reuse('lead a1', 'a1', format('select partner.lead_update(%L, ''{"notes": "reuse"}'', null, %s, <key>, <hash>)',
      pg_temp.lid('lead a1'), pg_temp.version_of(pg_temp.lid('lead a1'))), 'lead a1'),
    pg_temp.reuse('svc new', 'padmin', format('select partner.admin_services_save(%L, ''{"description": "Reuse"}'', 6, <key>, <hash>)',
      :'first_service'), 'svc new'),
    pg_temp.reuse('cat new', 'padmin', 'select partner.admin_services_save(null, ''{"name": "Reuse Suite"}'', null, <key>, <hash>)', 'cat new'),
    pg_temp.reuse('link f3', 'padmin', format('select partner.admin_lead_unlink(%L, %s, <key>, <hash>)',
      pg_temp.lid('lead f3'), pg_temp.version_of(pg_temp.lid('lead f3'))), 'link f3'),
    pg_temp.call('10b', 'm1', format('select partner.lead_create(%L::jsonb, ''{}''::uuid[], ''short'', %L)',
      pg_temp.body('Reuse Suite Clinic'), pg_temp.h('10b'))),
    pg_temp.call('10b', 'padmin', format('select partner.admin_lead_unlink(%L, %s, %L, ''not-a-hash'')',
      pg_temp.lid('lead m1'), pg_temp.version_of(pg_temp.lid('lead m1')), pg_temp.k('10b'))),
    pg_temp.rows()));

-- A replay whose resource no longer exists (only after E3's undo, which keeps partner.commands) answers that
-- resource's 404, partner and admin alike: commands made here name a resource id that is no row.
savepoint gone;
insert into partner.commands (account_id, idempotency_key, request_sha256, command, resource_id)
select item.account, pg_temp.k('10c ' || item.command), pg_temp.h('10c ' || item.command), item.command, pg_temp.id(996)
  from (values (pg_temp.id(2), 'admin.partner.lead.create'), (pg_temp.id(2), 'admin.partner.lead.update'),
               (pg_temp.id(2), 'admin.partner.lead.link'), (pg_temp.id(2), 'admin.partner.lead.unlink'),
               (pg_temp.id(2), 'admin.partner.service.create'), (pg_temp.id(2), 'admin.partner.service.update'),
               (pg_temp.id(2), 'admin.partner.category.create'), (pg_temp.id(2), 'admin.partner.category.update'),
               (pg_temp.id(201), 'partner.lead.create'), (pg_temp.id(201), 'partner.lead.update')) item(account, command);
select pg_temp.rows() as rows_gone \gset
create function pg_temp.gone(who text, command text, statement text) returns text language sql as $$
  select pg_temp.call('10c ' || command, who, replace(replace(statement, '<key>', quote_literal(pg_temp.k('10c ' || command))),
                                                     '<hash>', quote_literal(pg_temp.h('10c ' || command))))
$$;
select pg_temp.expect('10c a replay whose resource no longer exists: 404 for the lead, the service or the category (every admin write and the partner lead writes); nothing written',
  repeat('HP404 LEAD_NOT_FOUND | ', 4) || repeat('HP404 SERVICE_NOT_FOUND | ', 2) || repeat('HP404 CATEGORY_NOT_FOUND | ', 2)
  || repeat('HP404 LEAD_NOT_FOUND | ', 2) || :'rows_gone',
  concat_ws(' | ',
    pg_temp.gone('padmin', 'admin.partner.lead.create', format('select partner.admin_lead_create(%L::jsonb, ''{}''::uuid[], null, <key>, <hash>)',
      pg_temp.body('Gone Suite Clinic', '', null, jsonb_build_object('memberId', pg_temp.member_of(201))))),
    pg_temp.gone('padmin', 'admin.partner.lead.update', format('select partner.admin_lead_update(%L, ''{"notes": "Gone"}'', null, null, 1, <key>, <hash>)',
      pg_temp.id(996))),
    pg_temp.gone('padmin', 'admin.partner.lead.link', format('select partner.admin_lead_link(%L, %L, null, null, 1, <key>, <hash>)',
      pg_temp.id(996), pg_temp.id(851))),
    pg_temp.gone('padmin', 'admin.partner.lead.unlink', format('select partner.admin_lead_unlink(%L, 1, <key>, <hash>)', pg_temp.id(996))),
    pg_temp.gone('padmin', 'admin.partner.service.create', 'select partner.admin_services_save(null, ''{"name": "Gone Suite"}'', null, <key>, <hash>)'),
    pg_temp.gone('padmin', 'admin.partner.service.update', format('select partner.admin_services_save(%L, ''{"name": "Gone Suite"}'', 1, <key>, <hash>)',
      pg_temp.id(996))),
    pg_temp.gone('padmin', 'admin.partner.category.create', 'select partner.admin_categories_save(null, ''{"name": "Gone Suite"}'', null, <key>, <hash>)'),
    pg_temp.gone('padmin', 'admin.partner.category.update', format('select partner.admin_categories_save(%L, ''{"name": "Gone Suite"}'', 1, <key>, <hash>)',
      pg_temp.id(996))),
    pg_temp.gone('m1', 'partner.lead.create', format('select partner.lead_create(%L::jsonb, ''{}''::uuid[], <key>, <hash>)',
      pg_temp.body('Gone Suite Clinic'))),
    pg_temp.gone('m1', 'partner.lead.update', format('select partner.lead_update(%L, ''{"notes": "Gone"}'', null, 1, <key>, <hash>)',
      pg_temp.id(996))),
    pg_temp.rows()));
rollback to savepoint gone;

-- 11. Audit rows and events.
select pg_temp.expect('11a partner.lead.* rows: the system actor with the partner''s account and partnerMemberId, nothing else of a staff actor',
  'true 0',
  (select (count(*) > 0)::text from audit.events where correlation_id like 'e3-suite-%' and action like 'partner.lead.%')
  || ' ' || (select count(*) from audit.events
              where correlation_id like 'e3-suite-%' and action like 'partner.lead.%'
                and not (actor_type = 'system' and actor_subject is null and actor_account_id is not null
                         and facility_id is null and actor_membership_id is null and organization_id is null
                         and patient_id is null and source_system = 'identity-api' and provenance = 'application'
                         and purpose_of_use = 'healthcare-operations' and details ? 'partnerMemberId'
                         and (details->>'partnerMemberId')::uuid = (select id from partner.members where account_id = actor_account_id))));
select pg_temp.expect('11a admin.partner.* rows of E3: the platform actor with its subject and account, healthcare-operations', 'true 0',
  (select (count(*) > 0)::text from audit.events
    where correlation_id like 'e3-suite-%' and action ~ '^admin\.partner\.(service|category|lead)\.')
  || ' ' || (select count(*) from audit.events audit_row
              where audit_row.correlation_id like 'e3-suite-%' and audit_row.action ~ '^admin\.partner\.(service|category|lead)\.'
                and not (audit_row.actor_type = 'platform' and audit_row.purpose_of_use = 'healthcare-operations'
                         and audit_row.actor_account_id = (select id from auth.accounts where subject = audit_row.actor_subject))));
select pg_temp.expect('11a one audit row per E3 command, none for a read or a replay',
  'true | 0 0 0 0 0',
  ((select count(*) from partner.commands
     where command ~ '^(partner\.lead\.|admin\.partner\.(service|category|lead)\.)')
   = (select count(*) from audit.events
       where correlation_id like 'e3-suite-%' and outcome = 'success'
         and action ~ '^(partner\.lead\.|admin\.partner\.(service|category|lead)\.)'))::text
  || ' | ' || concat_ws(' ', (select count(*) from audit.events where correlation_id = pg_temp.corr('list m1')),
                       (select count(*) from audit.events where correlation_id = pg_temp.corr('get m1')),
                       (select count(*) from audit.events where correlation_id = pg_temp.corr('admin list')),
                       (select count(*) from audit.events where correlation_id = pg_temp.corr('services m1')),
                       (select count(*) from audit.events where correlation_id = pg_temp.corr('lead a1'))));
select pg_temp.expect('11b no audit row or event holds a lead''s name, contact, address, notes or a review''s reason', '0',
  (select count(*)::text from (select details::text as body from audit.events where correlation_id like 'e3-suite-%'
                               union all select details::text from partner.events) written,
          -- Every needle holds a character that is not a hex digit or a hyphen, so no uuid in a body can hold it.
          unnest(array['St Mary', 'Ngozi', 'clinic.desk', 'Suite Crescent', 'suite fair', 'Second visit', 'Bright Star',
                       'Harbour', 'Palm Grove', 'Two branches', 'Same owner', 'Owner confirmed', 'Twin', 'twin@',
                       'IKEJA', 'Ikeja', 'Agent away', '+234', '803-555', '0802 555', 'Branch two', 'Lone Suite',
                       'Ogun', 'Yaba', 'Gold Coast', 'Quiet Suite']) needle
    where strpos(written.body, needle) > 0));
select pg_temp.expect('11b E3''s events: details flat, the lead events'' keys only ids of the lead''s own member and category, statuses, flags and counts; catalogue events created and status',
  '0 0 0',
  (select count(*) from partner.events
    where (action like 'lead.%' or action in ('service.saved', 'category.saved'))
      and exists (select 1 from jsonb_each(details) entry where jsonb_typeof(entry.value) in ('object', 'array')))
  || ' ' || (select count(*) from partner.events
              where action like 'lead.%'
                and (exists (select 1 from jsonb_object_keys(details) key
                              where key not in ('memberId', 'categoryId', 'onboardingStatus', 'servicesChanged', 'fromStatus',
                                                'toStatus', 'reviewCount'))
                     or (details ? 'memberId' and (details->>'memberId')::uuid <> scope_member_id)
                     or scope_kind <> 'team' or scope_member_id is null))
  || ' ' || (select count(*) from partner.events
              where action in ('service.saved', 'category.saved')
                and (exists (select 1 from jsonb_object_keys(details) key where key not in ('created', 'status'))
                     or scope_member_id is not null)));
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
select pg_temp.rows() as rows_before \gset
select pg_temp.expect('11c a write without a correlation id is refused, so an event and its audit row always share one; nothing written',
  'HP403 PARTNER_NOT_ALLOWED | HP403 PARTNER_NOT_ALLOWED | HP403 PARTNER_NOT_ALLOWED | ' || :'rows_before',
  concat_ws(' | ',
    pg_temp.without_correlation(pg_temp.s('m1'), format('select partner.lead_create(%L::jsonb, ''{}''::uuid[], %L, %L)',
      pg_temp.body('Uncorrelated Suite Clinic'), pg_temp.k('11c create'), pg_temp.h('11c create'))),
    pg_temp.without_correlation(pg_temp.s('padmin'), format('select partner.admin_lead_link(%L, %L, null, null, %s, %L, %L)',
      pg_temp.lid('lead f3'), pg_temp.id(821), pg_temp.version_of(pg_temp.lid('lead f3')), pg_temp.k('11c link'), pg_temp.h('11c link'))),
    pg_temp.without_correlation(pg_temp.s('padmin'), format('select partner.admin_categories_save(null, ''{"name": "Uncorrelated"}'', null, %L, %L)',
      pg_temp.k('11c category'), pg_temp.h('11c category'))),
    pg_temp.rows()));

-- 12. The helpers, member_totals as replaced, the leads lock and the lock clauses.
savepoint helpers;
insert into partner.leads (id, name, category_id, member_id, registered_on, contact_phone, contact_email) values
  (pg_temp.id(701), 'Helper Suite Clinic', pg_temp.cat('Clinic'), pg_temp.member_of(201), current_date, '0801 555 0500', 'helper@example.test'),
  (pg_temp.id(702), 'Helper Suite Clinic', pg_temp.cat('Clinic'), pg_temp.member_of(208), current_date, '0801 555 0500', 'helper@example.test');
create function pg_temp.matches(name text, phone text, email text, except_lead uuid, qa_side boolean) returns text language sql as $$
  select coalesce(string_agg(right(matched::text, 3), ' ' order by matched), 'none')
    from partner.duplicate_matches(name, phone, email, except_lead, qa_side) matched
$$;
select pg_temp.expect('12a duplicate_matches: by name key and phone digits, on the side asked only, never the lead excepted, never without a phone or email, never an empty key, never another name or another phone and email',
  '701 | 702 | none | none | 701 | none | none | none',
  concat_ws(' | ', pg_temp.matches('helper suite clinic!', '0801-555-0500', null, null, false),
            pg_temp.matches('helper suite clinic!', '0801-555-0500', null, null, true),
            pg_temp.matches('Helper Suite Clinic', '0801 555 0500', 'helper@example.test', pg_temp.id(701), false),
            pg_temp.matches('Helper Suite Clinic', '', null, null, false),
            pg_temp.matches('Helper Suite Clinic', null, ' HELPER@example.test ', null, false),
            pg_temp.matches('***', '0801 555 0500', null, null, false),
            pg_temp.matches('Other Suite Clinic', '0801 555 0500', 'helper@example.test', null, false),
            pg_temp.matches('Helper Suite Clinic', '0801 555 0599', 'other@example.test', null, false)));
rollback to savepoint helpers;
select pg_temp.expect('12b identity_name_match: a facility''s name in any case and punctuation, a sealed QA facility''s too (every facility); not a longer name, an empty key or none',
  'true true false false false', concat_ws(' ', partner.identity_name_match('IKEJA SUITE CLINIC')::text,
    partner.identity_name_match('qa suite clinic')::text,
    partner.identity_name_match('Ikeja Suite Clinics')::text, partner.identity_name_match('***')::text,
    partner.identity_name_match(null)::text));
select pg_temp.expect('12c a lead of M1 onboarded', 'ok onboarded',
  pg_temp.admin_edit('onboard', 'padmin', pg_temp.lid('lead m1'), '{"onboardingStatus": "onboarded"}')
  || ' ' || (pg_temp.v('onboard')->>'onboardingStatus'));
select pg_temp.expect('12c member_totals: the ledger figures 0, facilities each member''s leads, onboarded those onboarded (M1 has more leads than onboarded ones)',
  'true true',
  (select bool_and(totals.earned_kobo = 0 and totals.paid_kobo = 0 and totals.outstanding_kobo = 0
                   and totals.facilities = (select count(*) from partner.leads where member_id = member_row.id)
                   and totals.onboarded = (select count(*) from partner.leads where member_id = member_row.id
                                                                               and onboarding_status = 'onboarded'))::text
     from partner.members member_row cross join lateral partner.member_totals(member_row.id) totals)
  || ' ' || (select (facilities > onboarded and onboarded = 1)::text from partner.member_totals(pg_temp.member_of(201))));
select pg_temp.expect('12c E2''s member functions show the counts: team_performance, member_get, members_list, admin_member_get',
  'ok true | ok true | ok true | ok true',
  concat_ws(' | ',
    pg_temp.call('12c team', 'm1', 'select partner.team_performance()') || ' '
      || (select bool_and((item->>'facilities')::integer = totals.facilities and (item->>'onboarded')::integer = totals.onboarded)::text
            from jsonb_array_elements(pg_temp.v('12c team')->'items') item
            cross join lateral partner.member_totals((item->>'memberId')::uuid) totals),
    pg_temp.call('12c get', 'm1', format('select partner.member_get(%L)', pg_temp.member_of(201))) || ' '
      || ((pg_temp.v('12c get')->>'facilities')::integer = (select facilities from partner.member_totals(pg_temp.member_of(201))))::text,
    pg_temp.call('12c list', 'm1', 'select partner.members_list(null, 1, 20)') || ' '
      || (select bool_and((item->>'onboarded')::integer = totals.onboarded)::text
            from jsonb_array_elements(pg_temp.v('12c list')->'items') item
            cross join lateral partner.member_totals((item->>'id')::uuid) totals),
    pg_temp.call('12c admin', 'padmin', format('select partner.admin_member_get(%L)', pg_temp.member_of(204))) || ' '
      || ((pg_temp.v('12c admin')->>'facilities')::integer = (select facilities from partner.member_totals(pg_temp.member_of(204))))::text));
select pg_temp.expect('12d lead_commissions: none yet (the stand-in), for one member or all', '[] []',
  partner.lead_commissions(pg_temp.lid('lead m1'), pg_temp.member_of(201))::text || ' '
  || partner.lead_commissions(pg_temp.lid('lead m1'), null)::text);
savepoint echo_commissions;
create or replace function partner.lead_commissions(lead uuid, member uuid) returns jsonb language sql stable
security definer set search_path = pg_catalog, pg_temp as $fn$ select jsonb_build_array($2) $fn$;
select pg_temp.expect('12d lead_get asks lead_commissions for the caller''s own (a master reading its agent''s lead: the master''s), admin_lead_get for every member''s (null)',
  'ok ' || jsonb_build_array(pg_temp.member_of(201))::text || ' | ok [null]',
  pg_temp.call('12d get', 'm1', format('select partner.lead_get(%L)', pg_temp.lid('lead a1')))
  || ' ' || (pg_temp.v('12d get')->'commissions')::text
  || ' | ' || pg_temp.call('12d admin get', 'padmin', format('select partner.admin_lead_get(%L)', pg_temp.lid('lead a1')))
  || ' ' || (pg_temp.v('12d admin get')->'commissions')::text);
rollback to savepoint echo_commissions;
select pg_temp.expect('12f the lead writes lock the lead for no key update and never for update (an E4 transaction''s key share check would wait behind it); the catalogue saves lock their row the same way',
  '4 4 0 | 2 0',
  (select count(*) || ' ' || count(*) filter (where prosrc ~* 'for no key update of lead_row') || ' '
          || count(*) filter (where prosrc ~* '\mfor update\M')
     from pg_proc where pronamespace = 'partner'::regnamespace
      and proname in ('lead_update', 'admin_lead_update', 'admin_lead_link', 'admin_lead_unlink'))
  || ' | ' || (select count(*) filter (where prosrc ~* 'for no key update of (service|category)_row') || ' '
                      || count(*) filter (where prosrc ~* '\mfor update\M')
                 from pg_proc where pronamespace = 'partner'::regnamespace
                  and proname in ('admin_services_save', 'admin_categories_save')));
select pg_temp.expect('12f the leads lock comes before the duplicate check in the four saves, and in link and unlink; the services save takes the ledger lock; the categories save neither',
  'admin_lead_create admin_lead_update lead_create lead_update | admin_lead_link admin_lead_unlink | admin_services_save | admin_categories_save',
  (select string_agg(proname, ' ' order by proname) from pg_proc
    where pronamespace = 'partner'::regnamespace and proname in ('lead_create', 'lead_update', 'admin_lead_create', 'admin_lead_update')
      and strpos(prosrc, 'hid-partner-leads') > 0 and strpos(prosrc, 'hid-partner-leads') < strpos(prosrc, 'duplicate_matches'))
  || ' | ' || (select string_agg(proname, ' ' order by proname) from pg_proc
                where pronamespace = 'partner'::regnamespace and proname in ('admin_lead_link', 'admin_lead_unlink')
                  and strpos(prosrc, 'hid-partner-leads') > 0
                  and strpos(prosrc, 'hid-partner-leads') < strpos(prosrc, 'for no key update'))
  || ' | ' || (select string_agg(proname, ' ' order by proname) from pg_proc
                where pronamespace = 'partner'::regnamespace and proname like 'admin_%_save'
                  and strpos(prosrc, 'hid-partner-ledger') > 0 and strpos(prosrc, 'hid-partner-leads') = 0)
  || ' | ' || (select string_agg(proname, ' ' order by proname) from pg_proc
                where pronamespace = 'partner'::regnamespace and proname like 'admin_%_save'
                  and strpos(prosrc, 'hid-partner-ledger') = 0 and strpos(prosrc, 'hid-partner-leads') = 0));
select pg_temp.expect('12f the services save takes the ledger lock before it locks the service, checks the name, writes it or validates the rates',
  'true',
  (select (strpos(prosrc, 'hid-partner-ledger') > 0
           and strpos(prosrc, 'hid-partner-ledger') < strpos(prosrc, 'for no key update')
           and strpos(prosrc, 'hid-partner-ledger') < strpos(prosrc, 'other_row')
           and strpos(prosrc, 'hid-partner-ledger') < strpos(prosrc, 'insert into partner.services')
           and strpos(prosrc, 'hid-partner-ledger') < strpos(prosrc, 'update partner.services')
           and strpos(prosrc, 'hid-partner-ledger') < strpos(prosrc, 'partner.validate_rates()'))::text
     from pg_proc where oid = 'partner.admin_services_save(uuid,jsonb,bigint,text,text)'::regprocedure));
select pg_temp.expect('12f no function of E3 names identity.sealed_qa_members: admin_lead_link reads the seal through identity.sealed_qa_ids, for the organization and the facility',
  '0 true',
  (select count(*) from pg_proc
    where pronamespace = 'partner'::regnamespace and strpos(prosrc, 'sealed_qa_members') > 0
      and proname in ('normalize_name_key', 'normalize_phone_digits', 'duplicate_matches', 'identity_name_match',
                      'lead_json', 'lead_commissions', 'lead_services_guard', 'leads_list', 'lead_get', 'lead_create',
                      'lead_update', 'services_list', 'categories_list', 'admin_services_list', 'admin_services_save',
                      'admin_categories_list', 'admin_categories_save', 'admin_leads_list', 'admin_lead_get',
                      'admin_lead_create', 'admin_lead_update', 'admin_lead_link', 'admin_lead_unlink'))
  || ' ' || (select (strpos(prosrc, 'identity.sealed_qa_ids(''organization'')') > 0
                     and strpos(prosrc, 'identity.sealed_qa_ids(''facility'')') > 0)::text
               from pg_proc where oid = 'partner.admin_lead_link(uuid,uuid,uuid,uuid,bigint,text,text)'::regprocedure));

rollback;

\if :e3_dblink_available
\if :e3_dblink_create
drop extension dblink;
\endif
\endif
\echo 'EARN-1 E3 migration suite passed'
