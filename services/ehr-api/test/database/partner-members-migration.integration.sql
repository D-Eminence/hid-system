\set ON_ERROR_STOP on
-- EARN-1 E2 (provisional 0211): the partner members, invitations and
-- agreements, the file itself, run as written (psql \ir) the way the runner
-- runs it inside its transaction, and then its functions as identity-api
-- calls them. Rollback-only, apart from the dblink extension below. On a
-- migrated database E2 has run already. E2 is run as the owner of schema
-- partner (a superuser session takes that role for the suite; the runtime and
-- ownership cases need a superuser session and are skipped otherwise):
--   1. busy refusals, first, before this transaction locks any table: a
--      second session (dblink) writes auth.accounts (ROW EXCLUSIVE), holds it
--      as vacuum or analyze does (SHARE UPDATE EXCLUSIVE) or as an index build
--      does (SHARE), or holds auth.permissions (ACCESS EXCLUSIVE): E2 tries
--      for about 5 seconds and
--      refuses with 55P03 "earn1b: ... stayed busy for 5 seconds; nothing
--      applied; run the release again at a quieter time"; while this
--      transaction holds another file's strong lock it refuses at once ("...
--      so it does not wait; ..."); a reader and a row lock do not stop it;
--   2. a second run answers "earn1b: already applied", also after a later
--      file's replacements and with a later file's table beside it;
--   3. E2 taken away for this transaction (it wrote no audit row, so its
--      objects are all): the half states and the preconditions (E1 absent by
--      each of its objects, every pinned body, SECURITY DEFINER and
--      search_path, each audit pin, every pinned column, the ownership and
--      privilege checks) refuse, nothing applied;
--   4. E2 applies within its two declared locks, makes exactly its objects,
--      seeds, policies, constraints, triggers, functions and grants, writes no
--      shared row, answers "already applied" again, and a missing piece (a
--      function, a code, the settings row, version 1.0) is not "already
--      applied"; without hid_schema_test_runtime it grants to
--      hid_identity_runtime alone;
--   5. the runtimes: identity-api's login role executes an entry point and
--      nothing else of the schema; ehr-api's and pharmacy-api's execute
--      nothing; a member of the owner reads no row;
--   6. the table rules: truncate, update and delete refused, each rule of the
--      guards, the hierarchy, the CHECKs, the unique backstops, the event
--      rules;
--   7. the session and invitation functions as system:auth;
--   8. the agreement gate and the agreement functions;
--   9. the partner functions over a matrix of callers (masters, their agents,
--      an independent agent, an inactive member, an agent of an inactive
--      master, a QA master and agent, a platform admin with no member);
--  10. the admin functions over the admin roles;
--  11. idempotency of every write;
--  12. the audit rows' actors, no name, address or phone in any audit row or
--      event, and no write without a correlation id;
--  13. the helpers override_beneficiary and finance_member, and the
--      stand-ins.
-- Fictional people and addresses only; ids start e2.
set plpgsql.variable_conflict = error;

-- dblink is created before the transaction (creating it inside would lock its result type at ACCESS EXCLUSIVE,
-- which E2 reads as "this transaction holds an earlier migration's locks") and dropped again at the end.
-- (A second session needs a superuser, or a password dblink is not given here: a session that is not a superuser skips
-- the busy cases.)
select exists (select 1 from pg_available_extensions where name = 'dblink')
         and current_setting('is_superuser') = 'on' as e2_dblink_available,
       not exists (select 1 from pg_extension where extname = 'dblink') as e2_dblink_create,
       current_setting('is_superuser') = 'on' as e2_superuser \gset
\if :e2_dblink_available
\if :e2_dblink_create
create extension dblink with schema public;
\endif
\endif

begin;

-- The second session is opened before this session takes the owner's role (dblink needs a superuser or a password).
\if :e2_dblink_available
select public.dblink_connect('e2_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
\endif
-- E2 runs as the owner of schema partner (contract 5.1: equality). A superuser session takes that role.
select pg_get_userbyid(nspowner) as e2_owner from pg_namespace where nspname = 'partner' \gset
set local role :"e2_owner";

\set runE2 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0211_partner_members_and_agreements.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'

-- A case: stops the suite at once when it fails. (Functions only until 1 is done: a temporary table or sequence
-- would be a relation this transaction holds at ACCESS EXCLUSIVE.)
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception 'EARN-1 E2 migration suite failed: %: expected [%] got [%]', case_name, expected,
      coalesce(actual, 'null');
  end if;
  raise notice 'EARN-1 E2 suite: % passed', case_name;
end
$$;
-- The runner's test for a file's own busy refusal (dry-run-attempts.mjs: E2's tag), or the answer.
create function pg_temp.answer(sqlstate text, message text) returns text language sql immutable as $$
  select case when sqlstate = '55P03' and message ~ '^earn1b: '
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              when sqlstate = '00000' then 'applied'
              else sqlstate || ' ' || message end;
$$;
-- What E2 makes, in one line: tables, functions, role grants, settings rows, agreement versions (counted only where
-- the table is there, so by dynamic statements). Tables and functions are counted by name, so a later file's objects
-- (E3's leads and catalogue) are not counted.
create function pg_temp.made() returns text language plpgsql as $$
declare
  counted bigint[] := array[]::bigint[];
  table_name text;
  n bigint;
begin
  foreach table_name in array array['partner.role_grants', 'partner.settings', 'partner.agreement_versions'] loop
    n := 0;
    if to_regclass(table_name) is not null then
      execute 'select count(*) from ' || table_name into n;
    end if;
    counted := counted || n;
  end loop;
  return (select count(*) from pg_class where relnamespace = 'partner'::regnamespace and relkind = 'r'
            and relname in ('settings', 'members', 'member_parent_history', 'invitations', 'role_grants',
                            'agreement_versions', 'agreement_acceptances', 'events', 'commands')) || ' tables, '
    || (select count(*) from pg_proc where pronamespace = 'partner'::regnamespace
          and proname = any (array['lagos_day', 'normalize_email', 'body_sha256', 'caller', 'admin_caller',
                                   'visible_members', 'finance_member', 'gate_open', 'audit', 'record_event',
                                   'command_replay', 'command_record', 'invitation_issue', 'override_beneficiary',
                                   'member_totals', 'validate_rates', 'member_json', 'event_json', 'members_guard',
                                   'members_hierarchy', 'invitations_guard', 'agreement_versions_guard',
                                   'acceptances_guard', 'session_member', 'account_is_partner', 'invitation_email',
                                   'invitation_open', 'invitation_accept', 'invitation_send_result', 'audit_refusal',
                                   'me', 'agreement_current', 'agreement_accept', 'members_list', 'member_get',
                                   'member_invite', 'member_update', 'invitation_resend', 'team_performance',
                                   'activity_list', 'admin_members_list', 'admin_member_get', 'admin_member_create',
                                   'admin_member_update', 'admin_invitation_resend', 'admin_agreements_list',
                                   'admin_agreement_publish', 'admin_agreement_activate', 'admin_acceptances_list',
                                   'admin_settings_get', 'admin_settings_put', 'admin_events_list'])) || ' functions, '
    || counted[1] || ' grants, ' || counted[2] || ' settings, ' || counted[3] || ' versions';
end
$$;
-- Schema partner's owner and ACL.
create function pg_temp.schema_state() returns text language sql as $$
  select pg_get_userbyid(nspowner) || ' ' || coalesce(nspacl::text, '') from pg_namespace where nspname = 'partner';
$$;
-- E2 taken away, and any later file's objects with it: every table in schema partner (the functions that use their
-- row types go with them) and every other function.
create function pg_temp.take_e2_away() returns void language plpgsql as $$
declare
  signature text;
begin
  for signature in select oid::regclass::text from pg_class where relnamespace = 'partner'::regnamespace and relkind = 'r' loop
    execute 'drop table if exists ' || signature || ' cascade';
  end loop;
  for signature in select oid::regprocedure::text from pg_proc where pronamespace = 'partner'::regnamespace loop
    execute 'drop function ' || signature;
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
\set made_all '9 tables, 52 functions, 17 grants, 1 settings, 1 versions'
\set made_none '0 tables, 0 functions, 0 grants, 0 settings, 0 versions'
\set already '55000 earn1b: already applied'
\set reviewed '55000 earn1b: schema partner is not in the reviewed state (part of this file, or another object, is there); nothing applied'

-- 1. Busy refusals. Each run is timed: a busy refusal waits about 5 seconds (50 tries 100 ms apart) unless this
-- transaction holds an earlier file's lock, when it refuses at once. lock_timeout is 1 s, so a lock E2 did not take
-- NOWAIT would take at least 50 s, and anything from 6.5 s is 'too long', which no case expects (E1's form).
\if :e2_dblink_available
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
select public.dblink_exec('e2_blocker', 'begin') as began \gset
select public.dblink_exec('e2_blocker', 'lock table auth.accounts in row exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE2
select pg_temp.expect('1b auth.accounts written by another session: E2 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
savepoint holding;
lock table ehr.catalog_versions in share mode;
select extract(epoch from clock_timestamp()) as started \gset
:runE2
select pg_temp.elapsed(:started) as elapsed_holding \gset
select pg_temp.made() as made_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1c the same while this transaction holds an earlier file''s lock: E2 refuses at once',
  'busy refusal: so it does not wait | at once | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'elapsed_holding' || ' | '
  || :'made_holding');
select public.dblink_exec('e2_blocker', 'rollback') as ended \gset
select public.dblink_exec('e2_blocker', 'begin') as began \gset
select public.dblink_exec('e2_blocker', 'lock table auth.accounts in share update exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE2
select pg_temp.expect('1d auth.accounts held as vacuum or analyze holds it: E2 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e2_blocker', 'rollback') as ended \gset
select public.dblink_exec('e2_blocker', 'begin') as began \gset
select public.dblink_exec('e2_blocker', 'lock table auth.permissions in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE2
select pg_temp.expect('1e auth.permissions held by another session: E2 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e2_blocker', 'rollback') as ended \gset
-- SHARE conflicts with E2's SHARE ROW EXCLUSIVE but not with SHARE: this case holds the lock mode itself.
select public.dblink_exec('e2_blocker', 'begin') as began \gset
select public.dblink_exec('e2_blocker', 'lock table auth.accounts in share mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE2
select pg_temp.expect('1e auth.accounts held as an index build holds it (SHARE): E2 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e2_blocker', 'rollback') as ended \gset
select public.dblink_exec('e2_blocker', 'begin') as began \gset
select public.dblink_exec('e2_blocker', 'lock table auth.accounts in access share mode') as blocked \gset
select count(*) as blocked from public.dblink('e2_blocker', 'select 1 from auth.accounts limit 1 for update')
  as locked_row(one integer) \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE2
select pg_temp.expect('1f a reader and a row lock on auth.accounts do not stop E2: it answers at once',
  :'already' || ' | at once', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || pg_temp.elapsed(:started));
select public.dblink_exec('e2_blocker', 'rollback') as ended \gset
select public.dblink_disconnect('e2_blocker') as disconnected \gset
set local lock_timeout = 0;
\else
\echo 'EARN-1 E2 suite: dblink is not available, or this session is not a superuser; the busy refusals (1) are skipped'
\endif

-- 2. Already applied, whatever later files replace or add.
:runE2
select pg_temp.expect('2a a second run', :'already', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.expect('2a what E2 made', :'made_all', pg_temp.made());
savepoint later;
create or replace function partner.member_totals(member uuid)
returns table (earned_kobo bigint, paid_kobo bigint, outstanding_kobo bigint, facilities integer, onboarded integer)
language sql stable security definer set search_path = pg_catalog, pg_temp
as $fn$ select 1::bigint, 0::bigint, 1::bigint, 0::integer, 0::integer $fn$;
create or replace function partner.validate_rates() returns void language plpgsql stable security definer
set search_path = pg_catalog, pg_temp as $fn$ begin perform 1; end $fn$;
do $$
begin
  execute regexp_replace(pg_get_functiondef('partner.admin_member_create(jsonb,uuid,text,text,text,boolean,text,text)'::regprocedure),
    '\$function\$\s*$', '-- a later file' || chr(10) || '$function$');
end
$$;
:runE2
select pg_temp.expect('2b after a later file''s replacements', :'already',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
create table partner.e2_suite_later (id uuid);
:runE2
select pg_temp.expect('2c with a later file''s table beside it', :'already',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint later;

-- 3. E2 taken away for this transaction (E1 stays; E2 wrote no audit row).
select pg_temp.schema_state() as schema_e1 \gset
select pg_temp.take_e2_away();
select md5(prosrc) as find_patient_before from pg_proc
 where proname = 'find_patient_account' and pronamespace = 'auth'::regnamespace limit 1 \gset
select pg_temp.expect('3a E2 taken away', :'made_none' || ' | ' || :'schema_e1',
  pg_temp.made() || ' | ' || pg_temp.schema_state());
savepoint half;
create table partner.settings (id boolean primary key default true);
:runE2
select pg_temp.expect('3b one of its tables alone', :'reviewed', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create function partner.session_member(requested_account_id uuid) returns table (member_id uuid) language sql
  as $fn$ select null::uuid $fn$;
:runE2
select pg_temp.expect('3c one of its functions alone', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create table partner.categories (id uuid);
:runE2
select pg_temp.expect('3d another object in schema partner', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set e1_absent '55000 earn1b: E1 is not applied (schema partner and the partner codes, active); nothing applied'
update auth.permissions set active = false where code = 'platform.partner.manage';
:runE2
select pg_temp.expect('3e E1''s code inactive', :'e1_absent', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
update auth.permissions set active = false where code = 'platform.admin.access';
:runE2
select pg_temp.expect('3e platform.admin.access inactive', :'e1_absent', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
update auth.permissions set active = false where code = 'platform.partner.read';
:runE2
select pg_temp.expect('3e platform.partner.read inactive', :'e1_absent', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
update auth.permissions set active = false where code = 'platform.partner.ledger';
:runE2
select pg_temp.expect('3e platform.partner.ledger inactive', :'e1_absent', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop schema partner;
:runE2
select pg_temp.expect('3e E1''s schema absent', :'e1_absent', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set functions_refusal '55000 earn1b: these functions are missing or not as 0001-0164 left them (body, SECURITY DEFINER, volatility or search_path): '
select pg_temp.touch('platform.reject_mutation()');
:runE2
select pg_temp.expect('3f platform.reject_mutation changed', :'functions_refusal' || 'platform.reject_mutation(); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select pg_temp.touch('auth.account_has_platform_permission(uuid,text)');
select pg_temp.touch('platform.current_account_id()');
:runE2
select pg_temp.expect('3f the admin permission check and the account resolver changed',
  :'functions_refusal' || 'auth.account_has_platform_permission(uuid,text), platform.current_account_id(); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select pg_temp.touch('identity.sealed_qa_account(uuid)');
select pg_temp.touch('identity.sealed_demo_account(uuid)');
select pg_temp.touch('identity.demo_members_never_qa()');
alter function identity.sealed_qa_recipient(text) stable;
:runE2
select pg_temp.expect('3f 0123''s and 0098''s helpers changed',
  :'functions_refusal' || 'identity.demo_members_never_qa(), identity.sealed_demo_account(uuid), identity.sealed_qa_account(uuid), identity.sealed_qa_recipient(text); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table identity.sealed_qa_members disable trigger sealed_qa_members_not_demo;
:runE2
select pg_temp.expect('3f the QA seal''s demo trigger disabled',
  :'functions_refusal' || 'the trigger of identity.sealed_qa_members_not_demo(); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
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
:runE2
select pg_temp.expect('3f every pinned body changed: each of the twelve is named',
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
:runE2
select pg_temp.expect('3f a helper made SECURITY INVOKER, a search_path taken away, one added',
  :'functions_refusal' || 'auth.account_has_platform_permission(uuid,text), identity.sealed_qa_ids(text), platform.current_correlation_id(); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set audit_refusal '55000 earn1b: the audit constraints or the platform audit trigger are not as reviewed: '
alter table audit.events drop constraint audit_platform_scope_ck;
alter table audit.events add constraint audit_platform_scope_ck check (actor_type <> 'platform' or actor_account_id is not null) not valid;
:runE2
select pg_temp.expect('3g audit_platform_scope_ck replaced', :'audit_refusal' || 'audit_platform_scope_ck; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table audit.events drop constraint audit_actor_type_ck, drop constraint audit_actor_facility_ck,
  drop constraint audit_platform_scope_ck;
alter table audit.events add constraint audit_actor_type_ck check (true) not valid,
  add constraint audit_actor_facility_ck check (true) not valid, add constraint audit_platform_scope_ck check (true) not valid;
:runE2
select pg_temp.expect('3g each of the three named checks replaced: each is named',
  :'audit_refusal' || 'audit_actor_facility_ck, audit_actor_type_ck, audit_platform_scope_ck; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter function audit.authorize_platform_event() reset search_path;
:runE2
select pg_temp.expect('3g audit.authorize_platform_event''s search_path taken away',
  :'audit_refusal' || 'audit.authorize_platform_event() or its trigger audit_platform_authority; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select conname as e2_system_check from pg_constraint
 where conrelid = 'audit.events'::regclass and md5(pg_get_constraintdef(oid)) = '00e01007dbbeaae3cbdabec2d9602933' \gset
alter table audit.events rename constraint :"e2_system_check" to e2_suite_renamed;
:runE2
select pg_temp.expect('3g the system/subject check renamed: found by its definition, E2 applies', 'applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table audit.events drop constraint :"e2_system_check";
:runE2
select pg_temp.expect('3g the system/subject check dropped', :'audit_refusal' || 'the system/subject check; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table audit.events disable trigger audit_platform_authority;
:runE2
select pg_temp.expect('3g the platform audit trigger disabled',
  :'audit_refusal' || 'audit.authorize_platform_event() or its trigger audit_platform_authority; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select pg_temp.touch('audit.authorize_platform_event()');
:runE2
select pg_temp.expect('3g audit.authorize_platform_event changed',
  :'audit_refusal' || 'audit.authorize_platform_event() or its trigger audit_platform_authority; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table identity.patients rename column account_id to e2_suite_gone;
:runE2
select pg_temp.expect('3h a pinned column gone',
  '55000 earn1b: these columns are missing or of another type: identity.patients.account_id; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
do $$
declare
  item text[];
begin
  foreach item slice 1 in array array[['auth.accounts', 'id'], ['auth.accounts', 'subject'], ['auth.accounts', 'email'],
    ['auth.accounts', 'status'], ['auth.accounts', 'disabled_until'], ['auth.accounts', 'created_at'],
    ['auth.account_roles', 'account_id'], ['identity.staff', 'account_id'],
    ['identity.staff_facility_memberships', 'account_id'], ['identity.patients', 'account_id'],
    ['identity.sealed_qa_members', 'member_kind'], ['identity.sealed_qa_members', 'member_id'],
    ['audit.events', 'correlation_id'], ['audit.events', 'outcome'], ['audit.events', 'resource_id'],
    ['audit.events', 'provenance'], ['audit.events', 'source_system'], ['audit.events', 'details']] loop
    execute format('alter table %s rename column %I to %I', item[1], item[2], 'e2_suite_gone_' || item[2]);
  end loop;
end
$$;
:runE2
select pg_temp.expect('3h every pinned column the audit checks do not name gone: each is named',
  '55000 earn1b: these columns are missing or of another type: audit.events.correlation_id, audit.events.details, '
  || 'audit.events.outcome, audit.events.provenance, audit.events.resource_id, audit.events.source_system, '
  || 'auth.account_roles.account_id, auth.accounts.created_at, auth.accounts.disabled_until, auth.accounts.email, '
  || 'auth.accounts.id, auth.accounts.status, auth.accounts.subject, identity.patients.account_id, '
  || 'identity.sealed_qa_members.member_id, identity.sealed_qa_members.member_kind, identity.staff.account_id, '
  || 'identity.staff_facility_memberships.account_id; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\if :e2_superuser
reset role;
alter schema partner owner to hid_schema_test_runtime;
set local role :"e2_owner";
:runE2
select pg_temp.expect('3i schema partner owned by another role',
  '42501 earn1b: ' || :'e2_owner' || ' must own schema partner, which hid_schema_test_runtime owns; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
alter table identity.sealed_qa_members owner to hid_schema_test_runtime;
set local role :"e2_owner";
:runE2
select pg_temp.expect('3i identity.sealed_qa_members owned by another role',
  '42501 earn1b: ' || :'e2_owner' || ' must own identity.sealed_qa_members, which hid_schema_test_runtime owns (the partner functions read or write it as their owner); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
alter table identity.patients owner to hid_schema_test_runtime;
set local role :"e2_owner";
:runE2
select pg_temp.expect('3i identity.patients owned by another role',
  '42501 earn1b: ' || :'e2_owner' || ' must own identity.patients, which hid_schema_test_runtime owns (the partner functions read or write it as their owner); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
revoke select on auth.account_roles from :"e2_owner";
set local role :"e2_owner";
:runE2
select pg_temp.expect('3i the applier may not read auth.account_roles',
  '42501 earn1b: ' || :'e2_owner' || ' may not read auth.accounts, auth.account_roles, identity.staff or identity.staff_facility_memberships, or insert into audit.events; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\else
\echo 'EARN-1 E2 suite: not a superuser session; the ownership cases (3i) are skipped'
\endif
select pg_temp.expect('3j nothing applied by any refusal', :'made_none' || ' | ' || :'schema_e1',
  pg_temp.made() || ' | ' || pg_temp.schema_state());

-- 4. E2 applies within its declared locks. The locks this transaction already holds (from 3) are read first.
select string_agg(relation.oid::regclass::text || ' ' || held.mode, ',' order by relation.oid::regclass::text, held.mode)
         as locks_before
  from pg_locks held join pg_class relation on relation.oid = held.relation
 where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted and relation.relkind in ('r', 'p')
   and relation.relnamespace not in ('pg_catalog'::regnamespace, 'information_schema'::regnamespace)
\gset
select pg_stat_get_xact_tuples_inserted('audit.events'::regclass) as audit_inserts_before \gset
:runE2
select pg_temp.expect('4a E2 applies', 'applied', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.expect('4b its two declared locks are held', '',
  coalesce((select string_agg(wanted.name || ' ' || wanted.mode, ', ')
              from (values ('auth.accounts', 'ShareRowExclusiveLock'), ('auth.permissions', 'AccessShareLock'))
                   wanted(name, mode)
             where not exists (select 1 from pg_locks held
                                where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
                                  and held.relation = wanted.name::regclass and held.mode = wanted.mode)), ''));
select pg_temp.expect('4c no other existing table is locked', '',
  coalesce((select string_agg(relation.oid::regclass::text || ' ' || held.mode, ', ')
              from pg_locks held join pg_class relation on relation.oid = held.relation
             where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
               and relation.relkind in ('r', 'p')
               and relation.relnamespace not in ('pg_catalog'::regnamespace, 'information_schema'::regnamespace,
                                                 'partner'::regnamespace)
               and relation.oid::regclass::text not in ('auth.accounts', 'auth.permissions')
               and (relation.oid::regclass::text || ' ' || held.mode) <> all (string_to_array(coalesce(:'locks_before', ''), ','))),
           ''));
select pg_temp.expect('4d what E2 made', :'made_all', pg_temp.made());
select pg_temp.expect('4e the 17 partner codes of contract 4.3',
  'field: partner.agreement.accept partner.earnings.read partner.lead.read partner.lead.write partner.report.read partner.self.read partner.self.write'
  || ' | master: partner.agreement.accept partner.earnings.read partner.lead.read partner.lead.write partner.report.read partner.self.read partner.self.write partner.team.invite partner.team.read partner.team.write',
  (select string_agg(member_type || ': ' || codes, ' | ' order by member_type)
     from (select member_type, string_agg(code, ' ' order by code collate "C") as codes from partner.role_grants
            group by member_type) grouped));
select pg_temp.expect('4f the settings row with every default', 't Health ID  NGN t 1 null',
  (select concat_ws(' ', id, organization_name, support_email, currency, agreement_required, row_version,
                    coalesce(updated_by_account_id::text, 'null')) from partner.settings));
select pg_temp.expect('4g agreement 1.0 seeded inactive, effective the Lagos day it ran, its hash pinned',
  '1.0 1 Aggregator Participation Agreement ' || to_char((clock_timestamp() at time zone 'Africa/Lagos')::date, 'YYYY-MM-DD')
  || ' t f null ' || encode(sha256(convert_to(body_markdown, 'UTF8')), 'hex'),
  (select concat_ws(' ', version, sequence, title, to_char(effective_on, 'YYYY-MM-DD'), requires_reacceptance, is_active,
                    coalesce(published_by_account_id::text, 'null'), body_sha256) from partner.agreement_versions))
  from partner.agreement_versions;
select pg_temp.expect('4g v1.0''s body is the old hub''s text with its blanks filled (contract 5.2): the operator named, '
  || 'a thirty-day notice in 12.1, no draft label, no acceptance form fields, no final line break: 11,928 bytes and '
  || 'their sha256',
  '11928 a539ccd6903902b48ab44052abeef3b73d69094b69a5751d14bfdc4657c5b183 t t f t t f f f',
  (select concat_ws(' ', octet_length(body_markdown), body_sha256,
                    starts_with(body_markdown, '# HEALTH ID AGGREGATOR PARTICIPATION AGREEMENT' || chr(10)),
                    position(chr(10) || '**Version:** 1.0' || chr(10) in body_markdown) > 0,
                    position('Draft for Legal Review' in body_markdown) > 0,
                    position('**Health Identity Directory Technologies Ltd**' in body_markdown) > 0,
                    position('12.1. Either party may terminate participation by providing written notice of '
                             || '**thirty (30) days**' in body_markdown) > 0,
                    position('[' in body_markdown) > 0,
                    position('**Acceptance Status:**' in body_markdown) > 0,
                    right(body_markdown, 1) = chr(10))
     from partner.agreement_versions where version = '1.0'));
select pg_temp.expect('4h the six other tables are empty', '0 0 0 0 0 0',
  concat_ws(' ', (select count(*) from partner.members), (select count(*) from partner.member_parent_history),
            (select count(*) from partner.invitations), (select count(*) from partner.agreement_acceptances),
            (select count(*) from partner.events), (select count(*) from partner.commands)));
-- Read under the fixed search_path the file reads them under, then put back.
select current_setting('search_path') as e2_path \gset
set local search_path = pg_catalog, pg_temp;
select pg_temp.expect('4i each table: row level security enabled and forced, one owner policy (its md5), the owner''s ACL only',
  'agreement_acceptances 0f8b0558effe7baaef7e381de949901b, agreement_versions 6501d370a597aba5f62b09647b8e4e20, '
  || 'commands faa584e72f39a851b17b34a98fc076cb, events bf518bae2bf3ba29a5f8917859f48341, '
  || 'invitations 5ac2b279c7ebe60b1637cd5a99f0c245, member_parent_history 295a84e04fc7e51e1cb2aec615452630, '
  || 'members c3d7b318d19bcded51ce068cf143bdd6, role_grants b5a2117d39917a0baa5ce69490db9ec2, '
  || 'settings 832cdc1f5fe5c5f271473093c16e0292',
  (select string_agg(class_row.relname || ' ' || md5(pg_get_expr(policy_row.polqual, policy_row.polrelid)), ', '
                     order by class_row.relname)
     from pg_class class_row join pg_policy policy_row on policy_row.polrelid = class_row.oid
    where class_row.relnamespace = 'partner'::regnamespace and class_row.relrowsecurity
      and class_row.relforcerowsecurity and class_row.relowner = :'e2_owner'::regrole
      and policy_row.polname = 'partner_owner_rows' and policy_row.polpermissive and policy_row.polcmd = '*'
      and policy_row.polroles = array[0]::oid[]
      and pg_get_expr(policy_row.polqual, policy_row.polrelid) = pg_get_expr(policy_row.polwithcheck, policy_row.polrelid)
      and not exists (select 1 from aclexplode(class_row.relacl) acl where acl.grantee <> class_row.relowner)
      and (select count(*) from pg_policy other where other.polrelid = class_row.oid) = 1));
select pg_temp.expect('4i the one foreign key leaving the schema: members.account_id to auth.accounts, on delete restrict, validated',
  'members_account_id_fkey auth.accounts r true',
  (select string_agg(conname || ' ' || confrelid::regclass::text || ' ' || confdeltype::text || ' ' || convalidated, ', ')
     from pg_constraint where connamespace = 'partner'::regnamespace and contype = 'f'
      and confrelid::regclass::text not like 'partner.%'));
select pg_temp.expect('4i the 23 triggers', '23 23',
  (select count(*) || ' ' || count(*) filter (where tgenabled = 'O' and tgnargs = 0 and tgqual is null)
     from pg_trigger where tgrelid::regclass::text like 'partner.%' and not tgisinternal));
select pg_temp.expect('4j every function the owner''s, SECURITY DEFINER, the fixed search_path', '52',
  (select count(*)::text from pg_proc where pronamespace = 'partner'::regnamespace and prosecdef
      and proowner = :'e2_owner'::regrole and proconfig = array['search_path=pg_catalog, pg_temp']));
select pg_temp.expect('4j EXECUTE: the 29 entry points to exactly the two runtimes, no helper to anyone, PUBLIC on none',
  'hid_identity_runtime 29 | hid_schema_test_runtime 29',
  (select string_agg(grantee || ' ' || n, ' | ' order by grantee)
     from (select pg_get_userbyid(acl.grantee) as grantee, count(*) as n
             from pg_proc proc, aclexplode(proc.proacl) acl
            where proc.pronamespace = 'partner'::regnamespace and acl.grantee <> proc.proowner and not acl.is_grantable
            group by acl.grantee) granted));
set local search_path to :e2_path;
select pg_temp.expect('4k no audit row, no account or sealed QA row written by E2', :'audit_inserts_before',
  pg_stat_get_xact_tuples_inserted('audit.events'::regclass)::text);
:runE2
select pg_temp.expect('4l a second run', :'already', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
savepoint piece;
drop function partner.team_performance();
:runE2
select pg_temp.expect('4m one function dropped: not "already applied"', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint piece;
\if :e2_superuser
reset role;
set local session_replication_role = replica;
delete from partner.role_grants where member_type = 'field' and code = 'partner.report.read';
set local session_replication_role = origin;
set local role :"e2_owner";
:runE2
select pg_temp.expect('4n one role_grants row deleted: not "already applied"', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint piece;
reset role;
set local session_replication_role = replica;
delete from partner.settings;
set local session_replication_role = origin;
set local role :"e2_owner";
:runE2
select pg_temp.expect('4n the settings row deleted: not "already applied"', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint piece;
reset role;
set local session_replication_role = replica;
delete from partner.agreement_versions where version = '1.0';
set local session_replication_role = origin;
set local role :"e2_owner";
:runE2
select pg_temp.expect('4n agreement version 1.0 deleted: not "already applied"', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint piece;
-- As on a new database, where runtime-grants.sql runs after the migrations: hid_schema_test_runtime absent.
select pg_temp.take_e2_away();
reset role;
alter role hid_schema_test_runtime rename to e2_suite_absent_runtime;
set local role :"e2_owner";
:runE2
select pg_temp.expect('4o E2 applies without hid_schema_test_runtime and grants to hid_identity_runtime alone',
  'applied | hid_identity_runtime 29',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || (select string_agg(grantee || ' ' || n, ' | ')
        from (select pg_get_userbyid(acl.grantee) as grantee, count(*) as n
                from pg_proc proc, aclexplode(proc.proacl) acl
               where proc.pronamespace = 'partner'::regnamespace and acl.grantee <> proc.proowner
               group by acl.grantee) granted));
rollback to savepoint piece;
\endif

-- From here on: the tables for saved answers, and the functions as identity-api calls them.
create temporary table e2_saved (label text primary key, value jsonb, correlation text) on commit drop;
-- Whether this session may act as identity-api's login role (a superuser session may).
create function pg_temp.runtime_ok() returns boolean language sql as $$
  select pg_has_role(session_user, 'hid_identity_api_runtime', 'SET')
$$;
create function pg_temp.as_actor(subject text) returns void language sql as $$
  select set_config('app.actor_subject', coalesce(subject, ''), true),
         set_config('app.correlation_id', 'e2-suite-' || replace(gen_random_uuid()::text, '-', ''), true),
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
  insert into pg_temp.e2_saved as saved (label, value, correlation)
  values (go.label, answer, current_setting('app.correlation_id'))
  on conflict on constraint e2_saved_pkey do update set value = excluded.value, correlation = excluded.correlation;
  return 'ok';
exception when others then
  get stacked diagnostics failed_state = returned_sqlstate, failed_message = message_text,
    failed_detail = pg_exception_detail;
  return failed_state || ' ' || failed_message || coalesce(' ' || nullif(failed_detail, ''), '');
end
$$;
-- Readers are VOLATILE, so a check in the same statement as a call sees what the call wrote.
create function pg_temp.v(wanted text) returns jsonb language sql volatile as $$
  select saved.value from pg_temp.e2_saved saved where saved.label = wanted
$$;
create function pg_temp.q(statement text) returns text language plpgsql volatile as $$
declare
  answer text;
begin
  execute statement into answer;
  return answer;
end
$$;
create function pg_temp.k(label text) returns text language sql immutable as $$ select 'k' || md5(label) $$;
create function pg_temp.h(label text) returns text language sql immutable as $$
  select md5(label) || md5(label || '/')
$$;
create function pg_temp.id(n integer) returns uuid language sql immutable as $$
  select ('e2000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;
-- The subjects: admins and members.
create function pg_temp.s(name text) returns text language sql immutable as $$ select 'staff:e2-suite-' || name $$;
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
create function pg_temp.sha(version text) returns text language sql as $$
  select body_sha256 from partner.agreement_versions where version = $1
$$;
create function pg_temp.accept(label text, name text, version text) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(name), format('select partner.agreement_accept(%L, %L, %L, %L)', version,
    pg_temp.sha(version), pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.audit_count() returns bigint language sql as $$
  select count(*) from audit.events where correlation_id like 'e2-suite-%'
$$;
create function pg_temp.rows() returns text language sql as $$
  select concat_ws(' ', (select count(*) from partner.members), (select count(*) from partner.member_parent_history),
    (select count(*) from partner.invitations), (select count(*) from partner.agreement_acceptances),
    (select count(*) from partner.events), (select count(*) from partner.commands), pg_temp.audit_count(),
    (select count(*) from identity.sealed_qa_members))
$$;

-- 5. Runtime privileges and row level security.
\if :e2_superuser
select pg_temp.expect('5a identity-api executes an entry point', 'ok',
  pg_temp.go('5a', 'system:auth', format('select to_jsonb(partner.account_is_partner(%L))', pg_temp.id(1))));
select pg_temp.expect('5a identity-api executes no helper', '42501 permission denied for function caller',
  pg_temp.go('5a', 'system:auth', 'select to_jsonb(partner.caller(''partner.self.read''))'));
select pg_temp.expect('5a identity-api reads no partner table', '42501 permission denied for table members',
  pg_temp.go('5a', 'system:auth', 'select to_jsonb(count(*)) from partner.members'));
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
select pg_temp.expect('5b ehr-api and pharmacy-api execute no entry point',
  '42501 permission denied for schema partner | 42501 permission denied for schema partner',
  pg_temp.as_role('hid_ehr_api_runtime', 'select partner.account_is_partner(null)::text') || ' | '
  || pg_temp.as_role('hid_pharmacy_api_runtime', 'select partner.account_is_partner(null)::text'));
reset role;
create role e2_suite_owner_member nologin;
grant :"e2_owner" to e2_suite_owner_member;
set local role e2_suite_owner_member;
select pg_temp.expect('5c a member of the owner reads no row of any partner table (exact equality)', '0 0 0',
  concat_ws(' ', (select count(*) from partner.settings), (select count(*) from partner.role_grants),
            (select count(*) from partner.agreement_versions)));
set local role :"e2_owner";
\else
\echo 'EARN-1 E2 suite: not a superuser session; the runtime cases (5) are skipped'
\endif

-- The matrix. Admin accounts (platform roles); members are made and linked through the functions below.
insert into auth.accounts (id, subject, email, status) values
  (pg_temp.id(1), pg_temp.s('super'), 'e2-super@example.test', 'active'),
  (pg_temp.id(2), pg_temp.s('padmin'), 'e2-padmin@example.test', 'active'),
  (pg_temp.id(3), pg_temp.s('pfinance'), 'e2-pfinance@example.test', 'active'),
  (pg_temp.id(4), pg_temp.s('review'), 'e2-review@example.test', 'active');
insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason) values
  (pg_temp.id(11), pg_temp.id(1), 'platform_super_admin', 'platform', 'EARN-1 E2 suite: fictional'),
  (pg_temp.id(12), pg_temp.id(2), 'partner_admin', 'platform', 'EARN-1 E2 suite: fictional'),
  (pg_temp.id(13), pg_temp.id(3), 'partner_finance_admin', 'platform', 'EARN-1 E2 suite: fictional'),
  (pg_temp.id(14), pg_temp.id(4), 'identity_review_admin', 'platform', 'EARN-1 E2 suite: fictional');
-- Invitation ids 100-199, member accounts 200-299.
select pg_temp.expect('m M1 master made by the super admin', 'ok', pg_temp.create_member('m m1', 'super',
  '{"fullName": "Ada Okafor", "email": " E2-M1@Example.test ", "phone": "+234 800 000 0001", "memberType": "master", "state": "Lagos", "city": "Ikeja", "address": "1 Suite Road", "notes": "Fictional"}', 101));
select pg_temp.expect('m M1''s envelope: not sent yet, not a replay, a master''s first invitation to the address as stored',
  'false false master 1 e2-m1@example.test',
  (pg_temp.v('m m1')->'body'->>'invitationSent') || ' ' || (pg_temp.v('m m1')->'body'->>'replayed') || ' '
  || (pg_temp.v('m m1')->'notify'->>'memberType') || ' ' || (pg_temp.v('m m1')->'notify'->>'sendCount') || ' '
  || (pg_temp.v('m m1')->'notify'->>'recipient'));
select pg_temp.expect('m M1 linked with a new account', 'ok', pg_temp.link('l m1', 101, 201, 'm1'));
select pg_temp.expect('m M2 made by the partner admin and linked', 'ok ok',
  pg_temp.create_member('m m2', 'padmin', '{"fullName": "Bola Adeyemi", "email": "e2-m2@example.test", "memberType": "master"}', 102)
  || ' ' || pg_temp.link('l m2', 102, 202, 'm2'));
select pg_temp.expect('m A2, M2''s agent, made by an admin and linked', 'ok ok',
  pg_temp.create_member('m a2', 'super', jsonb_build_object('fullName', 'Chidi Eze', 'email', 'e2-a2@example.test',
    'memberType', 'field', 'parentMemberId', pg_temp.member_of(202)), 103)
  || ' ' || pg_temp.link('l a2', 103, 203, 'a2'));
select pg_temp.expect('m F3, an independent agent, made and linked', 'ok ok',
  pg_temp.create_member('m f3', 'super', '{"fullName": "Dayo Bello", "email": "e2-f3@example.test", "memberType": "field"}', 104)
  || ' ' || pg_temp.link('l f3', 104, 204, 'f3'));
select pg_temp.expect('m X, a master made, linked and set inactive', 'ok ok ok',
  pg_temp.create_member('m x', 'super', '{"fullName": "Efe Inactive", "email": "e2-x@example.test", "memberType": "master"}', 105)
  || ' ' || pg_temp.link('l x', 105, 205, 'x')
  || ' ' || pg_temp.go('x off', pg_temp.s('super'), format('select partner.admin_member_update(%L, %L::jsonb, 2, %L, %L)',
       pg_temp.member_of(205), '{"status": "inactive"}', pg_temp.k('x off'), pg_temp.h('x off'))));
select count(*) as sealed_before from identity.sealed_qa_members \gset
select pg_temp.expect('m QM, a QA master on a QA address (QA only), made and linked with a new account', 'ok ok',
  pg_temp.create_member('m qm', 'super', '{"fullName": "QA Partner Suite", "email": "earn+suite1@healthidentitydirectory.com", "memberType": "master", "isQa": true}', 106, true)
  || ' ' || pg_temp.link('l qm', 106, 206, 'qm'));
select pg_temp.expect('m QM''s new account is sealed QA (7i: one row, the account)', (:sealed_before + 1) || ' 1',
  (select count(*) from identity.sealed_qa_members) || ' '
  || (select count(*) from identity.sealed_qa_members where member_kind = 'account' and member_id = pg_temp.id(206)));
-- M4, an inactive master, and A4 and A5, its active agents: a state no function reaches since the import was dropped
-- (Q-O8 A), made by owner inserts with the hierarchy trigger off. The parent-active checks must still refuse it.
insert into auth.accounts (id, subject, email, status) values
  (pg_temp.id(207), pg_temp.s('a4'), 'e2-a4@example.test', 'active');
alter table partner.members disable trigger members_hierarchy;
insert into partner.members (id, full_name, email, member_type, status, source, created_by_account_id) values
  (pg_temp.id(304), 'Funmi Imported', 'e2-m4@example.test', 'master', 'inactive', 'manual', pg_temp.id(1));
insert into partner.members (id, full_name, email, member_type, parent_member_id, status, source,
  created_by_account_id) values
  (pg_temp.id(305), 'Gozie Imported', 'e2-a4@example.test', 'field', pg_temp.id(304), 'active', 'manual', pg_temp.id(1)),
  (pg_temp.id(306), 'Halima Imported', 'e2-a5@example.test', 'field', pg_temp.id(304), 'active', 'manual', pg_temp.id(1));
alter table partner.members enable trigger members_hierarchy;
update partner.members set account_id = pg_temp.id(207), row_version = row_version + 1 where id = pg_temp.id(305);

-- 6. Table rules.
create function pg_temp.owner_try(statement text) returns text language plpgsql as $$
begin
  execute statement;
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
select pg_temp.expect('6a TRUNCATE refused on each table, even to the owner',
  'agreement_acceptances agreement_versions commands events invitations member_parent_history members role_grants settings',
  (select string_agg(relname, ' ' order by relname) from pg_class
    where relnamespace = 'partner'::regnamespace and relkind = 'r'
      and pg_temp.owner_try(format('truncate partner.%I cascade', relname)) like '55000 partner.% is append-only'));
select pg_temp.expect('6b UPDATE and DELETE refused on the append-only tables (acceptances in 8), DELETE on the others',
  'commands events member_parent_history role_grants | agreement_versions invitations members settings',
  (select string_agg(table_name, ' ') from unnest(array['commands', 'events', 'member_parent_history', 'role_grants'])
          table_name
    where pg_temp.owner_try(format('update partner.%I set %s', table_name,
            case table_name when 'role_grants' then 'code = code' when 'commands' then 'command = command'
                            when 'events' then 'action = action' when 'member_parent_history' then 'valid_from = valid_from'
                            else 'version = version' end)) ~ '^55000'
      and pg_temp.owner_try(format('delete from partner.%I', table_name)) ~ '^55000')
  || ' | ' || (select string_agg(table_name, ' ') from unnest(array['agreement_versions', 'invitations', 'members',
                                                                    'settings']) table_name
    where pg_temp.owner_try(format('delete from partner.%I', table_name)) ~ '^55000'));
\set immutable_member '55000 PARTNER_MEMBER_IMMUTABLE'
select pg_temp.expect('6c members_guard: the immutable columns, the account once set, the address once linked, row_version by 1',
  repeat(:'immutable_member' || ' | ', 8) || :'immutable_member' || ' | ok',
  concat_ws(' | ',
    pg_temp.owner_try(format('update partner.members set member_type = ''field'', row_version = row_version + 1 where id = %L', pg_temp.member_of(201))),
    pg_temp.owner_try(format('update partner.members set is_qa = true, row_version = row_version + 1 where id = %L', pg_temp.member_of(201))),
    pg_temp.owner_try(format('update partner.members set source = ''qa_seed'', created_by_account_id = null, row_version = row_version + 1 where id = %L', pg_temp.member_of(201))),
    pg_temp.owner_try(format('update partner.members set created_by_account_id = %L, row_version = row_version + 1 where id = %L', pg_temp.id(2), pg_temp.member_of(201))),
    pg_temp.owner_try(format('update partner.members set created_at = created_at - interval ''1 day'', row_version = row_version + 1 where id = %L', pg_temp.member_of(201))),
    pg_temp.owner_try(format('update partner.members set account_id = %L, row_version = row_version + 1 where id = %L', pg_temp.id(1), pg_temp.member_of(201))),
    pg_temp.owner_try(format('update partner.members set account_id = null, row_version = row_version + 1 where id = %L', pg_temp.member_of(201))),
    pg_temp.owner_try(format('update partner.members set email = ''e2-other@example.test'', row_version = row_version + 1 where id = %L', pg_temp.member_of(201))),
    pg_temp.owner_try(format('update partner.members set phone = ''1'', row_version = row_version + 2 where id = %L', pg_temp.member_of(201))),
    pg_temp.owner_try(format('update partner.members set phone = phone, row_version = row_version + 1 where id = %L', pg_temp.member_of(201)))));
select pg_temp.expect('6c members_guard: the id; the address in the update that links an account',
  :'immutable_member' || ' | ' || :'immutable_member',
  pg_temp.owner_try(format('update partner.members set id = gen_random_uuid(), row_version = row_version + 1 where id = %L', pg_temp.member_of(201)))
  || ' | ' || pg_temp.owner_try(format('update partner.members set email = ''e2-a5-new@example.test'', account_id = %L, row_version = row_version + 1 where id = %L', pg_temp.id(4), pg_temp.id(306))));
savepoint rules;
select pg_temp.expect('6d members_hierarchy: a field parent, a parent of the other side, a missing parent, an inactive master (manual)',
  'HP422 PARENT_NOT_ACTIVE_MASTER | HP422 PARENT_NOT_ACTIVE_MASTER | HP422 PARENT_NOT_ACTIVE_MASTER | HP422 PARENT_NOT_ACTIVE_MASTER',
  concat_ws(' | ',
    pg_temp.owner_try(format('insert into partner.members (full_name, email, member_type, parent_member_id, created_by_account_id) values (''Iyabo Test'', ''e2-h1@example.test'', ''field'', %L, %L)', pg_temp.member_of(204), pg_temp.id(1))),
    pg_temp.owner_try(format('insert into partner.members (full_name, email, member_type, parent_member_id, created_by_account_id) values (''Iyabo Test'', ''e2-h1@example.test'', ''field'', %L, %L)', pg_temp.member_of(206), pg_temp.id(1))),
    pg_temp.owner_try(format('insert into partner.members (full_name, email, member_type, parent_member_id, created_by_account_id) values (''Iyabo Test'', ''e2-h1@example.test'', ''field'', %L, %L)', pg_temp.id(999), pg_temp.id(1))),
    pg_temp.owner_try(format('insert into partner.members (full_name, email, member_type, parent_member_id, created_by_account_id) values (''Iyabo Test'', ''e2-h1@example.test'', ''field'', %L, %L)', pg_temp.member_of(205), pg_temp.id(1)))));
select pg_temp.expect('6d an insert under an inactive master is refused whatever its source, import included (Q-O8 A: '
  || 'no insert exception, and the trigger answers before the CHECK); import is no source; a qa_seed row under an '
  || 'active master is admitted; a master with active agents is not set inactive',
  'HP422 PARENT_NOT_ACTIVE_MASTER | HP422 PARENT_NOT_ACTIVE_MASTER | HP422 PARENT_NOT_ACTIVE_MASTER | 23514 new row for '
  || 'relation "members" violates check constraint "members_source_value_ck" | ok | HP409 MASTER_HAS_AGENTS',
  concat_ws(' | ',
    pg_temp.owner_try(format('insert into partner.members (full_name, email, member_type, parent_member_id, source) values (''Jide Seed'', ''e2-h2@example.test'', ''field'', %L, ''qa_seed'')', pg_temp.member_of(205))),
    pg_temp.owner_try(format('insert into partner.members (full_name, email, member_type, parent_member_id, source) values (''Jide Seed'', ''e2-h2@example.test'', ''field'', %L, ''qa_seed'')', pg_temp.id(304))),
    pg_temp.owner_try(format('insert into partner.members (full_name, email, member_type, parent_member_id, source) values (''Jide Import'', ''e2-h2@example.test'', ''field'', %L, ''import'')', pg_temp.member_of(205))),
    pg_temp.owner_try('insert into partner.members (full_name, email, member_type, source) values (''Jide Import'', ''e2-h3@example.test'', ''master'', ''import'')'),
    pg_temp.owner_try(format('insert into partner.members (full_name, email, member_type, parent_member_id, source) values (''Kemi Seed'', ''e2-h4@example.test'', ''field'', %L, ''qa_seed'')', pg_temp.member_of(201))),
    pg_temp.owner_try(format('update partner.members set status = ''inactive'', row_version = row_version + 1 where id = %L', pg_temp.member_of(202)))));
select pg_temp.expect('6d under an inactive master: an agent set inactive and renamed is admitted (no parent check), set active is not',
  'ok | ok | HP422 PARENT_NOT_ACTIVE_MASTER',
  pg_temp.owner_try(format('update partner.members set status = ''inactive'', row_version = row_version + 1 where id = %L', pg_temp.id(306)))
  || ' | ' || pg_temp.owner_try(format('update partner.members set full_name = ''Gozie Renamed'', status = status, row_version = row_version + 1 where id = %L', pg_temp.id(305)))
  || ' | ' || pg_temp.owner_try(format('update partner.members set status = ''active'', row_version = row_version + 1 where id = %L', pg_temp.id(306))));
select pg_temp.expect('6d an active agent moved under an inactive master by an update: refused',
  'HP422 PARENT_NOT_ACTIVE_MASTER',
  pg_temp.owner_try(format('update partner.members set parent_member_id = %L, row_version = row_version + 1 where id = %L', pg_temp.member_of(205), pg_temp.member_of(203))));
rollback to savepoint rules;
select pg_temp.expect('6e the CHECKs: a QA member off a QA address, source and creator, a master with a parent, the expiry',
  '23514 | 23514 | 23514 | 23514',
  concat_ws(' | ',
    left(pg_temp.owner_try(format('insert into partner.members (full_name, email, member_type, is_qa, created_by_account_id) values (''QA Off'', ''e2-qa-off@example.test'', ''master'', true, %L)', pg_temp.id(1))), 5),
    left(pg_temp.owner_try('insert into partner.members (full_name, email, member_type) values (''No Creator'', ''e2-nocreator@example.test'', ''master'')'), 5),
    left(pg_temp.owner_try(format('insert into partner.members (full_name, email, member_type, parent_member_id, created_by_account_id) values (''Master Parent'', ''e2-mp@example.test'', ''master'', %L, %L)', pg_temp.member_of(201), pg_temp.id(1))), 5),
    left(pg_temp.owner_try(format('insert into partner.invitations (id, member_id, email, token_hmac, code_hmac, hmac_key_version, expires_at, send_count, created_by_account_id) values (%L, %L, ''e2-a5@example.test'', %L, %L, ''v1'', clock_timestamp() + interval ''2 days'', 1, %L)', pg_temp.id(190), pg_temp.id(306), pg_temp.h('t'), pg_temp.h('c'), pg_temp.id(1))), 5)));
select pg_temp.expect('6e an agreement body that starts or ends with a space (bodies are stored btrimmed)', '23514',
  left(pg_temp.owner_try('insert into partner.agreement_versions (version, sequence, title, effective_on, body_markdown) values (''9.8'', 98, ''T'', current_date, '' Body '')'), 5));
select pg_temp.expect('6e every uuid id has the default gen_random_uuid() (contract 5.1)', 'null',
  coalesce((select string_agg(table_name, ' ' order by table_name) from information_schema.columns
             where table_schema = 'partner' and column_name = 'id' and data_type = 'uuid'
               and column_default is distinct from 'gen_random_uuid()'), 'null'));
select pg_temp.expect('6e the CHECK on failed attempts (0 to 5)', '23514',
  left(pg_temp.owner_try(format('insert into partner.invitations (id, member_id, email, token_hmac, code_hmac, hmac_key_version, created_at, expires_at, failed_attempts, send_count, created_by_account_id) values (%L, %L, ''e2-a5@example.test'', %L, %L, ''v1'', now(), now() + interval ''24 hours'', 6, 1, %L)', pg_temp.id(190), pg_temp.id(306), pg_temp.h('t'), pg_temp.h('c'), pg_temp.id(1))), 5));
select pg_temp.expect('6e the event CHECKs: a Kobo key on a team event, a finance action on team scope, a partner actor without its member',
  '23514 | 23514 | 23514',
  concat_ws(' | ',
    left(pg_temp.owner_try(format('insert into partner.events (actor_kind, actor_account_id, scope_member_id, scope_kind, action, entity_type, details) values (''platform'', %L, %L, ''team'', ''member.updated'', ''member'', ''{"amountKobo": 1}'')', pg_temp.id(1), pg_temp.member_of(201))), 5),
    left(pg_temp.owner_try(format('insert into partner.events (actor_kind, actor_account_id, scope_member_id, scope_kind, action, entity_type) values (''platform'', %L, %L, ''team'', ''commission.created'', ''commission'')', pg_temp.id(1), pg_temp.member_of(201))), 5),
    left(pg_temp.owner_try(format('insert into partner.events (actor_kind, actor_account_id, scope_member_id, scope_kind, action, entity_type) values (''partner'', %L, %L, ''team'', ''member.updated'', ''member'')', pg_temp.id(201), pg_temp.member_of(201))), 5)));
select pg_temp.expect('6e the event CHECKs: import.loaded is no event action (Q-O8 A)',
  '23514 new row for relation "events" violates check constraint "events_action_ck"',
  pg_temp.owner_try('insert into partner.events (actor_kind, scope_kind, action, entity_type) values (''system'', ''finance'', ''import.loaded'', ''import'')'));
-- An invitation for A5 (an agent of the inactive M4), written as the owner, for the accept refusal below.
insert into partner.invitations (id, member_id, email, token_hmac, code_hmac, hmac_key_version, created_at, expires_at,
  send_count, created_by_account_id)
values (pg_temp.id(190), pg_temp.id(306), 'e2-a5@example.test', pg_temp.h('t190'), pg_temp.h('c190'), 'v1',
  now(), now() + interval '24 hours', 1, pg_temp.id(1));
select pg_temp.expect('6e the unique backstops: a second pending invitation, a second member on one account or one address, one version accepted twice, one key used twice',
  '23505 | 23505 | 23505 | 23505 | 23505',
  concat_ws(' | ',
    left(pg_temp.owner_try(format('insert into partner.invitations (id, member_id, email, token_hmac, code_hmac, hmac_key_version, created_at, expires_at, send_count, created_by_account_id) values (%L, %L, ''e2-a5@example.test'', %L, %L, ''v1'', now(), now() + interval ''24 hours'', 2, %L)', pg_temp.id(191), pg_temp.id(306), pg_temp.h('t191'), pg_temp.h('c191'), pg_temp.id(1))), 5),
    left(pg_temp.owner_try(format('update partner.members set account_id = %L, row_version = row_version + 1 where id = %L', pg_temp.id(201), pg_temp.id(306))), 5),
    left(pg_temp.owner_try(format('insert into partner.members (full_name, email, member_type, created_by_account_id) values (''Dup Address'', ''e2-m1@example.test'', ''master'', %L)', pg_temp.id(1))), 5),
    left(pg_temp.owner_try(format('insert into partner.agreement_acceptances (member_id, account_id, version, body_sha256, member_type_at_acceptance) select %L, %L, version, body_sha256, ''master'' from partner.agreement_versions, generate_series(1, 2) where version = ''1.0''', pg_temp.member_of(201), pg_temp.id(201))), 5),
    left(pg_temp.owner_try(format('insert into partner.commands (account_id, idempotency_key, request_sha256, command) select %L, ''e2-suite-duplicate-key'', %L, ''partner.member.update'' from generate_series(1, 2)', pg_temp.id(1), pg_temp.h('dup'))), 5)));
select pg_temp.expect('6f invitations_guard: accepted back to pending, the token, attempts +2',
  '55000 PARTNER_INVITATION_IMMUTABLE | 55000 PARTNER_INVITATION_IMMUTABLE | 55000 PARTNER_INVITATION_IMMUTABLE',
  concat_ws(' | ',
    pg_temp.owner_try(format('update partner.invitations set status = ''pending'', accepted_account_id = null, accepted_at = null, row_version = row_version + 1 where id = %L', pg_temp.id(101))),
    pg_temp.owner_try(format('update partner.invitations set token_hmac = %L, row_version = row_version + 1 where id = %L', pg_temp.h('other'), pg_temp.id(190))),
    pg_temp.owner_try(format('update partner.invitations set failed_attempts = failed_attempts + 2, row_version = row_version + 1 where id = %L', pg_temp.id(190)))));
select pg_temp.expect('6f invitations_guard: the address, the expiry, the acceptance columns without accepting',
  '55000 PARTNER_INVITATION_IMMUTABLE | 55000 PARTNER_INVITATION_IMMUTABLE | 55000 PARTNER_INVITATION_IMMUTABLE',
  concat_ws(' | ',
    pg_temp.owner_try(format('update partner.invitations set email = ''e2-a5-other@example.test'', row_version = row_version + 1 where id = %L', pg_temp.id(190))),
    pg_temp.owner_try(format('update partner.invitations set expires_at = expires_at + interval ''1 hour'', row_version = row_version + 1 where id = %L', pg_temp.id(190))),
    pg_temp.owner_try(format('update partner.invitations set accepted_account_id = %L, accepted_at = now(), row_version = row_version + 1 where id = %L', pg_temp.id(4), pg_temp.id(190)))));
savepoint rules;
select pg_temp.expect('6f a send result may land on a cancelled row', 'ok ok',
  pg_temp.owner_try(format('update partner.invitations set status = ''cancelled'', row_version = row_version + 1 where id = %L', pg_temp.id(190)))
  || ' ' || pg_temp.owner_try(format('update partner.invitations set undeliverable_count = undeliverable_count + 1, row_version = row_version + 1 where id = %L', pg_temp.id(190))));
rollback to savepoint rules;
select pg_temp.expect('6g agreement_versions_guard: active on insert, a body change, the sequence rule',
  '55000 PARTNER_AGREEMENT_IMMUTABLE | 55000 PARTNER_AGREEMENT_IMMUTABLE',
  pg_temp.owner_try('insert into partner.agreement_versions (version, sequence, title, effective_on, body_markdown, is_active) values (''9.9'', 99, ''T'', current_date, ''Body'', true)')
  || ' | ' || pg_temp.owner_try('update partner.agreement_versions set body_markdown = ''Changed'' where version = ''1.0'''));
savepoint rules;
select pg_temp.expect('6g the activation may not change the title or requires_reacceptance (the gate reads it)',
  '55000 PARTNER_AGREEMENT_IMMUTABLE | 55000 PARTNER_AGREEMENT_IMMUTABLE',
  pg_temp.owner_try('update partner.agreement_versions set is_active = true, title = ''Another Title'' where version = ''1.0''')
  || ' | ' || pg_temp.owner_try('update partner.agreement_versions set is_active = true, requires_reacceptance = false where version = ''1.0'''));
rollback to savepoint rules;
select pg_temp.expect('6h acceptances_guard: an owner insert with another hash', 'HP422 AGREEMENT_HASH_MISMATCH',
  pg_temp.owner_try(format('insert into partner.agreement_acceptances (member_id, account_id, version, body_sha256, member_type_at_acceptance) values (%L, %L, ''1.0'', %L, ''master'')', pg_temp.member_of(201), pg_temp.id(201), repeat('a', 64))));
savepoint rules;
select pg_temp.expect('6i record_event: a Kobo key on a team event and a non-flat value refused; a Kobo key on a finance event admitted',
  '22023 PARTNER_EVENT_KOBO_ON_TEAM | 22023 PARTNER_EVENT_DETAILS_NOT_FLAT | ok',
  pg_temp.owner_try(format('select partner.record_event(''platform'', %L, null, %L, ''team'', ''member.updated'', ''member'', null, ''{"earnedKobo": 5}'')', pg_temp.id(1), pg_temp.member_of(201)))
  || ' | ' || pg_temp.owner_try(format('select partner.record_event(''platform'', %L, null, %L, ''team'', ''member.updated'', ''member'', null, ''{"ids": [1]}'')', pg_temp.id(1), pg_temp.member_of(201)))
  || ' | ' || pg_temp.owner_try(format('select partner.record_event(''system'', null, null, %L, ''finance'', ''commission.created'', ''commission'', null, ''{"amountKobo": 5}'')', pg_temp.member_of(201))));
select set_config('app.correlation_id', '', true) as cleared \gset
select pg_temp.expect('6i record_event without a correlation id: refused (an event always carries its audit row''s)',
  'HP403 PARTNER_NOT_ALLOWED',
  pg_temp.owner_try(format('select partner.record_event(''system'', null, null, %L, ''finance'', ''commission.created'', ''commission'', null, ''{"amountKobo": 5}'')', pg_temp.member_of(201))));
rollback to savepoint rules;

-- Helpers for the behaviour cases. Invitation n has token HMAC h('t' || n) and code HMAC h('c' || n), key version v1.
create function pg_temp.account(n integer, name text, email text, made timestamptz default clock_timestamp())
returns uuid language sql as $$
  insert into auth.accounts (id, subject, email, status, created_at, updated_at)
  values (pg_temp.id(n), pg_temp.s(name), email, 'active', made, made) returning id
$$;
create function pg_temp.open_link(label text, n integer, token integer default null, key_version text default 'v1',
  qa_only boolean default false) returns text language sql as $$
  select case answer when 'ok' then pg_temp.v(label)->>'outcome' else answer end
    from (select pg_temp.go(label, 'system:auth',
            format('select to_jsonb(r) from partner.invitation_open(%L, %L, null, null, %L, %L) r', pg_temp.id(n),
                   pg_temp.h('t' || coalesce(token, n)), key_version, qa_only)) as answer) called
$$;
create function pg_temp.open_code(label text, email text, code integer, qa_only boolean default false)
returns text language sql as $$
  select case answer when 'ok' then pg_temp.v(label)->>'outcome' else answer end
    from (select pg_temp.go(label, 'system:auth',
            format('select to_jsonb(r) from partner.invitation_open(null, null, %L, %L, ''v1'', %L) r', email,
                   pg_temp.h('c' || code), qa_only)) as answer) called
$$;
create function pg_temp.take(label text, n integer, account integer, mode text, qa_only boolean default false)
returns text language sql as $$
  select pg_temp.go(label, 'system:auth',
    format('select to_jsonb(r) from partner.invitation_accept(%L, %L, %L, %L) r', pg_temp.id(n), pg_temp.id(account),
           mode, qa_only))
$$;
create function pg_temp.invite(label text, master text, body jsonb, n integer) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(master),
    format('select partner.member_invite(%L::jsonb, %L, %L, %L, ''v1'', %L, %L)', body, pg_temp.id(n),
           pg_temp.h('t' || n), pg_temp.h('c' || n), pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.resend(label text, master text, member uuid, email text, n integer) returns text
language sql as $$
  select pg_temp.go(label, pg_temp.s(master),
    format('select partner.invitation_resend(%L, %L, %L, %L, %L, ''v1'', %L, %L)', member, email, pg_temp.id(n),
           pg_temp.h('t' || n), pg_temp.h('c' || n), pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.admin_resend(label text, admin text, member uuid, email text, n integer,
  qa_only boolean default false) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(admin),
    format('select partner.admin_invitation_resend(%L, %L, %L, %L, %L, ''v1'', %L, %L, %L)', member, email,
           pg_temp.id(n), pg_temp.h('t' || n), pg_temp.h('c' || n), qa_only, pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.call(label text, name text, statement text) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(name), statement)
$$;
create function pg_temp.update_member(label text, admin text, member uuid, changes jsonb) returns text
language sql as $$
  select pg_temp.go(label, pg_temp.s(admin), format('select partner.admin_member_update(%L, %L::jsonb, %s, %L, %L)',
    member, changes, (select row_version from partner.members where id = member), pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.publish(label text, version text, requires boolean) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s('super'),
    format('select partner.admin_agreement_publish(%L, %L, current_date, %L, %L, %L, %L)', version,
           'Aggregator Participation Agreement ' || version, 'Body of version ' || version || ' (fictional).',
           requires, pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.activate(label text, version text) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s('super'), format('select partner.admin_agreement_activate(%L, %L, %L)', version,
    pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.member_named(name text) returns uuid language sql as $$
  select id from partner.members where full_name = name
$$;

-- 7. Session functions (6.2 #1-#3): no actor, no app.* setting.
select pg_temp.expect('7a session_member: M1 (10 master codes, no master), A2 (7 codes, M2''s name), F3, QM (QA)',
  'master 10 null f f | field 7 Bola Adeyemi f f | field 7 null f f | master 10 null f t',
  concat_ws(' | ',
    (select concat_ws(' ', r.member_type, cardinality(r.permissions), coalesce(r.reporting_master_name, 'null'), r.agreement_accepted, r.is_qa) from partner.session_member(pg_temp.id(201)) r),
    (select concat_ws(' ', r.member_type, cardinality(r.permissions), coalesce(r.reporting_master_name, 'null'), r.agreement_accepted, r.is_qa) from partner.session_member(pg_temp.id(203)) r),
    (select concat_ws(' ', r.member_type, cardinality(r.permissions), coalesce(r.reporting_master_name, 'null'), r.agreement_accepted, r.is_qa) from partner.session_member(pg_temp.id(204)) r),
    (select concat_ws(' ', r.member_type, cardinality(r.permissions), coalesce(r.reporting_master_name, 'null'), r.agreement_accepted, r.is_qa) from partner.session_member(pg_temp.id(206)) r)));
select pg_temp.expect('7a the codes, sorted',
  '{partner.agreement.accept,partner.earnings.read,partner.lead.read,partner.lead.write,partner.report.read,partner.self.read,partner.self.write,partner.team.invite,partner.team.read,partner.team.write}',
  (select r.permissions::text from partner.session_member(pg_temp.id(201)) r));
select pg_temp.as_actor(null) as cleared \gset
select set_config('app.correlation_id', '', true) as cleared, set_config('app.purpose_of_use', '', true) as cleared \gset
select pg_temp.expect('7a no row for X (inactive), A4 (its master inactive) or the admin (no member), every app.* empty',
  '0 0 0', concat_ws(' ', (select count(*) from partner.session_member(pg_temp.id(205))),
                     (select count(*) from partner.session_member(pg_temp.id(207))),
                     (select count(*) from partner.session_member(pg_temp.id(1)))));
savepoint disabled;
update auth.accounts set disabled_until = clock_timestamp() + interval '1 hour' where id = pg_temp.id(204);
update auth.accounts set status = 'disabled' where id = pg_temp.id(203);
select pg_temp.expect('7a no row for an account disabled until later, or disabled', '0 0',
  (select count(*) from partner.session_member(pg_temp.id(204))) || ' '
  || (select count(*) from partner.session_member(pg_temp.id(203))));
rollback to savepoint disabled;
select pg_temp.expect('7b account_is_partner: X yes, the admin no; invitation_email whatever the status, null for none',
  't f e2-m1@example.test null',
  concat_ws(' ', partner.account_is_partner(pg_temp.id(205)), partner.account_is_partner(pg_temp.id(1)),
            partner.invitation_email(pg_temp.id(101)), coalesce(partner.invitation_email(pg_temp.id(999)), 'null')));
select pg_temp.expect('7b the patient login''s lookup is as E2 found it', :'find_patient_before',
  (select md5(prosrc) from pg_proc where proname = 'find_patient_account'
     and pronamespace = 'auth'::regnamespace limit 1));

-- 8. The agreement gate (contract 13). Seeded: 1.0, inactive.
select pg_temp.expect('8a no active version: every gated function answers 428 NO_ACTIVE_AGREEMENT',
  repeat('HP428 PARTNER_AGREEMENT_REQUIRED {"reason": "NO_ACTIVE_AGREEMENT"} | ', 6) || 'HP428 PARTNER_AGREEMENT_REQUIRED {"reason": "NO_ACTIVE_AGREEMENT"}',
  concat_ws(' | ',
    pg_temp.call('8a', 'm1', 'select partner.members_list(null, 1, 20)'),
    pg_temp.call('8a', 'm1', format('select partner.member_get(%L)', pg_temp.member_of(201))),
    pg_temp.invite('8a invite', 'm1', '{"fullName": "Ike Agent", "email": "e2-a1@example.test"}', 109),
    pg_temp.call('8a', 'm1', format('select partner.member_update(%L, ''{"phone": "1"}'', 1, %L, %L)', pg_temp.member_of(201), pg_temp.k('8a update'), pg_temp.h('8a update'))),
    pg_temp.resend('8a resend', 'm1', pg_temp.member_of(201), 'e2-m1@example.test', 109),
    pg_temp.call('8a', 'm1', 'select partner.team_performance()'),
    pg_temp.call('8a', 'm1', 'select partner.activity_list(1, 20)')));
select pg_temp.expect('8a the gate-free functions: me (reason NO_ACTIVE_AGREEMENT, no current version), the agreement 404, accept 409',
  'ok NO_ACTIVE_AGREEMENT null true | HP404 NO_ACTIVE_AGREEMENT | HP409 AGREEMENT_NOT_CURRENT',
  pg_temp.call('me m1', 'm1', 'select partner.me()') || ' ' || (pg_temp.v('me m1')->'agreement'->>'reason') || ' '
  || coalesce(pg_temp.v('me m1')->'agreement'->>'currentVersion', 'null') || ' '
  || (pg_temp.v('me m1')->'agreement'->>'required')
  || ' | ' || pg_temp.call('8a', 'm1', 'select partner.agreement_current()')
  || ' | ' || pg_temp.accept('8a accept', 'm1', '1.0'));
select pg_temp.expect('8b agreement not required: the gate is open for everyone; back to required',
  'ok ok true ok',
  pg_temp.call('8b off', 'super', format('select partner.admin_settings_put(%L, 1, %L, %L)',
    '{"organizationName": "Health ID", "supportEmail": "", "agreementRequired": false}', pg_temp.k('8b off'), pg_temp.h('8b off')))
  || ' ' || pg_temp.call('8b', 'm1', 'select partner.members_list(null, 1, 20)')
  || ' ' || pg_temp.q(format('select r.agreement_accepted::text from partner.session_member(%L) r', pg_temp.id(204)))
  || ' ' || pg_temp.call('8b on', 'super', format('select partner.admin_settings_put(%L, 2, %L, %L)',
    '{"organizationName": "Health ID", "supportEmail": "", "agreementRequired": true}', pg_temp.k('8b on'), pg_temp.h('8b on'))));
savepoint first_version;
select pg_temp.expect('8b the first version activated (the lowest active sequence) sets R even without re-acceptance: accepting it opens the gate',
  'ok ok HP428 PARTNER_AGREEMENT_REQUIRED {"reason": "NOT_ACCEPTED"} ok true',
  pg_temp.publish('8b publish', '2.0', false) || ' ' || pg_temp.activate('8b activate', '2.0') || ' '
  || pg_temp.call('8b', 'm1', 'select partner.members_list(null, 1, 20)') || ' ' || pg_temp.accept('8b accept', 'm1', '2.0') || ' '
  || pg_temp.q(format('select partner.gate_open(%L)::text', pg_temp.member_of(201))));
rollback to savepoint first_version;
select pg_temp.expect('8c 1.0 activated: not accepted yet', 'ok HP428 PARTNER_AGREEMENT_REQUIRED {"reason": "NOT_ACCEPTED"}',
  pg_temp.activate('activate 1.0', '1.0') || ' ' || pg_temp.call('8c', 'm1', 'select partner.members_list(null, 1, 20)'));
select pg_temp.expect('8c another hash 422; a version that is not current 409',
  'HP422 AGREEMENT_HASH_MISMATCH | HP409 AGREEMENT_NOT_CURRENT',
  pg_temp.call('8c', 'm1', format('select partner.agreement_accept(''1.0'', %L, %L, %L)', repeat('0', 64), pg_temp.k('8c sha'), pg_temp.h('8c sha')))
  || ' | ' || pg_temp.call('8c', 'm1', format('select partner.agreement_accept(''0.9'', %L, %L, %L)', pg_temp.sha('1.0'), pg_temp.k('8c v'), pg_temp.h('8c v'))));
select pg_temp.expect('8c M1 accepts 1.0: the envelope', 'ok 1.0 false | e2-m1@example.test 1.0 Aggregator Participation Agreement '
  || pg_temp.sha('1.0') || ' | ' || pg_temp.member_of(201),
  pg_temp.accept('accept m1', 'm1', '1.0') || ' ' || (pg_temp.v('accept m1')->'body'->>'version') || ' '
  || (pg_temp.v('accept m1')->'body'->>'replayed') || ' | '
  || concat_ws(' ', pg_temp.v('accept m1')->'notify'->'partner'->>'recipient', pg_temp.v('accept m1')->'notify'->'partner'->>'version',
               pg_temp.v('accept m1')->'notify'->'partner'->>'title', pg_temp.v('accept m1')->'notify'->'partner'->>'bodySha256')
  || ' | ' || (pg_temp.v('accept m1')->'notify'->'ops'->>'memberId'));
select pg_temp.expect('8c the acceptance row: M1''s account, the hash, master, no reporting master; the gate open',
  pg_temp.id(201) || ' ' || pg_temp.sha('1.0') || ' master null true',
  (select concat_ws(' ', account_id, body_sha256, member_type_at_acceptance, coalesce(reporting_master_member_id::text, 'null'))
     from partner.agreement_acceptances where member_id = pg_temp.member_of(201))
  || ' ' || partner.gate_open(pg_temp.member_of(201)));
select pg_temp.v('accept m1')->>'notify' as notify_first, pg_temp.v('accept m1')->'body'->>'acceptanceId' as acceptance_first \gset
select pg_temp.expect('8c again with a new key: 409; the same key: a replay with the same acceptance and notify',
  'HP409 AGREEMENT_ALREADY_ACCEPTED | ok true same same',
  pg_temp.accept('accept m1 again', 'm1', '1.0') || ' | ' || pg_temp.accept('accept m1', 'm1', '1.0') || ' '
  || (pg_temp.v('accept m1')->'body'->>'replayed') || ' '
  || case when pg_temp.v('accept m1')->>'notify' = :'notify_first' then 'same' else 'differs' end || ' '
  || case when pg_temp.v('accept m1')->'body'->>'acceptanceId' = :'acceptance_first' then 'same' else 'differs' end);
select pg_temp.expect('8c A2, F3, M2 and QM accept 1.0; A2''s reporting master is M2', 'ok ok ok ok ' || pg_temp.member_of(202),
  pg_temp.accept('accept a2', 'a2', '1.0') || ' ' || pg_temp.accept('accept f3', 'f3', '1.0') || ' '
  || pg_temp.accept('accept m2', 'm2', '1.0') || ' ' || pg_temp.accept('accept qm', 'qm', '1.0') || ' '
  || pg_temp.q(format('select reporting_master_member_id::text from partner.agreement_acceptances where member_id = %L', pg_temp.member_of(203))));
select pg_temp.expect('6b UPDATE and DELETE refused on the acceptances too', '55000 55000',
  left(pg_temp.owner_try('update partner.agreement_acceptances set version = version'), 5) || ' '
  || left(pg_temp.owner_try('delete from partner.agreement_acceptances'), 5));
select pg_temp.expect('8d 2.0 without re-acceptance: current 2.0, M1 still open, 1.0 no longer current',
  'ok ok 2.0 true HP409 AGREEMENT_NOT_CURRENT',
  pg_temp.publish('publish 2.0', '2.0', false) || ' ' || pg_temp.activate('activate 2.0', '2.0') || ' '
  || pg_temp.q('select version from partner.agreement_versions where is_active order by sequence desc limit 1') || ' '
  || pg_temp.q(format('select partner.gate_open(%L)::text', pg_temp.member_of(201))) || ' '
  || pg_temp.accept('8d accept 1.0', 'f3', '1.0'));
select pg_temp.expect('8d 3.0 with re-acceptance: closed NOT_ACCEPTED until it is accepted',
  'ok ok HP428 PARTNER_AGREEMENT_REQUIRED {"reason": "NOT_ACCEPTED"} ok ok',
  pg_temp.publish('publish 3.0', '3.0', true) || ' ' || pg_temp.activate('activate 3.0', '3.0') || ' '
  || pg_temp.call('8d', 'm1', 'select partner.members_list(null, 1, 20)') || ' ' || pg_temp.accept('accept m1 3.0', 'm1', '3.0')
  || ' ' || pg_temp.call('8d', 'm1', 'select partner.members_list(null, 1, 20)'));
select pg_temp.expect('8e 5.0 before 4.0: 4.0 is out of sequence, 5.0 again is active, an unknown version 404',
  'ok ok ok HP409 AGREEMENT_SEQUENCE HP409 AGREEMENT_ALREADY_ACTIVE HP404 AGREEMENT_NOT_FOUND',
  pg_temp.publish('publish 4.0', '4.0', false) || ' ' || pg_temp.publish('publish 5.0', '5.0', false) || ' '
  || pg_temp.activate('activate 5.0', '5.0') || ' ' || pg_temp.activate('activate 4.0', '4.0') || ' '
  || pg_temp.activate('activate 5.0 again', '5.0') || ' ' || pg_temp.activate('activate unknown', 'zz'));
select pg_temp.expect('8e publish an existing version 409; a bad version 400; a blank title 400',
  'HP409 AGREEMENT_VERSION_EXISTS | HP400 VALIDATION_FAILED {"field": "version"} | HP400 VALIDATION_FAILED {"field": "title"}',
  pg_temp.publish('publish 1.0', '1.0', false) || ' | ' || pg_temp.publish('publish bad', ' x', false) || ' | '
  || pg_temp.call('8e', 'super', format('select partner.admin_agreement_publish(''6.0'', '' '', current_date, ''Body'', true, %L, %L)', pg_temp.k('8e title'), pg_temp.h('8e title'))));
savepoint padded;
select pg_temp.expect('8e a published body is stored btrimmed, and its hash is the stored body''s',
  'ok [Padded body (fictional).] true',
  pg_temp.call('8e padded', 'super', format('select partner.admin_agreement_publish(''6.0'', ''Padded'', current_date, %L, true, %L, %L)', '  Padded body (fictional).  ', pg_temp.k('8e padded'), pg_temp.h('8e padded')))
  || ' ' || pg_temp.q('select ''['' || body_markdown || '']'' from partner.agreement_versions where version = ''6.0''')
  || ' ' || pg_temp.q('select (body_sha256 = encode(sha256(convert_to(body_markdown, ''UTF8'')), ''hex'') and body_sha256 = ' || quote_literal(pg_temp.v('8e padded')->>'bodySha256') || ')::text from partner.agreement_versions where version = ''6.0'''));
rollback to savepoint padded;
select pg_temp.expect('6g the guard: an active version never goes back; activation out of sequence (the guard''s own 409)',
  '55000 PARTNER_AGREEMENT_IMMUTABLE | HP409 AGREEMENT_SEQUENCE',
  pg_temp.owner_try('update partner.agreement_versions set is_active = false where version = ''1.0''')
  || ' | ' || pg_temp.owner_try('update partner.agreement_versions set is_active = true where version = ''4.0'''));
select pg_temp.expect('8f the others accept the current version (5.0) and their gate opens', 'ok ok ok ok t t t t',
  pg_temp.accept('accept a2 5.0', 'a2', '5.0') || ' ' || pg_temp.accept('accept f3 5.0', 'f3', '5.0') || ' '
  || pg_temp.accept('accept m2 5.0', 'm2', '5.0') || ' ' || pg_temp.accept('accept qm 5.0', 'qm', '5.0') || ' '
  || pg_temp.q(format('select concat_ws('' '', partner.gate_open(%L), partner.gate_open(%L), partner.gate_open(%L), partner.gate_open(%L))',
       pg_temp.member_of(203), pg_temp.member_of(204), pg_temp.member_of(202), pg_temp.member_of(206))));

-- 7 (continued). Invitations (6.2 #4-#6), as system:auth.
select pg_temp.expect('7c M1 invites A1: field, under M1, not QA, manual, made by M1''s account; the envelope',
  'ok field ' || pg_temp.member_of(201) || ' f manual ' || pg_temp.id(201) || ' | false false e2-a1@example.test field 1',
  pg_temp.invite('a1', 'm1', '{"fullName": " Ike Agent ", "email": "E2-A1@example.test", "phone": "0801", "state": "Lagos", "city": "Yaba", "address": "2 Suite Close"}', 110)
  || ' ' || pg_temp.q('select concat_ws('' '', member_type, parent_member_id, is_qa, source, created_by_account_id) from partner.members where full_name = ''Ike Agent''')
  || ' | ' || concat_ws(' ', pg_temp.v('a1')->'body'->>'invitationSent', pg_temp.v('a1')->'body'->>'replayed',
                        pg_temp.v('a1')->'notify'->>'recipient', pg_temp.v('a1')->'notify'->>'memberType',
                        pg_temp.v('a1')->'notify'->>'sendCount'));
select pg_temp.expect('7c the link: opened, the inviter M1, the address, no account uses it',
  'opened field Ike Agent Ada Okafor e2-a1@example.test false',
  pg_temp.open_link('open a1', 110) || ' ' || concat_ws(' ', pg_temp.v('open a1')->>'member_type',
    pg_temp.v('open a1')->>'member_name', pg_temp.v('open a1')->>'inviter_name', pg_temp.v('open a1')->>'email',
    pg_temp.v('open a1')->>'link_required'));
select pg_temp.expect('7c an admin''s invitation names the organisation; an address an account uses needs the link',
  'ok opened Health ID true',
  pg_temp.create_member('m n2', 'super', '{"fullName": "Jumoke Review", "email": "e2-review@example.test", "memberType": "field"}', 121)
  || ' ' || pg_temp.open_link('open n2', 121) || ' ' || (pg_temp.v('open n2')->>'inviter_name') || ' '
  || (pg_temp.v('open n2')->>'link_required'));
select pg_temp.expect('7c a wrong token, a wrong key version, an unknown id: not_found, nothing counted',
  'not_found not_found not_found 0',
  concat_ws(' ', pg_temp.open_link('7c', 110, 999), pg_temp.open_link('7c', 110, null, 'v2'), pg_temp.open_link('7c', 999),
            pg_temp.q(format('select failed_attempts from partner.invitations where id = %L', pg_temp.id(110)))));
select pg_temp.expect('7d by code: opened; a wrong code: not_found, counted', 'opened not_found 1',
  concat_ws(' ', pg_temp.open_code('7d', ' E2-A1@example.test', 110), pg_temp.open_code('7d', 'e2-a1@example.test', 999),
            pg_temp.q(format('select failed_attempts from partner.invitations where id = %L', pg_temp.id(110)))));
select pg_temp.expect('7d the fifth wrong code answers locked; then the right code and the link answer locked',
  'not_found not_found not_found locked 5 locked locked',
  concat_ws(' ', pg_temp.open_code('7d', 'e2-a1@example.test', 998), pg_temp.open_code('7d', 'e2-a1@example.test', 997),
            pg_temp.open_code('7d', 'e2-a1@example.test', 996), pg_temp.open_code('7d', 'e2-a1@example.test', 995),
            pg_temp.q(format('select failed_attempts from partner.invitations where id = %L', pg_temp.id(110))),
            pg_temp.open_code('7d', 'e2-a1@example.test', 110), pg_temp.open_link('7d', 110)));
select pg_temp.expect('7d a sixth wrong code: locked, not counted again', 'locked 5',
  pg_temp.open_code('7d sixth', 'e2-a1@example.test', 994) || ' '
  || pg_temp.q(format('select failed_attempts from partner.invitations where id = %L', pg_temp.id(110))));
select pg_temp.expect('7h a locked invitation is not accepted', 'HP429 INVITATION_LOCKED',
  (select pg_temp.take('7h', 110, 220, 'new_account') from (select pg_temp.account(220, 'a1', 'e2-a1@example.test')) made));
select pg_temp.expect('7d M1 resends: a new invitation (send 2), the locked one cancelled, the new one opens',
  'ok cancelled 2 opened',
  pg_temp.resend('resend a1', 'm1', pg_temp.member_named('Ike Agent'), 'e2-a1@example.test', 111) || ' '
  || pg_temp.q(format('select status from partner.invitations where id = %L', pg_temp.id(110))) || ' '
  || pg_temp.q(format('select send_count from partner.invitations where id = %L', pg_temp.id(111))) || ' '
  || pg_temp.open_link('7d', 111));
select pg_temp.expect('7e used: an accepted invitation and a cancelled one', 'used used',
  pg_temp.open_link('7e', 101) || ' ' || pg_temp.open_link('7e', 110));
\if :e2_superuser
reset role;
set local session_replication_role = replica;
update partner.invitations set created_at = created_at - interval '25 hours', expires_at = expires_at - interval '25 hours'
 where id = pg_temp.id(121);
set local session_replication_role = origin;
set local role :"e2_owner";
select pg_temp.expect('7e past its expiry: expired, and the row is set expired; accepting it is 410',
  'expired expired HP410 INVITATION_EXPIRED',
  pg_temp.open_link('7e', 121) || ' ' || pg_temp.q(format('select status from partner.invitations where id = %L', pg_temp.id(121))) || ' '
  || pg_temp.take('7e', 121, 4, 'signed_in'));
\endif
select pg_temp.expect('7f QA only: a non-QA invitation 503 with nothing counted; a QA one is served',
  'HP503 PARTNER_UNAVAILABLE 0 | ok opened',
  pg_temp.open_link('7f', 111, null, 'v1', true) || ' ' || (select failed_attempts from partner.invitations where id = pg_temp.id(111))
  || ' | ' || pg_temp.invite('qa1', 'qm', '{"fullName": "QA Agent Suite", "email": "earn+agent1@healthidentitydirectory.com"}', 130)
  || ' ' || pg_temp.open_link('7f qa', 130, null, 'v1', true));
select pg_temp.expect('7f QA only: a wrong code or token for an invitation that is not QA answers not_found, nothing counted (as an unknown address)',
  'not_found not_found 0 | not_found',
  pg_temp.open_code('7f code', 'e2-a1@example.test', 999, true) || ' ' || pg_temp.open_code('7f none', 'e2-nobody@example.test', 999, true)
  || ' ' || (select failed_attempts from partner.invitations where id = pg_temp.id(111))
  || ' | ' || pg_temp.open_link('7f link', 111, 999, 'v1', true));
select pg_temp.expect('7g exactly one pair: both, or neither, is 400', 'HP400 VALIDATION_FAILED | HP400 VALIDATION_FAILED',
  pg_temp.go('7g', 'system:auth', format('select to_jsonb(r) from partner.invitation_open(%L, %L, ''e2-a1@example.test'', %L, ''v1'', false) r',
    pg_temp.id(111), pg_temp.h('t111'), pg_temp.h('c111')))
  || ' | ' || pg_temp.go('7g', 'system:auth', 'select to_jsonb(r) from partner.invitation_open(null, null, null, null, ''v1'', false) r'));
select pg_temp.rows() as rows_before \gset
select pg_temp.account(208, 'a5', 'e2-a5@example.test') as a5_account \gset
select pg_temp.rows() as rows_before \gset
select pg_temp.expect('7h refusals: unknown, used, QA only, another address, another member''s account, an inactive master',
  'HP404 INVITATION_NOT_FOUND | HP409 INVITATION_USED | HP503 PARTNER_UNAVAILABLE | HP403 INVITATION_EMAIL_MISMATCH | HP422 PARENT_NOT_ACTIVE_MASTER',
  concat_ws(' | ', pg_temp.take('7h', 999, 220, 'new_account'), pg_temp.take('7h', 110, 220, 'new_account'),
            pg_temp.take('7h', 111, 220, 'new_account', true), pg_temp.take('7h', 111, 1, 'signed_in'),
            pg_temp.take('7h', 190, 208, 'new_account')));
savepoint other_account;
update auth.accounts set email = 'e2-a1-old@example.test' where id = pg_temp.id(220);
update auth.accounts set email = 'e2-a1@example.test' where id = pg_temp.id(202);
select pg_temp.expect('7h an account another member has: 409', 'HP409 ACCOUNT_ALREADY_PARTNER',
  pg_temp.take('7h', 111, 202, 'signed_in'));
rollback to savepoint other_account;
-- Signed in: a patient-only account, the wrong side either way, a demo account; new account: not new, or not bare.
select pg_temp.expect('7h made: N3 (a patient-only address), QA2, N4', 'ok ok ok',
  pg_temp.create_member('m n3', 'super', '{"fullName": "Kemi Patient", "email": "e2-n3@example.test", "memberType": "field"}', 122)
  || ' ' || pg_temp.invite('qa2', 'qm', '{"fullName": "QA Agent Two", "email": "earn+agent2@healthidentitydirectory.com"}', 131)
  || ' ' || pg_temp.create_member('m n4', 'super', '{"fullName": "Lola New", "email": "e2-n4@example.test", "memberType": "field"}', 123));
select pg_temp.account(209, 'n3', 'e2-n3@example.test') as n3_account \gset
select pg_temp.account(210, 'qa2', 'earn+agent2@healthidentitydirectory.com') as qa2_account \gset
select pg_temp.account(211, 'n4', 'e2-n4@example.test', now() - interval '1 day') as n4_account \gset
select pg_temp.rows() as rows_before \gset
\if :e2_superuser
reset role;
set local session_replication_role = replica;
insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name)
values (pg_temp.id(400), pg_temp.id(209), 'HID-E2SUTE', 'Kemi', 'Patient', 'Kemi Patient');
set local session_replication_role = origin;
set local role :"e2_owner";
select pg_temp.expect('7h signed in with a patient-only account: 403 (Q-D9)', 'HP403 ACCOUNT_NOT_ELIGIBLE',
  pg_temp.take('7h', 122, 209, 'signed_in'));
\endif
select pg_temp.expect('7h signed in: a QA member with an account that is not QA, 403', 'HP403 ACCOUNT_NOT_ELIGIBLE',
  pg_temp.take('7h', 131, 210, 'signed_in'));
-- N2's invitation (expired in 7e) open again for these cases.
\if :e2_superuser
reset role;
set local session_replication_role = replica;
update partner.invitations set created_at = now(), expires_at = now() + interval '24 hours', status = 'pending'
 where id = pg_temp.id(121);
set local session_replication_role = origin;
set local role :"e2_owner";
\endif
savepoint side;
insert into identity.sealed_qa_members (member_kind, member_id) values ('account', pg_temp.id(4));
select pg_temp.expect('7h signed in: a member that is not QA with a QA account, 403', 'HP403 ACCOUNT_NOT_ELIGIBLE',
  pg_temp.take('7h', 121, 4, 'signed_in'));
rollback to savepoint side;
\if :e2_superuser
savepoint side;
insert into identity.sealed_demo_members (member_kind, member_id) values ('account', pg_temp.id(4));
select pg_temp.expect('7h signed in: a demo account, 403', 'HP403 ACCOUNT_NOT_ELIGIBLE',
  pg_temp.take('7h', 121, 4, 'signed_in'));
rollback to savepoint side;
\endif
select pg_temp.expect('7h new account: one made before this transaction, 403', 'HP403 ACCOUNT_NOT_ELIGIBLE',
  pg_temp.take('7h', 123, 211, 'new_account'));
savepoint side;
update auth.accounts set created_at = clock_timestamp() where id = pg_temp.id(211);
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
values (pg_temp.id(401), pg_temp.id(211), 'Lola New', 'e2-n4@example.test', 'verified', 'doctor');
select pg_temp.expect('7h new account: one with a staff record, 403', 'HP403 ACCOUNT_NOT_ELIGIBLE',
  pg_temp.take('7h', 123, 211, 'new_account'));
rollback to savepoint side;
savepoint side;
update auth.accounts set created_at = clock_timestamp() where id = pg_temp.id(211);
insert into identity.sealed_qa_members (member_kind, member_id) values ('account', pg_temp.id(211));
select pg_temp.expect('7h new account: a QA account, 403', 'HP403 ACCOUNT_NOT_ELIGIBLE',
  pg_temp.take('7h', 123, 211, 'new_account'));
rollback to savepoint side;
savepoint side;
update auth.accounts set created_at = clock_timestamp() where id = pg_temp.id(211);
insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason)
values (pg_temp.id(15), pg_temp.id(211), 'identity_review_admin', 'platform', 'EARN-1 E2 suite: fictional');
select pg_temp.expect('7h new account: one with a platform role, 403', 'HP403 ACCOUNT_NOT_ELIGIBLE',
  pg_temp.take('7h', 123, 211, 'new_account'));
rollback to savepoint side;
\if :e2_superuser
savepoint side;
reset role;
update auth.accounts set created_at = clock_timestamp() where id = pg_temp.id(211);
insert into identity.sealed_demo_members (member_kind, member_id) values ('account', pg_temp.id(211));
set local role :"e2_owner";
select pg_temp.expect('7h new account: a demo account, 403', 'HP403 ACCOUNT_NOT_ELIGIBLE',
  pg_temp.take('7h', 123, 211, 'new_account'));
rollback to savepoint side;
savepoint side;
reset role;
update auth.accounts set created_at = clock_timestamp() where id = pg_temp.id(211);
set local session_replication_role = replica;
insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name)
values (pg_temp.id(402), pg_temp.id(211), 'HID-E2SUTX', 'Lola', 'New', 'Lola New');
set local session_replication_role = origin;
set local role :"e2_owner";
select pg_temp.expect('7h new account: one with a patient record, 403', 'HP403 ACCOUNT_NOT_ELIGIBLE',
  pg_temp.take('7h', 123, 211, 'new_account'));
rollback to savepoint side;
savepoint side;
reset role;
update auth.accounts set created_at = clock_timestamp() where id = pg_temp.id(211);
set local session_replication_role = replica;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, membership_role, app_role,
  migration_hold_reason)
values (pg_temp.id(403), pg_temp.id(404), pg_temp.id(211), pg_temp.id(405), 'staff', 'doctor', 'EARN-1 E2 suite: fictional');
set local session_replication_role = origin;
set local role :"e2_owner";
select pg_temp.expect('7h new account: one with a facility membership, 403', 'HP403 ACCOUNT_NOT_ELIGIBLE',
  pg_temp.take('7h', 123, 211, 'new_account'));
rollback to savepoint side;
\endif
select pg_temp.expect('7h nothing written by any refusal', :'rows_before', pg_temp.rows());
select count(*) as sealed_before from identity.sealed_qa_members \gset
select pg_temp.expect('7i new account for a QA member: sealed QA once; the member linked', 'ok 1 ' || pg_temp.id(221),
  (select pg_temp.take('accept qa1', 130, 221, 'new_account')
     from (select pg_temp.account(221, 'qa1', 'earn+agent1@healthidentitydirectory.com')) made)
  || ' ' || (pg_temp.q('select count(*) from identity.sealed_qa_members')::integer - :sealed_before)
  || ' ' || pg_temp.q('select account_id from partner.members where full_name = ''QA Agent Suite'''));
insert into identity.sealed_qa_members (member_kind, member_id) values ('account', pg_temp.id(210));
select count(*) as sealed_before from identity.sealed_qa_members \gset
select pg_temp.expect('7i signed in: a QA member with a QA account, and a member that is not QA, seal nothing', 'ok ok 0',
  pg_temp.take('accept qa2', 131, 210, 'signed_in') || ' ' || pg_temp.take('accept n2', 121, 4, 'signed_in') || ' '
  || (pg_temp.q('select count(*) from identity.sealed_qa_members')::integer - :sealed_before));
select pg_temp.expect('7i A1 accepts with a new account; session_member answers it (gate closed until it accepts)',
  'ok field Ada Okafor f',
  pg_temp.take('accept a1', 111, 220, 'new_account') || ' '
  || pg_temp.q(format('select concat_ws('' '', r.member_type, r.reporting_master_name, r.agreement_accepted) from partner.session_member(%L) r', pg_temp.id(220))));
select pg_temp.expect('7i A1 and QA1 accept the agreement', 'ok ok',
  pg_temp.accept('accept a1 5.0', 'a1', '5.0') || ' ' || pg_temp.accept('accept qa1 5.0', 'qa1', '5.0'));
select pg_temp.expect('7j send results: delivered, undelivered, on a cancelled row; an unknown id 404',
  'ok ok ok HP404 INVITATION_NOT_FOUND | t 1 1',
  concat_ws(' ', pg_temp.go('7j', 'system:auth', format('select jsonb_build_object(''done'', true) from partner.invitation_send_result(%L, true)', pg_temp.id(130))),
            pg_temp.go('7j', 'system:auth', format('select jsonb_build_object(''done'', true) from partner.invitation_send_result(%L, false)', pg_temp.id(131))),
            pg_temp.go('7j', 'system:auth', format('select jsonb_build_object(''done'', true) from partner.invitation_send_result(%L, false)', pg_temp.id(110))),
            pg_temp.go('7j', 'system:auth', format('select jsonb_build_object(''done'', true) from partner.invitation_send_result(%L, true)', pg_temp.id(999))))
  || ' | ' || pg_temp.q(format('select concat_ws('' '', (select last_sent_at is not null from partner.invitations where id = %L), (select undeliverable_count from partner.invitations where id = %L), (select undeliverable_count from partner.invitations where id = %L))',
                pg_temp.id(130), pg_temp.id(131), pg_temp.id(110))));
select pg_temp.expect('7k the invitation writes refuse any actor but system:auth',
  'HP403 PARTNER_NOT_ALLOWED | HP403 PARTNER_NOT_ALLOWED | HP403 PARTNER_NOT_ALLOWED',
  pg_temp.call('7k', 'm1', format('select to_jsonb(r) from partner.invitation_open(%L, %L, null, null, ''v1'', false) r', pg_temp.id(111), pg_temp.h('t111')))
  || ' | ' || pg_temp.call('7k', 'm1', format('select to_jsonb(r) from partner.invitation_accept(%L, %L, ''new_account'', false) r', pg_temp.id(123), pg_temp.id(201)))
  || ' | ' || pg_temp.call('7k', 'm1', format('select jsonb_build_object(''done'', true) from partner.invitation_send_result(%L, true)', pg_temp.id(111))));
select pg_temp.expect('7l audit_refusal: a partner''s refusal (system row) and an admin''s (platform row); bad action or code 400',
  'ok ok HP400 VALIDATION_FAILED HP400 VALIDATION_FAILED | system ' || pg_temp.id(201) || ' INVITE_LIMIT ' || pg_temp.member_of(201)
  || ' partner-member | platform ' || pg_temp.s('super') || ' EMAIL_IN_USE partner-member',
  concat_ws(' ',
    pg_temp.call('7l partner', 'm1', 'select jsonb_build_object(''done'', true) from partner.audit_refusal(''partner.member.invite'', ''INVITE_LIMIT'', null)'),
    pg_temp.call('7l admin', 'super', 'select jsonb_build_object(''done'', true) from partner.audit_refusal(''admin.partner.member.create'', ''EMAIL_IN_USE'', null)'),
    pg_temp.call('7l', 'super', 'select jsonb_build_object(''done'', true) from partner.audit_refusal(''admin.partner.member.delete'', ''EMAIL_IN_USE'', null)'),
    pg_temp.call('7l', 'super', 'select jsonb_build_object(''done'', true) from partner.audit_refusal(''admin.partner.member.create'', ''bad'', null)'))
  || ' | ' || pg_temp.q('select concat_ws('' '', actor_type, actor_account_id, details->>''code'', details->>''partnerMemberId'', resource_type) from audit.events where correlation_id = (select correlation from pg_temp.e2_saved where label = ''7l partner'')')
  || ' | ' || pg_temp.q('select concat_ws('' '', actor_type, actor_subject, details->>''code'', resource_type) from audit.events where correlation_id = (select correlation from pg_temp.e2_saved where label = ''7l admin'')'));
select pg_temp.expect('7l audit_refusal: the import''s action is no command action (Q-O8 A): 400',
  'HP400 VALIDATION_FAILED',
  pg_temp.call('7l import', 'super', 'select jsonb_build_object(''done'', true) from partner.audit_refusal(''admin.partner.import.load'', ''IMPORT_NOT_ALLOWED'', null)'));
select pg_temp.expect('7l audit_refusal as system:auth for an invitation action: the invitation''s member; an unknown invitation, none',
  'ok ok | ' || pg_temp.member_of(201) || ' ' || pg_temp.id(101) || ' INVITATION_USED | false',
  pg_temp.go('7l accept', 'system:auth', format('select jsonb_build_object(''done'', true) from partner.audit_refusal(''partner.invitation.accept'', ''INVITATION_USED'', %L)', pg_temp.id(101)))
  || ' ' || pg_temp.go('7l unknown', 'system:auth', format('select jsonb_build_object(''done'', true) from partner.audit_refusal(''partner.invitation.open'', ''VALIDATION_FAILED'', %L)', pg_temp.id(999)))
  || ' | ' || pg_temp.q('select concat_ws('' '', details->>''partnerMemberId'', resource_id, details->>''code'') from audit.events where correlation_id = (select correlation from pg_temp.e2_saved where label = ''7l accept'')')
  || ' | ' || pg_temp.q('select (details ? ''partnerMemberId'')::text from audit.events where correlation_id = (select correlation from pg_temp.e2_saved where label = ''7l unknown'')'));

-- 9. Partner functions over the caller matrix (gate open).
savepoint disabled;
update auth.accounts set status = 'disabled' where id = pg_temp.id(204);
select pg_temp.expect('9a caller: X (inactive), A4 (master inactive), the admin (no member), a disabled account: 403',
  repeat('HP403 PARTNER_NOT_ALLOWED | ', 3) || 'HP403 PARTNER_NOT_ALLOWED',
  concat_ws(' | ', pg_temp.call('9a', 'x', 'select partner.me()'), pg_temp.call('9a', 'a4', 'select partner.members_list(null, 1, 20)'),
            pg_temp.call('9a', 'super', 'select partner.me()'), pg_temp.call('9a', 'f3', 'select partner.me()')));
rollback to savepoint disabled;
select pg_temp.expect('9a a field agent may not invite or resend: 403', 'HP403 PARTNER_NOT_ALLOWED | HP403 PARTNER_NOT_ALLOWED',
  pg_temp.invite('9a invite', 'a1', '{"fullName": "No One", "email": "e2-none@example.test"}', 150)
  || ' | ' || pg_temp.resend('9a resend', 'a1', pg_temp.member_named('Ike Agent'), 'e2-a1@example.test', 150));
savepoint shown;
update auth.accounts set email = 'E2-M1-Account@Example.test' where id = pg_temp.id(201);
select pg_temp.expect('9b me: M1 (no reporting master, the account''s email), A1 (M1), F3 (none)',
  'ok e2-m1-account@example.test null Ada Okafor null 10 7',
  pg_temp.call('me m1', 'm1', 'select partner.me()') || ' ' || (pg_temp.v('me m1')->'member'->>'email') || ' '
  || coalesce(pg_temp.v('me m1')->>'reportingMaster', 'null') || ' '
  || (select coalesce(pg_temp.v('me a1')->'reportingMaster'->>'name', 'none') from (select pg_temp.call('me a1', 'a1', 'select partner.me()')) called)
  || ' ' || (select coalesce(pg_temp.v('me f3')->>'reportingMaster', 'null') from (select pg_temp.call('me f3', 'f3', 'select partner.me()')) called)
  || ' ' || jsonb_array_length(pg_temp.v('me m1')->'permissions') || ' ' || jsonb_array_length(pg_temp.v('me a1')->'permissions'));
rollback to savepoint shown;
select pg_temp.expect('9c members_list: M1 sees itself first, then its agent; A1 sees itself',
  '2 Ada Okafor,Ike Agent | 1 Ike Agent',
  (select (pg_temp.v('list m1')->>'total') || ' ' || (select string_agg(item->>'fullName', ',') from jsonb_array_elements(pg_temp.v('list m1')->'items') item)
     from (select pg_temp.call('list m1', 'm1', 'select partner.members_list(null, 1, 20)')) called)
  || ' | ' || (select (pg_temp.v('list a1')->>'total') || ' ' || (select string_agg(item->>'fullName', ',') from jsonb_array_elements(pg_temp.v('list a1')->'items') item)
     from (select pg_temp.call('list a1', 'a1', 'select partner.members_list(null, 1, 20)')) called));
select pg_temp.expect('9c the row: shown email, type, parent, status, invitation and agreement state, figures, version',
  'e2-a1@example.test field ' || pg_temp.member_of(201) || ' active accepted true 0 0 0 2',
  (select concat_ws(' ', item->>'email', item->>'memberType', item->>'parentMemberId', item->>'status', item->>'invitationStatus',
                    item->>'agreementAccepted', item->>'facilities', item->>'onboarded', item->>'earnedKobo', item->>'rowVersion')
     from jsonb_array_elements(pg_temp.v('list m1')->'items') item where item->>'fullName' = 'Ike Agent'));
select pg_temp.expect('9c filters and paging: status, q (name and email), page 2, page size 0 and 201, an unknown filter',
  '0 | Ike Agent | Ike Agent | 2 2 1 | HP400 VALIDATION_FAILED {"field": "pageSize"} | HP400 VALIDATION_FAILED {"field": "pageSize"} | HP400 VALIDATION_FAILED {"field": "memberType"}',
  concat_ws(' | ',
    (select pg_temp.v('9c')->>'total' from (select pg_temp.call('9c', 'm1', 'select partner.members_list(''{"status": "inactive"}'', 1, 20)')) called),
    (select pg_temp.v('9c')->'items'->0->>'fullName' from (select pg_temp.call('9c', 'm1', 'select partner.members_list(''{"q": "IKE"}'', 1, 20)')) called),
    (select pg_temp.v('9c')->'items'->0->>'fullName' from (select pg_temp.call('9c', 'm1', 'select partner.members_list(''{"q": "e2-a1@"}'', 1, 20)')) called),
    (select concat_ws(' ', pg_temp.v('9c')->>'total', pg_temp.v('9c')->>'page', jsonb_array_length(pg_temp.v('9c')->'items'))
       from (select pg_temp.call('9c', 'm1', 'select partner.members_list(null, 2, 1)')) called),
    pg_temp.call('9c', 'm1', 'select partner.members_list(null, 1, 0)'),
    pg_temp.call('9c', 'm1', 'select partner.members_list(null, 1, 201)'),
    pg_temp.call('9c', 'm1', 'select partner.members_list(''{"memberType": "field"}'', 1, 20)')));
select pg_temp.expect('9d member_get: out of scope is 404, whoever asks',
  repeat('HP404 MEMBER_NOT_FOUND | ', 7) || 'HP404 MEMBER_NOT_FOUND',
  concat_ws(' | ',
    pg_temp.call('9d', 'm1', format('select partner.member_get(%L)', pg_temp.member_of(203))),
    pg_temp.call('9d', 'm1', format('select partner.member_get(%L)', pg_temp.member_of(202))),
    pg_temp.call('9d', 'm1', format('select partner.member_get(%L)', pg_temp.member_of(204))),
    pg_temp.call('9d', 'm1', format('select partner.member_get(%L)', pg_temp.member_of(205))),
    pg_temp.call('9d', 'a1', format('select partner.member_get(%L)', pg_temp.member_of(201))),
    pg_temp.call('9d', 'a1', format('select partner.member_get(%L)', pg_temp.member_of(203))),
    pg_temp.call('9d', 'f3', format('select partner.member_get(%L)', pg_temp.member_of(220))),
    pg_temp.call('9d', 'm1', format('select partner.member_get(%L)', pg_temp.id(999)))));
select pg_temp.expect('9d M1 reads A1 (its address, no finance) and itself (finance, the stand-in''s zeros)',
  'ok 2 Suite Close null | ok {"paidKobo": 0, "earnedKobo": 0, "outstandingKobo": 0}',
  pg_temp.call('get a1', 'm1', format('select partner.member_get(%L)', pg_temp.member_of(220))) || ' '
  || (pg_temp.v('get a1')->>'address') || ' ' || coalesce(pg_temp.v('get a1')->>'finance', 'null')
  || ' | ' || pg_temp.call('get m1', 'm1', format('select partner.member_get(%L)', pg_temp.member_of(201))) || ' '
  || (pg_temp.v('get m1')->>'finance'));
select pg_temp.expect('9e member_update: its own row, and M1 on its agent',
  'ok 0800 000 0001 false | ok Surulere 3',
  pg_temp.call('update m1', 'm1', format('select partner.member_update(%L, ''{"phone": " 0800 000 0001 "}'', %s, %L, %L)',
    pg_temp.member_of(201), (select row_version from partner.members where id = pg_temp.member_of(201)), pg_temp.k('update m1'), pg_temp.h('update m1')))
  || ' ' || (pg_temp.v('update m1')->>'phone') || ' ' || (pg_temp.v('update m1')->>'replayed')
  || ' | ' || pg_temp.call('update a1', 'm1', format('select partner.member_update(%L, ''{"city": "Surulere"}'', %s, %L, %L)',
    pg_temp.member_of(220), (select row_version from partner.members where id = pg_temp.member_of(220)), pg_temp.k('update a1'), pg_temp.h('update a1')))
  || ' ' || (pg_temp.v('update a1')->>'city') || ' ' || (pg_temp.v('update a1')->>'rowVersion'));
select pg_temp.expect('9e refusals: A1 on M1 and M1 on A2 404; notes, email, a blank name 400; a stale version 412; no change 400',
  'HP404 MEMBER_NOT_FOUND | HP404 MEMBER_NOT_FOUND | HP400 VALIDATION_FAILED {"field": "notes"} | HP400 VALIDATION_FAILED {"field": "email"} | HP400 VALIDATION_FAILED {"field": "fullName"} | HP412 VERSION_CONFLICT | HP400 VALIDATION_FAILED {"field": "changes"}',
  concat_ws(' | ',
    pg_temp.call('9e', 'a1', format('select partner.member_update(%L, ''{"city": "X"}'', 1, %L, %L)', pg_temp.member_of(201), pg_temp.k('9e 1'), pg_temp.h('9e 1'))),
    pg_temp.call('9e', 'm1', format('select partner.member_update(%L, ''{"city": "X"}'', 1, %L, %L)', pg_temp.member_of(203), pg_temp.k('9e 2'), pg_temp.h('9e 2'))),
    pg_temp.call('9e', 'm1', format('select partner.member_update(%L, ''{"notes": "X"}'', 1, %L, %L)', pg_temp.member_of(220), pg_temp.k('9e 3'), pg_temp.h('9e 3'))),
    pg_temp.call('9e', 'm1', format('select partner.member_update(%L, ''{"email": "e2-z@example.test"}'', 1, %L, %L)', pg_temp.member_of(220), pg_temp.k('9e 4'), pg_temp.h('9e 4'))),
    pg_temp.call('9e', 'm1', format('select partner.member_update(%L, ''{"fullName": "  "}'', 1, %L, %L)', pg_temp.member_of(220), pg_temp.k('9e 5'), pg_temp.h('9e 5'))),
    pg_temp.call('9e', 'm1', format('select partner.member_update(%L, ''{"city": "X"}'', 1, %L, %L)', pg_temp.member_of(220), pg_temp.k('9e 6'), pg_temp.h('9e 6'))),
    pg_temp.call('9e', 'm1', format('select partner.member_update(%L, ''{}'', 1, %L, %L)', pg_temp.member_of(220), pg_temp.k('9e 7'), pg_temp.h('9e 7')))));
select pg_temp.expect('9e a replay after another update: the current row, replayed', 'ok ok Yaba 4 true',
  pg_temp.call('update a1 2', 'm1', format('select partner.member_update(%L, ''{"city": "Yaba"}'', %s, %L, %L)',
    pg_temp.member_of(220), (select row_version from partner.members where id = pg_temp.member_of(220)), pg_temp.k('update a1 2'), pg_temp.h('update a1 2')))
  || ' ' || pg_temp.call('update a1', 'm1', format('select partner.member_update(%L, ''{"city": "Surulere"}'', 3, %L, %L)',
    pg_temp.member_of(220), pg_temp.k('update a1'), pg_temp.h('update a1')))
  || ' ' || (pg_temp.v('update a1')->>'city') || ' ' || (pg_temp.v('update a1')->>'rowVersion') || ' ' || (pg_temp.v('update a1')->>'replayed'));
savepoint moved;
select pg_temp.expect('9e a replay after the agent moved to another master: 404 to its old master, as member_get',
  'ok HP404 MEMBER_NOT_FOUND HP404 MEMBER_NOT_FOUND',
  pg_temp.update_member('9e move', 'padmin', pg_temp.member_of(220), jsonb_build_object('parentMemberId', pg_temp.member_of(202)))
  || ' ' || pg_temp.call('update a1', 'm1', format('select partner.member_update(%L, ''{"city": "Surulere"}'', 3, %L, %L)',
    pg_temp.member_of(220), pg_temp.k('update a1'), pg_temp.h('update a1')))
  || ' ' || pg_temp.call('9e get', 'm1', format('select partner.member_get(%L)', pg_temp.member_of(220))));
rollback to savepoint moved;
select pg_temp.expect('9f QM invites an address that is not QA: 422; M1 invites an address in use (a member''s, a linked account''s): 409',
  'HP422 QA_ADDRESS_REQUIRED | HP409 EMAIL_IN_USE | HP409 EMAIL_IN_USE',
  pg_temp.invite('9f qa', 'qm', '{"fullName": "Not QA", "email": "e2-notqa@example.test"}', 151)
  || ' | ' || pg_temp.invite('9f member', 'm1', '{"fullName": "Taken", "email": "E2-M2@example.test"}', 152)
  || ' | ' || pg_temp.invite('9f account', 'm1', '{"fullName": "Taken", "email": "e2-review@example.test"}', 153));
select pg_temp.expect('9f M1 invites A6; a replay: notify null, not sent, then sent once delivered',
  'ok | ok true null false | ok true',
  pg_temp.invite('a6', 'm1', '{"fullName": "Ngozi Six", "email": "e2-a6@example.test"}', 140)
  || ' | ' || pg_temp.invite('a6', 'm1', '{"fullName": "Ngozi Six", "email": "e2-a6@example.test"}', 140) || ' '
  || (pg_temp.v('a6')->'body'->>'replayed') || ' ' || coalesce(pg_temp.v('a6')->>'notify', 'null') || ' '
  || (pg_temp.v('a6')->'body'->>'invitationSent')
  || ' | ' || pg_temp.go('9f', 'system:auth', format('select jsonb_build_object(''done'', true) from partner.invitation_send_result(%L, true)', pg_temp.id(140)))
  || ' ' || (select pg_temp.v('a6')->'body'->>'invitationSent' from (select pg_temp.invite('a6', 'm1', '{"fullName": "Ngozi Six", "email": "e2-a6@example.test"}', 140)) called));
select pg_temp.expect('9g resend: A2, F3, itself 404; a linked agent 409; a changed address 412',
  'HP404 MEMBER_NOT_FOUND | HP404 MEMBER_NOT_FOUND | HP404 MEMBER_NOT_FOUND | HP409 ALREADY_ACCEPTED | HP412 VERSION_CONFLICT {"field": "email"}',
  concat_ws(' | ', pg_temp.resend('9g 1', 'm1', pg_temp.member_of(203), 'e2-a2@example.test', 154),
            pg_temp.resend('9g 2', 'm1', pg_temp.member_of(204), 'e2-f3@example.test', 154),
            pg_temp.resend('9g 3', 'm1', pg_temp.member_of(201), 'e2-m1@example.test', 154),
            pg_temp.resend('9g 4', 'm1', pg_temp.member_of(220), 'e2-a1@example.test', 154),
            pg_temp.resend('9g 5', 'm1', pg_temp.member_named('Ngozi Six'), 'e2-other@example.test', 154)));
select pg_temp.expect('9h the per-address cap: a third email in 24 hours is sent, a fourth is refused',
  'ok ok HP429 INVITE_LIMIT',
  pg_temp.resend('9h 1', 'm1', pg_temp.member_named('Ngozi Six'), 'e2-a6@example.test', 141) || ' '
  || pg_temp.resend('9h 2', 'm1', pg_temp.member_named('Ngozi Six'), 'e2-a6@example.test', 142) || ' '
  || pg_temp.resend('9h 3', 'm1', pg_temp.member_named('Ngozi Six'), 'e2-a6@example.test', 143));
savepoint caps;
insert into partner.members (full_name, email, member_type, parent_member_id, created_by_account_id)
select 'Cap Agent ' || n, 'e2-cap' || n || '@example.test', 'field', pg_temp.member_of(202), pg_temp.id(202)
  from generate_series(1, 50) n;
-- 50 pending invitations made more than 24 hours ago and still open, so the daily cap is not what refuses. The
-- expiry CHECK ties expiry to creation (24 hours), so with it every open invitation is also one of the day's 30 and
-- the pending cap is never the first to refuse; the CHECK is dropped for this case only, to reach the pending cap.
alter table partner.invitations drop constraint invitations_expiry_ck;
insert into partner.invitations (id, member_id, email, token_hmac, code_hmac, hmac_key_version, created_at, expires_at,
  send_count, created_by_account_id, created_by_member_id)
select gen_random_uuid(), id, email, pg_temp.h(email), pg_temp.h(email), 'v1', now() - interval '25 hours',
  now() + interval '1 hour', 1, pg_temp.id(202), pg_temp.member_of(202)
  from partner.members where email like 'e2-cap%';
select pg_temp.expect('9h an inviter''s 51st pending invitation is refused', 'HP429 INVITE_LIMIT',
  pg_temp.invite('9h pending', 'm2', '{"fullName": "Cap Over", "email": "e2-capover@example.test"}', 155));
rollback to savepoint caps;
savepoint caps;
insert into partner.members (full_name, email, member_type, parent_member_id, created_by_account_id)
select 'Cap Agent ' || n, 'e2-cap' || n || '@example.test', 'field', pg_temp.member_of(202), pg_temp.id(202)
  from generate_series(1, 30) n;
insert into partner.invitations (id, member_id, email, token_hmac, code_hmac, hmac_key_version, status, created_at,
  expires_at, send_count, created_by_account_id, created_by_member_id)
select gen_random_uuid(), id, email, pg_temp.h(email), pg_temp.h(email), 'v1', 'pending', now(),
  now() + interval '24 hours', 1, pg_temp.id(202), pg_temp.member_of(202)
  from partner.members where email like 'e2-cap%';
update partner.invitations set status = 'cancelled', row_version = row_version + 1 where email like 'e2-cap%';
select pg_temp.expect('9h an inviter''s 31st invitation in 24 hours is refused', 'HP429 INVITE_LIMIT',
  pg_temp.invite('9h daily', 'm2', '{"fullName": "Cap Over", "email": "e2-capover@example.test"}', 155));
rollback to savepoint caps;
savepoint caps;
update partner.invitations set undeliverable_count = undeliverable_count + 10, row_version = row_version + 1
 where id = pg_temp.id(103);
select pg_temp.expect('9h an admin''s sending pauses after 10 undeliverable results in 30 days', 'HP429 INVITE_LIMIT',
  pg_temp.create_member('9h admin', 'super', '{"fullName": "Cap Admin", "email": "e2-capadmin@example.test", "memberType": "field"}', 156));
rollback to savepoint caps;
savepoint caps;
insert into partner.invitations (id, member_id, email, token_hmac, code_hmac, hmac_key_version, status, created_at,
  expires_at, send_count, undeliverable_count, created_by_account_id)
values (pg_temp.id(192), pg_temp.id(304), 'e2-m4@example.test', pg_temp.h('t192'), pg_temp.h('c192'), 'v1', 'expired',
  now() - interval '31 days', now() - interval '31 days' + interval '24 hours', 1, 10, pg_temp.id(1));
select pg_temp.expect('9h undeliverable results older than 30 days do not count', 'ok',
  pg_temp.create_member('9h admin old', 'super', '{"fullName": "Cap Admin", "email": "e2-capadmin@example.test", "memberType": "field"}', 156));
rollback to savepoint caps;
select pg_temp.expect('9i team_performance: M1 and its agents, totalPaidKobo only on its own row; A1 its own row',
  'Ada Okafor 0, Ike Agent null, Ngozi Six null | Ike Agent 0',
  (select string_agg((item->>'fullName') || ' ' || coalesce(item->>'totalPaidKobo', 'null'), ', ')
     from (select pg_temp.call('tp m1', 'm1', 'select partner.team_performance()')) called,
          jsonb_array_elements(pg_temp.v('tp m1')->'items') item)
  || ' | ' || (select string_agg((item->>'fullName') || ' ' || coalesce(item->>'totalPaidKobo', 'null'), ', ')
     from (select pg_temp.call('tp a1', 'a1', 'select partner.team_performance()')) called,
          jsonb_array_elements(pg_temp.v('tp a1')->'items') item));
select partner.record_event('system', null, null, pg_temp.member_of(201), 'finance', 'commission.created', 'commission',
  null, '{"amountKobo": 100}') as finance_event \gset
select pg_temp.expect('9j activity: M1 sees its and its agents'' team events and its finance event, never M2''s or admin-only ones; A1 only its own',
  't t t f f | t f f f',
  (select concat_ws(' ',
     exists (select 1 from jsonb_array_elements(pg_temp.v('act m1')->'items') item where item->>'id' = :'finance_event'),
     exists (select 1 from jsonb_array_elements(pg_temp.v('act m1')->'items') item where item->>'action' = 'member.created' and item->>'actorLabel' = 'Ada Okafor'),
     exists (select 1 from jsonb_array_elements(pg_temp.v('act m1')->'items') item where item->>'action' = 'agreement.accepted' and item->>'actorLabel' = 'Ike Agent'),
     exists (select 1 from jsonb_array_elements(pg_temp.v('act m1')->'items') item where item->>'actorLabel' = 'Bola Adeyemi'),
     exists (select 1 from jsonb_array_elements(pg_temp.v('act m1')->'items') item where item->>'action' in ('agreement.published', 'settings.updated')))
     from (select pg_temp.call('act m1', 'm1', 'select partner.activity_list(1, 200)')) called)
  || ' | ' || (select concat_ws(' ',
     bool_and(item->>'actorLabel' in ('Ike Agent', 'Ada Okafor', 'System')) and count(*) > 0,
     bool_or(item->>'id' = :'finance_event'),
     bool_or(item->'details' ? 'memberType' and item->>'entityId' <> pg_temp.member_of(220)::text),
     bool_or(item->>'scopeKind' = 'finance'))
     from (select pg_temp.call('act a1', 'a1', 'select partner.activity_list(1, 200)')) called,
          jsonb_array_elements(pg_temp.v('act a1')->'items') item));
select partner.record_event('system', null, null, pg_temp.member_of(220), 'finance', 'commission.created', 'commission',
  null, '{"amountKobo": 7}') as agent_finance_event \gset
select pg_temp.expect('9j a master does not see its agent''s finance event (finance is the caller''s own only); the agent does',
  'false true',
  (select exists (select 1 from jsonb_array_elements(pg_temp.v('act m1 finance')->'items') item where item->>'id' = :'agent_finance_event')::text
     from (select pg_temp.call('act m1 finance', 'm1', 'select partner.activity_list(1, 200)')) called)
  || ' ' || (select exists (select 1 from jsonb_array_elements(pg_temp.v('act a1 finance')->'items') item where item->>'id' = :'agent_finance_event')::text
     from (select pg_temp.call('act a1 finance', 'a1', 'select partner.activity_list(1, 200)')) called));

-- 10. Admin functions over the admin roles.
select pg_temp.expect('10a an admin without the partner codes, a partner account: 403 on reads and writes',
  'HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED',
  pg_temp.call('10a', 'review', 'select partner.admin_members_list(null, 1, 20)')
  || ' | ' || pg_temp.create_member('10a review', 'review', '{"fullName": "No", "email": "e2-no@example.test", "memberType": "master"}', 157)
  || ' | ' || pg_temp.call('10a', 'm1', 'select partner.admin_settings_get()'));
select pg_temp.expect('10a the finance admin reads but does not manage',
  'ok ok ok | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED',
  concat_ws(' ', pg_temp.call('10a', 'pfinance', 'select partner.admin_members_list(null, 1, 20)'),
            pg_temp.call('10a', 'pfinance', 'select partner.admin_agreements_list()'),
            pg_temp.call('10a', 'pfinance', 'select partner.admin_events_list(null, 1, 20)'))
  || ' | ' || pg_temp.create_member('10a finance', 'pfinance', '{"fullName": "No", "email": "e2-no@example.test", "memberType": "master"}', 157)
  || ' | ' || pg_temp.call('10a', 'pfinance', format('select partner.admin_agreement_activate(''zz'', %L, %L)', pg_temp.k('10a activate'), pg_temp.h('10a activate')))
  || ' | ' || pg_temp.call('10a', 'pfinance', format('select partner.admin_settings_put(''{}'', 1, %L, %L)', pg_temp.k('10a put'), pg_temp.h('10a put'))));
\if :e2_superuser
savepoint admin_access;
reset role;
delete from auth.role_permissions where role_code = 'partner_admin' and permission_code = 'platform.admin.access';
set local role :"e2_owner";
select pg_temp.expect('10a the partner codes without platform.admin.access: 403', 'HP403 PERMISSION_DENIED',
  pg_temp.call('10a', 'padmin', 'select partner.admin_members_list(null, 1, 20)'));
rollback to savepoint admin_access;
\endif
select pg_temp.expect('10b admin_members_list: QA members only with includeQa; memberId is that member and its agents; status; q; from and to',
  'false | true | Bola Adeyemi,Chidi Eze | Efe Inactive,Funmi Imported | Ike Agent | 0',
  concat_ws(' | ',
    (select bool_or(item->>'isQa' = 'true')::text from (select pg_temp.call('10b', 'padmin', 'select partner.admin_members_list(null, 1, 200)')) called, jsonb_array_elements(pg_temp.v('10b')->'items') item),
    (select bool_or(item->>'isQa' = 'true')::text from (select pg_temp.call('10b', 'padmin', 'select partner.admin_members_list(''{"includeQa": true}'', 1, 200)')) called, jsonb_array_elements(pg_temp.v('10b')->'items') item),
    (select string_agg(item->>'fullName', ',') from (select pg_temp.call('10b', 'padmin', format('select partner.admin_members_list(''{"memberId": "%s"}'', 1, 200)', pg_temp.member_of(202)))) called, jsonb_array_elements(pg_temp.v('10b')->'items') item),
    (select string_agg(item->>'fullName', ',') from (select pg_temp.call('10b', 'padmin', 'select partner.admin_members_list(''{"status": "inactive"}'', 1, 200)')) called, jsonb_array_elements(pg_temp.v('10b')->'items') item),
    (select string_agg(item->>'fullName', ',') from (select pg_temp.call('10b', 'padmin', 'select partner.admin_members_list(''{"q": "ike"}'', 1, 200)')) called, jsonb_array_elements(pg_temp.v('10b')->'items') item),
    (select pg_temp.v('10b')->>'total' from (select pg_temp.call('10b', 'padmin', 'select partner.admin_members_list(''{"from": "2000-01-01", "to": "2000-12-31"}'', 1, 200)')) called)));
select pg_temp.expect('10b a bad date 400; admin_member_get: unknown 404, and A2''s history and acceptances',
  'HP400 VALIDATION_FAILED {"field": "from"} | HP404 MEMBER_NOT_FOUND | ok 1 ' || pg_temp.member_of(202) || ' 1.0,5.0 true',
  pg_temp.call('10b', 'padmin', 'select partner.admin_members_list(''{"from": "2026-02-30"}'', 1, 20)')
  || ' | ' || pg_temp.call('10b', 'padmin', format('select partner.admin_member_get(%L)', pg_temp.id(999)))
  || ' | ' || pg_temp.call('get a2', 'padmin', format('select partner.admin_member_get(%L)', pg_temp.member_of(203))) || ' '
  || jsonb_array_length(pg_temp.v('get a2')->'parentHistory') || ' ' || (pg_temp.v('get a2')->'parentHistory'->0->>'parentMemberId') || ' '
  || (select string_agg(item->>'version', ',') from jsonb_array_elements(pg_temp.v('get a2')->'acceptances') item) || ' '
  || (pg_temp.v('get a2')->>'accountLinked'));
select pg_temp.expect('10c admin_member_create refusals',
  'HP422 PARENT_NOT_ACTIVE_MASTER | HP422 PARENT_NOT_ACTIVE_MASTER | HP422 PARENT_NOT_ACTIVE_MASTER | HP400 VALIDATION_FAILED {"field": "parentMemberId"} | HP422 QA_ADDRESS_REQUIRED | HP503 PARTNER_UNAVAILABLE | HP503 PARTNER_UNAVAILABLE | HP409 EMAIL_IN_USE | HP400 VALIDATION_FAILED {"field": "memberType"}',
  concat_ws(' | ',
    pg_temp.create_member('10c 1', 'padmin', jsonb_build_object('fullName', 'P', 'email', 'e2-p1@example.test', 'memberType', 'field', 'parentMemberId', pg_temp.member_of(204)), 158),
    pg_temp.create_member('10c 2', 'padmin', jsonb_build_object('fullName', 'P', 'email', 'e2-p1@example.test', 'memberType', 'field', 'parentMemberId', pg_temp.member_of(205)), 158),
    pg_temp.create_member('10c 3', 'padmin', jsonb_build_object('fullName', 'P', 'email', 'e2-p1@example.test', 'memberType', 'field', 'parentMemberId', pg_temp.member_of(206)), 158),
    pg_temp.create_member('10c 4', 'padmin', jsonb_build_object('fullName', 'P', 'email', 'e2-p1@example.test', 'memberType', 'master', 'parentMemberId', pg_temp.member_of(201)), 158),
    pg_temp.create_member('10c 5', 'padmin', '{"fullName": "P", "email": "e2-p1@example.test", "memberType": "master", "isQa": true}', 158),
    pg_temp.create_member('10c 6', 'padmin', '{"fullName": "P", "email": "e2-p1@example.test", "memberType": "master"}', 158, true),
    pg_temp.create_member('10c 7', 'padmin', '{"fullName": "P", "email": "e2-p1@example.test", "memberType": "master", "initialRule": {"commissionValue": 500}}', 158),
    pg_temp.create_member('10c 8', 'padmin', '{"fullName": "P", "email": "E2-M2@example.test", "memberType": "master"}', 158),
    pg_temp.create_member('10c 9', 'padmin', '{"fullName": "P", "email": "e2-p1@example.test", "memberType": "agent"}', 158)));
select pg_temp.expect('10c a replay of a create: the first call''s ids, notify null', 'ok true null ' || (pg_temp.v('m m2')->'body'->>'id'),
  pg_temp.create_member('m m2', 'padmin', '{"fullName": "Bola Adeyemi", "email": "e2-m2@example.test", "memberType": "master"}', 102)
  || ' ' || (pg_temp.v('m m2')->'body'->>'replayed') || ' ' || coalesce(pg_temp.v('m m2')->>'notify', 'null') || ' '
  || (pg_temp.v('m m2')->'body'->>'id'));
select pg_temp.expect('10d the address of an unlinked member corrected: its pending invitation cancelled, the new address counted afresh',
  'ok true cancelled ok e2-a6b@example.test',
  pg_temp.update_member('10d email', 'padmin', pg_temp.member_named('Ngozi Six'), '{"email": " E2-A6B@example.test "}') || ' '
  || (pg_temp.v('10d email')->>'email' = 'e2-a6b@example.test')::text || ' '
  || pg_temp.q(format('select status from partner.invitations where id = %L', pg_temp.id(142))) || ' '
  || pg_temp.admin_resend('10d resend', 'padmin', pg_temp.member_named('Ngozi Six'), 'e2-a6b@example.test', 144) || ' '
  || pg_temp.q(format('select email from partner.invitations where id = %L', pg_temp.id(144))));
select pg_temp.expect('10d its events: invitation.cancelled (email_changed) and member.updated (emailChanged), no address',
  'invitation.cancelled {"reason": "email_changed"} | member.updated {"emailChanged": true}',
  (select string_agg(action || ' ' || details::text, ' | ' order by action)
     from partner.events where correlation_id = (select correlation from pg_temp.e2_saved where label = '10d email')));
select pg_temp.expect('10d refusals: a linked member''s address, another member''s address, a master as an agent, a stale version',
  'HP409 ALREADY_ACCEPTED | HP409 EMAIL_IN_USE | HP400 VALIDATION_FAILED {"field": "parentMemberId"} | HP412 VERSION_CONFLICT',
  concat_ws(' | ',
    pg_temp.update_member('10d 1', 'padmin', pg_temp.member_of(220), '{"email": "e2-new@example.test"}'),
    pg_temp.update_member('10d 2', 'padmin', pg_temp.member_named('Ngozi Six'), '{"email": "e2-m2@example.test"}'),
    pg_temp.update_member('10d 3', 'padmin', pg_temp.member_of(202), jsonb_build_object('parentMemberId', pg_temp.member_of(201))),
    pg_temp.go('10d 4', pg_temp.s('padmin'), format('select partner.admin_member_update(%L, ''{"city": "X"}'', 1, %L, %L)', pg_temp.member_of(202), pg_temp.k('10d 4'), pg_temp.h('10d 4')))));
select pg_temp.expect('10d a parent change: a history row valid from the Lagos day, member.parent-changed',
  'ok ' || pg_temp.member_of(201) || ' ' || to_char((clock_timestamp() at time zone 'Africa/Lagos')::date, 'YYYY-MM-DD') || ' 1',
  pg_temp.update_member('10d parent', 'padmin', pg_temp.member_of(203), jsonb_build_object('parentMemberId', pg_temp.member_of(201)))
  || ' ' || pg_temp.q(format('select parent_member_id || '' '' || to_char(valid_from, ''YYYY-MM-DD'') from partner.member_parent_history where member_id = %L order by created_at desc, id desc limit 1', pg_temp.member_of(203)))
  || ' ' || pg_temp.q('select count(*) from partner.events where action = ''member.parent-changed'' and correlation_id = (select correlation from pg_temp.e2_saved where label = ''10d parent'')'));
select pg_temp.expect('10d a master with active agents set inactive: 409 without a disposition; a disposition for an agent 400',
  'HP409 MASTER_HAS_AGENTS | HP400 VALIDATION_FAILED {"field": "agentDisposition"}',
  pg_temp.update_member('10d 5', 'padmin', pg_temp.member_of(201), '{"status": "inactive"}')
  || ' | ' || pg_temp.update_member('10d 6', 'padmin', pg_temp.member_of(220), '{"status": "inactive", "agentDisposition": {"action": "independent"}}'));
savepoint disposition;
select pg_temp.expect('10d reassign to M2: each active agent moved with its history row and event, then M1 inactive',
  'ok 3 3 3 inactive',
  pg_temp.update_member('10d reassign', 'padmin', pg_temp.member_of(201),
    jsonb_build_object('status', 'inactive', 'agentDisposition', jsonb_build_object('action', 'reassign', 'masterId', pg_temp.member_of(202))))
  || ' ' || pg_temp.q(format('select count(*) from partner.members where parent_member_id = %L and full_name in (''Ike Agent'', ''Ngozi Six'', ''Chidi Eze'')', pg_temp.member_of(202)))
  || ' ' || pg_temp.q('select count(*) from partner.events where action = ''member.parent-changed'' and details->>''disposition'' = ''true'' and correlation_id = (select correlation from pg_temp.e2_saved where label = ''10d reassign'')')
  || ' ' || pg_temp.q(format('select count(*) from partner.member_parent_history where parent_member_id = %L and recorded_by_account_id = %L', pg_temp.member_of(202), pg_temp.id(2)))
  || ' ' || pg_temp.q(format('select status from partner.members where id = %L', pg_temp.member_of(201))));
rollback to savepoint disposition;
savepoint disposition;
select pg_temp.expect('10d independent: the agents keep no master', 'ok 0',
  pg_temp.update_member('10d independent', 'padmin', pg_temp.member_of(201), '{"status": "inactive", "agentDisposition": {"action": "independent"}}')
  || ' ' || pg_temp.q(format('select count(*) from partner.members where parent_member_id = %L and status = ''active''', pg_temp.member_of(201))));
rollback to savepoint disposition;
select pg_temp.expect('10d a replay: the current row, replayed', 'ok true',
  pg_temp.update_member('10d parent', 'padmin', pg_temp.member_of(203), jsonb_build_object('parentMemberId', pg_temp.member_of(201)))
  || ' ' || (pg_temp.v('10d parent')->>'replayed'));
-- An agent's own write (member_update, agreement_accept) holds its row and checks its foreign key to its master FOR KEY
-- SHARE. admin_member_update locks the master and then its agents: FOR UPDATE on the master would wait for the agent
-- while the agent waits for it (40P01, measured with two sessions on committed rows). A second session cannot see
-- this transaction's rows, so the case reads the lock clauses.
select pg_temp.expect('10d admin_member_update locks the member and its agents FOR NO KEY UPDATE, never FOR UPDATE',
  '2 0',
  (select (length(prosrc) - length(replace(prosrc, 'for no key update', ''))) / length('for no key update') || ' '
          || (length(prosrc) - length(replace(prosrc, 'for update', ''))) / length('for update')
     from pg_proc where oid = 'partner.admin_member_update(uuid,jsonb,bigint,text,text)'::regprocedure));
select pg_temp.expect('10e admin_invitation_resend refusals; a member never invited (M4, made with the trigger off) gets its first invitation',
  'HP404 MEMBER_NOT_FOUND | HP503 PARTNER_UNAVAILABLE | HP409 ALREADY_ACCEPTED | HP412 VERSION_CONFLICT {"field": "email"} | HP422 PARENT_NOT_ACTIVE_MASTER | ok 1',
  concat_ws(' | ',
    pg_temp.admin_resend('10e 1', 'padmin', pg_temp.id(999), 'e2-x@example.test', 160),
    pg_temp.admin_resend('10e 2', 'padmin', pg_temp.member_named('Ngozi Six'), 'e2-a6b@example.test', 160, true),
    pg_temp.admin_resend('10e 3', 'padmin', pg_temp.member_of(220), 'e2-a1@example.test', 160),
    pg_temp.admin_resend('10e 4', 'padmin', pg_temp.member_named('Ngozi Six'), 'e2-a6@example.test', 160),
    pg_temp.admin_resend('10e 5', 'padmin', pg_temp.id(306), 'e2-a5@example.test', 160),
    pg_temp.admin_resend('10e 6', 'padmin', pg_temp.id(304), 'e2-m4@example.test', 160) || ' '
    || (pg_temp.v('10e 6')->'notify'->>'sendCount')));
select pg_temp.expect('10f agreements, acceptances (QA left out unless asked), settings',
  '1.0,2.0,3.0,4.0,5.0 5.0 | false true | Health ID 3 | HP400 VALIDATION_FAILED {"field": "organizationName"} | HP400 VALIDATION_FAILED {"field": "supportEmail"} | HP412 VERSION_CONFLICT',
  (select (select string_agg(item->>'version', ',') from jsonb_array_elements(pg_temp.v('10f')->'items') item) || ' ' || (pg_temp.v('10f')->>'currentVersion')
     from (select pg_temp.call('10f', 'pfinance', 'select partner.admin_agreements_list()')) called)
  || ' | ' || (select bool_or(item->>'memberName' = 'QA Partner Suite')::text from (select pg_temp.call('10f acc', 'pfinance', 'select partner.admin_acceptances_list(null, 1, 200)')) called, jsonb_array_elements(pg_temp.v('10f acc')->'items') item)
  || ' ' || (select bool_or(item->>'memberName' = 'QA Partner Suite')::text from (select pg_temp.call('10f acc', 'pfinance', 'select partner.admin_acceptances_list(''{"includeQa": true}'', 1, 200)')) called, jsonb_array_elements(pg_temp.v('10f acc')->'items') item)
  || ' | ' || (select concat_ws(' ', pg_temp.v('10f set')->>'organizationName', pg_temp.v('10f set')->>'rowVersion') from (select pg_temp.call('10f set', 'pfinance', 'select partner.admin_settings_get()')) called)
  || ' | ' || pg_temp.call('10f', 'padmin', format('select partner.admin_settings_put(''{"organizationName": " ", "supportEmail": "", "agreementRequired": true}'', 3, %L, %L)', pg_temp.k('10f 1'), pg_temp.h('10f 1')))
  || ' | ' || pg_temp.call('10f', 'padmin', format('select partner.admin_settings_put(''{"organizationName": "Health ID", "supportEmail": "nobody", "agreementRequired": true}'', 3, %L, %L)', pg_temp.k('10f 2'), pg_temp.h('10f 2')))
  || ' | ' || pg_temp.call('10f', 'padmin', format('select partner.admin_settings_put(''{"organizationName": "Health ID", "supportEmail": "", "agreementRequired": true}'', 2, %L, %L)', pg_temp.k('10f 3'), pg_temp.h('10f 3'))));
select pg_temp.expect('10f acceptances filtered by member and version', '1 5.0',
  (select (pg_temp.v('10f acc')->>'total') || ' ' || (pg_temp.v('10f acc')->'items'->0->>'version')
     from (select pg_temp.call('10f acc', 'pfinance', format('select partner.admin_acceptances_list(''{"memberId": "%s", "version": "5.0"}'', 1, 20)', pg_temp.member_of(203)))) called));
select pg_temp.expect('10g admin_events_list: by member and action, QA left out unless asked; its correlation id is the audit row''s',
  't f t | true',
  (select concat_ws(' ', count(*) > 0, bool_or(item->>'scopeMemberId' <> pg_temp.member_of(203)::text), bool_and(item->>'action' = 'member.parent-changed'))
     from (select pg_temp.call('10g', 'pfinance', format('select partner.admin_events_list(''{"memberId": "%s", "action": "member.parent-changed"}'', 1, 200)', pg_temp.member_of(203)))) called,
          jsonb_array_elements(pg_temp.v('10g')->'items') item)
  || ' | ' || (select bool_and(exists (select 1 from audit.events audit_row where audit_row.correlation_id = item->>'correlationId'
                                         and audit_row.action = 'admin.partner.member.update'))::text
     from jsonb_array_elements(pg_temp.v('10g')->'items') item));
select pg_temp.expect('10g QA members'' events only with includeQa', 'false true',
  (select coalesce(bool_or(item->>'scopeMemberId' = pg_temp.member_of(206)::text), false)::text
     from (select pg_temp.call('10g qa', 'pfinance', 'select partner.admin_events_list(null, 1, 200)')) called,
          jsonb_array_elements(pg_temp.v('10g qa')->'items') item)
  || ' ' || (select coalesce(bool_or(item->>'scopeMemberId' = pg_temp.member_of(206)::text), false)::text
     from (select pg_temp.call('10g qa', 'pfinance', 'select partner.admin_events_list(''{"includeQa": true}'', 1, 200)')) called,
          jsonb_array_elements(pg_temp.v('10g qa')->'items') item));

-- 11. Idempotency: a replay writes nothing anywhere and answers replayed; a key reused for another request or
-- command is 409; another account's same key is its own command; a malformed key or hash is 400.
select pg_temp.rows() as rows_before \gset
select pg_temp.expect('11a replays of every kind of write: replayed, nothing written',
  'true true true true true true true true true true | ' || :'rows_before',
  concat_ws(' ',
    (select pg_temp.v('accept m1')->'body'->>'replayed' from (select pg_temp.accept('accept m1', 'm1', '1.0')) called),
    (select pg_temp.v('a6')->'body'->>'replayed' from (select pg_temp.invite('a6', 'm1', '{"fullName": "Ngozi Six", "email": "e2-a6@example.test"}', 140)) called),
    (select pg_temp.v('update a1 2')->>'replayed' from (select pg_temp.call('update a1 2', 'm1', format('select partner.member_update(%L, ''{"city": "Yaba"}'', 4, %L, %L)', pg_temp.member_of(220), pg_temp.k('update a1 2'), pg_temp.h('update a1 2')))) called),
    (select pg_temp.v('9h 1')->'body'->>'replayed' from (select pg_temp.resend('9h 1', 'm1', pg_temp.member_named('Ngozi Six'), 'e2-a6@example.test', 141)) called),
    (select pg_temp.v('m m1')->'body'->>'replayed' from (select pg_temp.create_member('m m1', 'super', '{}', 101)) called),
    (select pg_temp.v('10d parent')->>'replayed' from (select pg_temp.update_member('10d parent', 'padmin', pg_temp.member_of(203), '{}')) called),
    (select pg_temp.v('10d resend')->'body'->>'replayed' from (select pg_temp.admin_resend('10d resend', 'padmin', pg_temp.member_named('Ngozi Six'), 'e2-a6b@example.test', 144)) called),
    (select pg_temp.v('publish 2.0')->>'replayed' from (select pg_temp.publish('publish 2.0', '2.0', false)) called),
    (select pg_temp.v('activate 2.0')->>'replayed' from (select pg_temp.activate('activate 2.0', '2.0')) called),
    (select pg_temp.v('8b on')->>'replayed' from (select pg_temp.call('8b on', 'super', format('select partner.admin_settings_put(''{}'', 99, %L, %L)', pg_temp.k('8b on'), pg_temp.h('8b on')))) called))
  || ' | ' || pg_temp.rows());
select pg_temp.expect('11a the key with another hash, or for another command; another account''s key is its own; a bad key or hash',
  'HP409 IDEMPOTENCY_KEY_REUSED | HP409 IDEMPOTENCY_KEY_REUSED | HP409 IDEMPOTENCY_KEY_REUSED | HP409 AGREEMENT_ALREADY_ACCEPTED | HP400 IDEMPOTENCY_KEY_REQUIRED | HP400 IDEMPOTENCY_KEY_REQUIRED',
  concat_ws(' | ',
    pg_temp.call('11a', 'm1', format('select partner.agreement_accept(''5.0'', %L, %L, %L)', pg_temp.sha('5.0'), pg_temp.k('accept m1'), repeat('e', 64))),
    pg_temp.call('11a', 'm1', format('select partner.member_update(%L, ''{"city": "X"}'', 1, %L, %L)', pg_temp.member_of(201), pg_temp.k('accept m1'), pg_temp.h('accept m1'))),
    pg_temp.go('11a', pg_temp.s('super'), format('select partner.admin_agreement_activate(''3.0'', %L, %L)', pg_temp.k('activate 2.0'), pg_temp.h('activate 2.0'))),
    pg_temp.call('11a', 'a1', format('select partner.agreement_accept(''5.0'', %L, %L, %L)', pg_temp.sha('5.0'), pg_temp.k('accept m1'), pg_temp.h('accept m1'))),
    pg_temp.call('11a', 'm1', format('select partner.member_update(%L, ''{"city": "X"}'', 1, ''short'', %L)', pg_temp.member_of(201), pg_temp.h('x'))),
    pg_temp.call('11a', 'm1', format('select partner.member_update(%L, ''{"city": "X"}'', 1, %L, ''ABC'')', pg_temp.member_of(201), pg_temp.k('11a bad')))));

select pg_temp.expect('11b a publish or activation replayed with the same key and hash for another version: 409',
  'HP409 IDEMPOTENCY_KEY_REUSED | HP409 IDEMPOTENCY_KEY_REUSED',
  pg_temp.publish('publish 2.0', '2.1', false) || ' | ' || pg_temp.activate('activate 2.0', '3.0'));

-- 12. Audit rows: one per command with the contract's actor; reads write none; no name, address or phone anywhere.
select pg_temp.expect('12a partner.* rows: system, no subject, facility, membership, organisation or patient; the account as the contract says (none on a refused accept, whose actor is system:auth)',
  '0', (select count(*)::text from audit.events
          where correlation_id like 'e2-suite-%' and action like 'partner.%'
            and not (actor_type = 'system' and actor_subject is null and facility_id is null and actor_membership_id is null
                     and organization_id is null and patient_id is null and source_system = 'identity-api'
                     and purpose_of_use = 'healthcare-operations' and provenance = 'application'
                     and ((action in ('partner.invitation.open', 'partner.invitation.send-result')
                           or (action = 'partner.invitation.accept' and outcome = 'denied')) = (actor_account_id is null))
                     and (action <> 'partner.invitation.accept' or outcome = 'denied'
                          or actor_account_id::text = details->>'accountId'))));
select pg_temp.expect('12a admin.partner.* rows: platform, with the subject and its account, healthcare-operations', '0',
  (select count(*)::text from audit.events audit_row
    where audit_row.correlation_id like 'e2-suite-%' and audit_row.action like 'admin.partner.%'
      and not (audit_row.actor_type = 'platform' and audit_row.purpose_of_use = 'healthcare-operations'
               and audit_row.actor_account_id = (select id from auth.accounts where subject = audit_row.actor_subject))));
select pg_temp.expect('12a one row per command (M1''s invite of A1), none for a read', '1 0',
  (select count(*) from audit.events where correlation_id = (select correlation from pg_temp.e2_saved where label = 'a1'))
  || ' ' || (select count(*) from audit.events where correlation_id = (select correlation from pg_temp.e2_saved where label = 'list m1')));
select pg_temp.expect('12a the open row names the member whenever it is known (a locked invitation reached by a wrong code too), never for not_found or a QA-only miss',
  'link opened t | link not_found f | code locked t ' || pg_temp.id(110) || ' | code not_found f',
  (select concat_ws(' ', details->>'pair', details->>'outcome', details ? 'partnerMemberId') from audit.events
    where correlation_id = (select correlation from pg_temp.e2_saved where label = 'open a1'))
  || ' | ' || (select concat_ws(' ', details->>'pair', details->>'outcome', details ? 'partnerMemberId') from audit.events
    where correlation_id = (select correlation from pg_temp.e2_saved where label = '7c'))
  || ' | ' || (select concat_ws(' ', details->>'pair', details->>'outcome', details ? 'partnerMemberId', resource_id) from audit.events
    where correlation_id = (select correlation from pg_temp.e2_saved where label = '7d sixth'))
  || ' | ' || (select concat_ws(' ', details->>'pair', details->>'outcome', details ? 'partnerMemberId') from audit.events
    where correlation_id = (select correlation from pg_temp.e2_saved where label = '7f code')));
select pg_temp.expect('12b no audit row or event holds a fixture''s name, address, street or phone', '0',
  (select count(*)::text from (select details::text as body from audit.events where correlation_id like 'e2-suite-%'
                               union all select details::text from partner.events) written,
          -- Every needle holds a character that is not a hex digit or a hyphen, so no uuid in a body can hold it.
          unnest(array['Okafor', 'Adeyemi', 'Ike Agent', 'Ngozi', 'e2-m1@', 'e2-a1@', 'e2-a6@', 'e2-a6b@', 'Suite Road',
                       'Suite Close', '"0801"', '+234 800 000 0001', '0800 000 0001', 'Yaba', 'Surulere',
                       'healthidentitydirectory']) needle
    where strpos(written.body, needle) > 0));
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
select pg_temp.expect('12c a write without a correlation id is refused, so an event and its audit row always share one; nothing written',
  'HP403 PARTNER_NOT_ALLOWED | HP403 PARTNER_NOT_ALLOWED | HP403 PARTNER_NOT_ALLOWED | ' || :'rows_before',
  concat_ws(' | ',
    pg_temp.without_correlation(pg_temp.s('super'), format('select partner.admin_settings_put(''{"organizationName": "Health ID", "supportEmail": "", "agreementRequired": true}'', %s, %L, %L)', (select row_version from partner.settings), pg_temp.k('12c put'), pg_temp.h('12c put'))),
    pg_temp.without_correlation(pg_temp.s('m1'), format('select partner.member_update(%L, ''{"city": "Ikeja"}'', %s, %L, %L)', pg_temp.member_of(201), (select row_version from partner.members where id = pg_temp.member_of(201)), pg_temp.k('12c update'), pg_temp.h('12c update'))),
    pg_temp.without_correlation(pg_temp.s('m1'), 'select partner.audit_refusal(''partner.member.update'', ''VERSION_CONFLICT'', null)'),
    pg_temp.rows()));

-- 13. Helpers.
savepoint history;
insert into partner.member_parent_history (member_id, parent_member_id, valid_from, created_at)
values (pg_temp.member_of(203), pg_temp.member_of(202), date '2026-01-10', clock_timestamp()),
       (pg_temp.member_of(203), null, date '2026-02-01', clock_timestamp()),
       (pg_temp.member_of(203), pg_temp.member_of(201), date '2026-02-01', clock_timestamp() + interval '1 second');
select pg_temp.expect('13a override_beneficiary: before the history, on day d, the later of two rows on one day',
  'null ' || pg_temp.member_of(202) || ' ' || pg_temp.member_of(201),
  coalesce(partner.override_beneficiary(pg_temp.member_of(203), date '2025-01-01')::text, 'null') || ' '
  || partner.override_beneficiary(pg_temp.member_of(203), date '2026-01-20') || ' '
  || partner.override_beneficiary(pg_temp.member_of(203), date '2026-02-01'));
rollback to savepoint history;
select pg_temp.expect('13b the stand-ins: member_totals one row of zeros, validate_rates returns', '0 0 0 0 0 1 | ',
  (select concat_ws(' ', earned_kobo, paid_kobo, outstanding_kobo, facilities, onboarded, count(*) over ())
     from partner.member_totals(pg_temp.member_of(201))) || ' | ' || partner.validate_rates()::text);
select pg_temp.expect('13c finance_member: the caller''s own member (a master with agents, an agent), none for an unknown id',
  pg_temp.member_of(201) || ' ' || pg_temp.member_of(220) || ' null',
  concat_ws(' ', partner.finance_member(pg_temp.member_of(201)), partner.finance_member(pg_temp.member_of(220)),
            coalesce(partner.finance_member(pg_temp.id(999))::text, 'null')));

rollback;

\if :e2_dblink_available
\if :e2_dblink_create
drop extension dblink;
\endif
\endif
\echo 'EARN-1 E2 migration suite passed'
