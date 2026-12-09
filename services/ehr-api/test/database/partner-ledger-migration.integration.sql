\set ON_ERROR_STOP on
-- EARN-1 E4 (provisional 0213): the partner commission ledger, the file
-- itself, run as written (psql \ir) the way the runner runs it inside its
-- transaction, and then its functions as identity-api calls them.
-- Rollback-only, apart from the dblink extension below. On a migrated
-- database E4 has run already. E4 is run as the owner of schema partner (a
-- superuser session takes that role for the suite; the runtime, ownership and
-- concurrency cases need a superuser session and are skipped otherwise):
--   1. busy refusals, first, before this transaction locks any table: a
--      second session (dblink) writes partner.members, partner.services or
--      partner.leads (ROW EXCLUSIVE), or holds one as vacuum or analyze does
--      (SHARE UPDATE EXCLUSIVE) or as an index build does (SHARE): E4 tries
--      for about 5 seconds and refuses with 55P03 "earn1d: ... stayed busy for
--      5 seconds; nothing applied; run the release again at a quieter time";
--      while this transaction holds another file's strong lock it refuses at
--      once ("... so it does not wait; ..."), but the runner's own ledger
--      table altered in it is no such lock; readers and row locks do not stop
--      it, nor do writers of the other tables in schema partner;
--   2. a second run answers "earn1d: already applied", also after a later
--      file's replacements and with a later file's table beside it;
--   3. E4 (and anything after it) taken away and E2 and E3 applied again for
--      this transaction: the half states and the preconditions (E1, E2 and E3
--      absent by their objects, E2 or E3 not as reviewed, every pinned body,
--      SECURITY DEFINER, volatility and search_path, each audit pin, every
--      pinned column and its type, each ownership and privilege check) refuse,
--      nothing applied;
--   4. E4 applies within its three declared locks, makes exactly its objects,
--      policies, constraints (NOT NULL among them), indexes, triggers,
--      functions and grants, replaces five bodies, leaves schema partner's ACL
--      as it was, writes no row, answers "already applied" again, and a
--      missing piece is not "already applied"; without hid_schema_test_runtime
--      it grants to hid_identity_runtime alone; while this transaction holds
--      an earlier file's lock it applies in one attempt; with no ledger row
--      the undo document's first statement lets the undo go on;
--   5. the runtimes: identity-api's login role executes an entry point and
--      nothing else of E4; ehr-api's and pharmacy-api's execute nothing;
--   6. the undo document's first statement with a single ledger row; the
--      table rules: truncate, update and delete refused,
--      commission_rules_guard, the CHECKs (source import refused: nothing is
--      imported), the unique backstops, the foreign keys;
--   7. the money arithmetic through admin_preview and admin_record_transaction;
--   8. rate resolution by day and scope (resolve_rate);
--   9. the override's beneficiary by day (the parent history);
--  10. validate_rates and every save that calls it (member_invite among them),
--      and the literal reading of contract 6.1 as its oracle;
--  11. the preview and record refusals, and what a record writes;
--  12. the rule functions;
--  13. the partner caller matrix: transactions_list, the finance scope of the
--      lead answers and the activity; a lead that has left the caller's view
--      (its agent moved to another master, moved twice in a day or made
--      independent; in 11e the lead reassigned, its recording agent moved
--      away and back, and the lead reassigned back) shown as moved, with no
--      lead id or name and a transaction with no description or reference,
--      in transaction_json and earning_json, through lead_moved, keyed on the
--      lead's member and judged on the day of reading;
--  14. commission_balance, member_totals, lead_commissions,
--      admin_commissions_list, admin_member_create's initialRule and E2's
--      rules in the two E2 functions E4 replaces;
--  15. idempotency, the audit rows and events, the ledger lock (exclusive,
--      held to the end of the transaction) and the lock clauses; a member of
--      the owner reads no ledger row; with ledger rows the undo document's
--      first statement refuses unless the export and the owner's approval are
--      named.
-- Fictional people, places and amounts only; ids start e4.
set plpgsql.variable_conflict = error;

-- dblink is created before the transaction (creating it inside would lock its result type at ACCESS EXCLUSIVE,
-- which E4 reads as "this transaction holds an earlier migration's locks") and dropped again at the end.
select exists (select 1 from pg_available_extensions where name = 'dblink')
         and current_setting('is_superuser') = 'on' as e4_dblink_available,
       not exists (select 1 from pg_extension where extname = 'dblink') as e4_dblink_create,
       current_setting('is_superuser') = 'on' as e4_superuser \gset
\if :e4_dblink_available
\if :e4_dblink_create
create extension dblink with schema public;
\endif
\endif

begin;

-- The second session is opened before this session takes the owner's role (dblink needs a superuser or a password).
\if :e4_dblink_available
select public.dblink_connect('e4_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
\endif
-- E4 runs as the owner of schema partner (contract 5.1: equality). A superuser session takes that role.
select pg_get_userbyid(nspowner) as e4_owner from pg_namespace where nspname = 'partner' \gset
set local role :"e4_owner";

\set runE4 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0213_partner_commission_ledger.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'
\set runE3 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0212_partner_leads_and_catalogue.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'
\set runE2 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0211_partner_members_and_agreements.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'

-- A case: stops the suite at once when it fails. (Functions only until 1 is done: a temporary table or sequence
-- would be a relation this transaction holds at ACCESS EXCLUSIVE.)
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception 'EARN-1 E4 migration suite failed: %: expected [%] got [%]', case_name, expected,
      coalesce(actual, 'null');
  end if;
  raise notice 'EARN-1 E4 suite: % passed', case_name;
end
$$;
-- The runner's test for a file's own busy refusal (dry-run-attempts.mjs: E4's tag), or the answer.
create function pg_temp.answer(sqlstate text, message text) returns text language sql immutable as $$
  select case when sqlstate = '55P03' and message ~ '^earn1d: '
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              when sqlstate = '00000' then 'applied'
              else sqlstate || ' ' || message end;
$$;
-- What E4 makes, in one line, counted by name (a later file's objects are not counted).
create function pg_temp.made() returns text language sql as $$
  select (select count(*) from pg_class where relnamespace = 'partner'::regnamespace and relkind = 'r'
            and relname in ('commission_rules', 'commission_rule_revisions', 'transactions', 'commissions',
                            'commission_adjustments')) || ' tables, '
    || (select count(*) from pg_proc where pronamespace = 'partner'::regnamespace
          and proname = any (array['resolve_rate', 'commission_balance', 'rule_json', 'lead_moved', 'transaction_json',
                                   'earning_json', 'compute_commissions', 'commission_rules_guard',
                                   'transactions_list', 'admin_rules_list', 'admin_rules_save', 'admin_rule_revisions',
                                   'admin_preview', 'admin_transactions_list', 'admin_record_transaction',
                                   'admin_commissions_list'])) || ' functions'
$$;
-- E2's and E3's objects, counted by name, and the md5s of the five bodies E4 replaces.
create function pg_temp.e23_state() returns text language sql as $$
  select (select count(*) from pg_class where relnamespace = 'partner'::regnamespace and relkind = 'r'
            and relname in ('settings', 'members', 'member_parent_history', 'invitations', 'role_grants',
                            'agreement_versions', 'agreement_acceptances', 'events', 'commands', 'categories',
                            'services', 'leads', 'lead_services', 'lead_status_history', 'duplicate_reviews'))
    || ' tables, '
    || (select count(*) from pg_proc where pronamespace = 'partner'::regnamespace
          and proname <> all (array['resolve_rate', 'commission_balance', 'rule_json', 'lead_moved', 'transaction_json',
                                    'earning_json', 'compute_commissions', 'commission_rules_guard',
                                    'transactions_list', 'admin_rules_list', 'admin_rules_save', 'admin_rule_revisions',
                                    'admin_preview', 'admin_transactions_list', 'admin_record_transaction',
                                    'admin_commissions_list'])) || ' functions, '
    || 'validate_rates ' || coalesce((select md5(prosrc) from pg_proc where oid = to_regprocedure('partner.validate_rates()')), '-')
    || ', admin_member_create ' || coalesce((select md5(prosrc) from pg_proc
         where oid = to_regprocedure('partner.admin_member_create(jsonb,uuid,text,text,text,boolean,text,text)')), '-')
    || ', member_totals ' || coalesce((select md5(prosrc) from pg_proc where oid = to_regprocedure('partner.member_totals(uuid)')), '-')
    || ', lead_commissions ' || coalesce((select md5(prosrc) from pg_proc
         where oid = to_regprocedure('partner.lead_commissions(uuid,uuid)')), '-')
    || ', member_invite ' || coalesce((select md5(prosrc) from pg_proc
         where oid = to_regprocedure('partner.member_invite(jsonb,uuid,text,text,text,text,text)')), '-')
$$;
-- Schema partner's owner and ACL.
create function pg_temp.schema_state() returns text language sql as $$
  select pg_get_userbyid(nspowner) || ' ' || coalesce(nspacl::text, '') from pg_namespace where nspname = 'partner';
$$;
-- Every table and function in schema partner taken away (E2, E3, E4 and any later file).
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
-- E4 alone taken away: its five tables, its 16 functions, and the five bodies it replaces put back (their
-- definitions as E2 and E3 left them, read in 3).
create function pg_temp.take_e4_away(definitions text[]) returns void language plpgsql as $$
declare
  item text;
begin
  drop table partner.commission_adjustments, partner.commissions, partner.transactions,
    partner.commission_rule_revisions, partner.commission_rules;
  for item in select oid::regprocedure::text from pg_proc
               where pronamespace = 'partner'::regnamespace
                 and proname = any (array['resolve_rate', 'commission_balance', 'rule_json', 'lead_moved', 'transaction_json',
                                          'earning_json', 'compute_commissions', 'commission_rules_guard',
                                          'transactions_list', 'admin_rules_list', 'admin_rules_save',
                                          'admin_rule_revisions', 'admin_preview', 'admin_transactions_list',
                                          'admin_record_transaction', 'admin_commissions_list']) loop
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
-- The 0213 undo's first statement after its lock, copied as docs/rollback/0213_partner_commission_ledger.md has it
-- (the do $rows$ block, without its final semicolon).
select set_config('e4.undo_guard', $guard$do $rows$
declare
  ledger_rows bigint := (select count(*) from partner.commission_rules)
    + (select count(*) from partner.commission_rule_revisions) + (select count(*) from partner.transactions)
    + (select count(*) from partner.commissions) + (select count(*) from partner.commission_adjustments);
begin
  if ledger_rows > 0
     and (coalesce(current_setting('hid.undo_export_sha256', true), '') !~ '^[0-9a-f]{64}$'
          or btrim(coalesce(current_setting('hid.undo_owner_approval', true), '')) = '') then
    raise exception 'the ledger holds % rows: set hid.undo_export_sha256 to the export''s sha256 and '
      'hid.undo_owner_approval to the owner''s written approval first; undo nothing', ledger_rows;
  end if;
end
$rows$$guard$, false) is not null as undo_guard_copied \gset
-- That statement run with the two settings given (null: not set), in a subtransaction that is always undone, so no
-- setting outlives the case: "passes", or its refusal.
create function pg_temp.undo_guard(export_sha256 text, owner_approval text) returns text language plpgsql as $$
declare
  answer text;
begin
  begin
    if export_sha256 is not null then
      perform set_config('hid.undo_export_sha256', export_sha256, true);
    end if;
    if owner_approval is not null then
      perform set_config('hid.undo_owner_approval', owner_approval, true);
    end if;
    execute current_setting('e4.undo_guard');
    raise exception using errcode = 'P0001', message = 'e4 suite: the undo guard passed';
  exception when others then
    answer := case when sqlerrm = 'e4 suite: the undo guard passed' then 'passes' else sqlstate || ' ' || sqlerrm end;
  end;
  return answer;
end
$$;
\set made_all '5 tables, 16 functions'
\set made_none '0 tables, 0 functions'
\set e23_reviewed '15 tables, 75 functions, validate_rates b100756ba6861f6cccbb57d0b4f3ffa9, admin_member_create 01f33f75ca79b5a088ef6a87bd45ce56, member_totals a92ad8ab86bc55eb0bb25ca96b2370ad, lead_commissions 61d155eee61fcf1f80d379f61116f616, member_invite c2e42096c62fb5b3509e30c5634cd7c5'
\set already '55000 earn1d: already applied'
\set reviewed '55000 earn1d: schema partner is not in the reviewed state (part of this file, or another object, is there); nothing applied'

-- 1. Busy refusals. Each run is timed: a busy refusal waits about 5 seconds (50 tries 100 ms apart) unless this
-- transaction holds an earlier file's lock, when it refuses at once. lock_timeout is 1 s, so a lock E4 did not take
-- NOWAIT would take at least 50 s, and anything from 6.5 s is 'too long', which no case expects (E1's form).
\if :e4_dblink_available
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
select public.dblink_exec('e4_blocker', 'begin') as began \gset
select public.dblink_exec('e4_blocker', 'lock table partner.members in row exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE4
select pg_temp.expect('1b partner.members written by another session: E4 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e4_blocker', 'rollback') as ended \gset
select public.dblink_exec('e4_blocker', 'begin') as began \gset
select public.dblink_exec('e4_blocker', 'lock table partner.services in row exclusive mode') as blocked \gset
savepoint holding;
lock table ehr.catalog_versions in share mode;
select extract(epoch from clock_timestamp()) as started \gset
:runE4
select pg_temp.elapsed(:started) as elapsed_holding \gset
select pg_temp.made() as made_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1c partner.services written while this transaction holds an earlier file''s lock: E4 refuses at once',
  'busy refusal: so it does not wait | at once | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'elapsed_holding' || ' | '
  || :'made_holding');
select extract(epoch from clock_timestamp()) as started \gset
:runE4
select pg_temp.expect('1c partner.services written by another session: E4 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e4_blocker', 'rollback') as ended \gset
select public.dblink_exec('e4_blocker', 'begin') as began \gset
select public.dblink_exec('e4_blocker', 'lock table partner.leads in row exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE4
select pg_temp.expect('1d partner.leads written by another session: E4 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e4_blocker', 'rollback') as ended \gset
select public.dblink_exec('e4_blocker', 'begin') as began \gset
select public.dblink_exec('e4_blocker', 'lock table partner.leads in share update exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE4
select pg_temp.expect('1e partner.leads held as vacuum or analyze holds it: E4 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e4_blocker', 'rollback') as ended \gset
-- SHARE conflicts with E4's SHARE ROW EXCLUSIVE but not with SHARE: these cases hold the lock mode itself.
select public.dblink_exec('e4_blocker', 'begin') as began \gset
select public.dblink_exec('e4_blocker', 'lock table partner.members in share mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE4
select pg_temp.expect('1e partner.members held as an index build holds it (SHARE): E4 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e4_blocker', 'rollback') as ended \gset
select public.dblink_exec('e4_blocker', 'begin') as began \gset
select public.dblink_exec('e4_blocker', 'lock table partner.services in share mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE4
select pg_temp.expect('1e partner.services held as an index build holds it (SHARE): E4 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e4_blocker', 'rollback') as ended \gset
select public.dblink_exec('e4_blocker', 'begin') as began \gset
select public.dblink_exec('e4_blocker', 'lock table partner.members, partner.services, partner.leads, '
  || 'partner.member_parent_history, partner.events, partner.commands in access share mode') as blocked \gset
select count(*) as blocked from public.dblink('e4_blocker', 'select 1 from partner.members limit 1 for update')
  as locked_row(one integer) \gset
select count(*) as blocked from public.dblink('e4_blocker', 'select 1 from partner.leads limit 1 for key share')
  as locked_row(one integer) \gset
select count(*) as blocked from public.dblink('e4_blocker', 'select 1 from partner.services limit 1 for share')
  as locked_row(one integer) \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE4
select pg_temp.expect('1f readers and row locks (as a foreign key check takes) do not stop E4: it answers at once',
  :'already' || ' | at once', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || pg_temp.elapsed(:started));
select public.dblink_exec('e4_blocker', 'rollback') as ended \gset
-- E4 locks only partner.members, partner.services and partner.leads: a writer of any other table in schema partner
-- (E2's, E3's and E4's own; ROW EXCLUSIVE, as an insert or update takes it) does not stop it.
select public.dblink_exec('e4_blocker', 'begin') as began \gset
select public.dblink_exec('e4_blocker', 'lock table partner.settings, partner.member_parent_history, partner.invitations, '
  || 'partner.role_grants, partner.agreement_versions, partner.agreement_acceptances, partner.events, partner.commands, '
  || 'partner.categories, partner.lead_services, partner.lead_status_history, partner.duplicate_reviews, '
  || 'partner.commission_rules, partner.commission_rule_revisions, partner.transactions, partner.commissions, '
  || 'partner.commission_adjustments in row exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE4
select pg_temp.expect('1f writers of every other table in schema partner (events, commands, the history, invitations and the rest) do not stop E4: it answers at once',
  :'already' || ' | at once', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || pg_temp.elapsed(:started));
select public.dblink_exec('e4_blocker', 'rollback') as ended \gset
-- The runner's dry run alters its own ledger table in the transaction before the first file (apply-migrations.mjs,
-- its bootstrap): that lock is no earlier file's, so E4 still tries for 5 seconds and the runner can retry it.
select to_regclass('migration.schema_migrations') is not null as e4_ledger_table \gset
\if :e4_ledger_table
select public.dblink_exec('e4_blocker', 'begin') as began \gset
select public.dblink_exec('e4_blocker', 'lock table partner.members in row exclusive mode') as blocked \gset
savepoint ledger;
reset role;
alter table migration.schema_migrations add column if not exists effective_checksum_sha256 char(64);
set local role :"e4_owner";
select extract(epoch from clock_timestamp()) as started \gset
:runE4
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
       || pg_temp.made() as answer_ledger \gset
rollback to savepoint ledger;
select pg_temp.expect('1g the runner''s ledger table altered in this transaction (as its bootstrap does) is no earlier file''s lock: E4 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy', :'answer_ledger');
select public.dblink_exec('e4_blocker', 'rollback') as ended \gset
\else
\echo 'EARN-1 E4 suite: no migration.schema_migrations here; case 1g is skipped'
\endif
select public.dblink_disconnect('e4_blocker') as disconnected \gset
set local lock_timeout = 0;
\else
\echo 'EARN-1 E4 suite: dblink is not available, or this session is not a superuser; the busy refusals (1) are skipped'
\endif

-- 2. Already applied, whatever later files replace or add.
:runE4
select pg_temp.expect('2a a second run', :'already', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.expect('2a what E4 made', :'made_all', pg_temp.made());
savepoint later;
create or replace function partner.commission_balance(commission uuid)
returns table (earned_kobo bigint, allocated_kobo bigint, outstanding_kobo bigint, payment_status text)
language sql stable security definer set search_path = pg_catalog, pg_temp
as $fn$ select 1::bigint, 1::bigint, 0::bigint, 'paid'::text $fn$;
create or replace function partner.member_totals(member uuid)
returns table (earned_kobo bigint, paid_kobo bigint, outstanding_kobo bigint, facilities integer, onboarded integer)
language sql stable security definer set search_path = pg_catalog, pg_temp
as $fn$ select 1::bigint, 1::bigint, 0::bigint, 0::integer, 0::integer $fn$;
create or replace function partner.lead_commissions(lead uuid, member uuid) returns jsonb language sql stable
security definer set search_path = pg_catalog, pg_temp as $fn$ select '[{"later": true}]'::jsonb $fn$;
create or replace function partner.validate_rates() returns void language plpgsql stable security definer
set search_path = pg_catalog, pg_temp as $fn$ begin perform 1; end $fn$;
:runE4
select pg_temp.expect('2b after a later file''s replacements (commission_balance, member_totals, lead_commissions, validate_rates)',
  :'already', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
create table partner.e4_suite_later (id uuid);
:runE4
select pg_temp.expect('2c with a later file''s table beside it', :'already',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint later;

-- 3. E4 (and anything after it) taken away for this transaction and E2 and E3 applied again on E1's schema (E2, E3
-- and E4 write no audit row, so they apply as written), so E2 and E3 are as reviewed whatever later files did.
select pg_temp.schema_state() as schema_before \gset
select pg_temp.take_all_away();
:runE2
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as e2_again \gset
:runE3
select pg_temp.expect('3a E2 and E3 apply again on E1''s schema', 'applied applied',
  :'e2_again' || ' ' || pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_get_functiondef('partner.validate_rates()'::regprocedure) as e2_validate_rates,
       pg_get_functiondef('partner.admin_member_create(jsonb,uuid,text,text,text,boolean,text,text)'::regprocedure)
         as e2_admin_member_create,
       pg_get_functiondef('partner.member_totals(uuid)'::regprocedure) as e3_member_totals,
       pg_get_functiondef('partner.lead_commissions(uuid,uuid)'::regprocedure) as e3_lead_commissions,
       pg_get_functiondef('partner.member_invite(jsonb,uuid,text,text,text,text,text)'::regprocedure)
         as e2_member_invite \gset
select pg_temp.expect('3a E4 taken away: nothing of it, E2 and E3 as reviewed (the five bodies E4 replaces at their md5s), schema partner as before',
  :'made_none' || ' | ' || :'e23_reviewed' || ' | ' || :'schema_before',
  pg_temp.made() || ' | ' || pg_temp.e23_state() || ' | ' || pg_temp.schema_state());
savepoint half;
create table partner.commission_rules (id uuid primary key);
:runE4
select pg_temp.expect('3b one of its tables alone', :'reviewed', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create table partner.commission_adjustments (id uuid);
:runE4
select pg_temp.expect('3b another of its tables alone', :'reviewed', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create function partner.resolve_rate(member uuid, service uuid, on_day date, scope text)
returns table (commission_type text, commission_value bigint, rule_id uuid) language sql stable
as $fn$ select null::text, null::bigint, null::uuid where false $fn$;
:runE4
select pg_temp.expect('3c one of its functions alone', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create function partner.admin_commissions_list(requested_filters jsonb, requested_page integer,
  requested_page_size integer) returns jsonb language sql stable as $fn$ select '{}'::jsonb $fn$;
:runE4
select pg_temp.expect('3c one of its entry points alone', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create table partner.payments (id uuid);
:runE4
select pg_temp.expect('3d another table in schema partner', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create function partner.e4_suite_other() returns integer language sql as $fn$ select 1 $fn$;
:runE4
select pg_temp.expect('3d another function in schema partner', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create type partner.e4_suite_kind as enum ('one');
:runE4
select pg_temp.expect('3d another type in schema partner', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create sequence partner.e4_suite_sequence;
:runE4
select pg_temp.expect('3d a sequence in schema partner', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop schema partner cascade;
:runE4
select pg_temp.expect('3e E1''s schema absent', '55000 earn1d: E1 is not applied (schema partner); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set e2_absent '55000 earn1d: E2 is not applied (the partner members, invitations and agreements tables and functions); nothing applied'
\set e3_absent '55000 earn1d: E3 is not applied (the partner leads and catalogue tables and functions); nothing applied'
alter table partner.members rename to e4_suite_gone;
:runE4
select pg_temp.expect('3e E2''s members table renamed away', :'e2_absent',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop function partner.caller(text, boolean);
:runE4
select pg_temp.expect('3e one of E2''s helpers dropped (partner.caller)', :'e2_absent',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table partner.leads rename to e4_suite_gone;
:runE4
select pg_temp.expect('3e E3''s leads table renamed away', :'e3_absent',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop table partner.duplicate_reviews;
:runE4
select pg_temp.expect('3e E3''s duplicate_reviews table dropped', :'e3_absent',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop function partner.lead_json(uuid, boolean);
:runE4
select pg_temp.expect('3e one of E3''s helpers dropped (partner.lead_json)', :'e3_absent',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set e23_functions '55000 earn1d: E2 or E3 is not as reviewed: these functions are not as E2 and E3 left them: '
select pg_temp.touch('partner.validate_rates()');
:runE4
select pg_temp.expect('3f E2''s validate_rates changed (the stand-in this file replaces is pinned)',
  :'e23_functions' || 'partner.validate_rates(); nothing applied', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select pg_temp.touch('partner.lead_commissions(uuid,uuid)');
:runE4
select pg_temp.expect('3f E3''s lead_commissions changed (the stand-in this file replaces is pinned)',
  :'e23_functions' || 'partner.lead_commissions(uuid,uuid); nothing applied', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select pg_temp.touch('partner.member_totals(uuid)');
:runE4
select pg_temp.expect('3f E3''s member_totals changed (the body this file replaces is pinned)',
  :'e23_functions' || 'partner.member_totals(uuid); nothing applied', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select pg_temp.touch('partner.admin_member_create(jsonb,uuid,text,text,text,boolean,text,text)');
:runE4
select pg_temp.expect('3f E2''s admin_member_create changed (the body this file replaces is pinned)',
  :'e23_functions' || 'partner.admin_member_create(jsonb,uuid,text,text,text,boolean,text,text); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select pg_temp.touch('partner.member_invite(jsonb,uuid,text,text,text,text,text)');
select pg_temp.touch('partner.lead_get(uuid)');
select pg_temp.touch('partner.override_beneficiary(uuid,date)');
:runE4
select pg_temp.expect('3f E2''s member_invite (the body this file replaces is pinned) and override_beneficiary and E3''s lead_get changed: each is named',
  :'e23_functions' || 'partner.lead_get(uuid), partner.member_invite(jsonb,uuid,text,text,text,text,text), partner.override_beneficiary(uuid,date); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter function partner.record_event(text,uuid,uuid,uuid,text,text,text,uuid,jsonb) stable;
alter function partner.admin_services_save(uuid,jsonb,bigint,text,text) security invoker;
alter function partner.finance_member(uuid) reset search_path;
:runE4
select pg_temp.expect('3f an E2 function made STABLE, an E3 one SECURITY INVOKER, one without its search_path',
  :'e23_functions' || 'partner.admin_services_save(uuid,jsonb,bigint,text,text), partner.finance_member(uuid), partner.record_event(text,uuid,uuid,uuid,text,text,text,uuid,jsonb); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table partner.events drop constraint events_action_ck;
alter table partner.events add constraint events_action_ck check (action <> 'commission.created');
:runE4
select pg_temp.expect('3f E2''s constraints changed (events_action_ck without commission.created)',
  '55000 earn1d: E2 or E3 is not as reviewed: the constraints of their tables; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table partner.services drop constraint services_rate_ck;
alter table partner.services add constraint services_rate_ck check ((commission_type is null and default_commission_value is null)
  or (commission_type is not null and default_commission_value is not null and default_commission_value >= 0
      and (commission_type <> 'percentage' or default_commission_value <= 10001)));
:runE4
select pg_temp.expect('3f E3''s constraints changed (services_rate_ck admitting 10001 basis points)',
  '55000 earn1d: E2 or E3 is not as reviewed: the constraints of their tables; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
create index e4_suite_members_idx on partner.members (full_name);
:runE4
select pg_temp.expect('3f E2''s indexes changed (an index added on partner.members)',
  '55000 earn1d: E2 or E3 is not as reviewed: the indexes of their tables; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop index partner.leads_member_idx;
:runE4
select pg_temp.expect('3f E3''s indexes changed (leads_member_idx dropped)',
  '55000 earn1d: E2 or E3 is not as reviewed: the indexes of their tables; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table partner.lead_services disable trigger lead_services_guard;
:runE4
select pg_temp.expect('3f E3''s triggers changed (lead_services_guard disabled)',
  '55000 earn1d: E2 or E3 is not as reviewed: the triggers (partner.lead_services lead_services_guard); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop trigger members_hierarchy on partner.members;
create trigger members_hierarchy before insert or update of member_type, parent_member_id, status on partner.members
  for each row when (new.id is not null) execute function partner.members_hierarchy();
drop trigger no_delete on partner.leads;
:runE4
select pg_temp.expect('3f E2''s triggers changed (members_hierarchy with a WHEN condition) and E3''s (no_delete gone from leads)',
  '55000 earn1d: E2 or E3 is not as reviewed: the triggers (partner.leads no_delete, partner.members members_hierarchy); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table partner.services no force row level security;
:runE4
select pg_temp.expect('3f row level security not forced on partner.services',
  '55000 earn1d: E2 or E3 is not as reviewed: row level security, the policy or the privileges of partner.services; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
grant select on partner.leads to hid_identity_runtime;
:runE4
select pg_temp.expect('3f a grant on an E3 table (SELECT on partner.leads to identity-api''s runtime)',
  '55000 earn1d: E2 or E3 is not as reviewed: row level security, the policy or the privileges of partner.leads; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
grant update (notes) on partner.members to hid_identity_runtime;
:runE4
select pg_temp.expect('3f a column grant on an E2 table (UPDATE of members.notes)',
  '55000 earn1d: E2 or E3 is not as reviewed: row level security, the policy or the privileges of partner.members; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
drop policy partner_owner_rows on partner.categories;
create policy partner_owner_rows on partner.categories for all using (true) with check (true);
:runE4
select pg_temp.expect('3f a policy of E3 replaced',
  '55000 earn1d: E2 or E3 is not as reviewed: row level security, the policy or the privileges of partner.categories; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set e23_columns '55000 earn1d: E2 or E3 is not as reviewed: the columns that may be null or the generated columns; nothing applied'
alter table partner.leads alter column member_id drop not null;
:runE4
select pg_temp.expect('3f leads.member_id made nullable', :'e23_columns',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table partner.leads alter column phone_digits drop expression;
:runE4
select pg_temp.expect('3f leads.phone_digits no longer generated', :'e23_columns',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\if :e4_superuser
reset role;
update pg_index set indisvalid = false where indexrelid = 'partner.leads_member_idx'::regclass;
set local role :"e4_owner";
:runE4
select pg_temp.expect('3f an E3 index marked invalid (as a failed concurrent build leaves it)',
  '55000 earn1d: E2 or E3 is not as reviewed: the indexes of their tables; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
alter function partner.leads_list(jsonb, integer, integer) owner to hid_schema_test_runtime;
set local role :"e4_owner";
:runE4
select pg_temp.expect('3f an E3 function owned by another role',
  :'e23_functions' || 'partner.leads_list(jsonb,integer,integer); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
alter table partner.services owner to hid_schema_test_runtime;
set local role :"e4_owner";
:runE4
select pg_temp.expect('3f an E3 table owned by another role',
  '55000 earn1d: E2 or E3 is not as reviewed: row level security, the policy or the privileges of partner.services; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\else
\echo 'EARN-1 E4 suite: not a superuser session; the index and owner cases of 3f are skipped'
\endif
\set functions_refusal '55000 earn1d: these functions are missing or not as 0001-0164 left them (body, SECURITY DEFINER, volatility or search_path): '
do $$
declare
  signature text;
begin
  foreach signature in array array['platform.reject_mutation()', 'platform.current_account_id()',
    'platform.current_actor_subject()', 'platform.current_correlation_id()', 'auth.account_id_for_subject(text)',
    'auth.account_has_platform_permission(uuid,text)', 'identity.sealed_qa_recipient(text)'] loop
    perform pg_temp.touch(signature);
  end loop;
end
$$;
:runE4
select pg_temp.expect('3g every pinned body changed: each of the seven is named',
  :'functions_refusal' || 'auth.account_has_platform_permission(uuid,text), auth.account_id_for_subject(text), '
  || 'identity.sealed_qa_recipient(text), platform.current_account_id(), platform.current_actor_subject(), '
  || 'platform.current_correlation_id(), platform.reject_mutation(); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter function auth.account_has_platform_permission(uuid,text) security invoker;
alter function auth.account_id_for_subject(text) reset search_path;
alter function platform.current_correlation_id() set search_path = pg_catalog, pg_temp;
alter function identity.sealed_qa_recipient(text) stable;
:runE4
select pg_temp.expect('3g a helper made SECURITY INVOKER, a search_path taken away, one added, a volatility changed',
  :'functions_refusal' || 'auth.account_has_platform_permission(uuid,text), auth.account_id_for_subject(text), identity.sealed_qa_recipient(text), platform.current_correlation_id(); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter function platform.reject_mutation() security definer;
:runE4
select pg_temp.expect('3g platform.reject_mutation made SECURITY DEFINER (the triggers run it)',
  :'functions_refusal' || 'platform.reject_mutation(); nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set audit_refusal '55000 earn1d: the audit constraints or the platform audit trigger are not as reviewed: '
alter table audit.events drop constraint audit_actor_type_ck, drop constraint audit_actor_facility_ck,
  drop constraint audit_platform_scope_ck;
alter table audit.events add constraint audit_actor_type_ck check (true) not valid,
  add constraint audit_actor_facility_ck check (true) not valid, add constraint audit_platform_scope_ck check (true) not valid;
:runE4
select pg_temp.expect('3g each of the three named audit checks replaced: each is named',
  :'audit_refusal' || 'audit_actor_facility_ck, audit_actor_type_ck, audit_platform_scope_ck; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select conname as e4_system_check from pg_constraint
 where conrelid = 'audit.events'::regclass and md5(pg_get_constraintdef(oid)) = '00e01007dbbeaae3cbdabec2d9602933' \gset
alter table audit.events rename constraint :"e4_system_check" to e4_suite_renamed;
:runE4
select pg_temp.expect('3g the system/subject check renamed: found by its definition, E4 applies', 'applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table audit.events drop constraint :"e4_system_check";
:runE4
select pg_temp.expect('3g the system/subject check dropped', :'audit_refusal' || 'the system/subject check; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table audit.events disable trigger audit_platform_authority;
:runE4
select pg_temp.expect('3g the platform audit trigger disabled',
  :'audit_refusal' || 'audit.authorize_platform_event() or its trigger audit_platform_authority; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select pg_temp.touch('audit.authorize_platform_event()');
:runE4
select pg_temp.expect('3g audit.authorize_platform_event changed',
  :'audit_refusal' || 'audit.authorize_platform_event() or its trigger audit_platform_authority; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table auth.accounts rename column email to e4_suite_gone;
:runE4
select pg_temp.expect('3h auth.accounts.email renamed (admin_member_create reads it)',
  '55000 earn1d: these columns are missing or of another type: auth.accounts.email; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table audit.events rename column correlation_id to e4_suite_gone_correlation;
alter table audit.events rename column details to e4_suite_gone_details;
alter table audit.events rename column source_system to e4_suite_gone_source_system;
:runE4
select pg_temp.expect('3h pinned columns gone: each is named',
  '55000 earn1d: these columns are missing or of another type: audit.events.correlation_id, audit.events.details, audit.events.source_system; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter table auth.accounts alter column email type varchar(320);
:runE4
select pg_temp.expect('3h a pinned column of another type (auth.accounts.email as varchar)',
  '55000 earn1d: these columns are missing or of another type: auth.accounts.email; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set privilege_refusal ' may not read auth.accounts or insert into audit.events; nothing applied'
\if :e4_superuser
reset role;
alter schema partner owner to hid_schema_test_runtime;
set local role :"e4_owner";
:runE4
select pg_temp.expect('3i schema partner owned by another role',
  '42501 earn1d: ' || :'e4_owner' || ' must own schema partner, which hid_schema_test_runtime owns; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
revoke select on auth.accounts from :"e4_owner";
set local role :"e4_owner";
:runE4
select pg_temp.expect('3i the applier may not read auth.accounts',
  '42501 earn1d: ' || :'e4_owner' || :'privilege_refusal', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
reset role;
revoke insert on audit.events from :"e4_owner";
set local role :"e4_owner";
:runE4
select pg_temp.expect('3i the applier may not insert into audit.events',
  '42501 earn1d: ' || :'e4_owner' || :'privilege_refusal', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\else
\echo 'EARN-1 E4 suite: not a superuser session; the ownership and privilege cases of 3i are skipped'
\endif
select pg_temp.expect('3j nothing applied by any refusal', :'made_none' || ' | ' || :'e23_reviewed' || ' | ' || :'schema_before',
  pg_temp.made() || ' | ' || pg_temp.e23_state() || ' | ' || pg_temp.schema_state());

-- 4. E4 applies within its declared locks. The locks this transaction already holds (from 3, which made every E2 and
-- E3 table in it) are read first.
select string_agg(relation.oid::regclass::text || ' ' || held.mode, ',' order by relation.oid::regclass::text, held.mode)
         as locks_before
  from pg_locks held join pg_class relation on relation.oid = held.relation
 where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted and relation.relkind in ('r', 'p')
   and relation.relnamespace not in ('pg_catalog'::regnamespace, 'information_schema'::regnamespace)
\gset
select string_agg(pg_stat_get_xact_tuples_inserted(watched.name::regclass) || '/'
                  || pg_stat_get_xact_tuples_updated(watched.name::regclass) || '/'
                  || pg_stat_get_xact_tuples_deleted(watched.name::regclass), ' ' order by watched.position) as writes_before
  from unnest(array['audit.events', 'auth.accounts', 'partner.members', 'partner.member_parent_history',
                    'partner.invitations', 'partner.services', 'partner.leads', 'partner.events', 'partner.commands'])
       with ordinality watched(name, position) \gset
select string_agg(proname || ' ' || coalesce(proacl::text, ''), ', ' order by proname) as replaced_acl_before
  from pg_proc where pronamespace = 'partner'::regnamespace
   and proname in ('validate_rates', 'admin_member_create', 'member_totals', 'lead_commissions', 'member_invite') \gset
:runE4
select pg_temp.expect('4a E4 applies', 'applied', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.expect('4a schema partner''s owner and ACL as they were (E4 grants nothing on the schema)', :'schema_before',
  pg_temp.schema_state());
select pg_temp.expect('4b its three declared locks are held', '',
  coalesce((select string_agg(wanted.name, ', ')
              from (values ('partner.members'), ('partner.services'), ('partner.leads')) wanted(name)
             where not exists (select 1 from pg_locks held
                                where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
                                  and held.relation = wanted.name::regclass and held.mode = 'ShareRowExclusiveLock')), ''));
select pg_temp.expect('4c no table outside schema partner is locked that was not before', '',
  coalesce((select string_agg(relation.oid::regclass::text || ' ' || held.mode, ', ')
              from pg_locks held join pg_class relation on relation.oid = held.relation
             where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
               and relation.relkind in ('r', 'p')
               and relation.relnamespace not in ('pg_catalog'::regnamespace, 'information_schema'::regnamespace,
                                                 'partner'::regnamespace)
               and (relation.oid::regclass::text || ' ' || held.mode) <> all (string_to_array(coalesce(:'locks_before', ''), ','))),
           ''));
select pg_temp.expect('4d what E4 made, E2 and E3 untouched but the five bodies it replaces', :'made_all' || ' | 15 tables, 75 functions',
  pg_temp.made() || ' | ' || split_part(pg_temp.e23_state(), ', validate_rates', 1));
select pg_temp.expect('4e its five tables are empty', '0 0 0 0 0',
  concat_ws(' ', (select count(*) from partner.commission_rules), (select count(*) from partner.commission_rule_revisions),
            (select count(*) from partner.transactions), (select count(*) from partner.commissions),
            (select count(*) from partner.commission_adjustments)));
-- Read under the fixed search_path the file reads them under, then put back.
select current_setting('search_path') as e4_path \gset
set local search_path = pg_catalog, pg_temp;
select pg_temp.expect('4f each table: row level security enabled and forced, one owner policy (its md5), the owner''s ACL only, no column grant',
  'commission_adjustments 8adc3ca02fefbd23b9da278d75184e16, commission_rule_revisions 5d17351f04d82f8fd6527c7bc3372080, '
  || 'commission_rules 8cf58e6ad0a52e38eaa946109a1a3e1d, commissions b278f6822bce4d90350cd012ed5244cc, '
  || 'transactions 7173fe7a708932f007fee87347c742d4',
  (select string_agg(class_row.relname || ' ' || md5(pg_get_expr(policy_row.polqual, policy_row.polrelid)), ', '
                     order by class_row.relname)
     from pg_class class_row join pg_policy policy_row on policy_row.polrelid = class_row.oid
    where class_row.relnamespace = 'partner'::regnamespace
      and class_row.relname in ('commission_rules', 'commission_rule_revisions', 'transactions', 'commissions',
                                'commission_adjustments')
      and class_row.relrowsecurity and class_row.relforcerowsecurity and class_row.relowner = :'e4_owner'::regrole
      and policy_row.polname = 'partner_owner_rows' and policy_row.polpermissive and policy_row.polcmd = '*'
      and policy_row.polroles = array[0]::oid[]
      and pg_get_expr(policy_row.polqual, policy_row.polrelid) = pg_get_expr(policy_row.polwithcheck, policy_row.polrelid)
      and not exists (select 1 from aclexplode(class_row.relacl) acl where acl.grantee <> class_row.relowner)
      and not exists (select 1 from pg_attribute attribute_row
                       where attribute_row.attrelid = class_row.oid and attribute_row.attnum > 0
                         and attribute_row.attacl is not null)
      and (select count(*) from pg_policy other where other.polrelid = class_row.oid) = 1));
select pg_temp.expect('4g the constraints of the five tables exactly as made (every CHECK, key and foreign key: the md5 the file''s post-check compares)',
  'bd6b52bf8274d1ceaedfbb3f33c721b1',
  (select md5(string_agg(constraint_row.conrelid::regclass::text || ' ' || constraint_row.conname || ' '
                         || pg_get_constraintdef(constraint_row.oid), chr(10)
                         order by constraint_row.conrelid::regclass::text collate "C", constraint_row.conname collate "C"))
     from pg_constraint constraint_row
    where constraint_row.conrelid::regclass::text in ('partner.commission_rules', 'partner.commission_rule_revisions',
                                                      'partner.transactions', 'partner.commissions',
                                                      'partner.commission_adjustments')));
select pg_temp.expect('4g the foreign keys of the five tables: all inside schema partner, validated, on delete restrict, match simple',
  'commission_adjustments_commission_id_fkey commissions r s t, commission_rule_revisions_rule_id_fkey commission_rules r s t, '
  || 'commission_rules_member_id_fkey members r s t, commission_rules_service_id_fkey services r s t, '
  || 'commissions_member_id_fkey members r s t, commissions_transaction_id_fkey transactions r s t, '
  || 'transactions_lead_id_fkey leads r s t, transactions_member_id_fkey members r s t, '
  || 'transactions_service_id_fkey services r s t',
  (select string_agg(conname || ' ' || (select relname from pg_class where oid = confrelid) || ' ' || confdeltype::text
                     || ' ' || confmatchtype::text || ' ' || left(convalidated::text, 1), ', ' order by conname)
     from pg_constraint
    where conrelid::regclass::text in ('partner.commission_rules', 'partner.commission_rule_revisions',
                                       'partner.transactions', 'partner.commissions', 'partner.commission_adjustments')
      and contype = 'f' and (select relnamespace from pg_class where oid = confrelid) = 'partner'::regnamespace));
select pg_temp.expect('4g the foreign keys leaving schema partner are still E2''s one and E3''s three',
  'leads_facility_id_organization_id_fkey, leads_organization_application_id_fkey, leads_organization_id_fkey, members_account_id_fkey',
  (select string_agg(conname, ', ' order by conname) from pg_constraint
    where connamespace = 'partner'::regnamespace and contype = 'f'
      and (select relnamespace from pg_class where oid = confrelid) <> 'partner'::regnamespace));
select pg_temp.expect('4g the columns that may be null, exactly: every other column of the five tables is NOT NULL',
  'commission_adjustments.recorded_by_account_id commission_rule_revisions.before commission_rule_revisions.changed_by_account_id '
  || 'commission_rules.created_by_account_id transactions.preview_sha256 transactions.recorded_by_account_id transactions.reference',
  (select string_agg(class_row.relname || '.' || attribute_row.attname, ' '
                     order by class_row.relname collate "C", attribute_row.attname collate "C")
     from pg_attribute attribute_row join pg_class class_row on class_row.oid = attribute_row.attrelid
    where class_row.relnamespace = 'partner'::regnamespace
      and class_row.relname in ('commission_rules', 'commission_rule_revisions', 'transactions', 'commissions',
                                'commission_adjustments')
      and attribute_row.attnum > 0 and not attribute_row.attisdropped and not attribute_row.attnotnull));
select pg_temp.expect('4h the indexes: the rules'' unique key, the partial unique one on a reference, the commissions'' key, the read indexes',
  'commission_rule_revisions_rule_revision_key CREATE UNIQUE INDEX commission_rule_revisions_rule_revision_key ON partner.commission_rule_revisions USING btree (rule_id, revision) | '
  || 'commission_rules_member_service_scope_from_key CREATE UNIQUE INDEX commission_rules_member_service_scope_from_key ON partner.commission_rules USING btree (member_id, service_id, rule_scope, effective_from) | '
  || 'commissions_transaction_member_kind_key CREATE UNIQUE INDEX commissions_transaction_member_kind_key ON partner.commissions USING btree (transaction_id, member_id, earning_kind) | '
  || 'transactions_reference_uq CREATE UNIQUE INDEX transactions_reference_uq ON partner.transactions USING btree (reference) WHERE (reference IS NOT NULL) | '
  || 'commission_adjustments_commission_idx (commission_id), commissions_member_idx (member_id, created_at, id), '
  || 'transactions_date_idx (transaction_date), transactions_lead_idx (lead_id), transactions_member_idx (member_id, transaction_date) | 376e2f899dc169a114c20aba573b0947',
  (select string_agg(split_part(indexrelid::regclass::text, '.', 2) || ' ' || pg_get_indexdef(indexrelid), ' | '
                     order by indexrelid::regclass::text collate "C")
     from pg_index where indisunique and not indisprimary
      and indrelid::regclass::text in ('partner.commission_rules', 'partner.commission_rule_revisions',
                                       'partner.transactions', 'partner.commissions', 'partner.commission_adjustments'))
  || ' | ' || (select string_agg(split_part(indexrelid::regclass::text, '.', 2) || ' '
                                 || substring(pg_get_indexdef(indexrelid) from '\(.*\)$'), ', ' order by indexrelid::regclass::text)
                 from pg_index where not indisunique
                  and indrelid::regclass::text in ('partner.commission_rules', 'partner.commission_rule_revisions',
                                                   'partner.transactions', 'partner.commissions',
                                                   'partner.commission_adjustments'))
  || ' | ' || (select md5(string_agg(index_row.indexrelid::regclass::text || ' ' || pg_get_indexdef(index_row.indexrelid),
                                     chr(10) order by index_row.indexrelid::regclass::text collate "C"))
                 from pg_index index_row
                where index_row.indrelid::regclass::text in ('partner.commission_rules', 'partner.commission_rule_revisions',
                                                             'partner.transactions', 'partner.commissions',
                                                             'partner.commission_adjustments')));
select pg_temp.expect('4i the 11 triggers, commission_rules_guard before insert or update for each row; no trigger outside schema partner names an E4 table',
  'commission_adjustments append_only 27 reject_mutation, commission_adjustments no_truncate 34 reject_mutation, '
  || 'commission_rule_revisions append_only 27 reject_mutation, commission_rule_revisions no_truncate 34 reject_mutation, '
  || 'commission_rules commission_rules_guard 23 commission_rules_guard, commission_rules no_delete 11 reject_mutation, '
  || 'commission_rules no_truncate 34 reject_mutation, commissions append_only 27 reject_mutation, '
  || 'commissions no_truncate 34 reject_mutation, transactions append_only 27 reject_mutation, '
  || 'transactions no_truncate 34 reject_mutation | 0',
  (select string_agg(relname || ' ' || tgname || ' ' || tgtype || ' ' || (select proname from pg_proc where oid = tgfoid), ', '
                     order by relname, tgname)
     from pg_trigger join pg_class on pg_class.oid = tgrelid
    where relnamespace = 'partner'::regnamespace and not tgisinternal and tgenabled = 'O' and tgnargs = 0
      and tgqual is null
      and relname in ('commission_rules', 'commission_rule_revisions', 'transactions', 'commissions',
                      'commission_adjustments'))
  || ' | ' || (select count(*) from pg_trigger trigger_row join pg_constraint constraint_row on constraint_row.oid = trigger_row.tgconstraint
                where (select relnamespace from pg_class where oid = trigger_row.tgrelid) <> 'partner'::regnamespace
                  and constraint_row.conrelid::regclass::text in ('partner.commission_rules', 'partner.commission_rule_revisions',
                                                                  'partner.transactions', 'partner.commissions',
                                                                  'partner.commission_adjustments')));
select pg_temp.expect('4j every function the owner''s, SECURITY DEFINER, the fixed search_path, a plain function', '91',
  (select count(*)::text from pg_proc where pronamespace = 'partner'::regnamespace and prosecdef and prokind = 'f'
      and proowner = :'e4_owner'::regrole and proconfig = array['search_path=pg_catalog, pg_temp']));
select pg_temp.expect('4j the five replaced: E4''s bodies, their volatility, results and argument names as before, their grants as before',
  'admin_member_create c37a29aa66ae644ac0e89a635379963e v jsonb requested_member,requested_invitation_id,requested_token_hmac,requested_code_hmac,requested_hmac_key_version,requested_qa_only,requested_key,requested_sha256 | '
  || 'lead_commissions f2e56b5a2feb219e2a8e79ca0ecdb786 s jsonb lead,member | '
  || 'member_invite 4dcd1dded701a75ffcad659dacd4ad68 v jsonb requested_member,requested_invitation_id,requested_token_hmac,requested_code_hmac,requested_hmac_key_version,requested_key,requested_sha256 | '
  || 'member_totals da0e81d8f2221f271e6da5817ac03427 s TABLE(earned_kobo bigint, paid_kobo bigint, outstanding_kobo bigint, facilities integer, onboarded integer) member,earned_kobo,paid_kobo,outstanding_kobo,facilities,onboarded | '
  || 'validate_rates f2de1b7699846bd102672435be44aa00 s void  | ' || :'replaced_acl_before',
  (select string_agg(proname || ' ' || md5(prosrc) || ' ' || provolatile::text || ' ' || pg_get_function_result(oid) || ' '
                     || coalesce(array_to_string(proargnames, ','), ''), ' | ' order by proname)
     from pg_proc where pronamespace = 'partner'::regnamespace
      and proname in ('validate_rates', 'admin_member_create', 'member_totals', 'lead_commissions', 'member_invite'))
  || ' | ' || (select string_agg(proname || ' ' || coalesce(proacl::text, ''), ', ' order by proname)
                 from pg_proc where pronamespace = 'partner'::regnamespace
                  and proname in ('validate_rates', 'admin_member_create', 'member_totals', 'lead_commissions',
                                  'member_invite')));
select pg_temp.expect('4j commission_balance has the columns of contract 6.1, resolve_rate its row',
  'TABLE(earned_kobo bigint, allocated_kobo bigint, outstanding_kobo bigint, payment_status text) commission | '
  || 'TABLE(commission_type text, commission_value bigint, rule_id uuid) member,service,on_day,scope',
  (select pg_get_function_result(oid) || ' ' || proargnames[1] from pg_proc where oid = 'partner.commission_balance(uuid)'::regprocedure)
  || ' | ' || (select pg_get_function_result(oid) || ' ' || array_to_string(proargnames[1:4], ',')
                 from pg_proc where oid = 'partner.resolve_rate(uuid,uuid,date,text)'::regprocedure));
select pg_temp.expect('4j EXECUTE: the 53 entry points to exactly the two runtimes, no helper to anyone, PUBLIC on none',
  'hid_identity_runtime 53 | hid_schema_test_runtime 53',
  (select string_agg(grantee || ' ' || n, ' | ' order by grantee)
     from (select pg_get_userbyid(acl.grantee) as grantee, count(*) as n
             from pg_proc proc, aclexplode(proc.proacl) acl
            where proc.pronamespace = 'partner'::regnamespace and acl.grantee <> proc.proowner and not acl.is_grantable
            group by acl.grantee) granted));
select pg_temp.expect('4j E4''s 8 entry points granted, its 8 helpers and validate_rates, member_totals and lead_commissions to nobody; admin_member_create and member_invite still granted',
  'admin_commissions_list 2, admin_member_create 2, admin_preview 2, admin_record_transaction 2, admin_rule_revisions 2, '
  || 'admin_rules_list 2, admin_rules_save 2, admin_transactions_list 2, commission_balance 0, commission_rules_guard 0, '
  || 'compute_commissions 0, earning_json 0, lead_commissions 0, lead_moved 0, member_invite 2, member_totals 0, resolve_rate 0, '
  || 'rule_json 0, '
  || 'transaction_json 0, transactions_list 2, validate_rates 0',
  (select string_agg(proname || ' ' || (select count(*) from aclexplode(proacl) acl where acl.grantee <> proowner), ', '
                     order by proname)
     from pg_proc where pronamespace = 'partner'::regnamespace
      and proname in ('resolve_rate', 'commission_balance', 'rule_json', 'lead_moved', 'transaction_json', 'earning_json',
                      'compute_commissions', 'commission_rules_guard', 'transactions_list', 'admin_rules_list',
                      'admin_rules_save', 'admin_rule_revisions', 'admin_preview', 'admin_transactions_list',
                      'admin_record_transaction', 'admin_commissions_list', 'validate_rates', 'member_totals',
                      'lead_commissions', 'admin_member_create', 'member_invite')));
set local search_path to :e4_path;
select pg_temp.expect('4k no audit row, and no row of auth.accounts or of the seven partner tables watched written by E4',
  :'writes_before',
  (select string_agg(pg_stat_get_xact_tuples_inserted(watched.name::regclass) || '/'
                     || pg_stat_get_xact_tuples_updated(watched.name::regclass) || '/'
                     || pg_stat_get_xact_tuples_deleted(watched.name::regclass), ' ' order by watched.position)
     from unnest(array['audit.events', 'auth.accounts', 'partner.members', 'partner.member_parent_history',
                       'partner.invitations', 'partner.services', 'partner.leads', 'partner.events',
                       'partner.commands']) with ordinality watched(name, position)));
:runE4
select pg_temp.expect('4l a second run', :'already', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
savepoint piece;
drop function partner.admin_rule_revisions(uuid);
:runE4
select pg_temp.expect('4m one function dropped: not "already applied"', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint piece;
drop function partner.commission_rules_guard() cascade;
:runE4
select pg_temp.expect('4m the guard dropped: not "already applied"', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint piece;
drop table partner.commission_adjustments;
:runE4
select pg_temp.expect('4m one table dropped: not "already applied"', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint piece;
\if :e4_superuser
-- As on a new database, where runtime-grants.sql runs after the migrations: hid_schema_test_runtime absent.
select pg_temp.take_e4_away(array[:'e2_validate_rates', :'e2_admin_member_create', :'e3_member_totals', :'e3_lead_commissions',
  :'e2_member_invite']);
reset role;
alter role hid_schema_test_runtime rename to e4_suite_absent_runtime;
set local role :"e4_owner";
:runE4
select pg_temp.expect('4n E4 applies without hid_schema_test_runtime and grants its 8 to hid_identity_runtime alone',
  'applied | hid_identity_runtime 8',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || (select string_agg(grantee || ' ' || n, ' | ')
        from (select pg_get_userbyid(acl.grantee) as grantee, count(*) as n
                from pg_proc proc, aclexplode(proc.proacl) acl
               where proc.pronamespace = 'partner'::regnamespace and acl.grantee <> proc.proowner
                 and proc.proname in ('transactions_list', 'admin_rules_list', 'admin_rules_save', 'admin_rule_revisions',
                                      'admin_preview', 'admin_transactions_list', 'admin_record_transaction',
                                      'admin_commissions_list')
               group by acl.grantee) granted));
rollback to savepoint piece;
\endif
select pg_temp.take_e4_away(array[:'e2_validate_rates', :'e2_admin_member_create', :'e3_member_totals', :'e3_lead_commissions',
  :'e2_member_invite']);
select pg_temp.expect('4o E4 taken away again: E2 and E3 as reviewed', :'made_none' || ' | ' || :'e23_reviewed',
  pg_temp.made() || ' | ' || pg_temp.e23_state());
lock table ehr.catalog_versions in share mode;
:runE4
select pg_temp.expect('4o while this transaction holds an earlier file''s lock (the dry run''s path), E4 applies in one attempt',
  'applied | ' || :'made_all', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made());
rollback to savepoint piece;
select pg_temp.expect('4o back to the E4 of 4a', :'made_all' || ' | 0',
  pg_temp.made() || ' | ' || (select count(*) from partner.commission_rules));
select pg_temp.expect('4p the undo''s first statement, as its document has it, with no ledger row: the undo goes on, without the two settings and with them',
  '0 | passes | passes',
  ((select count(*) from partner.commission_rules) + (select count(*) from partner.commission_rule_revisions)
   + (select count(*) from partner.transactions) + (select count(*) from partner.commissions)
   + (select count(*) from partner.commission_adjustments))::text
  || ' | ' || pg_temp.undo_guard(null, null) || ' | ' || pg_temp.undo_guard(repeat('0a', 32), 'e4 suite approval'));


-- From here on: the table for saved answers, and the functions as identity-api calls them.
create temporary table e4_saved (label text primary key, value jsonb, correlation text) on commit drop;
-- Whether this session may act as identity-api's login role (a superuser session may).
create function pg_temp.runtime_ok() returns boolean language sql as $$
  select pg_has_role(session_user, 'hid_identity_api_runtime', 'SET')
$$;
create function pg_temp.as_actor(subject text) returns void language sql as $$
  select set_config('app.actor_subject', coalesce(subject, ''), true),
         set_config('app.correlation_id', 'e4-suite-' || replace(gen_random_uuid()::text, '-', ''), true),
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
  insert into pg_temp.e4_saved as saved (label, value, correlation)
  values (go.label, answer, current_setting('app.correlation_id'))
  on conflict on constraint e4_saved_pkey do update set value = excluded.value, correlation = excluded.correlation;
  return 'ok';
exception when others then
  get stacked diagnostics failed_state = returned_sqlstate, failed_message = message_text,
    failed_detail = pg_exception_detail;
  return failed_state || ' ' || failed_message || coalesce(' ' || nullif(failed_detail, ''), '');
end
$$;
-- Readers are VOLATILE, so a check in the same statement as a call sees what the call wrote.
create function pg_temp.v(wanted text) returns jsonb language sql volatile as $$
  select saved.value from pg_temp.e4_saved saved where saved.label = wanted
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
  select saved.correlation from pg_temp.e4_saved saved where saved.label = wanted
$$;
create function pg_temp.k(label text) returns text language sql immutable as $$ select 'k' || md5(label) $$;
create function pg_temp.h(label text) returns text language sql immutable as $$
  select md5(label) || md5(label || '/')
$$;
create function pg_temp.id(n integer) returns uuid language sql immutable as $$
  select ('e4000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;
create function pg_temp.s(name text) returns text language sql immutable as $$ select 'staff:e4-suite-' || name $$;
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
-- An agent invited by a master (partner.member_invite, E2's, which E4 replaces), with invitation n, as identity-api
-- would call it.
create function pg_temp.invite(label text, master text, body jsonb, n integer) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(master),
    format('select partner.member_invite(%L::jsonb, %L, %L, %L, ''v1'', %L, %L)', body, pg_temp.id(n),
           pg_temp.h('t' || n), pg_temp.h('c' || n), pg_temp.k(label), pg_temp.h(label)))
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
  select count(*) from audit.events where correlation_id like 'e4-suite-%'
$$;
-- Every row count a write could change, and the versions of the rows a save raises.
create function pg_temp.rows() returns text language sql as $$
  select concat_ws(' ', (select count(*) from partner.commission_rules), (select count(*) from partner.commission_rule_revisions),
    (select count(*) from partner.transactions), (select count(*) from partner.commissions),
    (select count(*) from partner.commission_adjustments), (select count(*) from partner.members),
    (select count(*) from partner.member_parent_history), (select count(*) from partner.invitations),
    (select count(*) from partner.leads), (select count(*) from partner.events), (select count(*) from partner.commands),
    pg_temp.audit_count(), (select coalesce(sum(row_version), 0) from partner.commission_rules),
    (select sum(row_version) from partner.members), (select sum(row_version) from partner.services))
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
create function pg_temp.cat(wanted text) returns uuid language sql as $$
  select category_row.id from partner.categories category_row where category_row.name = wanted
$$;
create function pg_temp.svc(wanted text) returns uuid language sql as $$
  select service_row.id from partner.services service_row where service_row.name = wanted
$$;
-- A lead made by an admin for a member, with services, in the Clinic category, registered Lagos today.
create function pg_temp.admin_lead(label text, member uuid, name text, services uuid[]) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s('padmin'), format('select partner.admin_lead_create(%L::jsonb, %L::uuid[], null, %L, %L)',
    jsonb_build_object('name', name, 'categoryId', pg_temp.cat('Clinic'), 'registeredOn', pg_temp.today(), 'memberId', member),
    services, pg_temp.k(label), pg_temp.h(label)))
$$;
create function pg_temp.lid(label text) returns uuid language sql volatile as $$
  select (pg_temp.v(label)->>'id')::uuid
$$;
-- A rule saved through admin_rules_save: a create when rule is null, else a PATCH with the rule's current version
-- (or the version given).
create function pg_temp.rule(label text, admin text, rule uuid, body jsonb, version bigint default null) returns text
language sql as $$
  select pg_temp.go(label, pg_temp.s(admin), format('select partner.admin_rules_save(%L, %L::jsonb, %s, %L, %L)', rule, body,
    coalesce(version::text, (select row_version::text from partner.commission_rules where id = rule), 'null'),
    pg_temp.k(label), pg_temp.h(label)))
$$;
-- A new rule by the partner admin: member, service, scope, type, value, from Lagos today plus days.
create function pg_temp.new_rule(label text, member uuid, service uuid, scope text, kind text, amount bigint, days integer,
  status text default 'active') returns text language sql as $$
  select pg_temp.rule(label, 'padmin', null, jsonb_build_object('memberId', member, 'serviceId', service, 'ruleScope', scope,
    'commissionType', kind, 'commissionValue', amount, 'effectiveFrom', pg_temp.today(days), 'status', status))
$$;
create function pg_temp.rid(label text) returns uuid language sql volatile as $$
  select (pg_temp.v(label)->>'id')::uuid
$$;
create function pg_temp.preview(label text, admin text, lead uuid, service uuid, amount bigint, on_day date) returns text
language sql as $$
  select pg_temp.go(label, pg_temp.s(admin), format('select partner.admin_preview(%L, %L, %L, %L)', lead, service, amount,
    on_day))
$$;
-- A preview's rows in one line: kind, name, type, value, amount.
create function pg_temp.rows_of(label text) returns text language sql volatile as $$
  select string_agg(concat_ws(' ', item->>'earningKind', item->>'memberName', item->>'commissionType',
                              item->>'commissionValue', item->>'commissionAmountKobo'), ', ' order by position)
    from jsonb_array_elements(pg_temp.v(label)->'rows') with ordinality listed(item, position)
$$;
create function pg_temp.record(label text, admin text, body jsonb, expected text) returns text language sql as $$
  select pg_temp.go(label, pg_temp.s(admin), format('select partner.admin_record_transaction(%L::jsonb, %L, %L, %L)', body,
    expected, pg_temp.k(label), pg_temp.h(label)))
$$;
-- A sale: previewed by the finance admin, then recorded with the preview's hash.
create function pg_temp.sale(label text, lead uuid, service uuid, amount bigint, on_day date, extra jsonb default '{}')
returns text language sql as $$
  select case when pg_temp.preview(label || ' preview', 'pfinance', lead, service, amount, on_day) <> 'ok'
              then 'preview: ' || pg_temp.preview(label || ' preview', 'pfinance', lead, service, amount, on_day)
              else pg_temp.record(label, 'pfinance', jsonb_build_object('leadId', lead, 'serviceId', service,
                     'description', 'Suite sale', 'amountKobo', amount, 'transactionDate', to_char(on_day, 'YYYY-MM-DD'))
                     || extra, pg_temp.v(label || ' preview')->>'previewSha256') end
$$;
-- An owner's history row (append-only admits inserts): the member's parent from a day on.
create function pg_temp.history(member uuid, parent uuid, days integer) returns text language sql as $$
  select pg_temp.owner_try(format('insert into partner.member_parent_history (member_id, parent_member_id, valid_from) '
    || 'values (%L, %L, %L)', member, parent, pg_temp.day(days)))
$$;
-- An owner's adjustment (E5's admin_adjust writes them).
create function pg_temp.adjust(commission uuid, kobo bigint) returns text language sql as $$
  select pg_temp.owner_try(format('insert into partner.commission_adjustments (commission_id, amount_kobo, reason, source, '
    || 'recorded_by_account_id) values (%L, %s, ''Corrected in the suite'', ''manual'', %L)', commission, kobo, pg_temp.id(3)))
$$;
-- An owner's rule (past the functions and their checks): member, service, scope, type, value, from Lagos today plus
-- days.
create function pg_temp.owner_rule(member uuid, service uuid, scope text, kind text, amount bigint, days integer,
  status text default 'active') returns text language sql as $$
  select pg_temp.owner_try(format('insert into partner.commission_rules (member_id, service_id, commission_type, '
    || 'commission_value, rule_scope, effective_from, status) values (%L, %L, %L, %s, %L, %L, %L)', member, service, kind,
    amount, scope, pg_temp.day(days), status))
$$;
-- Contract 6.1 read literally, the oracle of 10j: every member and service, on Lagos today, every rule's
-- effective_from and every valid_from, the member's parent on that day (override_beneficiary), and the two percentages.
create function pg_temp.literal_violations() returns bigint language sql as $$
  with days as (
    select partner.lagos_day(clock_timestamp()) as on_day
    union select rule_row.effective_from from partner.commission_rules rule_row
    union select history_row.valid_from from partner.member_parent_history history_row),
  pairs as (
    select member_row.id as member_id, service_row.id as service_id, days.on_day,
           partner.override_beneficiary(member_row.id, days.on_day) as parent
      from partner.members member_row cross join partner.services service_row cross join days)
  select count(*)
    from pairs
    left join lateral partner.resolve_rate(pairs.member_id, pairs.service_id, pairs.on_day, 'direct') direct_rate on true
    left join lateral partner.resolve_rate(pairs.parent, pairs.service_id, pairs.on_day, 'override') override_rate on true
   where pairs.parent is not null and direct_rate.commission_type = 'percentage'
     and override_rate.commission_type = 'percentage'
     and direct_rate.commission_value + override_rate.commission_value > 10000
$$;
-- validate_rates' answer as the owner, and the literal reading's count.
create function pg_temp.oracle() returns text language plpgsql as $$
declare
  answer text := 'passes';
begin
  begin
    perform partner.validate_rates();
  exception when others then
    answer := 'refused';
  end;
  return answer || ' ' || (case when pg_temp.literal_violations() > 0 then 'violations' else 'none' end);
end
$$;

-- 5. Runtime privileges.
\if :e4_superuser
select pg_temp.expect('5a identity-api executes E4''s entry points (they answer, for no partner and no admin, 403)',
  'HP403 PARTNER_NOT_ALLOWED | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED',
  concat_ws(' | ', pg_temp.go('5a', 'system:auth', 'select partner.transactions_list(null, 1, 20)'),
            pg_temp.go('5a', 'system:auth', 'select partner.admin_rules_list(null, 1, 20)'),
            pg_temp.go('5a', 'system:auth', 'select partner.admin_preview(null, null, null, null)')));
select pg_temp.expect('5a identity-api executes no helper of E4 and none it replaces, and reads no table of E4',
  '42501 permission denied for function resolve_rate | 42501 permission denied for function compute_commissions | '
  || '42501 permission denied for function commission_balance | 42501 permission denied for function validate_rates | '
  || '42501 permission denied for function earning_json | 42501 permission denied for function lead_commissions | '
  || '42501 permission denied for function lead_moved | '
  || '42501 permission denied for table transactions | 42501 permission denied for table commission_rules',
  concat_ws(' | ',
    pg_temp.go('5a', 'system:auth', 'select to_jsonb(count(*)) from partner.resolve_rate(null, null, null, null)'),
    pg_temp.go('5a', 'system:auth', 'select partner.compute_commissions(null, null, null, null)'),
    pg_temp.go('5a', 'system:auth', 'select to_jsonb(count(*)) from partner.commission_balance(null)'),
    pg_temp.go('5a', 'system:auth', 'select to_jsonb(partner.validate_rates()::text)'),
    pg_temp.go('5a', 'system:auth', 'select partner.earning_json(null, true)'),
    pg_temp.go('5a', 'system:auth', 'select partner.lead_commissions(null, null)'),
    pg_temp.go('5a', 'system:auth', 'select to_jsonb(partner.lead_moved(null, null))'),
    pg_temp.go('5a', 'system:auth', 'select to_jsonb(count(*)) from partner.transactions'),
    pg_temp.go('5a', 'system:auth', 'select to_jsonb(count(*)) from partner.commission_rules')));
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
select pg_temp.expect('5b ehr-api and pharmacy-api execute no entry point of E4',
  '42501 permission denied for schema partner | 42501 permission denied for schema partner',
  pg_temp.as_role('hid_ehr_api_runtime', 'select partner.admin_rules_list(null, 1, 20)::text') || ' | '
  || pg_temp.as_role('hid_pharmacy_api_runtime', 'select partner.transactions_list(null, 1, 20)::text'));
\else
\echo 'EARN-1 E4 suite: not a superuser session; the runtime cases (5) are skipped'
\endif

-- The matrix. Admin accounts (platform roles); members are made and linked through E2's functions, as identity-api
-- would. Invitation ids 101-199, member accounts 201-299.
insert into auth.accounts (id, subject, email, status) values
  (pg_temp.id(1), pg_temp.s('super'), 'e4-super@example.test', 'active'),
  (pg_temp.id(2), pg_temp.s('padmin'), 'e4-padmin@example.test', 'active'),
  (pg_temp.id(3), pg_temp.s('pfinance'), 'e4-pfinance@example.test', 'active'),
  (pg_temp.id(4), pg_temp.s('review'), 'e4-review@example.test', 'active');
insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason) values
  (pg_temp.id(11), pg_temp.id(1), 'platform_super_admin', 'platform', 'EARN-1 E4 suite: fictional'),
  (pg_temp.id(12), pg_temp.id(2), 'partner_admin', 'platform', 'EARN-1 E4 suite: fictional'),
  (pg_temp.id(13), pg_temp.id(3), 'partner_finance_admin', 'platform', 'EARN-1 E4 suite: fictional'),
  (pg_temp.id(14), pg_temp.id(4), 'identity_review_admin', 'platform', 'EARN-1 E4 suite: fictional');
-- The ledger lock (15c, here because this transaction takes it with its first ledger write, a member's creation among
-- them, and keeps it to the end): while another session holds it, every ledger write waits for it (here until
-- lock_timeout), so the rows a record computes and the rates validate_rates checks are exact across sessions; a
-- preview and the reads do not take it. The writes wait before they read anything, so ids that name no row do.
\if :e4_dblink_available
reset role;
select public.dblink_connect('e4_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
set local role :"e4_owner";
select public.dblink_exec('e4_blocker', 'begin') as began \gset
select count(*) as held from public.dblink('e4_blocker',
  'select pg_advisory_xact_lock(hashtextextended(''hid-partner-ledger'', 0))::text') as taken(nothing text) \gset
set local lock_timeout = '1s';
-- Whether another session can take the ledger lock at once (and so whether this one holds it).
create function pg_temp.ledger_free() returns text language sql as $$
  select taken::text from public.dblink('e4_blocker',
    'select pg_try_advisory_xact_lock(hashtextextended(''hid-partner-ledger'', 0))') as tried(taken boolean)
$$;
savepoint ledger_lock;
select pg_temp.expect('15c another session holding the ledger lock: a record, a rule save and a member create with an initial rule wait for it; a preview and the lists do not',
  repeat('55P03 canceling statement due to lock timeout | ', 3) || 'HP404 LEAD_NOT_FOUND | ok 0 | ok 0 | ok 0',
  concat_ws(' | ',
    pg_temp.go('15c record', pg_temp.s('pfinance'), format('select partner.admin_record_transaction(%L::jsonb, %L, %L, %L)',
      jsonb_build_object('leadId', pg_temp.id(997), 'serviceId', pg_temp.id(998), 'description', 'Waiting sale', 'amountKobo', 1000,
                         'transactionDate', pg_temp.today()), repeat('a', 64), pg_temp.k('15c record'), pg_temp.h('15c record'))),
    pg_temp.go('15c rule', pg_temp.s('padmin'), format('select partner.admin_rules_save(null, %L::jsonb, null, %L, %L)',
      jsonb_build_object('memberId', pg_temp.id(997), 'serviceId', pg_temp.id(998), 'ruleScope', 'direct', 'commissionType', 'percentage',
                         'commissionValue', 10, 'effectiveFrom', pg_temp.today()), pg_temp.k('15c rule'), pg_temp.h('15c rule'))),
    pg_temp.create_member('15c member', 'padmin', jsonb_build_object('fullName', 'Waiting Agent', 'email', 'e4-waiting@example.test',
      'memberType', 'master', 'initialRule', jsonb_build_object('serviceId', pg_temp.id(998), 'directPercentBasisPoints', 10)), 172),
    pg_temp.go('15c preview', pg_temp.s('pfinance'), format('select partner.admin_preview(%L, %L, 1000, %L)', pg_temp.id(997),
      pg_temp.id(998), pg_temp.day(0))),
    pg_temp.go('15c rules', pg_temp.s('pfinance'), 'select partner.admin_rules_list(null, 1, 20)') || ' ' || (pg_temp.v('15c rules')->>'total'),
    pg_temp.go('15c transactions', pg_temp.s('pfinance'), 'select partner.admin_transactions_list(null, 1, 20)') || ' '
      || (pg_temp.v('15c transactions')->>'total'),
    pg_temp.go('15c commissions', pg_temp.s('pfinance'), 'select partner.admin_commissions_list(null, 1, 20)') || ' '
      || (pg_temp.v('15c commissions')->>'total')));
rollback to savepoint ledger_lock;
-- The writes take the lock exclusively: held in share mode by another session, it still stops each of them.
select public.dblink_exec('e4_blocker', 'rollback') as ended \gset
select public.dblink_exec('e4_blocker', 'begin') as began \gset
select count(*) as held from public.dblink('e4_blocker',
  'select pg_advisory_xact_lock_shared(hashtextextended(''hid-partner-ledger'', 0))::text') as taken(nothing text) \gset
savepoint ledger_share;
select pg_temp.expect('15c another session holding the ledger lock in share mode: a record, a rule save and a member create still wait for it',
  repeat('55P03 canceling statement due to lock timeout | ', 2) || '55P03 canceling statement due to lock timeout',
  concat_ws(' | ',
    pg_temp.go('15c share record', pg_temp.s('pfinance'), format('select partner.admin_record_transaction(%L::jsonb, %L, %L, %L)',
      jsonb_build_object('leadId', pg_temp.id(997), 'serviceId', pg_temp.id(998), 'description', 'Waiting sale', 'amountKobo', 1000,
                         'transactionDate', pg_temp.today()), repeat('a', 64), pg_temp.k('15c share record'), pg_temp.h('15c share record'))),
    pg_temp.go('15c share rule', pg_temp.s('padmin'), format('select partner.admin_rules_save(null, %L::jsonb, null, %L, %L)',
      jsonb_build_object('memberId', pg_temp.id(997), 'serviceId', pg_temp.id(998), 'ruleScope', 'direct', 'commissionType', 'percentage',
                         'commissionValue', 10, 'effectiveFrom', pg_temp.today()), pg_temp.k('15c share rule'), pg_temp.h('15c share rule'))),
    pg_temp.create_member('15c share member', 'padmin', jsonb_build_object('fullName', 'Waiting Agent', 'email', 'e4-waiting@example.test',
      'memberType', 'field', 'parentMemberId', pg_temp.id(997)), 173)));
rollback to savepoint ledger_share;
select public.dblink_exec('e4_blocker', 'rollback') as ended \gset
-- The lock lasts to the end of the transaction (or subtransaction) that took it, never longer: a write refused after
-- taking it leaves it free for another session at once. A session lock would stay with identity-api's pooled
-- connection and stop every other ledger write.
select pg_temp.expect('15c a record, a rule save and a member create refused after they took the ledger lock keep no hold on it: another session takes it at once after each',
  'HP404 LEAD_NOT_FOUND true | HP404 MEMBER_NOT_FOUND true | HP422 PARENT_NOT_ACTIVE_MASTER true',
  concat_ws(' | ',
    pg_temp.go('15c free record', pg_temp.s('pfinance'), format('select partner.admin_record_transaction(%L::jsonb, %L, %L, %L)',
      jsonb_build_object('leadId', pg_temp.id(997), 'serviceId', pg_temp.id(998), 'description', 'Refused sale', 'amountKobo', 1000,
                         'transactionDate', pg_temp.today()), repeat('a', 64), pg_temp.k('15c free record'), pg_temp.h('15c free record')))
      || ' ' || pg_temp.ledger_free(),
    pg_temp.go('15c free rule', pg_temp.s('padmin'), format('select partner.admin_rules_save(null, %L::jsonb, null, %L, %L)',
      jsonb_build_object('memberId', pg_temp.id(997), 'serviceId', pg_temp.id(998), 'ruleScope', 'direct', 'commissionType', 'percentage',
                         'commissionValue', 10, 'effectiveFrom', pg_temp.today()), pg_temp.k('15c free rule'), pg_temp.h('15c free rule')))
      || ' ' || pg_temp.ledger_free(),
    pg_temp.create_member('15c free member', 'padmin', jsonb_build_object('fullName', 'Refused Agent', 'email', 'e4-refused@example.test',
      'memberType', 'field', 'parentMemberId', pg_temp.id(997)), 174) || ' ' || pg_temp.ledger_free()));
select public.dblink_exec('e4_blocker', 'begin') as began \gset
set local lock_timeout = 0;
select public.dblink_exec('e4_blocker', 'rollback') as ended \gset
select public.dblink_disconnect('e4_blocker') as disconnected \gset
\else
\echo 'EARN-1 E4 suite: dblink is not available, or this session is not a superuser; the ledger lock case (15c) is skipped'
\endif
select pg_temp.expect('m the partner matrix made and linked: M1 with A1 and A1b, M2 with A2, M3, F3, X, QM with QA1',
  'ok ok | ok ok | ok | ok ok | ok ok | ok ok | ok ok | ok ok | ok ok | ok ok',
  concat_ws(' | ',
    pg_temp.create_member('m m1', 'super', '{"fullName": "Ada Okafor", "email": "e4-m1@example.test", "memberType": "master"}', 101)
      || ' ' || pg_temp.link('l m1', 101, 201, 'm1'),
    pg_temp.create_member('m a1', 'super', jsonb_build_object('fullName', 'Ike Agent', 'email', 'e4-a1@example.test',
      'memberType', 'field', 'parentMemberId', pg_temp.member_of(201)), 102) || ' ' || pg_temp.link('l a1', 102, 202, 'a1'),
    pg_temp.create_member('m a1b', 'super', jsonb_build_object('fullName', 'Uche Resting', 'email', 'e4-a1b@example.test',
      'memberType', 'field', 'parentMemberId', pg_temp.member_of(201)), 103),
    pg_temp.create_member('m m2', 'padmin', '{"fullName": "Bola Adeyemi", "email": "e4-m2@example.test", "memberType": "master"}', 104)
      || ' ' || pg_temp.link('l m2', 104, 204, 'm2'),
    pg_temp.create_member('m a2', 'super', jsonb_build_object('fullName', 'Chidi Eze', 'email', 'e4-a2@example.test',
      'memberType', 'field', 'parentMemberId', pg_temp.member_of(204)), 105) || ' ' || pg_temp.link('l a2', 105, 205, 'a2'),
    pg_temp.create_member('m m3', 'super', '{"fullName": "Ngozi Third", "email": "e4-m3@example.test", "memberType": "master"}', 110)
      || ' ' || pg_temp.link('l m3', 110, 210, 'm3'),
    pg_temp.create_member('m f3', 'super', '{"fullName": "Dayo Bello", "email": "e4-f3@example.test", "memberType": "field"}', 106)
      || ' ' || pg_temp.link('l f3', 106, 206, 'f3'),
    pg_temp.create_member('m x', 'super', '{"fullName": "Efe Inactive", "email": "e4-x@example.test", "memberType": "master"}', 107)
      || ' ' || pg_temp.link('l x', 107, 207, 'x'),
    pg_temp.create_member('m qm', 'super', '{"fullName": "QA Partner Suite", "email": "earn+e4suite1@healthidentitydirectory.com", "memberType": "master", "isQa": true}', 108, true)
      || ' ' || pg_temp.link('l qm', 108, 208, 'qm'),
    pg_temp.create_member('m qa1', 'super', jsonb_build_object('fullName', 'QA Field Suite', 'email', 'earn+e4suite2@healthidentitydirectory.com',
      'memberType', 'field', 'parentMemberId', pg_temp.member_of(208), 'isQa', true), 109, true)
      || ' ' || pg_temp.link('l qa1', 109, 209, 'qa1')));
-- M4, an inactive master, and A4, its active agent: a state no function reaches since the import was dropped
-- (Q-O8 A), made by owner inserts with the hierarchy trigger off. The parent-active checks must still refuse it.
insert into auth.accounts (id, subject, email, status) values
  (pg_temp.id(211), pg_temp.s('a4'), 'e4-a4@example.test', 'active');
alter table partner.members disable trigger members_hierarchy;
insert into partner.members (id, full_name, email, member_type, status, source, created_by_account_id) values
  (pg_temp.id(304), 'Funmi Imported', 'e4-m4@example.test', 'master', 'inactive', 'manual', pg_temp.id(1));
insert into partner.members (id, full_name, email, member_type, parent_member_id, status, source,
  created_by_account_id) values
  (pg_temp.id(305), 'Gozie Imported', 'e4-a4@example.test', 'field', pg_temp.id(304), 'active', 'manual', pg_temp.id(1));
alter table partner.members enable trigger members_hierarchy;
update partner.members set account_id = pg_temp.id(211), row_version = row_version + 1 where id = pg_temp.id(305);
select pg_temp.member_of(201) as m1, pg_temp.member_of(202) as a1, pg_temp.member_named('Uche Resting') as a1b,
       pg_temp.member_of(204) as m2, pg_temp.member_of(205) as a2, pg_temp.member_of(210) as m3,
       pg_temp.member_of(206) as f3, pg_temp.member_of(207) as x, pg_temp.member_of(208) as qm,
       pg_temp.member_of(209) as qa1, pg_temp.id(304) as m4, pg_temp.id(305) as a4,
       pg_temp.svc('Hospital EMR') as emr, pg_temp.svc('Laboratory Management') as lab \gset
-- Each member's history from 400 days ago (owner rows), so transactions on past days have parents.
select pg_temp.expect('m the parents from 400 days ago: A1, A1b under M1, A2 under M2, QA1 under QM, A4 under M4', 'ok ok ok ok ok',
  concat_ws(' ', pg_temp.history(:'a1', :'m1', -400), pg_temp.history(:'a1b', :'m1', -400),
            pg_temp.history(:'a2', :'m2', -400), pg_temp.history(:'qa1', :'qm', -400), pg_temp.history(:'a4', :'m4', -400)));
select pg_temp.expect('m the agreement activated and accepted by every linked active member', 'ok | ok ok ok ok ok ok ok ok',
  pg_temp.go('activate 1.0', pg_temp.s('super'), format('select partner.admin_agreement_activate(''1.0'', %L, %L)',
    pg_temp.k('activate 1.0'), pg_temp.h('activate 1.0')))
  || ' | ' || concat_ws(' ', pg_temp.accept('accept m1', 'm1'), pg_temp.accept('accept a1', 'a1'), pg_temp.accept('accept m2', 'm2'),
            pg_temp.accept('accept a2', 'a2'), pg_temp.accept('accept m3', 'm3'), pg_temp.accept('accept f3', 'f3'),
            pg_temp.accept('accept qm', 'qm'), pg_temp.accept('accept qa1', 'qa1')));
select pg_temp.expect('m one lead per member, with EMR and LAB but F3''s, QA1''s and A4''s (EMR only), and A1''s second lead (LAB only)',
  'ok ok ok ok ok ok ok ok ok',
  concat_ws(' ', pg_temp.admin_lead('lead a1', :'a1', 'Ikeja Suite Clinic', array[:'emr', :'lab']::uuid[]),
            pg_temp.admin_lead('lead a1 lab', :'a1', 'Yaba Suite Laboratory', array[:'lab']::uuid[]),
            pg_temp.admin_lead('lead a1b', :'a1b', 'Ogba Suite Clinic', array[:'emr', :'lab']::uuid[]),
            pg_temp.admin_lead('lead m1', :'m1', 'Surulere Suite Hospital', array[:'emr', :'lab']::uuid[]),
            pg_temp.admin_lead('lead a2', :'a2', 'Lekki Suite Clinic', array[:'emr', :'lab']::uuid[]),
            pg_temp.admin_lead('lead f3', :'f3', 'Ajah Suite Clinic', array[:'emr']::uuid[]),
            pg_temp.admin_lead('lead qa1', :'qa1', 'QA Suite Clinic', array[:'emr']::uuid[]),
            pg_temp.admin_lead('lead a4', :'a4', 'Ikorodu Suite Clinic', array[:'emr']::uuid[]),
            pg_temp.admin_lead('lead m3', :'m3', 'Epe Suite Clinic', array[:'emr', :'lab']::uuid[])));
select pg_temp.lid('lead a1') as lead_a1, pg_temp.lid('lead a1 lab') as lead_a1_lab, pg_temp.lid('lead a1b') as lead_a1b,
       pg_temp.lid('lead m1') as lead_m1, pg_temp.lid('lead a2') as lead_a2, pg_temp.lid('lead f3') as lead_f3,
       pg_temp.lid('lead qa1') as lead_qa1, pg_temp.lid('lead a4') as lead_a4, pg_temp.lid('lead m3') as lead_m3 \gset
select pg_temp.expect('m X and A1b set inactive', 'ok ok',
  pg_temp.update_member('x off', 'super', :'x', '{"status": "inactive"}') || ' '
  || pg_temp.update_member('a1b off', 'super', :'a1b', '{"status": "inactive"}'));

-- 6. Table rules, on owner rows in a savepoint.
-- First the undo's first statement with a single ledger row (one rule, no revision): it refuses as with many.
savepoint one_row;
insert into partner.commission_rules (id, member_id, service_id, commission_type, commission_value, rule_scope,
  effective_from, created_by_account_id)
values (pg_temp.id(601), :'a1', :'emr', 'percentage', 1000, 'direct', current_date, pg_temp.id(1));
select pg_temp.expect('6 the undo''s first statement with a single ledger row: it refuses without the two settings; with both it goes on',
  'P0001 the ledger holds 1 rows: set hid.undo_export_sha256 to the export''s sha256 and '
  || 'hid.undo_owner_approval to the owner''s written approval first; undo nothing | passes',
  pg_temp.undo_guard(null, null) || ' | ' || pg_temp.undo_guard(repeat('0a', 32), 'e4 suite approval'));
rollback to savepoint one_row;
savepoint rules;
insert into partner.commission_rules (id, member_id, service_id, commission_type, commission_value, rule_scope,
  effective_from, created_by_account_id)
values (pg_temp.id(601), :'a1', :'emr', 'percentage', 1000, 'direct', current_date, pg_temp.id(1)),
       (pg_temp.id(602), :'m1', :'emr', 'percentage', 250, 'override', current_date, pg_temp.id(1));
insert into partner.commission_rule_revisions (id, rule_id, revision, before, after, changed_by_account_id)
values (pg_temp.id(603), pg_temp.id(601), 1, null, ('{"commissionType": "percentage", "commissionValue": 1000, '
  || '"ruleScope": "direct", "effectiveFrom": "2026-12-01", "status": "active"}')::jsonb, pg_temp.id(1));
insert into partner.transactions (id, lead_id, service_id, member_id, description, amount_kobo, transaction_date,
  reference, source, preview_sha256, recorded_by_account_id)
values (pg_temp.id(611), :'lead_a1', :'emr', :'a1', 'Rule suite sale', 100000, current_date, 'RULE-611', 'manual',
  repeat('a', 64), pg_temp.id(3));
insert into partner.commissions (id, transaction_id, member_id, earning_kind, commission_type, commission_value,
  commission_amount_kobo, source)
values (pg_temp.id(621), pg_temp.id(611), :'a1', 'direct', 'percentage', 1000, 10000, 'manual');
insert into partner.commission_adjustments (id, commission_id, amount_kobo, reason, source, recorded_by_account_id)
values (pg_temp.id(631), pg_temp.id(621), -100, 'Fixed in the suite', 'manual', pg_temp.id(3));
select pg_temp.expect('6a TRUNCATE refused on each E4 table, even to the owner',
  'commission_adjustments commission_rule_revisions commission_rules commissions transactions',
  (select string_agg(relname, ' ' order by relname) from pg_class
    where relnamespace = 'partner'::regnamespace and relkind = 'r'
      and relname in ('commission_rules', 'commission_rule_revisions', 'transactions', 'commissions', 'commission_adjustments')
      and pg_temp.owner_try(format('truncate partner.%I cascade', relname)) like '55000 partner.% is append-only'));
select pg_temp.expect('6b UPDATE and DELETE refused on the four append-only tables, DELETE on commission_rules',
  'commission_adjustments commission_rule_revisions commissions transactions | commission_rules',
  (select string_agg(table_name, ' ' order by table_name)
     from unnest(array['commission_rule_revisions', 'transactions', 'commissions', 'commission_adjustments']) table_name
    where pg_temp.owner_try(format('update partner.%I set created_at = created_at', table_name)) like '55000 partner.% is append-only'
      and pg_temp.owner_try(format('delete from partner.%I', table_name)) like '55000 partner.% is append-only')
  || ' | ' || (select string_agg(table_name, ' ') from unnest(array['commission_rules']) table_name
                where pg_temp.owner_try(format('delete from partner.%I', table_name)) like '55000 partner.% is append-only'));
select pg_temp.expect('6c commission_rules_guard: member, service, scope, creator, creation and id never change; row_version by exactly 1',
  repeat('55000 PARTNER_COMMISSION_RULE_IMMUTABLE | ', 7) || '55000 PARTNER_COMMISSION_RULE_IMMUTABLE',
  concat_ws(' | ',
    pg_temp.owner_try(format('update partner.commission_rules set member_id = %L, row_version = row_version + 1 where id = %L', :'a2', pg_temp.id(601))),
    pg_temp.owner_try(format('update partner.commission_rules set service_id = %L, row_version = row_version + 1 where id = %L', :'lab', pg_temp.id(601))),
    pg_temp.owner_try(format('update partner.commission_rules set rule_scope = ''direct'', row_version = row_version + 1 where id = %L', pg_temp.id(602))),
    pg_temp.owner_try(format('update partner.commission_rules set created_by_account_id = %L, row_version = row_version + 1 where id = %L', pg_temp.id(2), pg_temp.id(601))),
    pg_temp.owner_try(format('update partner.commission_rules set created_at = created_at - interval ''1 day'', row_version = row_version + 1 where id = %L', pg_temp.id(601))),
    pg_temp.owner_try(format('update partner.commission_rules set id = %L, row_version = row_version + 1 where id = %L', pg_temp.id(699), pg_temp.id(601))),
    pg_temp.owner_try(format('update partner.commission_rules set status = ''inactive'', row_version = row_version + 2 where id = %L', pg_temp.id(601))),
    pg_temp.owner_try(format('update partner.commission_rules set status = ''inactive'' where id = %L', pg_temp.id(601)))));
select pg_temp.expect('6c the type, value, day and status change with row_version + 1; updated_at may move',
  'ok | ok | ok | ok | fixed 5000 inactive 5',
  concat_ws(' | ',
    pg_temp.owner_try(format('update partner.commission_rules set status = ''inactive'', row_version = row_version + 1 where id = %L', pg_temp.id(601))),
    pg_temp.owner_try(format('update partner.commission_rules set commission_value = 1500, row_version = row_version + 1, updated_at = clock_timestamp() where id = %L', pg_temp.id(601))),
    pg_temp.owner_try(format('update partner.commission_rules set commission_type = ''fixed'', commission_value = 5000, row_version = row_version + 1 where id = %L', pg_temp.id(601))),
    pg_temp.owner_try(format('update partner.commission_rules set effective_from = effective_from - 1, row_version = row_version + 1 where id = %L', pg_temp.id(601))),
    pg_temp.q(format('select concat_ws('' '', commission_type, commission_value, status, row_version) from partner.commission_rules where id = %L', pg_temp.id(601)))));
select pg_temp.expect('6c an override rule needs a master (an agent, an unknown member: the guard runs before the foreign key); a direct rule for an agent and an override for a master are admitted',
  'HP422 OVERRIDE_REQUIRES_MASTER | HP422 OVERRIDE_REQUIRES_MASTER | ok | ok | HP422 OVERRIDE_REQUIRES_MASTER',
  concat_ws(' | ',
    pg_temp.owner_try(format('insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from) values (%L, %L, ''percentage'', 100, ''override'', current_date)', :'a1', :'lab')),
    pg_temp.owner_try(format('insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from) values (%L, %L, ''percentage'', 100, ''override'', current_date)', pg_temp.id(999), :'lab')),
    pg_temp.owner_try(format('insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from) values (%L, %L, ''percentage'', 100, ''direct'', current_date)', :'a1', :'lab')),
    pg_temp.owner_try(format('insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from) values (%L, %L, ''percentage'', 100, ''override'', current_date)', :'m2', :'lab')),
    pg_temp.owner_try(format('insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from) values (%L, %L, ''fixed'', 100, ''override'', current_date - 1)', :'f3', :'lab'))));
create function pg_temp.check_name(statement text) returns text language sql as $$
  select coalesce(substring(pg_temp.owner_try(statement) from '^23514 .*constraint "([^"]+)"'), pg_temp.owner_try(statement))
$$;
select pg_temp.expect('6d the CHECKs of the rules and revisions (23514), each named',
  'commission_rules_value_ck commission_rules_value_ck commission_rules_commission_type_ck commission_rules_rule_scope_ck '
  || 'commission_rules_status_ck commission_rules_row_version_ck commission_rule_revisions_revision_ck '
  || 'commission_rule_revisions_revision_ck commission_rule_revisions_revision_ck commission_rule_revisions_after_ck '
  || 'commission_rule_revisions_after_ck commission_rule_revisions_after_ck commission_rule_revisions_before_ck '
  || 'commission_rule_revisions_before_ck',
  (select string_agg(pg_temp.check_name(statement), ' ' order by position)
     from unnest(array[
       format('insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from) values (%L, %L, ''percentage'', 10001, ''direct'', current_date - 5)', :'a1', :'emr'),
       format('insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from) values (%L, %L, ''fixed'', -1, ''direct'', current_date - 5)', :'a1', :'emr'),
       format('insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from) values (%L, %L, ''tiered'', 1, ''direct'', current_date - 5)', :'a1', :'emr'),
       format('insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from) values (%L, %L, ''fixed'', 1, ''team'', current_date - 5)', :'a1', :'emr'),
       format('insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from, status) values (%L, %L, ''fixed'', 1, ''direct'', current_date - 5, ''paused'')', :'a1', :'emr'),
       format('insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from, row_version) values (%L, %L, ''fixed'', 1, ''direct'', current_date - 5, 0)', :'a1', :'emr'),
       format('insert into partner.commission_rule_revisions (rule_id, revision, after) values (%L, 0, %L)', pg_temp.id(601), '{"commissionType": "fixed", "commissionValue": 1, "ruleScope": "direct", "effectiveFrom": "2026-12-01", "status": "active"}'),
       format('insert into partner.commission_rule_revisions (rule_id, revision, before, after) values (%L, 1, %L, %L)', pg_temp.id(602), '{"commissionType": "fixed", "commissionValue": 1, "ruleScope": "override", "effectiveFrom": "2026-12-01", "status": "active"}', '{"commissionType": "fixed", "commissionValue": 1, "ruleScope": "override", "effectiveFrom": "2026-12-01", "status": "active"}'),
       format('insert into partner.commission_rule_revisions (rule_id, revision, after) values (%L, 2, %L)', pg_temp.id(601), '{"commissionType": "fixed", "commissionValue": 1, "ruleScope": "direct", "effectiveFrom": "2026-12-01", "status": "active"}'),
       format('insert into partner.commission_rule_revisions (rule_id, revision, after) values (%L, 1, %L)', pg_temp.id(602), '{"commissionType": "fixed", "commissionValue": 1, "ruleScope": "override", "effectiveFrom": "2026-12-01"}'),
       format('insert into partner.commission_rule_revisions (rule_id, revision, after) values (%L, 1, %L)', pg_temp.id(602), '{"commissionType": "fixed", "commissionValue": 1, "ruleScope": "override", "effectiveFrom": "2026-12-01", "status": "active", "memberId": "x"}'),
       format('insert into partner.commission_rule_revisions (rule_id, revision, after) values (%L, 1, %L)', pg_temp.id(602), '"fixed"'),
       format('insert into partner.commission_rule_revisions (rule_id, revision, before, after) values (%L, 2, %L, %L)', pg_temp.id(601), '{"commissionType": "fixed"}', '{"commissionType": "fixed", "commissionValue": 1, "ruleScope": "direct", "effectiveFrom": "2026-12-01", "status": "active"}'),
       format('insert into partner.commission_rule_revisions (rule_id, revision, before, after) values (%L, 2, %L, %L)', pg_temp.id(601), '[1]', '{"commissionType": "fixed", "commissionValue": 1, "ruleScope": "direct", "effectiveFrom": "2026-12-01", "status": "active"}')])
          with ordinality item(statement, position)));
select pg_temp.expect('6d the CHECKs of the transactions (23514), each named; source import is refused, with a recorder and hash or without (nothing is imported, Q-O8 A)',
  'transactions_amount_ck transactions_amount_ck transactions_currency_ck transactions_description_ck '
  || 'transactions_description_ck transactions_description_ck transactions_reference_ck transactions_reference_ck '
  || 'transactions_notes_ck transactions_notes_ck transactions_source_value_ck transactions_preview_sha256_ck '
  || 'transactions_source_ck transactions_source_ck | transactions_source_value_ck transactions_source_ck',
  (select string_agg(pg_temp.check_name(statement), ' ' order by position)
     from unnest(array[
       format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''Sale'', 0, current_date, ''manual'', repeat(''a'', 64), %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3)),
       format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''Sale'', -1, current_date, ''manual'', repeat(''a'', 64), %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3)),
       format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, currency, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''Sale'', 1, current_date, ''USD'', ''manual'', repeat(''a'', 64), %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3)),
       format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''  '', 1, current_date, ''manual'', repeat(''a'', 64), %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3)),
       format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, repeat(''d'', 201), 1, current_date, ''manual'', repeat(''a'', 64), %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3)),
       format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, '' Sale'', 1, current_date, ''manual'', repeat(''a'', 64), %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3)),
       format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, reference, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''Sale'', 1, current_date, ''  '', ''manual'', repeat(''a'', 64), %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3)),
       format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, reference, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''Sale'', 1, current_date, ''REF-1 '', ''manual'', repeat(''a'', 64), %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3)),
       format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, notes, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''Sale'', 1, current_date, repeat(''n'', 2001), ''manual'', repeat(''a'', 64), %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3)),
       format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, notes, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''Sale'', 1, current_date, ''Paid '', ''manual'', repeat(''a'', 64), %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3)),
       format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''Sale'', 1, current_date, ''other'', repeat(''a'', 64), %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3)),
       format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''Sale'', 1, current_date, ''manual'', repeat(''A'', 64), %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3)),
       format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, source, preview_sha256) values (%L, %L, %L, ''Sale'', 1, current_date, ''manual'', repeat(''a'', 64))', :'lead_a1', :'emr', :'a1'),
       format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, source, recorded_by_account_id) values (%L, %L, %L, ''Sale'', 1, current_date, ''manual'', %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3))])
          with ordinality item(statement, position))
  || ' | ' || pg_temp.check_name(format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''Imported sale'', 1, current_date, ''import'', repeat(''a'', 64), %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3)))
  || ' ' || pg_temp.check_name(format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, source) values (%L, %L, %L, ''Imported sale'', 1, current_date, ''import'')', :'lead_a1', :'emr', :'a1')));
select pg_temp.expect('6d the CHECKs of the commissions and adjustments (23514), each named; source import is refused, an adjustment''s with a recorder or without (nothing is imported, Q-O8 A)',
  'commissions_amount_ck commissions_value_ck commissions_earning_kind_ck commissions_commission_type_ck commissions_source_ck '
  || 'commission_adjustments_amount_ck commission_adjustments_reason_ck commission_adjustments_reason_ck '
  || 'commission_adjustments_reason_ck commission_adjustments_source_ck commission_adjustments_source_value_ck | '
  || 'commissions_source_ck commission_adjustments_source_value_ck commission_adjustments_source_ck',
  (select string_agg(pg_temp.check_name(statement), ' ' order by position)
     from unnest(array[
       format('insert into partner.commissions (transaction_id, member_id, earning_kind, commission_type, commission_value, commission_amount_kobo, source) values (%L, %L, ''override'', ''percentage'', 1, -1, ''manual'')', pg_temp.id(611), :'m1'),
       format('insert into partner.commissions (transaction_id, member_id, earning_kind, commission_type, commission_value, commission_amount_kobo, source) values (%L, %L, ''override'', ''percentage'', -1, 1, ''manual'')', pg_temp.id(611), :'m1'),
       format('insert into partner.commissions (transaction_id, member_id, earning_kind, commission_type, commission_value, commission_amount_kobo, source) values (%L, %L, ''bonus'', ''percentage'', 1, 1, ''manual'')', pg_temp.id(611), :'m1'),
       format('insert into partner.commissions (transaction_id, member_id, earning_kind, commission_type, commission_value, commission_amount_kobo, source) values (%L, %L, ''override'', ''tiered'', 1, 1, ''manual'')', pg_temp.id(611), :'m1'),
       format('insert into partner.commissions (transaction_id, member_id, earning_kind, commission_type, commission_value, commission_amount_kobo, source) values (%L, %L, ''override'', ''percentage'', 1, 1, ''other'')', pg_temp.id(611), :'m1'),
       format('insert into partner.commission_adjustments (commission_id, amount_kobo, reason, source, recorded_by_account_id) values (%L, 0, ''Fixed it'', ''manual'', %L)', pg_temp.id(621), pg_temp.id(3)),
       format('insert into partner.commission_adjustments (commission_id, amount_kobo, reason, source, recorded_by_account_id) values (%L, 1, ''Four'', ''manual'', %L)', pg_temp.id(621), pg_temp.id(3)),
       format('insert into partner.commission_adjustments (commission_id, amount_kobo, reason, source, recorded_by_account_id) values (%L, 1, repeat(''r'', 501), ''manual'', %L)', pg_temp.id(621), pg_temp.id(3)),
       format('insert into partner.commission_adjustments (commission_id, amount_kobo, reason, source, recorded_by_account_id) values (%L, 1, '' Fixed it'', ''manual'', %L)', pg_temp.id(621), pg_temp.id(3)),
       format('insert into partner.commission_adjustments (commission_id, amount_kobo, reason, source) values (%L, 1, ''Fixed it'', ''manual'')', pg_temp.id(621)),
       format('insert into partner.commission_adjustments (commission_id, amount_kobo, reason, source, recorded_by_account_id) values (%L, 1, ''Fixed it'', ''other'', %L)', pg_temp.id(621), pg_temp.id(3))])
          with ordinality item(statement, position))
  || ' | ' || pg_temp.check_name(format('insert into partner.commissions (transaction_id, member_id, earning_kind, commission_type, commission_value, commission_amount_kobo, source) values (%L, %L, ''override'', ''percentage'', 1, 1, ''import'')', pg_temp.id(611), :'m1'))
  || ' ' || pg_temp.check_name(format('insert into partner.commission_adjustments (commission_id, amount_kobo, reason, source, recorded_by_account_id) values (%L, 1, ''Imported fix'', ''import'', %L)', pg_temp.id(621), pg_temp.id(3)))
  || ' ' || pg_temp.check_name(format('insert into partner.commission_adjustments (commission_id, amount_kobo, reason, source) values (%L, 1, ''Imported fix'', ''import'')', pg_temp.id(621))));
select pg_temp.expect('6d the edges admitted: a percentage of 10000, a fixed rule above it, a commission of 0, a reason of 5 and of 500',
  'ok ok ok ok ok',
  concat_ws(' ',
    pg_temp.owner_try(format('insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from) values (%L, %L, ''percentage'', 10000, ''direct'', current_date - 7)', :'a1', :'emr')),
    pg_temp.owner_try(format('insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from) values (%L, %L, ''fixed'', 9000000, ''direct'', current_date - 8)', :'a1', :'emr')),
    pg_temp.owner_try(format('insert into partner.commissions (transaction_id, member_id, earning_kind, commission_type, commission_value, commission_amount_kobo, source) values (%L, %L, ''override'', ''percentage'', 0, 0, ''manual'')', pg_temp.id(611), :'m1')),
    pg_temp.owner_try(format('insert into partner.commission_adjustments (commission_id, amount_kobo, reason, source, recorded_by_account_id) values (%L, 1, ''Fives'', ''manual'', %L)', pg_temp.id(621), pg_temp.id(3))),
    pg_temp.owner_try(format('insert into partner.commission_adjustments (commission_id, amount_kobo, reason, source, recorded_by_account_id) values (%L, 1, repeat(''r'', 500), ''manual'', %L)', pg_temp.id(621), pg_temp.id(3)))));
create function pg_temp.unique_name(statement text) returns text language sql as $$
  select coalesce(substring(pg_temp.owner_try(statement) from '^23505 .*constraint "([^"]+)"'), pg_temp.owner_try(statement))
$$;
select pg_temp.expect('6e the unique backstops (23505): a rule''s member, service, scope and day; a revision number; a reference; a commission''s transaction, member and kind',
  'commission_rules_member_service_scope_from_key commission_rule_revisions_rule_revision_key transactions_reference_uq commissions_transaction_member_kind_key',
  concat_ws(' ',
    pg_temp.unique_name(format('insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from, status) values (%L, %L, ''fixed'', 1, ''direct'', (select effective_from from partner.commission_rules where id = %L), ''inactive'')', :'a1', :'emr', pg_temp.id(601))),
    pg_temp.unique_name(format('insert into partner.commission_rule_revisions (rule_id, revision, after) values (%L, 1, %L)', pg_temp.id(601), '{"commissionType": "fixed", "commissionValue": 1, "ruleScope": "direct", "effectiveFrom": "2026-12-01", "status": "active"}')),
    pg_temp.unique_name(format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, reference, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''Sale'', 1, current_date, ''RULE-611'', ''manual'', repeat(''a'', 64), %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3))),
    pg_temp.unique_name(format('insert into partner.commissions (transaction_id, member_id, earning_kind, commission_type, commission_value, commission_amount_kobo, source) values (%L, %L, ''direct'', ''fixed'', 1, 1, ''manual'')', pg_temp.id(611), :'a1'))));
select pg_temp.expect('6e admitted beside them: the same day in the other scope, a reference in another case, more transactions without one, the same member with the other kind',
  'ok ok ok ok ok',
  concat_ws(' ',
    pg_temp.owner_try(format('insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from) values (%L, %L, ''fixed'', 1, ''direct'', (select effective_from from partner.commission_rules where id = %L))', :'m1', :'emr', pg_temp.id(602))),
    pg_temp.owner_try(format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, reference, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''Sale'', 1, current_date, ''rule-611'', ''manual'', repeat(''a'', 64), %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3))),
    pg_temp.owner_try(format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''Sale'', 1, current_date, ''manual'', repeat(''a'', 64), %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3))),
    pg_temp.owner_try(format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''Sale'', 1, current_date, ''manual'', repeat(''a'', 64), %L)', :'lead_a1', :'emr', :'a1', pg_temp.id(3))),
    pg_temp.owner_try(format('insert into partner.commissions (transaction_id, member_id, earning_kind, commission_type, commission_value, commission_amount_kobo, source) values (%L, %L, ''override'', ''fixed'', 1, 1, ''manual'')', pg_temp.id(611), :'a1'))));
create function pg_temp.key_name(statement text) returns text language sql as $$
  select coalesce(substring(pg_temp.owner_try(statement) from '^23503 .*constraint "([^"]+)"'), pg_temp.owner_try(statement))
$$;
select pg_temp.expect('6f the foreign keys (23503): a rule''s member and service, a revision''s rule, a transaction''s lead, service and member, a commission''s transaction and member, an adjustment''s commission',
  'commission_rules_member_id_fkey commission_rules_service_id_fkey commission_rule_revisions_rule_id_fkey '
  || 'transactions_lead_id_fkey transactions_service_id_fkey transactions_member_id_fkey commissions_transaction_id_fkey '
  || 'commissions_member_id_fkey commission_adjustments_commission_id_fkey',
  (select string_agg(pg_temp.key_name(statement), ' ' order by position)
     from unnest(array[
       format('insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from) values (%L, %L, ''fixed'', 1, ''direct'', current_date)', pg_temp.id(999), :'emr'),
       format('insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from) values (%L, %L, ''fixed'', 1, ''direct'', current_date)', :'a1', pg_temp.id(999)),
       format('insert into partner.commission_rule_revisions (rule_id, revision, after) values (%L, 1, %L)', pg_temp.id(999), '{"commissionType": "fixed", "commissionValue": 1, "ruleScope": "direct", "effectiveFrom": "2026-12-01", "status": "active"}'),
       format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''Sale'', 1, current_date, ''manual'', repeat(''a'', 64), %L)', pg_temp.id(999), :'emr', :'a1', pg_temp.id(3)),
       format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''Sale'', 1, current_date, ''manual'', repeat(''a'', 64), %L)', :'lead_a1', pg_temp.id(999), :'a1', pg_temp.id(3)),
       format('insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, source, preview_sha256, recorded_by_account_id) values (%L, %L, %L, ''Sale'', 1, current_date, ''manual'', repeat(''a'', 64), %L)', :'lead_a1', :'emr', pg_temp.id(999), pg_temp.id(3)),
       format('insert into partner.commissions (transaction_id, member_id, earning_kind, commission_type, commission_value, commission_amount_kobo, source) values (%L, %L, ''direct'', ''fixed'', 1, 1, ''manual'')', pg_temp.id(999), :'a1'),
       format('insert into partner.commissions (transaction_id, member_id, earning_kind, commission_type, commission_value, commission_amount_kobo, source) values (%L, %L, ''override'', ''fixed'', 1, 1, ''manual'')', pg_temp.id(611), pg_temp.id(999)),
       format('insert into partner.commission_adjustments (commission_id, amount_kobo, reason, source, recorded_by_account_id) values (%L, 1, ''Suite fix'', ''manual'', %L)', pg_temp.id(999), pg_temp.id(3))])
          with ordinality item(statement, position)));
\if :e4_superuser
-- A member, service and lead the ledger names cannot be deleted even past their no_delete triggers (ON DELETE
-- RESTRICT): the rows made here are named by the ledger rows below and by nothing else.
reset role;
alter table partner.members disable trigger no_delete;
alter table partner.services disable trigger no_delete;
alter table partner.leads disable trigger no_delete;
set local role :"e4_owner";
insert into partner.members (id, full_name, email, member_type, source, created_by_account_id) values
  (pg_temp.id(641), 'Restrict Suite Master', 'e4-restrict@example.test', 'master', 'manual', pg_temp.id(1));
insert into partner.services (id, name) values (pg_temp.id(642), 'Restrict Suite Service');
insert into partner.leads (id, name, category_id, member_id, registered_on) values
  (pg_temp.id(643), 'Restrict Suite Clinic', pg_temp.cat('Clinic'), :'m3', current_date);
insert into partner.commission_rules (member_id, service_id, commission_type, commission_value, rule_scope, effective_from)
values (pg_temp.id(641), pg_temp.id(642), 'fixed', 1, 'override', current_date);
insert into partner.transactions (lead_id, service_id, member_id, description, amount_kobo, transaction_date, source,
  preview_sha256, recorded_by_account_id)
values (pg_temp.id(643), pg_temp.id(642), :'m3', 'Sale', 1, current_date, 'manual', repeat('a', 64), pg_temp.id(3));
select pg_temp.expect('6f a member, a service and a lead the ledger names: never deleted (on delete restrict)',
  'commission_rules_member_id_fkey commission_rules_service_id_fkey transactions_lead_id_fkey',
  concat_ws(' ', pg_temp.key_name(format('delete from partner.members where id = %L', pg_temp.id(641))),
            pg_temp.key_name(format('delete from partner.services where id = %L', pg_temp.id(642))),
            pg_temp.key_name(format('delete from partner.leads where id = %L', pg_temp.id(643)))));
\else
\echo 'EARN-1 E4 suite: not a superuser session; the on-delete-restrict case of 6f is skipped'
\endif
rollback to savepoint rules;

-- 7. The money arithmetic, through admin_preview (the finance admin), with rules saved through admin_rules_save.
-- A preview's rows in one line, or its refusal.
create function pg_temp.split(label text, lead uuid, service uuid, amount bigint, on_day date) returns text
language plpgsql as $$
declare
  answer text;
begin
  answer := pg_temp.preview(label, 'pfinance', lead, service, amount, on_day);
  if answer <> 'ok' then
    return answer;
  end if;
  return pg_temp.rows_of(label);
end
$$;
-- A1's EMR rate set to bp (a PATCH), then the direct row of a preview of amount on Lead A1.
create function pg_temp.line(amount bigint, bp bigint) returns text language plpgsql as $$
declare
  answer text;
begin
  answer := pg_temp.rule('7a rule ' || amount || ' ' || bp, 'padmin', pg_temp.rid('r a1 emr'),
    jsonb_build_object('commissionValue', bp));
  if answer <> 'ok' then
    return 'rule: ' || answer;
  end if;
  answer := pg_temp.preview('7a ' || amount || ' ' || bp, 'pfinance', pg_temp.lid('lead a1'), pg_temp.svc('Hospital EMR'),
    amount, pg_temp.day(0));
  if answer <> 'ok' then
    return answer;
  end if;
  return jsonb_array_length(pg_temp.v('7a ' || amount || ' ' || bp)->'rows') || ':'
    || (pg_temp.v('7a ' || amount || ' ' || bp)->'rows'->0->>'commissionAmountKobo');
end
$$;
create function pg_temp.frozen(commission uuid) returns text language sql volatile as $$
  select concat_ws(' ', earning->'rate'->>'commissionType', earning->'rate'->>'commissionValue', earning->>'originalKobo',
                   (select transaction_row.amount_kobo::text from partner.transactions transaction_row
                     where transaction_row.id = (earning->>'transactionId')::uuid))
    from (select partner.earning_json(commission, false) as earning) earning_row
$$;
savepoint money;
select pg_temp.expect('7a A1''s direct EMR rule from 400 days ago', 'ok',
  pg_temp.new_rule('r a1 emr', :'a1', :'emr', 'direct', 'percentage', 1250, -400));
select pg_temp.expect('7a a percentage row is (amount * bp + 5000) / 10000 in integer arithmetic (half away from zero): 12,345 at 1250, 3 and 1 at 5000, 1 at 4999 and 1, 15 at 3333, 7 at 7143, 2 at 2500, 99 at 9999, 100,000,000 at 10000',
  '1:1543 1:2 1:1 1:0 1:0 1:5 1:5 1:1 1:99 1:100000000',
  concat_ws(' ', pg_temp.line(12345, 1250), pg_temp.line(3, 5000), pg_temp.line(1, 5000), pg_temp.line(1, 4999),
            pg_temp.line(1, 1), pg_temp.line(15, 3333), pg_temp.line(7, 7143), pg_temp.line(2, 2500), pg_temp.line(99, 9999),
            pg_temp.line(100000000, 10000)));
select pg_temp.expect('7b A1''s direct rate back to 1000 with M1''s override: two rows, direct first, with the names; the total',
  'ok ok | direct Ike Agent percentage 1000 1000000, override Ada Okafor percentage 250 250000 | 1250000',
  pg_temp.rule('7b a1 1000', 'padmin', pg_temp.rid('r a1 emr'), '{"commissionValue": 1000}') || ' '
  || pg_temp.new_rule('r m1 emr', :'m1', :'emr', 'override', 'percentage', 250, -400) || ' | '
  || pg_temp.split('7b', :'lead_a1', :'emr', 10000000, pg_temp.day(-1)) || ' | ' || (pg_temp.v('7b')->>'totalKobo'));
select pg_temp.expect('7b the answer is {rows, totalKobo, previewSha256}, each row PreviewRow',
  'previewSha256 rows totalKobo | commissionAmountKobo commissionType commissionValue earningKind memberId memberName',
  (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('7b')) key) || ' | '
  || (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('7b')->'rows'->1) key));
select pg_temp.expect('7b previewSha256 is the sha256 of the document of contract 6.4 (rows direct then override, no names)',
  encode(sha256(convert_to(jsonb_build_object('leadId', :'lead_a1'::uuid, 'serviceId', :'emr'::uuid, 'amountKobo', 10000000,
    'transactionDate', pg_temp.today(-1), 'rows', jsonb_build_array(
      jsonb_build_object('memberId', :'a1'::uuid, 'earningKind', 'direct', 'commissionType', 'percentage',
                         'commissionValue', 1000, 'commissionAmountKobo', 1000000),
      jsonb_build_object('memberId', :'m1'::uuid, 'earningKind', 'override', 'commissionType', 'percentage',
                         'commissionValue', 250, 'commissionAmountKobo', 250000)))::text, 'UTF8')), 'hex'),
  pg_temp.v('7b')->>'previewSha256');
select pg_temp.expect('7b the documented vector: the document''s text (jsonb orders keys by length, then bytes) and its hash',
  '{"rows": [{"memberId": "e4000000-0000-4000-9000-000000000001", "earningKind": "direct", "commissionType": "percentage", "commissionValue": 1000, "commissionAmountKobo": 1000000}, {"memberId": "e4000000-0000-4000-8000-000000000001", "earningKind": "override", "commissionType": "percentage", "commissionValue": 250, "commissionAmountKobo": 250000}], "leadId": "e4000000-0000-4000-a000-000000000001", "serviceId": "e4000000-0000-4000-b000-000000000002", "amountKobo": 10000000, "transactionDate": "2026-12-01"}'
  || ' | 2e96d46850bc18a2c0a305e069621cab520a7551dc1f2a22ea413e4481c05f11',
  jsonb_build_object('leadId', 'e4000000-0000-4000-a000-000000000001'::uuid, 'serviceId', 'e4000000-0000-4000-b000-000000000002'::uuid,
    'amountKobo', 10000000, 'transactionDate', '2026-12-01', 'rows', jsonb_build_array(
      jsonb_build_object('memberId', 'e4000000-0000-4000-9000-000000000001'::uuid, 'earningKind', 'direct',
                         'commissionType', 'percentage', 'commissionValue', 1000, 'commissionAmountKobo', 1000000),
      jsonb_build_object('memberId', 'e4000000-0000-4000-8000-000000000001'::uuid, 'earningKind', 'override',
                         'commissionType', 'percentage', 'commissionValue', 250, 'commissionAmountKobo', 250000)))::text
  || ' | ' || encode(sha256(convert_to('{"rows": [{"memberId": "e4000000-0000-4000-9000-000000000001", "earningKind": "direct", "commissionType": "percentage", "commissionValue": 1000, "commissionAmountKobo": 1000000}, {"memberId": "e4000000-0000-4000-8000-000000000001", "earningKind": "override", "commissionType": "percentage", "commissionValue": 250, "commissionAmountKobo": 250000}], "leadId": "e4000000-0000-4000-a000-000000000001", "serviceId": "e4000000-0000-4000-b000-000000000002", "amountKobo": 10000000, "transactionDate": "2026-12-01"}', 'UTF8')), 'hex'));
select pg_temp.expect('7c a 100% split (5000 + 5000 bp): 6 kobo gives 3 + 3, allowed (equal to the amount); 5 gives 3 + 3 and 7 gives 4 + 4, refused',
  'ok ok | direct Ike Agent percentage 5000 3, override Ada Okafor percentage 5000 3 | HP422 COMMISSION_TOTAL_EXCEEDS_AMOUNT | HP422 COMMISSION_TOTAL_EXCEEDS_AMOUNT',
  pg_temp.rule('7c a1 5000', 'padmin', pg_temp.rid('r a1 emr'), '{"commissionValue": 5000}') || ' '
  || pg_temp.rule('7c m1 5000', 'padmin', pg_temp.rid('r m1 emr'), '{"commissionValue": 5000}') || ' | '
  || concat_ws(' | ', pg_temp.split('7c 6', :'lead_a1', :'emr', 6, pg_temp.day(0)),
               pg_temp.split('7c 5', :'lead_a1', :'emr', 5, pg_temp.day(0)),
               pg_temp.split('7c 7', :'lead_a1', :'emr', 7, pg_temp.day(0))));
select pg_temp.expect('7c a fixed direct rate is its value: 50,000 on 40,000 refused, on 50,000 allowed (the total equal to the amount)',
  'ok | HP422 COMMISSION_TOTAL_EXCEEDS_AMOUNT | direct Ada Okafor fixed 50000 50000',
  concat_ws(' | ', pg_temp.new_rule('r m1 emr direct', :'m1', :'emr', 'direct', 'fixed', 50000, -400),
            pg_temp.split('7c 40000', :'lead_m1', :'emr', 40000, pg_temp.day(0)),
            pg_temp.split('7c 50000', :'lead_m1', :'emr', 50000, pg_temp.day(0))));
select pg_temp.expect('7c a fixed direct rate with a percentage override: 50,000 plus 10% of 1,000,000',
  'ok ok | direct Ike Agent fixed 50000 50000, override Ada Okafor percentage 1000 100000 | 150000',
  pg_temp.rule('7c a1 fixed', 'padmin', pg_temp.rid('r a1 emr'), '{"commissionType": "fixed", "commissionValue": 50000}') || ' '
  || pg_temp.rule('7c m1 1000', 'padmin', pg_temp.rid('r m1 emr'), '{"commissionValue": 1000}') || ' | '
  || pg_temp.split('7c mixed', :'lead_a1', :'emr', 1000000, pg_temp.day(0)) || ' | ' || (pg_temp.v('7c mixed')->>'totalKobo'));
select pg_temp.expect('7c a percentage direct rate with a fixed override: 10% of 1,000,000 plus 3,000 (the override''s value, never read as basis points)',
  'ok ok | direct Ike Agent percentage 1000 100000, override Ada Okafor fixed 3000 3000 | 103000',
  pg_temp.rule('7c a1 percentage', 'padmin', pg_temp.rid('r a1 emr'), '{"commissionType": "percentage", "commissionValue": 1000}') || ' '
  || pg_temp.rule('7c m1 fixed', 'padmin', pg_temp.rid('r m1 emr'), '{"commissionType": "fixed", "commissionValue": 3000}') || ' | '
  || pg_temp.split('7c fixed override', :'lead_a1', :'emr', 1000000, pg_temp.day(0)) || ' | '
  || (pg_temp.v('7c fixed override')->>'totalKobo'));
select pg_temp.expect('7d a 0 bp direct rate writes a 0-kobo row, an override rule of 0 a 0-kobo override row; a parent without an override rule, and no parent, give one row',
  'ok ok | direct Ike Agent percentage 0 0, override Ada Okafor percentage 0 0 | ok | direct Chidi Eze percentage 500 50 | ok | direct Dayo Bello percentage 500 50',
  pg_temp.rule('7d a1 0', 'padmin', pg_temp.rid('r a1 emr'), '{"commissionType": "percentage", "commissionValue": 0}') || ' '
  || pg_temp.rule('7d m1 0', 'padmin', pg_temp.rid('r m1 emr'), '{"commissionType": "percentage", "commissionValue": 0}') || ' | '
  || concat_ws(' | ', pg_temp.split('7d', :'lead_a1', :'emr', 1000, pg_temp.day(0)),
               pg_temp.new_rule('r a2 emr', :'a2', :'emr', 'direct', 'percentage', 500, -400),
               pg_temp.split('7d a2', :'lead_a2', :'emr', 1000, pg_temp.day(0)),
               pg_temp.new_rule('r f3 emr', :'f3', :'emr', 'direct', 'percentage', 500, -400),
               pg_temp.split('7d f3', :'lead_f3', :'emr', 1000, pg_temp.day(0))));
select pg_temp.expect('7e 2^53 - 1 kobo at 10000 bp: the whole amount, no overflow (the bigint formula raises 22003 above 922,337,203,685,477 kobo)',
  'ok | direct Ada Okafor percentage 10000 9007199254740991 | 9007199254740991',
  pg_temp.rule('7e m1 10000', 'padmin', pg_temp.rid('r m1 emr direct'), '{"commissionType": "percentage", "commissionValue": 10000}')
  || ' | ' || pg_temp.split('7e', :'lead_m1', :'emr', 9007199254740991, pg_temp.day(0)) || ' | ' || (pg_temp.v('7e')->>'totalKobo'));
select pg_temp.expect('7e the amount 2^53, 0, -1 or none is 400 amountKobo; no lead, service or day is 400 with its field',
  repeat('HP400 VALIDATION_FAILED {"field": "amountKobo"} | ', 4) || 'HP400 VALIDATION_FAILED {"field": "leadId"} | '
  || 'HP400 VALIDATION_FAILED {"field": "serviceId"} | HP400 VALIDATION_FAILED {"field": "transactionDate"}',
  concat_ws(' | ', pg_temp.preview('7e', 'pfinance', :'lead_m1', :'emr', 9007199254740992, pg_temp.day(0)),
            pg_temp.preview('7e', 'pfinance', :'lead_m1', :'emr', 0, pg_temp.day(0)),
            pg_temp.preview('7e', 'pfinance', :'lead_m1', :'emr', -1, pg_temp.day(0)),
            pg_temp.preview('7e', 'pfinance', :'lead_m1', :'emr', null, pg_temp.day(0)),
            pg_temp.preview('7e', 'pfinance', null, :'emr', 1, pg_temp.day(0)),
            pg_temp.preview('7e', 'pfinance', :'lead_m1', null, 1, pg_temp.day(0)),
            pg_temp.preview('7e', 'pfinance', :'lead_m1', :'emr', 1, null)));
select pg_temp.expect('7f a recorded commission is frozen: A2''s rule changed after recording leaves the rate, the original amount and the transaction as recorded',
  'ok | percentage 500 500000 10000000 | ok | percentage 500 500000 10000000',
  pg_temp.sale('7f', :'lead_a2', :'emr', 10000000, pg_temp.day(-1)) || ' | '
  || pg_temp.frozen((pg_temp.v('7f')->'commissions'->0->>'id')::uuid) || ' | '
  || pg_temp.rule('7f a2 900', 'padmin', pg_temp.rid('r a2 emr'), '{"commissionValue": 900}') || ' | '
  || pg_temp.frozen((pg_temp.v('7f')->'commissions'->0->>'id')::uuid));
rollback to savepoint money;

-- 8. Rate resolution by day and scope (resolve_rate, as the owner). D is 100 days ago.
create function pg_temp.rate(member uuid, service uuid, on_day date, scope text) returns text language sql as $$
  select coalesce((select commission_type || ' ' || commission_value || ' ' || case when rule_id is null then 'default' else 'rule' end
                     from partner.resolve_rate(member, service, on_day, scope)), 'none')
$$;
savepoint rates;
select pg_temp.expect('8 A2''s EMR rules (1000 from D, 1500 from D + 30, an inactive fixed 20,000 from D + 60), M2''s override and direct rules from D + 10, and EMR''s default of 300 bp',
  'ok ok ok ok ok ok',
  concat_ws(' ', pg_temp.new_rule('8 r1', :'a2', :'emr', 'direct', 'percentage', 1000, -100),
            pg_temp.new_rule('8 r2', :'a2', :'emr', 'direct', 'percentage', 1500, -70),
            pg_temp.new_rule('8 r3', :'a2', :'emr', 'direct', 'fixed', 20000, -40, 'inactive'),
            pg_temp.new_rule('8 o1', :'m2', :'emr', 'override', 'percentage', 250, -90),
            pg_temp.new_rule('8 m2 direct', :'m2', :'emr', 'direct', 'percentage', 700, -90),
            pg_temp.go('8 default', pg_temp.s('padmin'), format('select partner.admin_services_save(%L, %L::jsonb, %s, %L, %L)',
              :'emr', '{"commissionType": "percentage", "defaultCommissionValue": 300}',
              (select row_version from partner.services where id = :'emr'), pg_temp.k('8 default'), pg_temp.h('8 default')))));
select pg_temp.expect('8a the active rule with the greatest effective_from on or before the day: D - 1 the service default (no rule id), D and D + 29 the first rule, D + 30 the second, D + 60 still the second (the third is inactive); LAB has no rule and no default',
  'percentage 300 default | percentage 1000 rule | percentage 1000 rule | percentage 1500 rule | percentage 1500 rule | none',
  concat_ws(' | ', pg_temp.rate(:'a2', :'emr', pg_temp.day(-101), 'direct'), pg_temp.rate(:'a2', :'emr', pg_temp.day(-100), 'direct'),
            pg_temp.rate(:'a2', :'emr', pg_temp.day(-71), 'direct'), pg_temp.rate(:'a2', :'emr', pg_temp.day(-70), 'direct'),
            pg_temp.rate(:'a2', :'emr', pg_temp.day(-40), 'direct'), pg_temp.rate(:'a2', :'lab', pg_temp.day(-101), 'direct')));
select pg_temp.expect('8a the inactive rule activated applies from its day; the second deactivated, the first applies again from D + 30',
  'ok fixed 20000 rule | ok percentage 1000 rule fixed 20000 rule',
  pg_temp.rule('8 r3 on', 'padmin', pg_temp.rid('8 r3'), '{"status": "active"}') || ' '
  || pg_temp.rate(:'a2', :'emr', pg_temp.day(-40), 'direct') || ' | '
  || pg_temp.rule('8 r2 off', 'padmin', pg_temp.rid('8 r2'), '{"status": "inactive"}') || ' '
  || pg_temp.rate(:'a2', :'emr', pg_temp.day(-70), 'direct') || ' ' || pg_temp.rate(:'a2', :'emr', pg_temp.day(-40), 'direct'));
select pg_temp.expect('8b an override never falls back: before M2''s override rule none (EMR has a default), from it the rule; a master with no override rule none',
  'none | percentage 250 rule | none',
  concat_ws(' | ', pg_temp.rate(:'m2', :'emr', pg_temp.day(-91), 'override'), pg_temp.rate(:'m2', :'emr', pg_temp.day(-90), 'override'),
            pg_temp.rate(:'m3', :'emr', pg_temp.day(0), 'override')));
select pg_temp.expect('8c another member''s or another service''s rules never apply; one member''s direct and override rules on one day stay apart; a null argument answers no row',
  'percentage 300 default | none | percentage 700 rule | percentage 250 rule | none | none | none',
  concat_ws(' | ', pg_temp.rate(:'a1', :'emr', pg_temp.day(-70), 'direct'), pg_temp.rate(:'a2', :'lab', pg_temp.day(-70), 'direct'),
            pg_temp.rate(:'m2', :'emr', pg_temp.day(-90), 'direct'), pg_temp.rate(:'m2', :'emr', pg_temp.day(-90), 'override'),
            pg_temp.rate(null, :'emr', pg_temp.day(-70), 'direct'), pg_temp.rate(:'a2', :'emr', null, 'direct'),
            pg_temp.rate(:'a2', :'emr', pg_temp.day(-70), null)));
select pg_temp.expect('8c a member whose only rule there is inactive gets the service default; from the day an active rule starts, the rule',
  'ok percentage 300 default | ok percentage 300 default percentage 400 rule',
  pg_temp.new_rule('8 a1 off', :'a1', :'emr', 'direct', 'fixed', 20000, -80, 'inactive') || ' '
  || pg_temp.rate(:'a1', :'emr', pg_temp.day(-50), 'direct') || ' | '
  || pg_temp.new_rule('8 a1 on', :'a1', :'emr', 'direct', 'percentage', 400, -60) || ' '
  || pg_temp.rate(:'a1', :'emr', pg_temp.day(-61), 'direct') || ' ' || pg_temp.rate(:'a1', :'emr', pg_temp.day(-60), 'direct'));
select pg_temp.expect('8d the rule with the greatest effective day applies, whatever order the rules were saved in: A2''s LAB 2000 from day -30 saved before 1500 from day -60; day -20 reads the 2000, day -45 the 1500',
  'ok ok | percentage 2000 rule | percentage 1500 rule',
  pg_temp.new_rule('8d later day', :'a2', :'lab', 'direct', 'percentage', 2000, -30) || ' '
  || pg_temp.new_rule('8d earlier day', :'a2', :'lab', 'direct', 'percentage', 1500, -60)
  || ' | ' || pg_temp.rate(:'a2', :'lab', pg_temp.day(-20), 'direct') || ' | ' || pg_temp.rate(:'a2', :'lab', pg_temp.day(-45), 'direct'));
rollback to savepoint rates;

-- 9. The override's beneficiary on the transaction day: the member's parent from the history (Q-O9 A). J is 400 days
-- ago (the fixture's rows); A1 is under M2 from J + 50 and back under M1 from today (its own first row).
savepoint beneficiary;
select pg_temp.expect('9 rules from 500 days ago: A1''s direct rate and M1''s, M2''s and M3''s overrides; A1 under M2 from J + 50',
  'ok ok ok ok ok',
  concat_ws(' ', pg_temp.new_rule('9 a1', :'a1', :'emr', 'direct', 'percentage', 1000, -500),
            pg_temp.new_rule('9 m1', :'m1', :'emr', 'override', 'percentage', 250, -500),
            pg_temp.new_rule('9 m2', :'m2', :'emr', 'override', 'percentage', 300, -500),
            pg_temp.new_rule('9 m3', :'m3', :'emr', 'override', 'percentage', 100, -500),
            pg_temp.history(:'a1', :'m2', -350)));
select pg_temp.expect('9a a transaction dated J + 49 pays the override to M1, J + 50 to M2, today to M1; before J (no parent yet) there is none',
  'direct Ike Agent percentage 1000 10000, override Ada Okafor percentage 250 2500 | '
  || 'direct Ike Agent percentage 1000 10000, override Bola Adeyemi percentage 300 3000 | '
  || 'direct Ike Agent percentage 1000 10000, override Ada Okafor percentage 250 2500 | direct Ike Agent percentage 1000 10000',
  concat_ws(' | ', pg_temp.split('9a 349', :'lead_a1', :'emr', 100000, pg_temp.day(-351)),
            pg_temp.split('9a 350', :'lead_a1', :'emr', 100000, pg_temp.day(-350)),
            pg_temp.split('9a today', :'lead_a1', :'emr', 100000, pg_temp.day(0)),
            pg_temp.split('9a before', :'lead_a1', :'emr', 100000, pg_temp.day(-401))));
select pg_temp.expect('9b two history rows on one day: the later one wins (M3 then M2: M2; M2 then M3: M3)',
  'ok ok ok ok | override Bola Adeyemi percentage 300 3000 | override Ngozi Third percentage 100 1000',
  concat_ws(' ', pg_temp.history(:'a1', :'m3', -300), pg_temp.history(:'a1', :'m2', -300),
            pg_temp.history(:'a1', :'m2', -250), pg_temp.history(:'a1', :'m3', -250))
  || ' | ' || split_part(pg_temp.split('9b 300', :'lead_a1', :'emr', 100000, pg_temp.day(-300)), ', ', 2)
  || ' | ' || split_part(pg_temp.split('9b 250', :'lead_a1', :'emr', 100000, pg_temp.day(-250)), ', ', 2));
select pg_temp.expect('9d an active agent under an inactive master (A4 under M4): recorded, the override to M4; F3 (independent) never an override; a master''s own lead one row; a QA agent''s lead the QA master''s override',
  'ok ok ok ok ok ok | ok direct Gozie Imported percentage 600 6000, override Funmi Imported percentage 400 4000 | '
  || 'direct Dayo Bello percentage 500 5000 | direct Ada Okafor percentage 700 7000 | '
  || 'direct QA Field Suite percentage 800 8000, override QA Partner Suite percentage 200 2000',
  concat_ws(' ', pg_temp.new_rule('9d a4', :'a4', :'emr', 'direct', 'percentage', 600, -500),
            pg_temp.new_rule('9d m4', :'m4', :'emr', 'override', 'percentage', 400, -500),
            pg_temp.new_rule('9d f3', :'f3', :'emr', 'direct', 'percentage', 500, -500),
            pg_temp.new_rule('9d m1', :'m1', :'emr', 'direct', 'percentage', 700, -500),
            pg_temp.new_rule('9d qa1', :'qa1', :'emr', 'direct', 'percentage', 800, -500),
            pg_temp.new_rule('9d qm', :'qm', :'emr', 'override', 'percentage', 200, -500))
  || ' | ' || concat_ws(' | ',
    pg_temp.sale('9d a4 sale', :'lead_a4', :'emr', 100000, pg_temp.day(-1)) || ' ' || pg_temp.rows_of('9d a4 sale preview'),
    pg_temp.split('9d f3', :'lead_f3', :'emr', 100000, pg_temp.day(0)),
    pg_temp.split('9d m1', :'lead_m1', :'emr', 100000, pg_temp.day(0)),
    pg_temp.split('9d qa1', :'lead_qa1', :'emr', 100000, pg_temp.day(0))));
select pg_temp.expect('9c M1 set inactive once its active agent moved to M2: A1''s transaction dated J + 10 still pays M1 the override (Q-O9 A)',
  'ok inactive | direct Ike Agent percentage 1000 10000, override Ada Okafor percentage 250 2500',
  pg_temp.update_member('9c m1 off', 'super', :'m1', jsonb_build_object('status', 'inactive',
    'agentDisposition', jsonb_build_object('action', 'reassign', 'masterId', :'m2')))
  || ' ' || (pg_temp.v('9c m1 off')->>'status') || ' | ' || pg_temp.split('9c', :'lead_a1', :'emr', 100000, pg_temp.day(-390)));
rollback to savepoint beneficiary;
-- The override row on its own: MK, a master, and AK, its agent from 400 days ago (owner rows), with a lead for EMR,
-- LAB and PHARMACY. AK's direct rates are 0 on EMR and LAB, so the override row is read alone.
savepoint override_row;
insert into partner.members (id, full_name, email, member_type, status, source, created_by_account_id) values
  (pg_temp.id(901), 'Kola Master', 'e4-mk@example.test', 'master', 'active', 'manual', pg_temp.id(1));
insert into partner.members (id, full_name, email, member_type, parent_member_id, status, source,
  created_by_account_id) values
  (pg_temp.id(902), 'Kayode Agent', 'e4-ak@example.test', 'field', pg_temp.id(901), 'active', 'manual', pg_temp.id(1));
select pg_temp.expect('9e MK and AK: AK under MK from 400 days ago, its lead with EMR, LAB and PHARMACY; AK''s EMR and LAB at 0 bp, MK''s EMR override 4999 from day -400 and 5000 from day -10, MK''s LAB override 2500',
  'ok ok | ok ok ok ok ok',
  pg_temp.history(pg_temp.id(902), pg_temp.id(901), -400) || ' '
  || pg_temp.admin_lead('9e lead', pg_temp.id(902), 'Kuje Suite Clinic', array[:'emr', :'lab', pg_temp.svc('Pharmacy Management')]::uuid[])
  || ' | ' || concat_ws(' ', pg_temp.owner_rule(pg_temp.id(902), :'emr', 'direct', 'percentage', 0, -400),
                        pg_temp.owner_rule(pg_temp.id(902), :'lab', 'direct', 'percentage', 0, -400),
                        pg_temp.owner_rule(pg_temp.id(901), :'emr', 'override', 'percentage', 4999, -400),
                        pg_temp.owner_rule(pg_temp.id(901), :'emr', 'override', 'percentage', 5000, -10),
                        pg_temp.owner_rule(pg_temp.id(901), :'lab', 'override', 'percentage', 2500, -400)));
select pg_temp.lid('9e lead') as lead_ak \gset
select pg_temp.expect('9e the override rate is the master''s rule on the transaction day, not today''s: day -20 pays MK 4999 bp, day -1 5000',
  'direct Kayode Agent percentage 0 0, override Kola Master percentage 4999 4999 | direct Kayode Agent percentage 0 0, override Kola Master percentage 5000 5000',
  pg_temp.split('9e day -20', :'lead_ak', :'emr', 10000, pg_temp.day(-20)) || ' | '
  || pg_temp.split('9e day -1', :'lead_ak', :'emr', 10000, pg_temp.day(-1)));
select pg_temp.expect('9f an override row rounds as a direct row does, (amount * bp + 5000) / 10000: 1 kobo at 4999 bp is 0, 2 kobo at 2500 bp is 1',
  'direct Kayode Agent percentage 0 0, override Kola Master percentage 4999 0 | direct Kayode Agent percentage 0 0, override Kola Master percentage 2500 1',
  pg_temp.split('9f 1 kobo', :'lead_ak', :'emr', 1, pg_temp.day(-20)) || ' | '
  || pg_temp.split('9f 2 kobo', :'lead_ak', :'lab', 2, pg_temp.day(-20)));
select pg_temp.expect('9g a master with a direct rule but no override rule for the service earns no override: AK''s PHARMACY sale has one row',
  'ok ok | direct Kayode Agent percentage 1000 1000',
  pg_temp.owner_rule(pg_temp.id(902), pg_temp.svc('Pharmacy Management'), 'direct', 'percentage', 1000, -400) || ' '
  || pg_temp.owner_rule(pg_temp.id(901), pg_temp.svc('Pharmacy Management'), 'direct', 'percentage', 700, -400) || ' | '
  || pg_temp.split('9g', :'lead_ak', pg_temp.svc('Pharmacy Management'), 10000, pg_temp.day(-1)));
rollback to savepoint override_row;

-- 10. validate_rates (contract 6.1) and every save that calls it; the literal reading of 6.1 as its oracle.
create function pg_temp.violation(member uuid, service uuid, on_day date) returns text language sql as $$
  select 'HP422 RATE_TOTAL_EXCEEDS_100 '
         || jsonb_build_object('memberId', member, 'serviceId', service, 'onDay', to_char(on_day, 'YYYY-MM-DD'))::text
$$;
savepoint rates_check;
select pg_temp.expect('10a A1''s direct 6000 and M1''s override 4000 (exactly 100%) pass',
  'ok ok', pg_temp.new_rule('10 a1', :'a1', :'emr', 'direct', 'percentage', 6000, -50) || ' '
  || pg_temp.new_rule('10 m1', :'m1', :'emr', 'override', 'percentage', 4000, -50));
select pg_temp.rows() as rows_10 \gset
select pg_temp.expect('10a M1''s override raised to 4001: refused, the first violation named (member, service, its first day); nothing written',
  pg_temp.violation(:'a1', :'emr', pg_temp.day(-50)) || ' | ' || :'rows_10',
  pg_temp.rule('10a 4001', 'padmin', pg_temp.rid('10 m1'), '{"commissionValue": 4001}') || ' | ' || pg_temp.rows());
select pg_temp.expect('10b a direct rule of 7000 from 30 days ahead: today''s total is fine, the day it starts is above 100%',
  pg_temp.violation(:'a1', :'emr', pg_temp.day(30)),
  pg_temp.new_rule('10b', :'a1', :'emr', 'direct', 'percentage', 7000, 30));
savepoint historical;
select pg_temp.expect('10c A1 moved to M2 and M1 set inactive (A1b is inactive already): both pass', 'ok ok',
  pg_temp.update_member('10c move', 'super', :'a1', jsonb_build_object('parentMemberId', :'m2')) || ' '
  || pg_temp.update_member('10c m1 off', 'super', :'m1', '{"status": "inactive"}'));
select pg_temp.expect('10c M1''s override raised to 5000: refused for A1 over the days M1 was its parent, though M1 is no longer its parent and is inactive',
  pg_temp.violation(:'a1', :'emr', pg_temp.day(-50)),
  pg_temp.rule('10c 5000', 'padmin', pg_temp.rid('10 m1'), '{"commissionValue": 5000}'));
rollback to savepoint historical;
select pg_temp.expect('10d LAB: A1''s 6000 from day -60, 3000 from day -30, M1''s override 5000 from day -30 pass; the 3000 rule deactivated brings the 6000 back from day -30, refused',
  'ok ok ok | ' || pg_temp.violation(:'a1', :'lab', pg_temp.day(-30)),
  concat_ws(' ', pg_temp.new_rule('10d old', :'a1', :'lab', 'direct', 'percentage', 6000, -60),
            pg_temp.new_rule('10d new', :'a1', :'lab', 'direct', 'percentage', 3000, -30),
            pg_temp.new_rule('10d o', :'m1', :'lab', 'override', 'percentage', 5000, -30))
  || ' | ' || pg_temp.rule('10d off', 'padmin', pg_temp.rid('10d new'), '{"status": "inactive"}'));
select pg_temp.expect('10e PHARMACY''s default of 9000 bp under M2''s override of 1500 (A2 has no rule there): admin_services_save refused (E3''s function); the service unchanged',
  'ok | ' || pg_temp.violation(:'a2', pg_temp.svc('Pharmacy Management'), pg_temp.day(-10)) || ' | - -',
  pg_temp.new_rule('10e o', :'m2', pg_temp.svc('Pharmacy Management'), 'override', 'percentage', 1500, -10) || ' | '
  || pg_temp.go('10e', pg_temp.s('padmin'), format('select partner.admin_services_save(%L, %L::jsonb, %s, %L, %L)',
       pg_temp.svc('Pharmacy Management'), '{"commissionType": "percentage", "defaultCommissionValue": 9000}',
       (select row_version from partner.services where name = 'Pharmacy Management'), pg_temp.k('10e'), pg_temp.h('10e')))
  || ' | ' || pg_temp.q(format('select coalesce(commission_type, ''-'') || '' '' || coalesce(default_commission_value::text, ''-'') '
                               || 'from partner.services where id = %L', pg_temp.svc('Pharmacy Management'))));
select pg_temp.expect('10f F3 (independent, EMR 6500) put under M1 (override 4000) by admin_member_update: refused, F3''s parent and history unchanged',
  'ok | ' || pg_temp.violation(:'f3', :'emr', pg_temp.day(0)) || ' | - 1',
  pg_temp.new_rule('10f', :'f3', :'emr', 'direct', 'percentage', 6500, -20) || ' | '
  || pg_temp.update_member('10f move', 'super', :'f3', jsonb_build_object('parentMemberId', :'m1')) || ' | '
  || pg_temp.q(format('select coalesce(parent_member_id::text, ''-'') || '' '' || (select count(*) from partner.member_parent_history '
                      || 'where member_id = %L) from partner.members where id = %L', :'f3', :'f3')));
select pg_temp.rows() as rows_10g \gset
select pg_temp.expect('10g admin_member_create of an agent under M1 with an initialRule of 6500 bp on EMR: refused (the new member named), no member, rule or invitation written',
  'HP422 RATE_TOTAL_EXCEEDS_100 {"onDay": "' || pg_temp.today() || '", "memberId": "new", "serviceId": "' || :'emr' || '"} | ' || :'rows_10g',
  regexp_replace(pg_temp.create_member('10g', 'padmin', jsonb_build_object('fullName', 'Tunde Initial', 'email', 'e4-tunde@example.test',
    'memberType', 'field', 'parentMemberId', :'m1', 'initialRule', jsonb_build_object('serviceId', :'emr', 'directPercentBasisPoints', 6500)), 150),
    '"memberId": "[^"]+"', '"memberId": "new"') || ' | ' || pg_temp.rows());
-- 10h member_invite (E2's, replaced here) ends with validate_rates. A master with no agent may hold an override whose
-- total with a service's default passes 100% (no member is checked against it yet); its first agent would make the
-- violation, so the invite is refused and nothing is left to refuse the admin saves that follow.
select pg_temp.expect('10h Medical Outreach''s default of 6000 bp and M3''s override of 5000 on it are saved (M3 has no agent); M5, a new master, is made, linked and accepts the agreement',
  'ok ok | ok ok ok',
  pg_temp.go('10h default', pg_temp.s('padmin'), format('select partner.admin_services_save(%L, %L::jsonb, %s, %L, %L)',
    pg_temp.svc('Medical Outreach'), '{"commissionType": "percentage", "defaultCommissionValue": 6000}',
    (select row_version from partner.services where name = 'Medical Outreach'), pg_temp.k('10h default'), pg_temp.h('10h default')))
  || ' ' || pg_temp.new_rule('10h m3', :'m3', pg_temp.svc('Medical Outreach'), 'override', 'percentage', 5000, -10)
  || ' | ' || pg_temp.create_member('10h m5', 'super', '{"fullName": "Kunle Fifth", "email": "e4-m5@example.test", "memberType": "master"}', 180)
  || ' ' || pg_temp.link('10h l m5', 180, 280, 'm5') || ' ' || pg_temp.accept('10h accept m5', 'm5'));
select pg_temp.member_of(280) as m5 \gset
select pg_temp.expect('10h HID Migrate''s default of 6000 bp and M5''s override of 4500 on it are saved (M5 has no agent)', 'ok ok',
  pg_temp.go('10h default 2', pg_temp.s('padmin'), format('select partner.admin_services_save(%L, %L::jsonb, %s, %L, %L)',
    pg_temp.svc('HID Migrate'), '{"commissionType": "percentage", "defaultCommissionValue": 6000}',
    (select row_version from partner.services where name = 'HID Migrate'), pg_temp.k('10h default 2'), pg_temp.h('10h default 2')))
  || ' ' || pg_temp.new_rule('10h m5 rule', :'m5', pg_temp.svc('HID Migrate'), 'override', 'percentage', 4500, -10));
select pg_temp.rows() as rows_10h \gset
select pg_temp.expect('10h M3''s and M5''s invites are refused by validate_rates, each naming the agent it would have made, its service and today; no member, history row, invitation, event, command or audit row is written',
  'HP422 RATE_TOTAL_EXCEEDS_100 {"onDay": "' || pg_temp.today() || '", "memberId": "new", "serviceId": "' || pg_temp.svc('Medical Outreach') || '"} | '
  || 'HP422 RATE_TOTAL_EXCEEDS_100 {"onDay": "' || pg_temp.today() || '", "memberId": "new", "serviceId": "' || pg_temp.svc('HID Migrate') || '"} | '
  || :'rows_10h',
  regexp_replace(pg_temp.invite('10h m3 invite', 'm3', '{"fullName": "Kemi Newagent", "email": "e4-kemi-new@example.test"}', 170),
                 '"memberId": "[^"]+"', '"memberId": "new"')
  || ' | ' || regexp_replace(pg_temp.invite('10h m5 invite', 'm5', '{"fullName": "Kola Newagent", "email": "e4-kola-new@example.test"}', 171),
                             '"memberId": "[^"]+"', '"memberId": "new"')
  || ' | ' || pg_temp.rows());
select pg_temp.expect('10h with no violation left behind an unrelated admin save passes; M3''s override lowered to 4000 (exactly 100%), its invite passes and the agent is under M3 from today',
  'ok | ok | ok false | Kemi Newagent field true 1',
  pg_temp.new_rule('10h unrelated', :'m2', :'lab', 'direct', 'percentage', 100, -1)
  || ' | ' || pg_temp.rule('10h m3 4000', 'padmin', pg_temp.rid('10h m3'), '{"commissionValue": 4000}')
  || ' | ' || pg_temp.invite('10h m3 invite again', 'm3', '{"fullName": "Kemi Newagent", "email": "e4-kemi-new@example.test"}', 170)
  || ' ' || (pg_temp.v('10h m3 invite again')->'body'->>'replayed')
  || ' | ' || pg_temp.q(format('select concat_ws('' '', member_row.full_name, member_row.member_type, '
       || '(member_row.parent_member_id = %L)::text, (select count(*) from partner.member_parent_history history_row '
       || 'where history_row.member_id = member_row.id and history_row.parent_member_id = %L '
       || 'and history_row.valid_from = partner.lagos_day(clock_timestamp()))) from partner.members member_row where member_row.id = %L',
       :'m3', :'m3', pg_temp.v('10h m3 invite again')->'body'->>'id')));
select pg_temp.expect('10i what passes: a fixed override of 999,999 kobo over a 9000 bp direct rate (fixed rates never count); a percentage direct rate with a fixed override; a master''s own rates (no parent); an independent agent''s 10000',
  'ok ok | ok ok | ok ok | ok',
  concat_ws(' | ',
    pg_temp.new_rule('10i a2', :'a2', :'emr', 'direct', 'percentage', 9000, -5) || ' '
      || pg_temp.new_rule('10i m2 fixed', :'m2', :'emr', 'override', 'fixed', 999999, -5),
    pg_temp.new_rule('10i a2 lab', :'a2', :'lab', 'direct', 'percentage', 9500, -5) || ' '
      || pg_temp.new_rule('10i m2 lab fixed', :'m2', :'lab', 'override', 'fixed', 5000, -5),
    pg_temp.new_rule('10i m3 direct', :'m3', :'emr', 'direct', 'percentage', 10000, -5) || ' '
      || pg_temp.new_rule('10i m3 override', :'m3', :'emr', 'override', 'percentage', 9000, -5),
    pg_temp.new_rule('10i f3 lab', :'f3', :'lab', 'direct', 'percentage', 10000, -5)));
rollback to savepoint rates_check;
-- The oracle: in each crafted state (owner rows, past the functions), validate_rates refuses exactly when contract
-- 6.1 read literally finds a violation.
savepoint oracle;
select pg_temp.oracle() as oracle_empty \gset
select pg_temp.owner_rule(:'a1', :'emr', 'direct', 'percentage', 6000, -50) || pg_temp.owner_rule(:'m1', :'emr', 'override', 'percentage', 4000, -50) as made \gset
select pg_temp.oracle() as oracle_full \gset
select pg_temp.owner_rule(:'m1', :'emr', 'override', 'percentage', 4001, 10) as made \gset
select pg_temp.oracle() as oracle_future \gset
rollback to savepoint oracle;
select pg_temp.history(:'a1', :'m2', -20) || pg_temp.owner_rule(:'m2', :'emr', 'override', 'percentage', 9000, -100)
       || pg_temp.owner_rule(:'a1', :'emr', 'direct', 'percentage', 2000, -50) as made \gset
select pg_temp.oracle() as oracle_history \gset
rollback to savepoint oracle;
select pg_temp.history(:'a1', :'m2', -30) || pg_temp.history(:'a1', :'m3', -30)
       || pg_temp.owner_rule(:'m2', :'emr', 'override', 'percentage', 9000, -100)
       || pg_temp.owner_rule(:'m3', :'emr', 'override', 'percentage', 100, -100)
       || pg_temp.owner_rule(:'a1', :'emr', 'direct', 'percentage', 2000, -100) as made \gset
select pg_temp.oracle() as oracle_tie \gset
rollback to savepoint oracle;
select pg_temp.owner_rule(:'a1', :'emr', 'direct', 'percentage', 9000, -100, 'inactive')
       || pg_temp.owner_rule(:'a1', :'emr', 'direct', 'percentage', 1000, -50)
       || pg_temp.owner_rule(:'m1', :'emr', 'override', 'percentage', 5000, -100) as made \gset
select pg_temp.oracle() as oracle_inactive_rule \gset
rollback to savepoint oracle;
select pg_temp.owner_try(format('update partner.services set commission_type = ''percentage'', default_commission_value = 9600, '
         || 'row_version = row_version + 1 where id = %L', :'emr'))
       || pg_temp.owner_rule(:'m1', :'emr', 'override', 'percentage', 500, -10) as made \gset
select pg_temp.oracle() as oracle_default \gset
rollback to savepoint oracle;
select pg_temp.owner_rule(:'m1', :'emr', 'override', 'fixed', 99999, -10)
       || pg_temp.owner_rule(:'a1', :'emr', 'direct', 'percentage', 9000, -10) as made \gset
select pg_temp.oracle() as oracle_fixed \gset
rollback to savepoint oracle;
select pg_temp.owner_rule(:'a1b', :'emr', 'direct', 'percentage', 9000, -10)
       || pg_temp.owner_rule(:'m1', :'emr', 'override', 'percentage', 2000, -10) as made \gset
select pg_temp.oracle() as oracle_inactive_member \gset
rollback to savepoint oracle;
select pg_temp.owner_rule(:'m2', :'emr', 'direct', 'percentage', 9000, -10)
       || pg_temp.owner_rule(:'m2', :'emr', 'override', 'percentage', 9000, -10)
       || pg_temp.owner_rule(:'f3', :'emr', 'direct', 'percentage', 10000, -10) as made \gset
select pg_temp.oracle() as oracle_no_parent \gset
rollback to savepoint oracle;
select pg_temp.owner_rule(:'a1', :'emr', 'direct', 'percentage', 6000, -50)
       || pg_temp.owner_rule(:'m1', :'emr', 'override', 'percentage', 4000, -50)
       || pg_temp.owner_rule(:'a1', :'emr', 'direct', 'percentage', 7000, 5)
       || pg_temp.owner_rule(:'a1', :'emr', 'direct', 'percentage', 6000, 9) as made \gset
select pg_temp.oracle() as oracle_window \gset
rollback to savepoint oracle;
select pg_temp.owner_rule(:'a1', :'emr', 'direct', 'percentage', 6000, -50)
       || pg_temp.owner_rule(:'m1', :'emr', 'override', 'percentage', 9000, -50, 'inactive') as made \gset
select pg_temp.oracle() as oracle_inactive_override \gset
rollback to savepoint oracle;
select pg_temp.owner_try(format('update partner.services set commission_type = ''percentage'', default_commission_value = 7000, '
         || 'row_version = row_version + 1 where id = %L', :'emr'))
       || pg_temp.owner_rule(:'a2', :'emr', 'direct', 'percentage', 5000, -50)
       || pg_temp.owner_rule(:'m2', :'emr', 'override', 'percentage', 4000, -50) as made \gset
select pg_temp.oracle() as oracle_default_ended \gset
rollback to savepoint oracle;
select pg_temp.history(:'f3', :'m1', -400) || pg_temp.history(:'f3', :'m2', -50)
       || pg_temp.owner_rule(:'f3', :'lab', 'direct', 'percentage', 6000, -400)
       || pg_temp.owner_rule(:'m1', :'lab', 'override', 'percentage', 5000, -50) as made \gset
select pg_temp.oracle() as oracle_move_day \gset
rollback to savepoint oracle;
select pg_temp.owner_try(format('update partner.services set commission_type = ''percentage'', default_commission_value = 9000, '
         || 'status = ''inactive'', row_version = row_version + 1 where id = %L', pg_temp.svc('Other Services')))
       || pg_temp.owner_rule(:'m1', pg_temp.svc('Other Services'), 'override', 'percentage', 1500, -400) as made \gset
select pg_temp.oracle() as oracle_inactive_service \gset
rollback to savepoint oracle;
select pg_temp.expect('10j validate_rates refuses exactly when the literal reading finds a violation: empty; exactly 100%; a future override; a historical parent; a tie on one day (the later row, as override_beneficiary reads it); an inactive rule masked; a service default; a fixed override; an inactive member; members with no parent; a future direct rule for a few days only; an inactive override masked; a service default ended by the first active rule; an override that starts on the day the agent moved to another master (the old parent''s days end the day before); an inactive service''s default (every service counts)',
  'passes none | passes none | refused violations | refused violations | passes none | passes none | refused violations | passes none | refused violations | passes none | refused violations | passes none | passes none | passes none | refused violations',
  concat_ws(' | ', :'oracle_empty', :'oracle_full', :'oracle_future', :'oracle_history', :'oracle_tie', :'oracle_inactive_rule',
            :'oracle_default', :'oracle_fixed', :'oracle_inactive_member', :'oracle_no_parent', :'oracle_window',
            :'oracle_inactive_override', :'oracle_default_ended', :'oracle_move_day', :'oracle_inactive_service'));

-- 11. The preview and record refusals, and what a record writes. The rules and the sales made here stay for 12 to 15.
select pg_temp.expect('11 the rules from 400 days ago: A1 1000, M1 250 (override) and 700, A1b 1000, A2 900, M2 300 (override), F3 500, QA1 800, QM 200 (override), A4 600, M4 400 (override), all on EMR',
  'ok ok ok ok ok ok ok ok ok ok ok',
  concat_ws(' ', pg_temp.new_rule('base a1 emr', :'a1', :'emr', 'direct', 'percentage', 1000, -400),
            pg_temp.new_rule('base m1 emr', :'m1', :'emr', 'override', 'percentage', 250, -400),
            pg_temp.new_rule('base m1 emr d', :'m1', :'emr', 'direct', 'percentage', 700, -400),
            pg_temp.new_rule('base a1b emr', :'a1b', :'emr', 'direct', 'percentage', 1000, -400),
            pg_temp.new_rule('base a2 emr', :'a2', :'emr', 'direct', 'percentage', 900, -400),
            pg_temp.new_rule('base m2 emr', :'m2', :'emr', 'override', 'percentage', 300, -400),
            pg_temp.new_rule('base f3 emr', :'f3', :'emr', 'direct', 'percentage', 500, -400),
            pg_temp.new_rule('base qa1 emr', :'qa1', :'emr', 'direct', 'percentage', 800, -400),
            pg_temp.new_rule('base qm emr', :'qm', :'emr', 'override', 'percentage', 200, -400),
            pg_temp.new_rule('base a4 emr', :'a4', :'emr', 'direct', 'percentage', 600, -400),
            pg_temp.new_rule('base m4 emr', :'m4', :'emr', 'override', 'percentage', 400, -400)));
select pg_temp.expect('11a SERVICE_NOT_ON_LEAD: a service not on the lead (LAB on F3''s), an unknown service; MEMBER_INACTIVE: A1b''s lead; NO_DIRECT_RATE: no rule and no default (A1''s LAB); LEAD_NOT_FOUND: an unknown lead',
  'HP422 SERVICE_NOT_ON_LEAD {"field": "serviceId"} | HP422 SERVICE_NOT_ON_LEAD {"field": "serviceId"} | HP422 MEMBER_INACTIVE | '
  || 'HP422 NO_DIRECT_RATE | HP404 LEAD_NOT_FOUND',
  concat_ws(' | ', pg_temp.preview('11a', 'pfinance', :'lead_f3', :'lab', 1000, pg_temp.day(0)),
            pg_temp.preview('11a', 'pfinance', :'lead_a1', pg_temp.id(998), 1000, pg_temp.day(0)),
            pg_temp.preview('11a', 'pfinance', :'lead_a1b', :'emr', 1000, pg_temp.day(0)),
            pg_temp.preview('11a', 'pfinance', :'lead_a1', :'lab', 1000, pg_temp.day(0)),
            pg_temp.preview('11a', 'pfinance', pg_temp.id(997), :'emr', 1000, pg_temp.day(0))));
savepoint inactive_service;
select pg_temp.expect('11a a service on the lead but inactive (LAB set inactive; A1 has no LAB rule): SERVICE_NOT_ON_LEAD, before NO_DIRECT_RATE',
  'ok | HP422 SERVICE_NOT_ON_LEAD {"field": "serviceId"}',
  pg_temp.go('11a lab off', pg_temp.s('padmin'), format('select partner.admin_services_save(%L, ''{"status": "inactive"}'', %s, %L, %L)',
    :'lab', (select row_version from partner.services where id = :'lab'), pg_temp.k('11a lab off'), pg_temp.h('11a lab off')))
  || ' | ' || pg_temp.preview('11a', 'pfinance', :'lead_a1', :'lab', 1000, pg_temp.day(0)));
rollback to savepoint inactive_service;
savepoint no_rate;
select pg_temp.expect('11a NO_DIRECT_RATE: only an inactive rule; a rule from after the day; the rule active and the day on it: the row',
  'ok | HP422 NO_DIRECT_RATE | ok | HP422 NO_DIRECT_RATE | direct Ike Agent percentage 500 5',
  concat_ws(' | ', pg_temp.new_rule('11a inactive', :'a1', :'lab', 'direct', 'percentage', 500, -10, 'inactive'),
            pg_temp.preview('11a', 'pfinance', :'lead_a1', :'lab', 100, pg_temp.day(-5)),
            pg_temp.rule('11a on', 'padmin', pg_temp.rid('11a inactive'), '{"status": "active"}'),
            pg_temp.preview('11a', 'pfinance', :'lead_a1', :'lab', 100, pg_temp.day(-11)),
            pg_temp.split('11a lab', :'lead_a1', :'lab', 100, pg_temp.day(-5))));
rollback to savepoint no_rate;
select pg_temp.expect('11a DATE_IN_FUTURE: Lagos tomorrow refused, Lagos today allowed',
  'HP422 DATE_IN_FUTURE {"field": "transactionDate"} | ok',
  pg_temp.preview('11a', 'pfinance', :'lead_a1', :'emr', 1000, pg_temp.day(1)) || ' | '
  || pg_temp.preview('11a', 'pfinance', :'lead_a1', :'emr', 1000, pg_temp.day(0)));
-- The session's time zone does not move Lagos's day: at any hour one of these two zones has another date than Lagos.
set local timezone = 'Pacific/Kiritimati';
select pg_temp.preview('11a', 'pfinance', :'lead_a1', :'emr', 1000, pg_temp.day(1)) || ' ' ||
       pg_temp.preview('11a', 'pfinance', :'lead_a1', :'emr', 1000, pg_temp.day(0)) as east_answer \gset
set local timezone = 'Pacific/Pago_Pago';
select pg_temp.preview('11a', 'pfinance', :'lead_a1', :'emr', 1000, pg_temp.day(1)) || ' ' ||
       pg_temp.preview('11a', 'pfinance', :'lead_a1', :'emr', 1000, pg_temp.day(0)) as west_answer \gset
reset timezone;
select pg_temp.expect('11a under TimeZone Pacific/Kiritimati (UTC+14) and Pacific/Pago_Pago (UTC-11): still Lagos tomorrow refused and Lagos today allowed',
  'HP422 DATE_IN_FUTURE {"field": "transactionDate"} ok | HP422 DATE_IN_FUTURE {"field": "transactionDate"} ok',
  :'east_answer' || ' | ' || :'west_answer');
select pg_temp.expect('11a the order of the refusals: an unknown lead before a future day, a future day before a service not on the lead, a service not on the lead before an inactive member, an inactive member before no direct rate',
  'HP404 LEAD_NOT_FOUND | HP422 DATE_IN_FUTURE {"field": "transactionDate"} | HP422 SERVICE_NOT_ON_LEAD {"field": "serviceId"} | HP422 MEMBER_INACTIVE',
  concat_ws(' | ', pg_temp.preview('11a', 'pfinance', pg_temp.id(997), :'emr', 1000, pg_temp.day(1)),
            pg_temp.preview('11a', 'pfinance', :'lead_f3', :'lab', 1000, pg_temp.day(1)),
            pg_temp.preview('11a', 'pfinance', :'lead_a1b', pg_temp.svc('Pharmacy Management'), 1000, pg_temp.day(0)),
            pg_temp.preview('11a', 'pfinance', :'lead_a1b', :'lab', 1000, pg_temp.day(0))));
select pg_temp.expect('11b the preview of A1''s sale: 2,000,000 kobo yesterday', 'ok',
  pg_temp.preview('sale a1 preview', 'pfinance', :'lead_a1', :'emr', 2000000, pg_temp.day(-1)));
select pg_temp.rows() as rows_before_sale \gset
create function pg_temp.commission_line(answer jsonb) returns text language sql as $$
  select string_agg(concat_ws(' ', item->>'earningKind', (select full_name from partner.members where id = (item->>'memberId')::uuid),
                              item->>'commissionAmountKobo'), ', ' order by position)
    from jsonb_array_elements(answer->'commissions') with ordinality listed(item, position)
$$;
select pg_temp.expect('11b admin_record_transaction: 201 {id, commissions (direct first), replayed false}',
  'ok | commissions id replayed | false | direct Ike Agent 200000, override Ada Okafor 50000 | commissionAmountKobo earningKind id memberId',
  pg_temp.record('sale a1', 'pfinance', jsonb_build_object('leadId', :'lead_a1', 'serviceId', :'emr',
    'description', '  Clinic subscription  ', 'amountKobo', 2000000, 'transactionDate', pg_temp.today(-1),
    'reference', '  INV-001  ', 'notes', ' Paid by transfer '), pg_temp.v('sale a1 preview')->>'previewSha256')
  || ' | ' || (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('sale a1')) key)
  || ' | ' || (pg_temp.v('sale a1')->>'replayed') || ' | ' || pg_temp.commission_line(pg_temp.v('sale a1'))
  || ' | ' || (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('sale a1')->'commissions'->0) key));
select pg_temp.lid('sale a1') as sale_a1 \gset
select pg_temp.expect('11b the transaction: the lead''s member, manual, NGN, description, reference and notes trimmed, the preview''s hash, the recorder',
  'Ike Agent manual NGN 2000000 ' || pg_temp.today(-1) || ' [Clinic subscription] [INV-001] [Paid by transfer] true true',
  (select concat_ws(' ', member_row.full_name, transaction_row.source, transaction_row.currency, transaction_row.amount_kobo,
                    to_char(transaction_row.transaction_date, 'YYYY-MM-DD'), '[' || transaction_row.description || ']',
                    '[' || transaction_row.reference || ']', '[' || transaction_row.notes || ']',
                    (transaction_row.preview_sha256 = pg_temp.v('sale a1 preview')->>'previewSha256')::text,
                    (transaction_row.recorded_by_account_id = pg_temp.id(3))::text)
     from partner.transactions transaction_row join partner.members member_row on member_row.id = transaction_row.member_id
    where transaction_row.id = :'sale_a1'));
select pg_temp.expect('11b its commissions, frozen: the beneficiary, the kind, the rate and the amount, manual',
  'direct Ike Agent percentage 1000 200000 manual, override Ada Okafor percentage 250 50000 manual',
  (select string_agg(concat_ws(' ', commission_row.earning_kind, member_row.full_name, commission_row.commission_type,
                               commission_row.commission_value, commission_row.commission_amount_kobo, commission_row.source),
                     ', ' order by commission_row.earning_kind)
     from partner.commissions commission_row join partner.members member_row on member_row.id = commission_row.member_id
    where commission_row.transaction_id = :'sale_a1'));
select pg_temp.expect('11b its events: transaction.recorded (team, the lead''s member, no amount) and one commission.created per row (finance, the beneficiary), by the platform actor, with the request''s correlation id',
  concat_ws(' | ',
    'transaction.recorded team Ike Agent platform ' || jsonb_build_object('leadId', :'lead_a1', 'serviceId', :'emr')::text,
    'commission.created finance Ike Agent platform ' || jsonb_build_object('transactionId', :'sale_a1', 'earningKind', 'direct',
      'commissionAmountKobo', 200000)::text,
    'commission.created finance Ada Okafor platform ' || jsonb_build_object('transactionId', :'sale_a1', 'earningKind', 'override',
      'commissionAmountKobo', 50000)::text) || ' | 3',
  (select string_agg(concat_ws(' ', event_row.action, event_row.scope_kind, member_row.full_name, event_row.actor_kind,
                               event_row.details::text), ' | ' order by event_row.created_at, event_row.id)
     from partner.events event_row join partner.members member_row on member_row.id = event_row.scope_member_id
    where event_row.entity_id = :'sale_a1'
       or event_row.entity_id in (select id from partner.commissions where transaction_id = :'sale_a1'))
  || ' | ' || (select count(*) from partner.events where correlation_id = pg_temp.corr('sale a1')));
select pg_temp.expect('11b its one audit row (ids and amounts only) and its command; nothing else written',
  'platform admin.partner.transaction.record partner-transaction success '
  || jsonb_build_object('partnerMemberId', :'a1', 'transactionId', :'sale_a1', 'leadId', :'lead_a1', 'serviceId', :'emr',
                        'amountKobo', 2000000, 'commissions', 2)::text
  || ' | admin.partner.transaction.record ' || :'sale_a1',
  (select string_agg(concat_ws(' ', actor_type, action, resource_type, outcome, details::text), ' | ')
     from audit.events where correlation_id = pg_temp.corr('sale a1'))
  || ' | ' || (select command || ' ' || resource_id from partner.commands where idempotency_key = pg_temp.k('sale a1')));
select pg_temp.expect('11b rows written: one transaction, two commissions, three events, one command, one audit row',
  '0 0 1 2 0 0 0 0 0 3 1 1',
  (select string_agg((split_part(pg_temp.rows(), ' ', position)::bigint - split_part(:'rows_before_sale', ' ', position)::bigint)::text,
                     ' ' order by position) from generate_series(1, 12) position));
select pg_temp.expect('11b more sales: M1''s own (a blank reference stored as none), A2''s, F3''s, QA1''s, A4''s, and A1''s of 300 days ago',
  'ok ok ok ok ok ok | 5',
  concat_ws(' ', pg_temp.sale('sale m1', :'lead_m1', :'emr', 1000000, pg_temp.day(-2), '{"reference": "   "}'),
            pg_temp.sale('sale a2', :'lead_a2', :'emr', 500000, pg_temp.day(-3)),
            pg_temp.sale('sale f3', :'lead_f3', :'emr', 400000, pg_temp.day(-4)),
            pg_temp.sale('sale qa1', :'lead_qa1', :'emr', 100000, pg_temp.day(-5)),
            pg_temp.sale('sale a4', :'lead_a4', :'emr', 300000, pg_temp.day(-6)),
            pg_temp.sale('sale a1 old', :'lead_a1', :'emr', 1000000, pg_temp.day(-300), '{"reference": "INV-000"}'))
  || ' | ' || pg_temp.q('select count(*) from partner.transactions where reference is null'));
select pg_temp.preview('11c amount', 'pfinance', :'lead_a1', :'emr', 1000, pg_temp.day(-1))
       || pg_temp.preview('11c other lead', 'pfinance', :'lead_m1', :'emr', 1000, pg_temp.day(-1))
       || pg_temp.preview('11c rule', 'pfinance', :'lead_a1', :'emr', 1000, pg_temp.day(0)) as previews \gset
select pg_temp.rows() as rows_stale \gset
create function pg_temp.sale_body(lead uuid, amount bigint, days integer, extra jsonb default '{}') returns jsonb language sql as $$
  select jsonb_build_object('leadId', lead, 'serviceId', pg_temp.svc('Hospital EMR'), 'description', 'Suite sale',
                            'amountKobo', amount, 'transactionDate', pg_temp.today(days)) || extra
$$;
savepoint stale;
select pg_temp.rule('11c rule change', 'padmin', pg_temp.rid('base a1 emr'), '{"commissionValue": 1100}') || ' '
       || pg_temp.record('11c rule record', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, 0),
                         pg_temp.v('11c rule')->>'previewSha256') as stale_rule \gset
rollback to savepoint stale;
select pg_temp.update_member('11c move', 'super', :'a1', jsonb_build_object('parentMemberId', :'m2')) || ' '
       || pg_temp.record('11c move record', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, 0),
                         pg_temp.v('11c rule')->>'previewSha256') as stale_move \gset
rollback to savepoint stale;
select pg_temp.expect('11c PREVIEW_STALE, nothing written: another amount''s hash, another lead''s hash, a rule changed between preview and record, A1 moved to M2 between them; the preview itself still records',
  'HP409 PREVIEW_STALE | HP409 PREVIEW_STALE | ok HP409 PREVIEW_STALE | ok HP409 PREVIEW_STALE | ' || :'rows_stale',
  concat_ws(' | ', pg_temp.record('11c 1', 'pfinance', pg_temp.sale_body(:'lead_a1', 2000, -1), pg_temp.v('11c amount')->>'previewSha256'),
            pg_temp.record('11c 2', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1), pg_temp.v('11c other lead')->>'previewSha256'),
            :'stale_rule', :'stale_move', pg_temp.rows()));
select pg_temp.expect('11c the expected hash in capitals, missing, short, or sent in the body: 400 expectedPreviewSha256, never PREVIEW_STALE',
  repeat('HP400 VALIDATION_FAILED {"field": "expectedPreviewSha256"} | ', 3) || 'HP400 VALIDATION_FAILED {"field": "expectedPreviewSha256"}',
  concat_ws(' | ', pg_temp.record('11c 3', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1), upper(pg_temp.v('11c amount')->>'previewSha256')),
            pg_temp.record('11c 4', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1), null),
            pg_temp.record('11c 5', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1), left(pg_temp.v('11c amount')->>'previewSha256', 63)),
            pg_temp.record('11c 6', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1,
              jsonb_build_object('expectedPreviewSha256', pg_temp.v('11c amount')->>'previewSha256')), pg_temp.v('11c amount')->>'previewSha256')));
select pg_temp.expect('11c the body: no object, an unknown key, each required field missing, and each bad value: 400 with the field; nothing written',
  'HP400 VALIDATION_FAILED {"field": "transaction"} | HP400 VALIDATION_FAILED {"field": "currency"} | '
  || 'HP400 VALIDATION_FAILED {"field": "leadId"} | HP400 VALIDATION_FAILED {"field": "serviceId"} | '
  || 'HP400 VALIDATION_FAILED {"field": "description"} | HP400 VALIDATION_FAILED {"field": "amountKobo"} | '
  || 'HP400 VALIDATION_FAILED {"field": "transactionDate"} | HP400 VALIDATION_FAILED {"field": "leadId"} | '
  || 'HP400 VALIDATION_FAILED {"field": "description"} | HP400 VALIDATION_FAILED {"field": "description"} | '
  || 'HP400 VALIDATION_FAILED {"field": "amountKobo"} | HP400 VALIDATION_FAILED {"field": "amountKobo"} | '
  || 'HP400 VALIDATION_FAILED {"field": "amountKobo"} | HP400 VALIDATION_FAILED {"field": "transactionDate"} | '
  || 'HP400 VALIDATION_FAILED {"field": "transactionDate"} | HP400 VALIDATION_FAILED {"field": "reference"} | '
  || 'HP400 VALIDATION_FAILED {"field": "reference"} | HP400 VALIDATION_FAILED {"field": "notes"} | '
  || 'HP400 VALIDATION_FAILED {"field": "notes"} | ' || :'rows_stale',
  concat_ws(' | ',
    pg_temp.record('11c b1', 'pfinance', '[]', pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b2', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1, '{"currency": "NGN"}'), pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b3', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1) - 'leadId', pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b4', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1) - 'serviceId', pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b5', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1) - 'description', pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b6', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1) - 'amountKobo', pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b7', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1) - 'transactionDate', pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b8', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1, '{"leadId": "not-a-lead"}'), pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b9', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1, '{"description": "   "}'), pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b10', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1, jsonb_build_object('description', repeat('d', 201))), pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b11', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1, '{"amountKobo": 10.5}'), pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b12', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1, '{"amountKobo": 0}'), pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b13', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1, '{"amountKobo": 9007199254740992}'), pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b14', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1, '{"transactionDate": "2026-02-30"}'), pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b15', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1, '{"transactionDate": "05/12/2026"}'), pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b16', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1, '{"reference": 17}'), pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b17', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1, jsonb_build_object('reference', repeat('r', 201))), pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b18', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1, '{"notes": null}'), pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.record('11c b19', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1, jsonb_build_object('notes', repeat('n', 2001))), pg_temp.v('11c amount')->>'previewSha256'),
    pg_temp.rows()));
select pg_temp.expect('11d a reference in use (after trimming) is 409 REFERENCE_IN_USE, nothing written; a reference in another case is another reference; many transactions have none',
  'HP409 REFERENCE_IN_USE | ' || :'rows_stale' || ' | ok | 5',
  pg_temp.record('11d', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1, '{"reference": " INV-001 "}'),
                 pg_temp.v('11c amount')->>'previewSha256')
  || ' | ' || pg_temp.rows() || ' | '
  || pg_temp.record('11d case', 'pfinance', pg_temp.sale_body(:'lead_a1', 1000, -1, '{"reference": "inv-001"}'),
                    pg_temp.v('11c amount')->>'previewSha256')
  || ' | ' || pg_temp.q('select count(*) from partner.transactions where reference is null'));
-- The sale of 11d taken back.
rollback to savepoint stale;
-- A row helper's answer as its lead id (or null), lead name (or null) and moved.
create function pg_temp.lead_view(answer jsonb) returns text language sql as $$
  select concat_ws(' ', case when answer->'leadId' = 'null'::jsonb then 'null' else 'id' end,
                   coalesce(answer->>'leadName', 'null'), answer->>'moved')
$$;
savepoint reassign;
select pg_temp.expect('11e Lead A1 reassigned to A2 after recording: its transactions keep their member (A1); M2 and A2 read the lead with none of the commission rows of A1 or M1',
  'ok | Ike Agent, Ike Agent | ok [] | ok []',
  pg_temp.go('11e', pg_temp.s('padmin'), format('select partner.admin_lead_update(%L, %L::jsonb, null, null, %s, %L, %L)',
    :'lead_a1', jsonb_build_object('memberId', :'a2'), (select row_version from partner.leads where id = :'lead_a1'),
    pg_temp.k('11e'), pg_temp.h('11e')))
  || ' | ' || pg_temp.q(format('select string_agg(member_row.full_name, '', '') from partner.transactions transaction_row '
                               || 'join partner.members member_row on member_row.id = transaction_row.member_id '
                               || 'where transaction_row.lead_id = %L', :'lead_a1'))
  || ' | ' || pg_temp.call('11e m2', 'm2', format('select partner.lead_get(%L)', :'lead_a1')) || ' '
  || (pg_temp.v('11e m2')->'commissions')::text
  || ' | ' || pg_temp.call('11e a2', 'a2', format('select partner.lead_get(%L)', :'lead_a1')) || ' '
  || (pg_temp.v('11e a2')->'commissions')::text);
-- The lead's transactions in a partner's list, and how many of them show as moved (no lead id or name).
create function pg_temp.lead_rows(label text, lead uuid) returns text language sql volatile as $$
  select count(*) || ' moved ' || count(*) filter (where item->'moved' = 'true'::jsonb and item->'leadId' = 'null'::jsonb
                                                   and item->'leadName' = 'null'::jsonb)
    from jsonb_array_elements(pg_temp.v(label)->'items') item
   where (item->>'id')::uuid in (select transaction_row.id from partner.transactions transaction_row
                                  where transaction_row.lead_id = lead)
$$;
select pg_temp.expect('11e transactions_list reads the transaction''s member, not the lead''s: after the move A2 and M2 list none of the lead''s transactions recorded for A1; M1 and A1 still list them, as moved (the lead has left their view, contract 4.4)',
  'true | ok 0 moved 0 | ok 0 moved 0 | ok 2 moved 2 | ok 2 moved 2',
  ((select count(*) from partner.transactions where lead_id = :'lead_a1' and member_id = :'a1') = 2)::text
  || ' | ' || pg_temp.call('11e a2 list', 'a2', 'select partner.transactions_list(null, 1, 200)') || ' '
  || pg_temp.lead_rows('11e a2 list', :'lead_a1')
  || ' | ' || pg_temp.call('11e m2 list', 'm2', 'select partner.transactions_list(null, 1, 200)') || ' '
  || pg_temp.lead_rows('11e m2 list', :'lead_a1')
  || ' | ' || pg_temp.call('11e m1 list', 'm1', 'select partner.transactions_list(null, 1, 200)') || ' '
  || pg_temp.lead_rows('11e m1 list', :'lead_a1')
  || ' | ' || pg_temp.call('11e a1 list', 'a1', 'select partner.transactions_list(null, 1, 200)') || ' '
  || pg_temp.lead_rows('11e a1 list', :'lead_a1'));
-- The lead's oldest transaction and its two commissions (A1's direct, M1's override).
select transaction_row.id as reassigned_sale,
       (select commission_row.id from partner.commissions commission_row
         where commission_row.transaction_id = transaction_row.id and commission_row.earning_kind = 'direct') as reassigned_direct,
       (select commission_row.id from partner.commissions commission_row
         where commission_row.transaction_id = transaction_row.id and commission_row.earning_kind = 'override') as reassigned_override
  from partner.transactions transaction_row where transaction_row.lead_id = :'lead_a1'
 order by transaction_row.transaction_date, transaction_row.id limit 1 \gset
select pg_temp.expect('11e the row helpers read the lead''s member, not the transaction''s: after the reassignment the sale, M1''s override and A1''s direct commission show moved (no lead id or name) for M1 and A1, and the name for M2 and A2, the lead''s network now',
  'null null true | null null true | id Ikeja Suite Clinic false | id Ikeja Suite Clinic false || '
  || 'null null true | null null true | id Ikeja Suite Clinic false | id Ikeja Suite Clinic false || '
  || 'null null true | null null true | id Ikeja Suite Clinic false | id Ikeja Suite Clinic false',
  (select string_agg(concat_ws(' | ', pg_temp.lead_view(answer.viewed->0), pg_temp.lead_view(answer.viewed->1),
                               pg_temp.lead_view(answer.viewed->2), pg_temp.lead_view(answer.viewed->3)),
                     ' || ' order by answer.position)
     from (values (1, jsonb_build_array(partner.transaction_json(:'reassigned_sale', false, :'m1'),
                                        partner.transaction_json(:'reassigned_sale', false, :'a1'),
                                        partner.transaction_json(:'reassigned_sale', false, :'m2'),
                                        partner.transaction_json(:'reassigned_sale', false, :'a2'))),
                  (2, jsonb_build_array(partner.earning_json(:'reassigned_override', false, :'m1'),
                                        partner.earning_json(:'reassigned_override', false, :'a1'),
                                        partner.earning_json(:'reassigned_override', false, :'m2'),
                                        partner.earning_json(:'reassigned_override', false, :'a2'))),
                  (3, jsonb_build_array(partner.earning_json(:'reassigned_direct', false, :'m1'),
                                        partner.earning_json(:'reassigned_direct', false, :'a1'),
                                        partner.earning_json(:'reassigned_direct', false, :'m2'),
                                        partner.earning_json(:'reassigned_direct', false, :'a2'))))
          answer(position, viewed)));
-- A TransactionRow's free text as the viewer gets it: "null null" when description and reference are both null,
-- "kept" when they are the transaction's own, "other" else.
create function pg_temp.free_text(answer jsonb, transaction uuid) returns text language sql as $$
  select case when answer->'description' = 'null'::jsonb and answer->'reference' = 'null'::jsonb then 'null null'
              when answer->>'description' = transaction_row.description
                   and answer->>'reference' is not distinct from transaction_row.reference then 'kept'
              else 'other' end
    from partner.transactions transaction_row where transaction_row.id = transaction
$$;
select pg_temp.expect('11e a moved TransactionRow also has no description or reference (an admin types them): null for M1 and A1, kept for M2, A2 and the admin',
  'null null | null null | kept | kept | kept',
  concat_ws(' | ', pg_temp.free_text(partner.transaction_json(:'reassigned_sale', false, :'m1'), :'reassigned_sale'),
            pg_temp.free_text(partner.transaction_json(:'reassigned_sale', false, :'a1'), :'reassigned_sale'),
            pg_temp.free_text(partner.transaction_json(:'reassigned_sale', false, :'m2'), :'reassigned_sale'),
            pg_temp.free_text(partner.transaction_json(:'reassigned_sale', false, :'a2'), :'reassigned_sale'),
            pg_temp.free_text(partner.transaction_json(:'reassigned_sale', true), :'reassigned_sale')));
-- The agent who recorded the sale (A1) moves to M2 and back to M1 the same day, while the lead stays A2's. Keyed on
-- the lead's member, M1 and A1 still read the rows as moved; keyed on the transaction's member (A1, under M1 again)
-- they would read the name.
select pg_temp.update_member('11e a1 to m2', 'super', :'a1', jsonb_build_object('parentMemberId', :'m2')) || ' '
       || pg_temp.update_member('11e a1 back', 'super', :'a1', jsonb_build_object('parentMemberId', :'m1'))
       as reassigned_agent_back \gset
select pg_temp.expect('11e the agent who recorded the sale moved to M2 and back to M1, the lead still A2''s: M1 and A1 read the sale and M1''s override as moved, M2 and A2 the name',
  'ok ok | null null true | null null true | id Ikeja Suite Clinic false | id Ikeja Suite Clinic false || '
  || 'null null true | null null true | id Ikeja Suite Clinic false | id Ikeja Suite Clinic false',
  :'reassigned_agent_back' || ' | '
  || concat_ws(' | ', pg_temp.lead_view(partner.transaction_json(:'reassigned_sale', false, :'m1')),
               pg_temp.lead_view(partner.transaction_json(:'reassigned_sale', false, :'a1')),
               pg_temp.lead_view(partner.transaction_json(:'reassigned_sale', false, :'m2')),
               pg_temp.lead_view(partner.transaction_json(:'reassigned_sale', false, :'a2')))
  || ' || ' || concat_ws(' | ', pg_temp.lead_view(partner.earning_json(:'reassigned_override', false, :'m1')),
               pg_temp.lead_view(partner.earning_json(:'reassigned_override', false, :'a1')),
               pg_temp.lead_view(partner.earning_json(:'reassigned_override', false, :'m2')),
               pg_temp.lead_view(partner.earning_json(:'reassigned_override', false, :'a2'))));
-- The lead reassigned back to A1: it is in M1's and A1's view again, and out of M2's and A2's.
select pg_temp.go('11e back', pg_temp.s('padmin'), format('select partner.admin_lead_update(%L, %L::jsonb, null, null, %s, %L, %L)',
    :'lead_a1', jsonb_build_object('memberId', :'a1'), (select row_version from partner.leads where id = :'lead_a1'),
    pg_temp.k('11e back'), pg_temp.h('11e back'))) as reassigned_back \gset
select pg_temp.expect('11e the lead reassigned back to A1: M1 and A1 read the name and the free text again; M2 and A2 read the rows as moved',
  'ok | id Ikeja Suite Clinic false | id Ikeja Suite Clinic false | null null true | null null true || '
  || 'id Ikeja Suite Clinic false | id Ikeja Suite Clinic false | null null true | null null true || kept | null null',
  :'reassigned_back' || ' | '
  || concat_ws(' | ', pg_temp.lead_view(partner.transaction_json(:'reassigned_sale', false, :'m1')),
               pg_temp.lead_view(partner.transaction_json(:'reassigned_sale', false, :'a1')),
               pg_temp.lead_view(partner.transaction_json(:'reassigned_sale', false, :'m2')),
               pg_temp.lead_view(partner.transaction_json(:'reassigned_sale', false, :'a2')))
  || ' || ' || concat_ws(' | ', pg_temp.lead_view(partner.earning_json(:'reassigned_override', false, :'m1')),
               pg_temp.lead_view(partner.earning_json(:'reassigned_direct', false, :'a1')),
               pg_temp.lead_view(partner.earning_json(:'reassigned_override', false, :'m2')),
               pg_temp.lead_view(partner.earning_json(:'reassigned_direct', false, :'a2')))
  || ' || ' || pg_temp.free_text(partner.transaction_json(:'reassigned_sale', false, :'m1'), :'reassigned_sale')
  || ' | ' || pg_temp.free_text(partner.transaction_json(:'reassigned_sale', false, :'m2'), :'reassigned_sale'));
select pg_temp.expect('11e lead_moved itself: false with no viewer and for an unknown lead; for the lead back with A1, false for M1 and A1, true for M2 and A2',
  'false false | false false true true',
  concat_ws(' ', partner.lead_moved(:'lead_a1', null)::text, partner.lead_moved(pg_temp.id(999), :'m1')::text)
  || ' | ' || concat_ws(' ', partner.lead_moved(:'lead_a1', :'m1')::text, partner.lead_moved(:'lead_a1', :'a1')::text,
                        partner.lead_moved(:'lead_a1', :'m2')::text, partner.lead_moved(:'lead_a1', :'a2')::text));
rollback to savepoint reassign;
select pg_temp.expect('11f the ledger code: the partner admin (no ledger) and the review admin are refused preview and record; the super admin and the finance admin preview',
  'HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED | ok | ok',
  concat_ws(' | ', pg_temp.preview('11f', 'padmin', :'lead_a1', :'emr', 1000, pg_temp.day(0)),
            pg_temp.record('11f', 'padmin', pg_temp.sale_body(:'lead_a1', 1000, -1), pg_temp.v('11c amount')->>'previewSha256'),
            pg_temp.preview('11f', 'review', :'lead_a1', :'emr', 1000, pg_temp.day(0)),
            pg_temp.record('11f', 'review', pg_temp.sale_body(:'lead_a1', 1000, -1), pg_temp.v('11c amount')->>'previewSha256'),
            pg_temp.preview('11f', 'super', :'lead_a1', :'emr', 1000, pg_temp.day(0)),
            pg_temp.preview('11f', 'pfinance', :'lead_a1', :'emr', 1000, pg_temp.day(0))));

-- 12. The rule functions.
select pg_temp.expect('12a admin_rules_save creates: 201 RuleRow (eleven keys) and replayed false, as saved',
  'ok | commissionType commissionValue effectiveFrom id memberId memberName replayed rowVersion ruleScope serviceId serviceName status | '
  || 'Ngozi Third Laboratory Management override percentage 150 ' || pg_temp.today(-10) || ' active 1 false',
  pg_temp.new_rule('rule m3', :'m3', :'lab', 'override', 'percentage', 150, -10)
  || ' | ' || (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('rule m3')) key)
  || ' | ' || concat_ws(' ', pg_temp.v('rule m3')->>'memberName', pg_temp.v('rule m3')->>'serviceName',
                        pg_temp.v('rule m3')->>'ruleScope', pg_temp.v('rule m3')->>'commissionType',
                        pg_temp.v('rule m3')->>'commissionValue', pg_temp.v('rule m3')->>'effectiveFrom',
                        pg_temp.v('rule m3')->>'status', pg_temp.v('rule m3')->>'rowVersion', pg_temp.v('rule m3')->>'replayed'));
select pg_temp.rid('rule m3') as rule_m3 \gset
select pg_temp.expect('12a the answer is the rule''s RuleRow (rule_json) with replayed', 'true',
  (pg_temp.v('rule m3') = partner.rule_json(:'rule_m3') || '{"replayed": false}'::jsonb)::text);
select pg_temp.expect('12a its revision 1 (no before, the five keys after, by the admin), its event (finance, no scope member, the platform actor) and its one audit row',
  '1 null ' || jsonb_build_object('commissionType', 'percentage', 'commissionValue', 150, 'ruleScope', 'override',
                                  'effectiveFrom', pg_temp.today(-10), 'status', 'active')::text || ' true'
  || ' | rule.saved finance - platform ' || jsonb_build_object('created', true, 'revision', 1, 'ruleScope', 'override',
                                                               'status', 'active')::text
  || ' | platform admin.partner.rule.create partner-rule success '
  || jsonb_build_object('partnerMemberId', :'m3', 'ruleId', :'rule_m3', 'revision', 1, 'created', true)::text,
  (select concat_ws(' ', revision, coalesce(before::text, 'null'), after::text, (changed_by_account_id = pg_temp.id(2))::text)
     from partner.commission_rule_revisions where rule_id = :'rule_m3')
  || ' | ' || (select concat_ws(' ', action, scope_kind, coalesce(scope_member_id::text, '-'), actor_kind, details::text)
                 from partner.events where entity_type = 'rule' and entity_id = :'rule_m3')
  || ' | ' || (select string_agg(concat_ws(' ', actor_type, action, resource_type, outcome, details::text), ' / ')
                 from audit.events where correlation_id = pg_temp.corr('rule m3')));
select pg_temp.expect('12a a PATCH: 200 the rule at version 2; a PATCH that changes nothing still saves (version 3)',
  'ok 175 2 false | ok 175 3 false',
  pg_temp.rule('rule m3 175', 'padmin', :'rule_m3', '{"commissionValue": 175}') || ' '
  || concat_ws(' ', pg_temp.v('rule m3 175')->>'commissionValue', pg_temp.v('rule m3 175')->>'rowVersion',
               pg_temp.v('rule m3 175')->>'replayed')
  || ' | ' || pg_temp.rule('rule m3 same', 'padmin', :'rule_m3', '{"status": "active"}') || ' '
  || concat_ws(' ', pg_temp.v('rule m3 same')->>'commissionValue', pg_temp.v('rule m3 same')->>'rowVersion',
               pg_temp.v('rule m3 same')->>'replayed'));
select pg_temp.expect('12a every save writes a revision: 2 with revision 1''s after as its before and the new value after, 3 with before equal to after; each by the admin; an update event and audit row each',
  '1 2 3 | true true | true | 3 3 | ' || jsonb_build_object('created', false, 'revision', 2, 'ruleScope', 'override', 'status', 'active')::text
  || ' | ' || jsonb_build_object('partnerMemberId', :'m3', 'ruleId', :'rule_m3', 'revision', 3, 'created', false)::text,
  (select string_agg(revision::text, ' ' order by revision) from partner.commission_rule_revisions where rule_id = :'rule_m3')
  || ' | ' || (select ((select after from partner.commission_rule_revisions where rule_id = :'rule_m3' and revision = 1)
                       = (select before from partner.commission_rule_revisions where rule_id = :'rule_m3' and revision = 2))::text
                      || ' ' || ((select after->>'commissionValue' from partner.commission_rule_revisions where rule_id = :'rule_m3' and revision = 2) = '175')::text)
  || ' | ' || (select (before = after)::text from partner.commission_rule_revisions where rule_id = :'rule_m3' and revision = 3)
  || ' | ' || (select count(*) from partner.events where entity_type = 'rule' and entity_id = :'rule_m3')
  || ' ' || (select count(*) from audit.events where resource_id = :'rule_m3'::text and correlation_id like 'e4-suite-%')
  || ' | ' || (select details::text from partner.events where correlation_id = pg_temp.corr('rule m3 175'))
  || ' | ' || (select details::text from audit.events where correlation_id = pg_temp.corr('rule m3 same')));
savepoint second_admin;
select pg_temp.new_rule('12a other', :'m3', pg_temp.svc('Other Services'), 'override', 'percentage', 100, -5) as made_12a \gset
select updated_at as updated_12a from partner.commission_rules where id = pg_temp.rid('12a other') \gset
select pg_temp.expect('12a a PATCH by another admin (the super admin): the rule''s updated_at moves, and revision 2 names that admin, not the one who made the rule',
  'ok | ok | true | 2 ' || pg_temp.id(1)::text,
  :'made_12a' || ' | ' || pg_temp.rule('12a other patch', 'super', pg_temp.rid('12a other'), '{"commissionValue": 200}')
  || ' | ' || pg_temp.q(format('select (updated_at > %L::timestamptz)::text from partner.commission_rules where id = %L',
                               :'updated_12a', pg_temp.rid('12a other')))
  || ' | ' || pg_temp.q(format('select revision || '' '' || changed_by_account_id from partner.commission_rule_revisions '
                               || 'where rule_id = %L order by revision desc limit 1', pg_temp.rid('12a other'))));
rollback to savepoint second_admin;
select pg_temp.expect('12b two more rules of M3 (LAB from day -20, PHARMACY fixed 50,000)', 'ok ok',
  pg_temp.new_rule('rule m3 b', :'m3', :'lab', 'override', 'percentage', 120, -20) || ' '
  || pg_temp.new_rule('rule m3 fixed', :'m3', pg_temp.svc('Pharmacy Management'), 'override', 'fixed', 50000, -20));
select pg_temp.rows() as rows_12b \gset
select pg_temp.expect('12b refusals, nothing written: a day taken (create, and a PATCH onto it), an override for an agent (before a value above 10000), an unknown member, service or rule, a stale or missing version, and every bad body',
  concat_ws(' | ', 'HP409 RULE_EXISTS', 'HP409 RULE_EXISTS', 'HP422 OVERRIDE_REQUIRES_MASTER', 'HP422 OVERRIDE_REQUIRES_MASTER',
    'HP404 MEMBER_NOT_FOUND', 'HP404 SERVICE_NOT_FOUND', 'HP404 RULE_NOT_FOUND', 'HP412 VERSION_CONFLICT', 'HP412 VERSION_CONFLICT',
    'HP400 VALIDATION_FAILED {"field": "colour"}', 'HP400 VALIDATION_FAILED {"field": "memberId"}',
    'HP400 VALIDATION_FAILED {"field": "serviceId"}', 'HP400 VALIDATION_FAILED {"field": "ruleScope"}',
    'HP400 VALIDATION_FAILED {"field": "commissionValue"}', 'HP400 VALIDATION_FAILED {"field": "commissionValue"}',
    'HP400 VALIDATION_FAILED {"field": "commissionValue"}', 'HP400 VALIDATION_FAILED {"field": "commissionValue"}',
    'HP400 VALIDATION_FAILED {"field": "effectiveFrom"}', 'HP400 VALIDATION_FAILED {"field": "effectiveFrom"}',
    'HP400 VALIDATION_FAILED {"field": "status"}', 'HP400 VALIDATION_FAILED {"field": "rowVersion"}',
    'HP400 VALIDATION_FAILED {"field": "rule"}', 'HP400 VALIDATION_FAILED {"field": "rule"}',
    'HP400 VALIDATION_FAILED {"field": "effectiveFrom"}', 'HP400 VALIDATION_FAILED {"field": "commissionValue"}',
    'HP400 VALIDATION_FAILED {"field": "ruleScope"}', 'HP400 VALIDATION_FAILED {"field": "commissionType"}',
    'HP400 VALIDATION_FAILED {"field": "memberId"}', :'rows_12b'),
  concat_ws(' | ',
    pg_temp.new_rule('12b 1', :'m3', :'lab', 'override', 'percentage', 100, -10),
    pg_temp.rule('12b 2', 'padmin', pg_temp.rid('rule m3 b'), jsonb_build_object('effectiveFrom', pg_temp.today(-10))),
    pg_temp.new_rule('12b 3', :'a1', :'lab', 'override', 'percentage', 100, -10),
    pg_temp.new_rule('12b 4', :'a1', :'lab', 'override', 'percentage', 20000, -10),
    pg_temp.new_rule('12b 5', pg_temp.id(999), :'lab', 'direct', 'percentage', 100, -10),
    pg_temp.new_rule('12b 6', :'a1', pg_temp.id(999), 'direct', 'percentage', 100, -10),
    pg_temp.rule('12b 7', 'padmin', pg_temp.id(999), '{"status": "inactive"}', 1),
    pg_temp.rule('12b 8', 'padmin', :'rule_m3', '{"status": "inactive"}', 1),
    pg_temp.go('12b 9', pg_temp.s('padmin'), format('select partner.admin_rules_save(%L, ''{"status": "inactive"}'', null, %L, %L)',
      :'rule_m3', pg_temp.k('12b 9'), pg_temp.h('12b 9'))),
    pg_temp.rule('12b 10', 'padmin', null, jsonb_build_object('memberId', :'a1', 'serviceId', :'lab', 'ruleScope', 'direct',
      'commissionType', 'percentage', 'commissionValue', 100, 'effectiveFrom', pg_temp.today(), 'colour', 'red')),
    pg_temp.rule('12b 11', 'padmin', :'rule_m3', jsonb_build_object('memberId', :'m2')),
    pg_temp.rule('12b 12', 'padmin', :'rule_m3', jsonb_build_object('serviceId', :'emr')),
    pg_temp.rule('12b 13', 'padmin', :'rule_m3', '{"ruleScope": "direct"}'),
    pg_temp.new_rule('12b 14', :'a1', :'lab', 'direct', 'percentage', 10001, -10),
    pg_temp.new_rule('12b 15', :'a1', :'lab', 'direct', 'fixed', -1, -10),
    pg_temp.rule('12b 16', 'padmin', :'rule_m3', '{"commissionValue": 1.5}'),
    pg_temp.new_rule('12b 17', :'a1', :'lab', 'direct', 'fixed', 9007199254740992, -10),
    pg_temp.rule('12b 18', 'padmin', :'rule_m3', '{"effectiveFrom": "2026-02-30"}'),
    pg_temp.rule('12b 19', 'padmin', :'rule_m3', '{"effectiveFrom": "5 Dec 2026"}'),
    pg_temp.rule('12b 20', 'padmin', :'rule_m3', '{"status": "paused"}'),
    pg_temp.rule('12b 21', 'padmin', null, jsonb_build_object('memberId', :'a1', 'serviceId', :'lab', 'ruleScope', 'direct',
      'commissionType', 'percentage', 'commissionValue', 100, 'effectiveFrom', pg_temp.today()), 1),
    pg_temp.rule('12b 22', 'padmin', :'rule_m3', '{}'),
    pg_temp.rule('12b 23', 'padmin', null, '[]'),
    pg_temp.rule('12b 24', 'padmin', null, jsonb_build_object('memberId', :'a1', 'serviceId', :'lab', 'ruleScope', 'direct',
      'commissionType', 'percentage', 'commissionValue', 100)),
    pg_temp.rule('12b 25', 'padmin', pg_temp.rid('rule m3 fixed'), '{"commissionType": "percentage"}'),
    pg_temp.new_rule('12b 26', :'a1', :'lab', 'team', 'percentage', 100, -10),
    pg_temp.new_rule('12b 27', :'a1', :'lab', 'direct', 'tiered', 100, -10),
    pg_temp.rule('12b 28', 'padmin', null, jsonb_build_object('memberId', 'm1', 'serviceId', :'lab', 'ruleScope', 'direct',
      'commissionType', 'percentage', 'commissionValue', 100, 'effectiveFrom', pg_temp.today())),
    pg_temp.rows()));
select pg_temp.expect('12b a PATCH from fixed to percentage naming a value of at most 10000 is admitted; a past or future day, an inactive member''s rule are admitted',
  'ok percentage 900 | ok ' || pg_temp.today(400) || ' | ok',
  pg_temp.rule('12b 29', 'padmin', pg_temp.rid('rule m3 fixed'), '{"commissionType": "percentage", "commissionValue": 900}') || ' '
  || (pg_temp.v('12b 29')->>'commissionType') || ' ' || (pg_temp.v('12b 29')->>'commissionValue')
  || ' | ' || pg_temp.rule('12b 30', 'padmin', pg_temp.rid('rule m3 b'), jsonb_build_object('effectiveFrom', pg_temp.today(400), 'status', 'inactive'))
  || ' ' || (pg_temp.v('12b 30')->>'effectiveFrom')
  || ' | ' || pg_temp.new_rule('12b 31', :'x', :'lab', 'override', 'percentage', 100, -10));
create function pg_temp.rules_listed(label text, who text, filters jsonb, page integer default 1, size integer default 50)
returns text language plpgsql as $$
declare
  answer text := pg_temp.call(label, who, format('select partner.admin_rules_list(%L::jsonb, %s, %s)', filters, page, size));
begin
  if answer <> 'ok' then
    return answer;
  end if;
  return (pg_temp.v(label)->>'total') || ': ' || coalesce((
    select string_agg(concat_ws(' ', item->>'memberName', split_part(item->>'serviceName', ' ', 1), item->>'ruleScope',
                                item->>'commissionValue'), ', ' order by position)
      from jsonb_array_elements(pg_temp.v(label)->'items') with ordinality listed(item, position)), '');
end
$$;
select pg_temp.expect('12c admin_rules_list: every rule of members that are not QA, by member name, service name, scope and newest day',
  '13: Ada Okafor Hospital direct 700, Ada Okafor Hospital override 250, Bola Adeyemi Hospital override 300, '
  || 'Chidi Eze Hospital direct 900, Dayo Bello Hospital direct 500, Efe Inactive Laboratory override 100, '
  || 'Funmi Imported Hospital override 400, Gozie Imported Hospital direct 600, Ike Agent Hospital direct 1000, '
  || 'Ngozi Third Laboratory override 120, Ngozi Third Laboratory override 175, Ngozi Third Pharmacy override 900, '
  || 'Uche Resting Hospital direct 1000 | 15',
  pg_temp.rules_listed('12c all', 'padmin', null) || ' | '
  || split_part(pg_temp.rules_listed('12c qa', 'padmin', '{"includeQa": true}'), ':', 1));
select pg_temp.expect('12c the filters: memberId, serviceId, ruleScope, status, includeQa with a QA member; a page of 2 from the 3rd row; each item is the rule''s RuleRow',
  '3: Ngozi Third Laboratory override 120, Ngozi Third Laboratory override 175, Ngozi Third Pharmacy override 900 | '
  || '3: Efe Inactive Laboratory override 100, Ngozi Third Laboratory override 120, Ngozi Third Laboratory override 175 | '
  || '6 | 1: Ngozi Third Laboratory override 120 | 1: QA Partner Suite Hospital override 200 | 1: QA Field Suite Hospital direct 800 | '
  || '13: Bola Adeyemi Hospital override 300, Chidi Eze Hospital direct 900 | true',
  concat_ws(' | ', pg_temp.rules_listed('12c member', 'pfinance', jsonb_build_object('memberId', :'m3')),
            pg_temp.rules_listed('12c service', 'pfinance', jsonb_build_object('serviceId', :'lab')),
            split_part(pg_temp.rules_listed('12c scope', 'pfinance', '{"ruleScope": "direct"}'), ':', 1),
            pg_temp.rules_listed('12c status', 'pfinance', '{"status": "inactive"}'),
            pg_temp.rules_listed('12c qa member', 'pfinance', jsonb_build_object('includeQa', true, 'serviceId', :'emr', 'memberId', :'qm')),
            pg_temp.rules_listed('12c qa agent', 'pfinance', jsonb_build_object('includeQa', true, 'memberId', :'qa1')),
            pg_temp.rules_listed('12c page', 'pfinance', null, 2, 2),
            (select bool_and(item = partner.rule_json((item->>'id')::uuid))::text
               from jsonb_array_elements(pg_temp.v('12c all')->'items') item)));
select pg_temp.expect('12c a QA member''s rules are left out unless includeQa; a filter naming them finds nothing then',
  '0: ', pg_temp.rules_listed('12c qa hidden', 'pfinance', jsonb_build_object('memberId', :'qm')));
select pg_temp.expect('12c the list''s 400s: an unknown key, a bad id, scope, status or includeQa, filters that are no object, page 0, page size 201',
  'HP400 VALIDATION_FAILED {"field": "q"} | HP400 VALIDATION_FAILED {"field": "memberId"} | '
  || 'HP400 VALIDATION_FAILED {"field": "serviceId"} | HP400 VALIDATION_FAILED {"field": "ruleScope"} | '
  || 'HP400 VALIDATION_FAILED {"field": "status"} | HP400 VALIDATION_FAILED {"field": "includeQa"} | '
  || 'HP400 VALIDATION_FAILED {"field": "filters"} | HP400 VALIDATION_FAILED {"field": "page"} | '
  || 'HP400 VALIDATION_FAILED {"field": "pageSize"}',
  concat_ws(' | ', pg_temp.rules_listed('12c 1', 'padmin', '{"q": "ngozi"}'),
            pg_temp.rules_listed('12c 2', 'padmin', '{"memberId": "m3"}'),
            pg_temp.rules_listed('12c 3', 'padmin', '{"serviceId": 7}'),
            pg_temp.rules_listed('12c 4', 'padmin', '{"ruleScope": "team"}'),
            pg_temp.rules_listed('12c 5', 'padmin', '{"status": "paused"}'),
            pg_temp.rules_listed('12c 6', 'padmin', '{"includeQa": "yes"}'),
            pg_temp.rules_listed('12c 7', 'padmin', '[]'),
            pg_temp.rules_listed('12c 8', 'padmin', null, 0, 20),
            pg_temp.rules_listed('12c 9', 'padmin', null, 1, 201)));
select pg_temp.expect('12c admin_rule_revisions: every save of the rule, oldest first, with before, after, the account and the time; an unknown rule 404, a QA member''s rule answers',
  'ok 1 2 3 | after before changedByAccountId createdAt revision | true | HP404 RULE_NOT_FOUND | HP404 RULE_NOT_FOUND | ok 1',
  pg_temp.call('12c revisions', 'pfinance', format('select partner.admin_rule_revisions(%L)', :'rule_m3')) || ' '
  || (select string_agg(item->>'revision', ' ' order by position)
        from jsonb_array_elements(pg_temp.v('12c revisions')->'items') with ordinality listed(item, position))
  || ' | ' || (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('12c revisions')->'items'->0) key)
  || ' | ' || ((pg_temp.v('12c revisions')->'items'->0->>'changedByAccountId') = pg_temp.id(2)::text
               and pg_temp.v('12c revisions')->'items'->0->'before' = 'null'::jsonb)::text
  || ' | ' || pg_temp.call('12c revisions 404', 'pfinance', format('select partner.admin_rule_revisions(%L)', pg_temp.id(999)))
  || ' | ' || pg_temp.call('12c revisions null', 'pfinance', 'select partner.admin_rule_revisions(null)')
  || ' | ' || pg_temp.call('12c revisions qa', 'padmin', format('select partner.admin_rule_revisions(%L)', pg_temp.rid('base qm emr')))
  || ' ' || jsonb_array_length(pg_temp.v('12c revisions qa')->'items'));
select pg_temp.expect('12d the codes: the finance admin reads the rules and is refused a save; the review admin and a partner are refused everything',
  'ok | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED | HP403 PERMISSION_DENIED',
  concat_ws(' | ', case when pg_temp.rules_listed('12d', 'pfinance', null) ~ '^13: ' then 'ok' else 'failed' end,
            pg_temp.rule('12d 1', 'pfinance', :'rule_m3', '{"status": "inactive"}'),
            pg_temp.rules_listed('12d 2', 'review', null),
            pg_temp.call('12d 3', 'review', format('select partner.admin_rule_revisions(%L)', :'rule_m3')),
            pg_temp.rule('12d 4', 'review', :'rule_m3', '{"status": "inactive"}'),
            pg_temp.rules_listed('12d 5', 'm1', null)));

-- 13. The partner callers (the gate open): transactions_list, the finance scope of the lead answers, the activity.
create function pg_temp.tx_listed(label text, who text, filters jsonb, page integer default 1, size integer default 50)
returns text language plpgsql as $$
declare
  answer text := pg_temp.call(label, who, format('select partner.transactions_list(%L::jsonb, %s, %s)', filters, page, size));
begin
  if answer <> 'ok' then
    return answer;
  end if;
  return (pg_temp.v(label)->>'total') || ': ' || coalesce((
    select string_agg(concat_ws(' ', (select full_name from partner.members where id = (item->>'memberId')::uuid),
                                item->>'amountKobo'), ', ' order by position)
      from jsonb_array_elements(pg_temp.v(label)->'items') with ordinality listed(item, position)), '');
end
$$;
select pg_temp.expect('13a transactions_list: a master its own and its agents'' (any status), newest first; an agent its own; an independent agent its own; a QA master its QA agent''s; another master none of M1''s; a master with none',
  '3: Ike Agent 2000000, Ada Okafor 1000000, Ike Agent 1000000 | 2: Ike Agent 2000000, Ike Agent 1000000 | 1: Dayo Bello 400000 | '
  || '1: QA Field Suite 100000 | 1: Chidi Eze 500000 | 1: Chidi Eze 500000 | 0: ',
  concat_ws(' | ', pg_temp.tx_listed('13a m1', 'm1', null), pg_temp.tx_listed('13a a1', 'a1', null),
            pg_temp.tx_listed('13a f3', 'f3', null), pg_temp.tx_listed('13a qm', 'qm', null),
            pg_temp.tx_listed('13a m2', 'm2', null), pg_temp.tx_listed('13a a2', 'a2', null), pg_temp.tx_listed('13a m3', 'm3', null)));
select pg_temp.expect('13a each item is TransactionRow, exactly eleven keys: never the notes, the recorder or the preview hash; the values as recorded, M1 the viewer',
  'amountKobo description id leadId leadName memberId moved reference serviceId serviceName transactionDate | true',
  (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('13a m1')->'items'->0) key)
  || ' | ' || (select bool_and(item = partner.transaction_json((item->>'id')::uuid, false, :'m1'))::text
                 from jsonb_array_elements(pg_temp.v('13a m1')->'items') item));
-- A partner's TransactionRows as member, amount and the lead's name, or "moved" with the lead id and name it shows.
create function pg_temp.tx_leads(label text, who text) returns text language plpgsql as $$
declare
  answer text := pg_temp.call(label, who, 'select partner.transactions_list(null, 1, 50)');
begin
  if answer <> 'ok' then
    return answer;
  end if;
  return (pg_temp.v(label)->>'total') || ': ' || coalesce((
    select string_agg(concat_ws(' ', (select full_name from partner.members where id = (item->>'memberId')::uuid),
                                item->>'amountKobo',
                                case when item->'moved' = 'true'::jsonb
                                     then 'moved ' || coalesce(item->>'leadId', 'null') || ' ' || coalesce(item->>'leadName', 'null')
                                     when item->'moved' = 'false'::jsonb then item->>'leadName'
                                     else 'no moved key' end), ', ' order by position)
      from jsonb_array_elements(pg_temp.v(label)->'items') with ordinality listed(item, position)), '');
end
$$;
select (pg_temp.v('sale a1')->'commissions'->1->>'id')::uuid as a1_override \gset
savepoint moved;
select pg_temp.expect('13a before any move: M1 reads each lead''s name on its rows, none moved',
  '3: Ike Agent 2000000 Ikeja Suite Clinic, Ada Okafor 1000000 Surulere Suite Hospital, Ike Agent 1000000 Ikeja Suite Clinic',
  pg_temp.tx_leads('13a m1 names', 'm1'));
select pg_temp.expect('13a A1 moved to M2 today: M1 still lists A1''s transactions (it earned their override) as moved, with no lead id or name, the sale of 300 days ago too (the parent on the day of reading counts, not on the transaction day); its own lead keeps its name; the total is unchanged',
  'ok | 3: Ike Agent 2000000 moved null null, Ada Okafor 1000000 Surulere Suite Hospital, Ike Agent 1000000 moved null null',
  pg_temp.update_member('13a move', 'super', :'a1', jsonb_build_object('parentMemberId', :'m2'))
  || ' | ' || pg_temp.tx_leads('13a m1 after', 'm1'));
select pg_temp.expect('13a a moved row keeps the rest of TransactionRow (the id, day, service, member and amount) but not its description or reference, which an admin types; the admin''s row keeps them',
  'amountKobo description id leadId leadName memberId moved reference serviceId serviceName transactionDate | true | '
  || 'null null Hospital EMR ' || pg_temp.today(-1) || ' 2000000 | Clinic subscription INV-001',
  (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('13a m1 after')->'items'->0) key)
  || ' | ' || ((pg_temp.v('13a m1 after')->'items'->0) - 'leadId' - 'leadName' - 'moved' - 'description' - 'reference'
               = partner.transaction_json(:'sale_a1', false) - 'leadId' - 'leadName' - 'moved' - 'description' - 'reference')::text
  || ' | ' || concat_ws(' ', coalesce(pg_temp.v('13a m1 after')->'items'->0->>'description', 'null'),
                        coalesce(pg_temp.v('13a m1 after')->'items'->0->>'reference', 'null'),
                        pg_temp.v('13a m1 after')->'items'->0->>'serviceName',
                        pg_temp.v('13a m1 after')->'items'->0->>'transactionDate', pg_temp.v('13a m1 after')->'items'->0->>'amountKobo')
  || ' | ' || concat_ws(' ', partner.transaction_json(:'sale_a1', true)->>'description',
                        partner.transaction_json(:'sale_a1', true)->>'reference'));
select pg_temp.expect('13a after the move M2 and A1 read the lead''s name (their own network), so does the admin; M1''s lead_get of it is 404 as before',
  '3: Ike Agent 2000000 Ikeja Suite Clinic, Chidi Eze 500000 Lekki Suite Clinic, Ike Agent 1000000 Ikeja Suite Clinic | '
  || '2: Ike Agent 2000000 Ikeja Suite Clinic, Ike Agent 1000000 Ikeja Suite Clinic | '
  || 'ok id Ikeja Suite Clinic false, id Ikeja Suite Clinic false | HP404 LEAD_NOT_FOUND',
  pg_temp.tx_leads('13a m2 after', 'm2') || ' | ' || pg_temp.tx_leads('13a a1 after', 'a1')
  || ' | ' || pg_temp.call('13a admin after', 'pfinance',
                format('select partner.admin_transactions_list(%L::jsonb, 1, 50)', jsonb_build_object('leadId', :'lead_a1')))
  || ' ' || (select string_agg(pg_temp.lead_view(item), ', ' order by position)
               from jsonb_array_elements(pg_temp.v('13a admin after')->'items') with ordinality listed(item, position))
  || ' | ' || pg_temp.call('13a m1 lead', 'm1', format('select partner.lead_get(%L)', :'lead_a1')));
select pg_temp.expect('13a the helpers after the move: with no viewer (the admin functions, lead_commissions) the name and moved false; with M1 as viewer moved, no lead id or name; with M2 or A1 the name',
  'id Ikeja Suite Clinic false | id Ikeja Suite Clinic false | null null true | id Ikeja Suite Clinic false | id Ikeja Suite Clinic false || '
  || 'id Ikeja Suite Clinic false | id Ikeja Suite Clinic false | null null true | id Ikeja Suite Clinic false | id Ikeja Suite Clinic false',
  concat_ws(' | ', pg_temp.lead_view(partner.transaction_json(:'sale_a1', false)),
            pg_temp.lead_view(partner.transaction_json(:'sale_a1', true)),
            pg_temp.lead_view(partner.transaction_json(:'sale_a1', false, :'m1')),
            pg_temp.lead_view(partner.transaction_json(:'sale_a1', false, :'m2')),
            pg_temp.lead_view(partner.transaction_json(:'sale_a1', false, :'a1')))
  || ' || ' || concat_ws(' | ', pg_temp.lead_view(partner.earning_json(:'a1_override', false)),
            pg_temp.lead_view(partner.earning_json(:'a1_override', true)),
            pg_temp.lead_view(partner.earning_json(:'a1_override', false, :'m1')),
            pg_temp.lead_view(partner.earning_json(:'a1_override', false, :'m2')),
            pg_temp.lead_view(partner.earning_json(:'a1_override', false, :'a1'))));
select pg_temp.expect('13a A1 moved back to M1 the same day: M1 reads the name again',
  'ok | 3: Ike Agent 2000000 Ikeja Suite Clinic, Ada Okafor 1000000 Surulere Suite Hospital, Ike Agent 1000000 Ikeja Suite Clinic',
  pg_temp.update_member('13a back', 'super', :'a1', jsonb_build_object('parentMemberId', :'m1'))
  || ' | ' || pg_temp.tx_leads('13a m1 back', 'm1'));
-- (Each read comes in a statement after the moves: the row helpers are STABLE and read the statement's snapshot.)
select pg_temp.update_member('13a twice m2', 'super', :'a1', jsonb_build_object('parentMemberId', :'m2')) || ' '
       || pg_temp.update_member('13a twice m3', 'super', :'a1', jsonb_build_object('parentMemberId', :'m3')) as twice_moved \gset
select pg_temp.expect('13a moved twice the same day, A1 to M2 and then to M3: the latest move counts, so M1 and M2 read M1''s override as moved, M3 the name, and A1 its sale''s name',
  'ok ok | null null true | null null true | id Ikeja Suite Clinic false | id Ikeja Suite Clinic false',
  :'twice_moved' || ' | ' || concat_ws(' | ', pg_temp.lead_view(partner.earning_json(:'a1_override', false, :'m1')),
                                       pg_temp.lead_view(partner.earning_json(:'a1_override', false, :'m2')),
                                       pg_temp.lead_view(partner.earning_json(:'a1_override', false, :'m3')),
                                       pg_temp.lead_view(partner.transaction_json(:'sale_a1', false, :'a1'))));
select pg_temp.update_member('13a twice back', 'super', :'a1', jsonb_build_object('parentMemberId', :'m1')) as twice_back \gset
select pg_temp.expect('13a then moved back to M1 the same day: M1 the name, M2 and M3 moved',
  'ok | id Ikeja Suite Clinic false | null null true | null null true',
  :'twice_back' || ' | ' || concat_ws(' | ', pg_temp.lead_view(partner.earning_json(:'a1_override', false, :'m1')),
                                      pg_temp.lead_view(partner.earning_json(:'a1_override', false, :'m2')),
                                      pg_temp.lead_view(partner.earning_json(:'a1_override', false, :'m3'))));
select pg_temp.expect('13a A1 made independent: moved for M1 again; A1 reads its own lead''s name',
  'ok | 3: Ike Agent 2000000 moved null null, Ada Okafor 1000000 Surulere Suite Hospital, Ike Agent 1000000 moved null null | '
  || '2: Ike Agent 2000000 Ikeja Suite Clinic, Ike Agent 1000000 Ikeja Suite Clinic',
  pg_temp.update_member('13a independent', 'super', :'a1', '{"parentMemberId": null}')
  || ' | ' || pg_temp.tx_leads('13a m1 independent', 'm1') || ' | ' || pg_temp.tx_leads('13a a1 independent', 'a1'));
rollback to savepoint moved;
select pg_temp.expect('13a the filters from and to on the transaction day (inclusive), paging; another key, a bad day, page 0 or page size 0: 400',
  '2: Ike Agent 2000000, Ada Okafor 1000000 | 2: Ada Okafor 1000000, Ike Agent 1000000 | 3: Ada Okafor 1000000 | '
  || 'HP400 VALIDATION_FAILED {"field": "status"} | HP400 VALIDATION_FAILED {"field": "from"} | '
  || 'HP400 VALIDATION_FAILED {"field": "filters"} | HP400 VALIDATION_FAILED {"field": "page"} | HP400 VALIDATION_FAILED {"field": "pageSize"}',
  concat_ws(' | ', pg_temp.tx_listed('13a from', 'm1', jsonb_build_object('from', pg_temp.today(-2))),
            pg_temp.tx_listed('13a to', 'm1', jsonb_build_object('to', pg_temp.today(-2))),
            pg_temp.tx_listed('13a page', 'm1', null, 2, 1),
            pg_temp.tx_listed('13a 1', 'm1', '{"status": "paid"}'), pg_temp.tx_listed('13a 2', 'm1', '{"from": "yesterday"}'),
            pg_temp.tx_listed('13a 3', 'm1', '"from"'), pg_temp.tx_listed('13a 4', 'm1', null, 0, 20),
            pg_temp.tx_listed('13a 5', 'm1', null, 1, 0)));
savepoint refused;
update auth.accounts set status = 'disabled' where id = pg_temp.id(206);
select pg_temp.expect('13b refusals: X (inactive), A4 (its master inactive), a platform admin with no member, a disabled account: 403',
  'HP403 PARTNER_NOT_ALLOWED',
  (select string_agg(distinct pg_temp.tx_listed('13b', who, null), ' / ') from unnest(array['x', 'a4', 'super', 'f3']) who));
rollback to savepoint refused;
select pg_temp.expect('13b the gate closed (a version 2.0 that needs re-acceptance, active): 428',
  'ok ok | HP428 PARTNER_AGREEMENT_REQUIRED {"reason": "NOT_ACCEPTED"}',
  pg_temp.go('13b publish', pg_temp.s('super'), format('select partner.admin_agreement_publish(''2.0'', ''Suite terms two'', %L, '
    || '''The second suite text.'', true, %L, %L)', pg_temp.today(), pg_temp.k('13b publish'), pg_temp.h('13b publish'))) || ' '
  || pg_temp.go('13b activate', pg_temp.s('super'), format('select partner.admin_agreement_activate(''2.0'', %L, %L)',
    pg_temp.k('13b activate'), pg_temp.h('13b activate')))
  || ' | ' || pg_temp.tx_listed('13b gate', 'm1', null));
rollback to savepoint refused;
select pg_temp.expect('13c out of scope answers 404, with commissions now on the leads: M2 reading A1''s lead, A1 M1''s, F3 A1''s, M1 QA1''s',
  'HP404 LEAD_NOT_FOUND',
  (select string_agg(distinct answer, ' / ')
     from (values (pg_temp.call('13c', 'm2', format('select partner.lead_get(%L)', :'lead_a1'))),
                  (pg_temp.call('13c', 'a1', format('select partner.lead_get(%L)', :'lead_m1'))),
                  (pg_temp.call('13c', 'f3', format('select partner.lead_get(%L)', :'lead_a1'))),
                  (pg_temp.call('13c', 'm1', format('select partner.lead_get(%L)', :'lead_qa1')))) answers(answer)));
create function pg_temp.earning_line(answer jsonb) returns text language sql as $$
  select coalesce(string_agg(concat_ws(' ', item->>'earningKind', item->>'originalKobo'), ', ' order by position), 'none')
    from jsonb_array_elements(answer) with ordinality listed(item, position)
$$;
select pg_temp.expect('13d a lead''s commissions: A1 reads its direct rows only, M1 its override rows only (never A1''s direct row), the admin every row; newest transaction first',
  'ok direct 200000, direct 100000 | ok override 50000, override 25000 | ok override 50000, direct 200000, override 25000, direct 100000',
  concat_ws(' | ',
    pg_temp.call('13d a1', 'a1', format('select partner.lead_get(%L)', :'lead_a1')) || ' ' || pg_temp.earning_line(pg_temp.v('13d a1')->'commissions'),
    pg_temp.call('13d m1', 'm1', format('select partner.lead_get(%L)', :'lead_a1')) || ' ' || pg_temp.earning_line(pg_temp.v('13d m1')->'commissions'),
    pg_temp.call('13d admin', 'padmin', format('select partner.admin_lead_get(%L)', :'lead_a1')) || ' '
      || pg_temp.earning_line(pg_temp.v('13d admin')->'commissions')));
select pg_temp.expect('13d a lead''s commissions in view carry its id and name and moved false (lead_commissions passes no viewer), for the agent, the master and the admin',
  'id Ikeja Suite Clinic false',
  (select string_agg(distinct pg_temp.lead_view(item), ' / ')
     from (select jsonb_array_elements(pg_temp.v('13d a1')->'commissions') union all
           select jsonb_array_elements(pg_temp.v('13d m1')->'commissions') union all
           select jsonb_array_elements(pg_temp.v('13d admin')->'commissions')) listed(item)));
select pg_temp.expect('13d a lead''s activity holds transaction.recorded (team, by details.leadId), for the master and the agent; the admin''s too',
  '2 2 2',
  concat_ws(' ', (select count(*) from jsonb_array_elements(pg_temp.v('13d m1')->'activity') item where item->>'action' = 'transaction.recorded'),
            (select count(*) from jsonb_array_elements(pg_temp.v('13d a1')->'activity') item where item->>'action' = 'transaction.recorded'),
            (select count(*) from jsonb_array_elements(pg_temp.v('13d admin')->'activity') item where item->>'action' = 'transaction.recorded')));
create function pg_temp.activity_line(label text) returns text language sql volatile as $$
  select coalesce(string_agg(concat_ws(' ', item->'details'->>'earningKind', item->'details'->>'commissionAmountKobo'), ', '
                             order by (item->'details'->>'commissionAmountKobo')::bigint desc), 'none')
           || ' | ' || (select count(*) from jsonb_array_elements(pg_temp.v(label)->'items') item
                         where item->>'action' = 'transaction.recorded')
    from jsonb_array_elements(pg_temp.v(label)->'items') item
   where item->>'action' = 'commission.created'
$$;
select pg_temp.expect('13d activity_list: commission.created to its beneficiary only (finance), transaction.recorded to the team of the lead''s member',
  'ok direct 200000, direct 100000 | 2 || ok direct 70000, override 50000, override 25000 | 3 || ok none | 0',
  concat_ws(' || ',
    pg_temp.call('13d activity a1', 'a1', 'select partner.activity_list(1, 200)') || ' ' || pg_temp.activity_line('13d activity a1'),
    pg_temp.call('13d activity m1', 'm1', 'select partner.activity_list(1, 200)') || ' ' || pg_temp.activity_line('13d activity m1'),
    pg_temp.call('13d activity m3', 'm3', 'select partner.activity_list(1, 200)') || ' ' || pg_temp.activity_line('13d activity m3')));

-- 14. The stand-in and the replaced functions.
select (pg_temp.v('sale a1')->'commissions'->0->>'id')::uuid as a1_direct, (pg_temp.v('sale f3')->'commissions'->0->>'id')::uuid as f3_direct \gset
select pg_temp.expect('14a adjustments of -20,000 and +5,000 kobo on A1''s direct commission (owner rows, as E5''s admin_adjust writes them)',
  'ok ok', pg_temp.adjust(:'a1_direct', -20000) || ' ' || pg_temp.adjust(:'a1_direct', 5000));
select pg_temp.expect('14a commission_balance: earned the original plus its adjustments, allocated 0 (no payment table), outstanding earned, unpaid; an unknown id no row',
  '185000 0 185000 unpaid | 0',
  (select concat_ws(' ', earned_kobo, allocated_kobo, outstanding_kobo, payment_status) from partner.commission_balance(:'a1_direct'))
  || ' | ' || (select count(*) from partner.commission_balance(pg_temp.id(999))));
select pg_temp.expect('14a EarningRow shows them: original 200,000, adjustments -15,000, earned 185,000, allocated 0, outstanding 185,000, unpaid',
  '200000 -15000 185000 0 185000 unpaid',
  (select concat_ws(' ', earning->>'originalKobo', earning->>'adjustmentsKobo', earning->>'earnedKobo', earning->>'allocatedKobo',
                    earning->>'outstandingKobo', earning->>'paymentStatus')
     from (select partner.earning_json(:'a1_direct', false) as earning) earning_row));
savepoint zero;
select pg_temp.expect('14a a commission whose earned is 0 reads paid (allocated 0 >= earned 0, contract 5.6)', 'ok | 0 0 0 paid',
  pg_temp.adjust(:'f3_direct', -20000) || ' | '
  || pg_temp.q(format('select concat_ws('' '', earned_kobo, allocated_kobo, outstanding_kobo, payment_status) from partner.commission_balance(%L)',
                      :'f3_direct')));
rollback to savepoint zero;
select pg_temp.expect('14b member_totals: earned the sum of the member''s commissions and their adjustments, paid 0, outstanding equal to earned; facilities and onboarded as E3 counts them',
  '285000 0 285000 2 0 | 145000 0 145000 1 0 | true',
  (select concat_ws(' ', earned_kobo, paid_kobo, outstanding_kobo, facilities, onboarded) from partner.member_totals(:'a1'))
  || ' | ' || (select concat_ws(' ', earned_kobo, paid_kobo, outstanding_kobo, facilities, onboarded) from partner.member_totals(:'m1'))
  || ' | ' || (select bool_and(totals.earned_kobo = coalesce((select sum(commission_row.commission_amount_kobo) from partner.commissions commission_row
                                                              where commission_row.member_id = member_row.id), 0)
                                                    + coalesce((select sum(adjustment_row.amount_kobo) from partner.commission_adjustments adjustment_row
                                                                  join partner.commissions commission_row on commission_row.id = adjustment_row.commission_id
                                                                 where commission_row.member_id = member_row.id), 0)
                               and totals.paid_kobo = 0 and totals.outstanding_kobo = totals.earned_kobo
                               and totals.facilities = (select count(*) from partner.leads where member_id = member_row.id))::text
                 from partner.members member_row cross join lateral partner.member_totals(member_row.id) totals));
select pg_temp.expect('14b E2''s member answers show them: members_list''s earnedKobo, member_get''s finance (own only), team_performance''s totalPaidKobo (own only), admin_member_get''s finance',
  'ok 145000 285000 | ok {"paidKobo": 0, "earnedKobo": 145000, "outstandingKobo": 145000} | ok null 285000 | ok 0 null | ok {"paidKobo": 0, "earnedKobo": 285000, "outstandingKobo": 285000}',
  concat_ws(' | ',
    pg_temp.call('14b list', 'm1', 'select partner.members_list(null, 1, 20)') || ' '
      || (select item->>'earnedKobo' from jsonb_array_elements(pg_temp.v('14b list')->'items') item where item->>'id' = :'m1') || ' '
      || (select item->>'earnedKobo' from jsonb_array_elements(pg_temp.v('14b list')->'items') item where item->>'id' = :'a1'),
    pg_temp.call('14b own', 'm1', format('select partner.member_get(%L)', :'m1')) || ' ' || (pg_temp.v('14b own')->'finance')::text,
    pg_temp.call('14b agent', 'm1', format('select partner.member_get(%L)', :'a1')) || ' ' || (pg_temp.v('14b agent')->'finance')::text
      || ' ' || (pg_temp.v('14b agent')->>'earnedKobo'),
    pg_temp.call('14b team', 'm1', 'select partner.team_performance()') || ' '
      || (select item->>'totalPaidKobo' from jsonb_array_elements(pg_temp.v('14b team')->'items') item where item->>'memberId' = :'m1') || ' '
      || coalesce((select item->>'totalPaidKobo' from jsonb_array_elements(pg_temp.v('14b team')->'items') item where item->>'memberId' = :'a1'), 'null'),
    pg_temp.call('14b admin', 'pfinance', format('select partner.admin_member_get(%L)', :'a1')) || ' ' || (pg_temp.v('14b admin')->'finance')::text));
select pg_temp.expect('14c lead_commissions: EarningRow (exactly its seventeen keys) of each commission on the lead, newest transaction first, one member''s when named',
  'adjustmentsKobo allocatedKobo commissionId createdAt earnedKobo earningKind leadId leadName moved originalKobo outstandingKobo paymentStatus rate serviceId serviceName transactionDate transactionId | commissionType commissionValue | 4 true | 2 true | 0',
  (select string_agg(key, ' ' order by key) from jsonb_object_keys(partner.lead_commissions(:'lead_a1', null)->0) key)
  || ' | ' || (select string_agg(key, ' ' order by key) from jsonb_object_keys(partner.lead_commissions(:'lead_a1', null)->0->'rate') key)
  || ' | ' || jsonb_array_length(partner.lead_commissions(:'lead_a1', null)) || ' '
  || (select bool_and(item = partner.earning_json((item->>'commissionId')::uuid, false))::text
        from jsonb_array_elements(partner.lead_commissions(:'lead_a1', null)) item)
  || ' | ' || jsonb_array_length(partner.lead_commissions(:'lead_a1', :'m1')) || ' '
  || (select bool_and(item->>'earningKind' = 'override')::text from jsonb_array_elements(partner.lead_commissions(:'lead_a1', :'m1')) item)
  || ' | ' || jsonb_array_length(partner.lead_commissions(:'lead_a1', :'a2')));
create function pg_temp.commissions_listed(label text, who text, filters jsonb, page integer default 1, size integer default 50)
returns text language plpgsql as $$
declare
  answer text := pg_temp.call(label, who, format('select partner.admin_commissions_list(%L::jsonb, %s, %s)', filters, page, size));
begin
  if answer <> 'ok' then
    return answer;
  end if;
  return (pg_temp.v(label)->>'total') || ': ' || coalesce((
    select string_agg(concat_ws(' ', item->>'memberName', item->>'earningKind', item->>'earnedKobo'), ', ' order by position)
      from jsonb_array_elements(pg_temp.v(label)->'items') with ordinality listed(item, position)), '');
end
$$;
select pg_temp.expect('14d admin_commissions_list: QA beneficiaries left out unless includeQa; memberId (the beneficiary); paymentStatus; from and to on the transaction day; EarningRow with memberId and memberName',
  '10 | 12 | 2: Ike Agent direct 185000, Ike Agent direct 100000 | 10 | 0:  | 3: Ada Okafor override 50000, Ike Agent direct 185000, Ada Okafor direct 70000 | 2: Ada Okafor override 25000, Ike Agent direct 100000 | true',
  concat_ws(' | ', split_part(pg_temp.commissions_listed('14d all', 'pfinance', null), ':', 1),
            split_part(pg_temp.commissions_listed('14d qa', 'pfinance', '{"includeQa": true}'), ':', 1),
            pg_temp.commissions_listed('14d member', 'pfinance', jsonb_build_object('memberId', :'a1')),
            split_part(pg_temp.commissions_listed('14d unpaid', 'pfinance', '{"paymentStatus": "unpaid"}'), ':', 1),
            pg_temp.commissions_listed('14d paid', 'pfinance', '{"paymentStatus": "paid"}'),
            pg_temp.commissions_listed('14d from', 'padmin', jsonb_build_object('from', pg_temp.today(-2))),
            pg_temp.commissions_listed('14d to', 'padmin', jsonb_build_object('to', pg_temp.today(-300))),
            (select bool_and(item = partner.earning_json((item->>'commissionId')::uuid, true))::text
               from jsonb_array_elements(pg_temp.v('14d all')->'items') item)));
select pg_temp.expect('14d the paid status through commission_balance (an adjustment to 0 reads paid); the 400s; the review admin 403',
  '1: Dayo Bello direct 0 | HP400 VALIDATION_FAILED {"field": "earningKind"} | HP400 VALIDATION_FAILED {"field": "paymentStatus"} | '
  || 'HP400 VALIDATION_FAILED {"field": "memberId"} | HP400 VALIDATION_FAILED {"field": "to"} | HP400 VALIDATION_FAILED {"field": "includeQa"} | '
  || 'HP400 VALIDATION_FAILED {"field": "page"} | HP403 PERMISSION_DENIED',
  concat_ws(' | ',
    (select pg_temp.commissions_listed('14d paid zero', 'pfinance', '{"paymentStatus": "paid"}')
       from (select pg_temp.adjust(:'f3_direct', -20000)) adjusted),
    pg_temp.commissions_listed('14d 1', 'pfinance', '{"earningKind": "direct"}'),
    pg_temp.commissions_listed('14d 2', 'pfinance', '{"paymentStatus": "refunded"}'),
    pg_temp.commissions_listed('14d 3', 'pfinance', '{"memberId": 12}'),
    pg_temp.commissions_listed('14d 4', 'pfinance', '{"to": "2026-13-01"}'),
    pg_temp.commissions_listed('14d 5', 'pfinance', '{"includeQa": 1}'),
    pg_temp.commissions_listed('14d 6', 'pfinance', null, 0, 20),
    pg_temp.commissions_listed('14d 7', 'review', null)));
create function pg_temp.transactions_listed(label text, who text, filters jsonb, page integer default 1,
  size integer default 50) returns text language plpgsql as $$
declare
  answer text := pg_temp.call(label, who, format('select partner.admin_transactions_list(%L::jsonb, %s, %s)', filters, page, size));
begin
  if answer <> 'ok' then
    return answer;
  end if;
  return (pg_temp.v(label)->>'total') || ': ' || coalesce((
    select string_agg(concat_ws(' ', (select full_name from partner.members where id = (item->>'memberId')::uuid),
                                item->>'amountKobo'), ', ' order by position)
      from jsonb_array_elements(pg_temp.v(label)->'items') with ordinality listed(item, position)), '');
end
$$;
select pg_temp.expect('14f admin_transactions_list: every transaction but those of QA members unless includeQa, newest first; memberId (the transaction''s member), leadId, serviceId, from and to, q on the description or the reference (any case)',
  '6: Ike Agent 2000000, Ada Okafor 1000000, Chidi Eze 500000, Dayo Bello 400000, Gozie Imported 300000, Ike Agent 1000000 | 7 | '
  || '2: Ike Agent 2000000, Ike Agent 1000000 | 1: Chidi Eze 500000 | 6 | 0:  | 2: Ike Agent 2000000, Ada Okafor 1000000 | '
  || '1: Ike Agent 1000000 | 2: Ike Agent 2000000, Ike Agent 1000000 | 1: Ike Agent 2000000 | 6: Chidi Eze 500000, Dayo Bello 400000',
  concat_ws(' | ', pg_temp.transactions_listed('14f all', 'pfinance', null),
            split_part(pg_temp.transactions_listed('14f qa', 'pfinance', '{"includeQa": true}'), ':', 1),
            pg_temp.transactions_listed('14f member', 'pfinance', jsonb_build_object('memberId', :'a1')),
            pg_temp.transactions_listed('14f lead', 'pfinance', jsonb_build_object('leadId', :'lead_a2')),
            split_part(pg_temp.transactions_listed('14f service', 'pfinance', jsonb_build_object('serviceId', :'emr')), ':', 1),
            pg_temp.transactions_listed('14f service none', 'pfinance', jsonb_build_object('serviceId', :'lab')),
            pg_temp.transactions_listed('14f from', 'padmin', jsonb_build_object('from', pg_temp.today(-2))),
            pg_temp.transactions_listed('14f to', 'padmin', jsonb_build_object('to', pg_temp.today(-300))),
            pg_temp.transactions_listed('14f q reference', 'padmin', '{"q": " inv-00 "}'),
            pg_temp.transactions_listed('14f q description', 'padmin', '{"q": "CLINIC SUB"}'),
            pg_temp.transactions_listed('14f page', 'padmin', null, 2, 2)));
select pg_temp.expect('14f each item is AdminTransactionRow (TransactionRow and its notes, source, recorder, preview hash, creation and commissions, direct first)',
  'amountKobo commissions createdAt description id leadId leadName memberId moved notes previewSha256 recordedByAccountId reference serviceId serviceName source transactionDate | true | Paid by transfer manual true | direct Ike Agent 200000, override Ada Okafor 50000',
  (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('14f all')->'items'->0) key)
  || ' | ' || (select bool_and(item = partner.transaction_json((item->>'id')::uuid, true))::text
                 from jsonb_array_elements(pg_temp.v('14f all')->'items') item)
  || ' | ' || concat_ws(' ', pg_temp.v('14f all')->'items'->0->>'notes', pg_temp.v('14f all')->'items'->0->>'source',
                        (pg_temp.v('14f all')->'items'->0->>'recordedByAccountId' = pg_temp.id(3)::text)::text)
  || ' | ' || pg_temp.commission_line(pg_temp.v('14f all')->'items'->0));
select pg_temp.expect('14f the 400s: an unknown key, a bad member, lead or service id, a bad day, includeQa not a boolean, a q of 201 characters, page 0; the review admin 403',
  'HP400 VALIDATION_FAILED {"field": "status"} | HP400 VALIDATION_FAILED {"field": "memberId"} | '
  || 'HP400 VALIDATION_FAILED {"field": "leadId"} | HP400 VALIDATION_FAILED {"field": "serviceId"} | '
  || 'HP400 VALIDATION_FAILED {"field": "from"} | HP400 VALIDATION_FAILED {"field": "includeQa"} | '
  || 'HP400 VALIDATION_FAILED {"field": "q"} | HP400 VALIDATION_FAILED {"field": "page"} | HP403 PERMISSION_DENIED',
  concat_ws(' | ', pg_temp.transactions_listed('14f 1', 'pfinance', '{"status": "paid"}'),
            pg_temp.transactions_listed('14f 2', 'pfinance', '{"memberId": "a1"}'),
            pg_temp.transactions_listed('14f 3', 'pfinance', '{"leadId": 1}'),
            pg_temp.transactions_listed('14f 4', 'pfinance', '{"serviceId": "emr"}'),
            pg_temp.transactions_listed('14f 5', 'pfinance', '{"from": "2026-12-32"}'),
            pg_temp.transactions_listed('14f 6', 'pfinance', '{"includeQa": "no"}'),
            pg_temp.transactions_listed('14f 7', 'pfinance', jsonb_build_object('q', repeat('q', 201))),
            pg_temp.transactions_listed('14f 8', 'pfinance', null, 0, 20),
            pg_temp.transactions_listed('14f 9', 'review', null)));
select pg_temp.expect('14f q is a plain substring, not a pattern: a % or an _ finds no transaction (none holds either)', '0:  | 0: ',
  pg_temp.transactions_listed('14f q percent', 'padmin', '{"q": "%"}') || ' | '
  || pg_temp.transactions_listed('14f q underscore', 'padmin', '{"q": "_"}'));
select pg_temp.expect('14e admin_member_create with an initialRule: the envelope as E2 answers it',
  'ok | body notify | id invitationId invitationSent replayed | false',
  pg_temp.create_member('14e kemi', 'padmin', jsonb_build_object('fullName', 'Kemi Initial', 'email', 'e4-kemi@example.test',
    'memberType', 'field', 'parentMemberId', :'m2', 'initialRule', jsonb_build_object('serviceId', :'lab', 'directPercentBasisPoints', 1200)), 151)
  || ' | ' || (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('14e kemi')) key)
  || ' | ' || (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('14e kemi')->'body') key)
  || ' | ' || (pg_temp.v('14e kemi')->'body'->>'replayed'));
select (pg_temp.v('14e kemi')->'body'->>'id')::uuid as kemi,
       (select id from partner.commission_rules where member_id = (pg_temp.v('14e kemi')->'body'->>'id')::uuid) as kemi_rule \gset
select pg_temp.expect('14e the rule: direct, percentage, the value, LAB, effective the member''s joined day (Lagos today), active, by the admin, version 1; its revision 1 by the admin',
  'direct percentage 1200 Laboratory Management ' || pg_temp.today() || ' true active true 1 | 1 null '
  || jsonb_build_object('commissionType', 'percentage', 'commissionValue', 1200, 'ruleScope', 'direct',
                        'effectiveFrom', pg_temp.today(), 'status', 'active')::text || ' true',
  (select concat_ws(' ', rule_row.rule_scope, rule_row.commission_type, rule_row.commission_value, service_row.name,
                    to_char(rule_row.effective_from, 'YYYY-MM-DD'), (rule_row.effective_from = member_row.joined_on)::text, rule_row.status,
                    (rule_row.created_by_account_id = pg_temp.id(2))::text, rule_row.row_version)
     from partner.commission_rules rule_row join partner.services service_row on service_row.id = rule_row.service_id
     join partner.members member_row on member_row.id = rule_row.member_id
    where rule_row.id = :'kemi_rule')
  || ' | ' || (select concat_ws(' ', revision, coalesce(before::text, 'null'), after::text, (changed_by_account_id = pg_temp.id(2))::text)
                 from partner.commission_rule_revisions where rule_id = :'kemi_rule'));
select pg_temp.expect('14e its events: member.created (team) and rule.saved (finance, no scope member); its one audit row names the rule',
  'member.created team | rule.saved finance - ' || jsonb_build_object('created', true, 'revision', 1, 'ruleScope', 'direct', 'status', 'active')::text
  || ' | ' || :'kemi_rule',
  (select action || ' ' || scope_kind from partner.events where entity_type = 'member' and entity_id = :'kemi')
  || ' | ' || (select concat_ws(' ', action, scope_kind, coalesce(scope_member_id::text, '-'), details::text) from partner.events
                where entity_type = 'rule' and entity_id = :'kemi_rule')
  || ' | ' || (select details->>'ruleId' from audit.events where correlation_id = pg_temp.corr('14e kemi')));
select pg_temp.rows() as rows_14e \gset
select pg_temp.expect('14e initialRule refused, nothing written: not an object, a key missing, an unknown key, a bad service id, a value above 10000, a fraction, a string, a negative value; an unknown service 404',
  concat_ws(' | ', 'HP400 VALIDATION_FAILED {"field": "initialRule"}', 'HP400 VALIDATION_FAILED {"field": "initialRule"}',
    'HP400 VALIDATION_FAILED {"field": "initialRule"}', 'HP400 VALIDATION_FAILED {"field": "initialRule.serviceId"}',
    'HP400 VALIDATION_FAILED {"field": "initialRule.directPercentBasisPoints"}', 'HP400 VALIDATION_FAILED {"field": "initialRule.directPercentBasisPoints"}',
    'HP400 VALIDATION_FAILED {"field": "initialRule.directPercentBasisPoints"}', 'HP400 VALIDATION_FAILED {"field": "initialRule.directPercentBasisPoints"}',
    'HP404 SERVICE_NOT_FOUND', :'rows_14e'),
  (select concat_ws(' | ',
     pg_temp.create_member('14e 1', 'padmin', base || jsonb_build_object('initialRule', jsonb_build_array(:'lab')), 152),
     pg_temp.create_member('14e 2', 'padmin', base || jsonb_build_object('initialRule', jsonb_build_object('serviceId', :'lab')), 153),
     pg_temp.create_member('14e 3', 'padmin', base || jsonb_build_object('initialRule', jsonb_build_object('serviceId', :'lab',
       'directPercentBasisPoints', 100, 'effectiveFrom', pg_temp.today())), 154),
     pg_temp.create_member('14e 4', 'padmin', base || jsonb_build_object('initialRule', jsonb_build_object('serviceId', 'lab',
       'directPercentBasisPoints', 100)), 155),
     pg_temp.create_member('14e 5', 'padmin', base || jsonb_build_object('initialRule', jsonb_build_object('serviceId', :'lab',
       'directPercentBasisPoints', 10001)), 156),
     pg_temp.create_member('14e 6', 'padmin', base || jsonb_build_object('initialRule', jsonb_build_object('serviceId', :'lab',
       'directPercentBasisPoints', 12.5)), 157),
     pg_temp.create_member('14e 7', 'padmin', base || jsonb_build_object('initialRule', jsonb_build_object('serviceId', :'lab',
       'directPercentBasisPoints', '100')), 158),
     pg_temp.create_member('14e 8', 'padmin', base || jsonb_build_object('initialRule', jsonb_build_object('serviceId', :'lab',
       'directPercentBasisPoints', -1)), 159),
     pg_temp.create_member('14e 9', 'padmin', base || jsonb_build_object('initialRule', jsonb_build_object('serviceId', pg_temp.id(999),
       'directPercentBasisPoints', 100)), 160),
     pg_temp.rows())
     from (select jsonb_build_object('fullName', 'Bisi Refused', 'email', 'e4-bisi@example.test', 'memberType', 'field',
                                     'parentMemberId', :'m2') as base) body));
select pg_temp.expect('14e without initialRule (or with JSON null) no rule, the audit row''s ruleId null; requested_qa_only with a member that is not QA still 503',
  'ok 0 null | ok 0 null true | HP503 PARTNER_UNAVAILABLE',
  pg_temp.create_member('14e plain', 'padmin', '{"fullName": "Sade Plain", "email": "e4-sade@example.test", "memberType": "master"}', 161)
  || ' ' || pg_temp.q(format('select count(*) from partner.commission_rules where member_id = %L', (pg_temp.v('14e plain')->'body'->>'id')))
  || ' ' || pg_temp.q(format('select coalesce(details->>''ruleId'', ''null'') from audit.events where correlation_id = %L', pg_temp.corr('14e plain')))
  || ' | ' || pg_temp.create_member('14e null', 'padmin', '{"fullName": "Tobi Null", "email": "e4-tobi@example.test", "memberType": "master", "initialRule": null}', 162)
  || ' ' || pg_temp.q(format('select count(*) from partner.commission_rules where member_id = %L', (pg_temp.v('14e null')->'body'->>'id')))
  || ' ' || pg_temp.q(format('select coalesce(details->>''ruleId'', ''null'') || '' '' || (details ? ''ruleId'')::text from audit.events where correlation_id = %L', pg_temp.corr('14e null')))
  || ' | ' || pg_temp.create_member('14e qa only', 'padmin', jsonb_build_object('fullName', 'Wale QA Only', 'email', 'e4-wale@example.test',
       'memberType', 'field', 'parentMemberId', :'m2', 'initialRule', jsonb_build_object('serviceId', :'lab', 'directPercentBasisPoints', 100)), 163, true));

select pg_temp.rows() as rows_14e_e2 \gset
select pg_temp.expect('14e E4''s admin_member_create keeps E2''s refusals and their order: a master with a parent (400); a parent that is not an active master on the member''s side (an inactive master, a QA master for a member that is not QA: 422, before an address in use); a QA member without a sealed address (422); an address in use (409); nothing written',
  'HP400 VALIDATION_FAILED {"field": "parentMemberId"} | HP422 PARENT_NOT_ACTIVE_MASTER | HP422 PARENT_NOT_ACTIVE_MASTER | '
  || 'HP422 PARENT_NOT_ACTIVE_MASTER | HP422 QA_ADDRESS_REQUIRED | HP409 EMAIL_IN_USE | ' || :'rows_14e_e2',
  concat_ws(' | ',
    pg_temp.create_member('14e e2 master', 'padmin', jsonb_build_object('fullName', 'Master Parent', 'email', 'e4-mp@example.test',
      'memberType', 'master', 'parentMemberId', :'m2'), 190),
    pg_temp.create_member('14e e2 inactive', 'padmin', jsonb_build_object('fullName', 'Under Inactive', 'email', 'e4-ui@example.test',
      'memberType', 'field', 'parentMemberId', :'x'), 191),
    pg_temp.create_member('14e e2 qa parent', 'padmin', jsonb_build_object('fullName', 'Under QA', 'email', 'e4-uq@example.test',
      'memberType', 'field', 'parentMemberId', :'qm'), 192),
    pg_temp.create_member('14e e2 order', 'padmin', jsonb_build_object('fullName', 'Under Inactive', 'email', 'e4-a2@example.test',
      'memberType', 'field', 'parentMemberId', :'x'), 195),
    pg_temp.create_member('14e e2 qa address', 'super', '{"fullName": "QA Bad Address", "email": "e4-qa-bad@example.test", "memberType": "master", "isQa": true}', 193, true),
    pg_temp.create_member('14e e2 email', 'padmin', '{"fullName": "Dup Email", "email": " E4-M1@example.test ", "memberType": "master"}', 194),
    pg_temp.rows()));
-- 14g member_invite, E2's body with validate_rates added (10h): E2's own rules are still there.
savepoint invite_rules;
select pg_temp.rows() as rows_14g \gset
select pg_temp.expect('14g E4''s member_invite keeps E2''s rules: a field agent may not invite (403); a QA master may not invite an address that is not QA (422); an address in use is 409; nothing written',
  'HP403 PARTNER_NOT_ALLOWED | HP422 QA_ADDRESS_REQUIRED | HP409 EMAIL_IN_USE | ' || :'rows_14g',
  concat_ws(' | ', pg_temp.invite('14g field', 'a1', '{"fullName": "No One", "email": "e4-none@example.test"}', 175),
            pg_temp.invite('14g qa', 'qm', '{"fullName": "Not QA", "email": "e4-notqa@example.test"}', 176),
            pg_temp.invite('14g in use', 'm2', '{"fullName": "Taken", "email": "E4-A2@example.test"}', 177),
            pg_temp.rows()));
select pg_temp.expect('14g M2 invites an agent: E2''s envelope (the body and what to send), the agent a field member under M2, its first history row by M2''s account',
  'ok | body notify | id invitationId invitationSent replayed | false field true true',
  pg_temp.invite('14g ok', 'm2', '{"fullName": "Ola Invited", "email": "e4-ola@example.test"}', 178)
  || ' | ' || (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('14g ok')) key)
  || ' | ' || (select string_agg(key, ' ' order by key) from jsonb_object_keys(pg_temp.v('14g ok')->'body') key)
  || ' | ' || pg_temp.q(format('select concat_ws('' '', %L, member_row.member_type, (member_row.parent_member_id = %L)::text, '
       || '(select bool_and(history_row.parent_member_id = %L and history_row.recorded_by_account_id = %L) '
       || 'from partner.member_parent_history history_row where history_row.member_id = member_row.id)::text) '
       || 'from partner.members member_row where member_row.id = %L', pg_temp.v('14g ok')->'body'->>'replayed', :'m2', :'m2',
       pg_temp.id(204), pg_temp.v('14g ok')->'body'->>'id')));
select pg_temp.rows() as rows_14g_ok \gset
select pg_temp.expect('14g a replay answers replayed with the first call''s ids and notify null; nothing written',
  'ok true true null | ' || :'rows_14g_ok',
  pg_temp.invite('14g ok', 'm2', '{"fullName": "Ola Invited", "email": "e4-ola@example.test"}', 178)
  || ' ' || (pg_temp.v('14g ok')->'body'->>'replayed')
  || ' ' || ((pg_temp.v('14g ok')->'body'->>'id')::uuid = (select id from partner.members where email = 'e4-ola@example.test'))::text
  || ' ' || coalesce(pg_temp.v('14g ok')->>'notify', 'null') || ' | ' || pg_temp.rows());
rollback to savepoint invite_rules;

-- 15. Idempotency, the audit rows and events, the ledger lock and the lock clauses.
select pg_temp.v('sale a1') as first_sale, pg_temp.v('14e kemi')->'body'->>'id' as first_kemi \gset
select pg_temp.rows() as rows_15 \gset
select pg_temp.expect('15a a replay of each E4 write writes nothing and answers replayed, with the first call''s ids and the current state: admin_record_transaction, admin_rules_save (create, then update), admin_member_create with an initialRule',
  'ok true true | ok true 3 true | ok true 175 3 | ok true null true | ' || :'rows_15',
  concat_ws(' | ',
    pg_temp.record('sale a1', 'pfinance', '{"anything": "else"}', 'not-checked') || ' ' || (pg_temp.v('sale a1')->>'replayed') || ' '
      || ((pg_temp.v('sale a1') - 'replayed') = (:'first_sale'::jsonb - 'replayed'))::text,
    pg_temp.new_rule('rule m3', :'m3', :'lab', 'override', 'percentage', 1, 0) || ' ' || (pg_temp.v('rule m3')->>'replayed') || ' '
      || (pg_temp.v('rule m3')->>'rowVersion') || ' ' || (pg_temp.v('rule m3') = partner.rule_json(:'rule_m3') || '{"replayed": true}'::jsonb)::text,
    pg_temp.rule('rule m3 175', 'padmin', :'rule_m3', '{"commissionValue": 1}') || ' ' || (pg_temp.v('rule m3 175')->>'replayed') || ' '
      || (pg_temp.v('rule m3 175')->>'commissionValue') || ' ' || (pg_temp.v('rule m3 175')->>'rowVersion'),
    pg_temp.create_member('14e kemi', 'padmin', '{}', 151) || ' ' || (pg_temp.v('14e kemi')->'body'->>'replayed') || ' '
      || coalesce(pg_temp.v('14e kemi')->>'notify', 'null') || ' ' || ((pg_temp.v('14e kemi')->'body'->>'id') = :'first_kemi')::text,
    pg_temp.rows()));
create function pg_temp.reuse(label text, who text, statement text, hash_label text) returns text language sql as $$
  select pg_temp.go(label || ' reuse', pg_temp.s(who),
    replace(replace(statement, '<key>', quote_literal(pg_temp.k(label))), '<hash>', quote_literal(pg_temp.h(hash_label))))
$$;
select pg_temp.expect('15a a key reused with another hash: 409; with its hash for another command (a rule create''s key on an update and on a member create): 409; a malformed key or hash: 400; nothing written',
  repeat('HP409 IDEMPOTENCY_KEY_REUSED | ', 5) || 'HP400 IDEMPOTENCY_KEY_REQUIRED | HP400 IDEMPOTENCY_KEY_REQUIRED | ' || :'rows_15',
  concat_ws(' | ',
    pg_temp.reuse('sale a1', 'pfinance', 'select partner.admin_record_transaction(''{}''::jsonb, ''x'', <key>, <hash>)', 'other'),
    pg_temp.reuse('rule m3', 'padmin', 'select partner.admin_rules_save(null, ''{}''::jsonb, null, <key>, <hash>)', 'other'),
    pg_temp.reuse('14e kemi', 'padmin', format('select partner.admin_member_create(''{}''::jsonb, %L, %L, %L, ''v1'', false, <key>, <hash>)',
      pg_temp.id(170), pg_temp.h('t170'), pg_temp.h('c170')), 'other'),
    pg_temp.reuse('rule m3', 'padmin', format('select partner.admin_rules_save(%L, ''{}''::jsonb, 3, <key>, <hash>)', :'rule_m3'), 'rule m3'),
    pg_temp.reuse('rule m3', 'padmin', format('select partner.admin_member_create(''{}''::jsonb, %L, %L, %L, ''v1'', false, <key>, <hash>)',
      pg_temp.id(171), pg_temp.h('t171'), pg_temp.h('c171')), 'rule m3'),
    pg_temp.call('15a', 'pfinance', format('select partner.admin_record_transaction(''{}''::jsonb, ''x'', ''short'', %L)', pg_temp.h('15a'))),
    pg_temp.call('15a', 'padmin', format('select partner.admin_rules_save(null, ''{}''::jsonb, null, %L, ''not-a-hash'')', pg_temp.k('15a'))),
    pg_temp.rows()));
-- A replay whose resource no longer exists (only after E4's undo, which keeps partner.commands) answers that
-- resource's 404: commands made here name a resource id that is no row.
savepoint gone;
insert into partner.commands (account_id, idempotency_key, request_sha256, command, resource_id)
select item.account, pg_temp.k('15a gone ' || item.command), pg_temp.h('15a gone ' || item.command), item.command, pg_temp.id(996)
  from (values (pg_temp.id(2), 'admin.partner.rule.create'), (pg_temp.id(2), 'admin.partner.rule.update'),
               (pg_temp.id(3), 'admin.partner.transaction.record')) item(account, command);
select pg_temp.rows() as rows_gone \gset
create function pg_temp.gone(who text, command text, statement text) returns text language sql as $$
  select pg_temp.call('15a gone ' || command, who, replace(replace(statement, '<key>', quote_literal(pg_temp.k('15a gone ' || command))),
                                                           '<hash>', quote_literal(pg_temp.h('15a gone ' || command))))
$$;
select pg_temp.expect('15a a replay whose resource no longer exists: 404 RULE_NOT_FOUND for a rule save (create and update), TRANSACTION_NOT_FOUND for a record; nothing written',
  'HP404 RULE_NOT_FOUND | HP404 RULE_NOT_FOUND | HP404 TRANSACTION_NOT_FOUND | ' || :'rows_gone',
  concat_ws(' | ',
    pg_temp.gone('padmin', 'admin.partner.rule.create', 'select partner.admin_rules_save(null, ''{}''::jsonb, null, <key>, <hash>)'),
    pg_temp.gone('padmin', 'admin.partner.rule.update', format('select partner.admin_rules_save(%L, ''{}''::jsonb, 1, <key>, <hash>)', pg_temp.id(996))),
    pg_temp.gone('pfinance', 'admin.partner.transaction.record', 'select partner.admin_record_transaction(''{}''::jsonb, ''x'', <key>, <hash>)'),
    pg_temp.rows()));
rollback to savepoint gone;
select pg_temp.expect('15b one audit row per E4 command; none for a preview, a list or a read',
  'true | 0 0 0 0 0',
  ((select count(*) from partner.commands
     where command in ('admin.partner.rule.create', 'admin.partner.rule.update', 'admin.partner.transaction.record'))
   = (select count(*) from audit.events
       where correlation_id like 'e4-suite-%' and outcome = 'success'
         and action in ('admin.partner.rule.create', 'admin.partner.rule.update', 'admin.partner.transaction.record')))::text
  || ' | ' || concat_ws(' ', (select count(*) from audit.events where correlation_id = pg_temp.corr('sale a1 preview')),
                       (select count(*) from audit.events where correlation_id = pg_temp.corr('12c all')),
                       (select count(*) from audit.events where correlation_id = pg_temp.corr('12c revisions')),
                       (select count(*) from audit.events where correlation_id = pg_temp.corr('13a m1')),
                       (select count(*) from audit.events where correlation_id = pg_temp.corr('14d all'))));
select pg_temp.expect('15b no audit row or event holds a transaction''s description, notes or reference, a lead''s name or a member''s name', '0',
  (select count(*)::text from (select details::text as body from audit.events where correlation_id like 'e4-suite-%'
                               union all select details::text from partner.events) written,
          -- Every needle holds a character that is not a hex digit or a hyphen, so no uuid in a body can hold it.
          unnest(array['Clinic subscription', 'Suite sale', 'Paid by transfer', 'INV-001', 'INV-000', 'Ikeja Suite',
                       'Yaba Suite', 'Surulere Suite', 'Lekki Suite', 'Ajah Suite', 'Ikorodu Suite', 'QA Suite Clinic',
                       'Ogba Suite', 'Ike Agent', 'Ada Okafor', 'Kemi Initial']) needle
    where strpos(written.body, needle) > 0));
select pg_temp.expect('15b E4''s events: details flat; transaction.recorded team, scoped to the transaction''s member, only leadId and serviceId; commission.created finance, scoped to its beneficiary, only transactionId, earningKind and commissionAmountKobo; rule.saved finance, no scope member, only created, revision, ruleScope and status; no team event has a Kobo key',
  'true | 0 0 0 0 0',
  ((select count(*) from partner.events where action in ('transaction.recorded', 'commission.created', 'rule.saved')) > 10)::text
  || ' | ' || concat_ws(' ',
    (select count(*) from partner.events
      where action in ('transaction.recorded', 'commission.created', 'rule.saved')
        and exists (select 1 from jsonb_each(details) entry where jsonb_typeof(entry.value) in ('object', 'array'))),
    (select count(*) from partner.events event_row
      where event_row.action = 'transaction.recorded'
        and ((select array_agg(key order by key) from jsonb_object_keys(event_row.details) key) <> array['leadId', 'serviceId']
             or event_row.scope_kind <> 'team'
             or not exists (select 1 from partner.transactions transaction_row
                             where transaction_row.id = event_row.entity_id and transaction_row.member_id = event_row.scope_member_id
                               and transaction_row.lead_id = (event_row.details->>'leadId')::uuid
                               and transaction_row.service_id = (event_row.details->>'serviceId')::uuid))),
    (select count(*) from partner.events event_row
      where event_row.action = 'commission.created'
        and ((select array_agg(key order by key) from jsonb_object_keys(event_row.details) key)
             <> array['commissionAmountKobo', 'earningKind', 'transactionId']
             or event_row.scope_kind <> 'finance'
             or not exists (select 1 from partner.commissions commission_row
                             where commission_row.id = event_row.entity_id and commission_row.member_id = event_row.scope_member_id
                               and commission_row.transaction_id = (event_row.details->>'transactionId')::uuid
                               and commission_row.earning_kind = event_row.details->>'earningKind'
                               and commission_row.commission_amount_kobo = (event_row.details->>'commissionAmountKobo')::bigint))),
    (select count(*) from partner.events event_row
      where event_row.action = 'rule.saved'
        and ((select array_agg(key order by key) from jsonb_object_keys(event_row.details) key)
             <> array['created', 'revision', 'ruleScope', 'status']
             or event_row.scope_kind <> 'finance' or event_row.scope_member_id is not null)),
    (select count(*) from partner.events
      where scope_kind = 'team' and exists (select 1 from jsonb_object_keys(details) key where key like '%Kobo'))));
select pg_temp.expect('15b the record''s audit row counts the commission rows it wrote: two for A1''s sale (direct and override), one for F3''s (an independent agent''s)',
  '2 | 1',
  (select string_agg(audit_row.details->>'commissions', ',') from audit.events audit_row
    where audit_row.action = 'admin.partner.transaction.record' and audit_row.correlation_id like 'e4-suite-%'
      and audit_row.details->>'transactionId' = pg_temp.v('sale a1')->>'id')
  || ' | ' || (select string_agg(distinct audit_row.details->>'commissions', ',') from audit.events audit_row
                where audit_row.action = 'admin.partner.transaction.record' and audit_row.correlation_id like 'e4-suite-%'
                  and (audit_row.details->>'transactionId')::uuid in (select id from partner.transactions where member_id = :'f3')));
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
select pg_temp.rows() as rows_15b \gset
select pg_temp.expect('15b a write without a correlation id is refused (403), so an event and its audit row always share one; nothing written',
  'HP403 PARTNER_NOT_ALLOWED | HP403 PARTNER_NOT_ALLOWED | ' || :'rows_15b',
  concat_ws(' | ',
    pg_temp.without_correlation(pg_temp.s('pfinance'), format('select partner.admin_record_transaction(%L::jsonb, %L, %L, %L)',
      pg_temp.sale_body(:'lead_a1', 1000, -1), pg_temp.v('11c amount')->>'previewSha256', pg_temp.k('15b record'), pg_temp.h('15b record'))),
    pg_temp.without_correlation(pg_temp.s('padmin'), format('select partner.admin_rules_save(null, %L::jsonb, null, %L, %L)',
      jsonb_build_object('memberId', :'m3', 'serviceId', :'emr', 'ruleScope', 'override', 'commissionType', 'percentage',
                         'commissionValue', 10, 'effectiveFrom', pg_temp.today()), pg_temp.k('15b rule'), pg_temp.h('15b rule'))),
    pg_temp.rows()));
select pg_temp.expect('15d the lock clauses: the record holds the lead FOR SHARE (a reassignment, which locks it FOR NO KEY UPDATE, waits), a rule save holds the rule FOR NO KEY UPDATE (a revision''s key check is not blocked); no E4 body says FOR UPDATE',
  'true true | 0',
  (select (prosrc ~ 'from partner\.leads lead_row where lead_row\.id = v_lead for share;')::text from pg_proc
    where oid = 'partner.admin_record_transaction(jsonb,text,text,text)'::regprocedure)
  || ' ' || (select (prosrc ~ 'where rule_row\.id = \$1 for no key update of rule_row;')::text from pg_proc
              where oid = 'partner.admin_rules_save(uuid,jsonb,bigint,text,text)'::regprocedure)
  || ' | ' || (select count(*) from pg_proc
                where pronamespace = 'partner'::regnamespace and prosrc ~* '\mfor update\M'
                  and proname in ('resolve_rate', 'commission_balance', 'rule_json', 'lead_moved', 'transaction_json', 'earning_json',
                                  'compute_commissions', 'commission_rules_guard', 'transactions_list', 'admin_rules_list',
                                  'admin_rules_save', 'admin_rule_revisions', 'admin_preview', 'admin_transactions_list',
                                  'admin_record_transaction', 'admin_commissions_list', 'validate_rates', 'member_totals',
                                  'lead_commissions', 'admin_member_create', 'member_invite')));
select pg_temp.expect('15d each E4 write takes the ledger lock before the reads its write depends on: the record before it reads the lead and computes the rows; a rule save before it reads the member, the service or the rule; a member create before it reads the service',
  'true true true',
  (select (strpos(prosrc, 'hid-partner-ledger') > 0 and strpos(prosrc, 'hid-partner-ledger') < strpos(prosrc, 'from partner.leads')
           and strpos(prosrc, 'hid-partner-ledger') < strpos(prosrc, 'partner.compute_commissions('))::text
     from pg_proc where oid = 'partner.admin_record_transaction(jsonb,text,text,text)'::regprocedure)
  || ' ' || (select (strpos(prosrc, 'hid-partner-ledger') > 0 and strpos(prosrc, 'hid-partner-ledger') < strpos(prosrc, 'from partner.members')
                     and strpos(prosrc, 'hid-partner-ledger') < strpos(prosrc, 'from partner.services')
                     and strpos(prosrc, 'hid-partner-ledger') < strpos(prosrc, 'for no key update'))::text
               from pg_proc where oid = 'partner.admin_rules_save(uuid,jsonb,bigint,text,text)'::regprocedure)
  || ' ' || (select (strpos(prosrc, 'hid-partner-ledger') > 0 and strpos(prosrc, 'hid-partner-ledger') < strpos(prosrc, 'from partner.services')
                     and strpos(prosrc, 'hid-partner-ledger') < strpos(prosrc, 'insert into partner.commission_rules'))::text
               from pg_proc where oid = 'partner.admin_member_create(jsonb,uuid,text,text,text,boolean,text,text)'::regprocedure));
select pg_temp.expect('15d every function that names the ledger lock takes it once, as the exclusive transaction lock (never shared, a session lock or a try): E2''s, E3''s, E4''s and the two E2 bodies E4 replaces',
  'admin_invitation_resend 1 1, admin_member_create 1 1, admin_member_update 1 1, admin_record_transaction 1 1, '
  || 'admin_rules_save 1 1, admin_services_save 1 1, invitation_accept 1 1, invitation_resend 1 1, member_invite 1 1',
  (select string_agg(proname || ' ' || (length(prosrc) - length(replace(prosrc, 'hid-partner-ledger', '')))
                                       / length('hid-partner-ledger')
                     || ' ' || (length(prosrc) - length(replace(prosrc,
                                  'perform pg_advisory_xact_lock(hashtextextended(''hid-partner-ledger'', 0));', '')))
                               / length('perform pg_advisory_xact_lock(hashtextextended(''hid-partner-ledger'', 0));'),
                     ', ' order by proname)
     from pg_proc where pronamespace = 'partner'::regnamespace and strpos(prosrc, 'hid-partner-ledger') > 0));
select pg_temp.expect('15d every save that calls validate_rates holds the ledger lock first: the rule, service, member create and update saves and member_invite',
  'admin_member_create true, admin_member_update true, admin_rules_save true, admin_services_save true, member_invite true',
  (select string_agg(proname || ' ' || (strpos(prosrc, 'hid-partner-ledger') between 1 and strpos(prosrc, 'partner.validate_rates()'))::text,
                     ', ' order by proname)
     from pg_proc where pronamespace = 'partner'::regnamespace and strpos(prosrc, 'partner.validate_rates()') > 0));
\if :e4_superuser
reset role;
create role e4_suite_owner_member nologin;
grant :"e4_owner" to e4_suite_owner_member;
set local role e4_suite_owner_member;
select pg_temp.expect('15e a member of the owner reads no row of any E4 table (exact equality)', '0 0 0 0 0',
  concat_ws(' ', (select count(*) from partner.commission_rules), (select count(*) from partner.commission_rule_revisions),
            (select count(*) from partner.transactions), (select count(*) from partner.commissions),
            (select count(*) from partner.commission_adjustments)));
set local role :"e4_owner";
select pg_temp.expect('15e the owner reads them all', 'true',
  ((select count(*) from partner.commission_rules) > 0 and (select count(*) from partner.commission_rule_revisions) > 0
   and (select count(*) from partner.transactions) > 0 and (select count(*) from partner.commissions) > 0
   and (select count(*) from partner.commission_adjustments) > 0)::text);
\else
\echo 'EARN-1 E4 suite: not a superuser session; the owner-member case (15e) is skipped'
\endif
-- 15f. The undo's first statement, as its document has it, with the ledger rows of the cases above: it refuses unless
-- the export's sha256 (64 lower-case hex characters) and the owner's written approval (not blank) are both named.
select ((select count(*) from partner.commission_rules) + (select count(*) from partner.commission_rule_revisions)
        + (select count(*) from partner.transactions) + (select count(*) from partner.commissions)
        + (select count(*) from partner.commission_adjustments))::text as ledger_rows \gset
select pg_temp.expect('15f with ledger rows the undo refuses with no setting, with only the sha256, with only the approval, with a sha256 of 63 characters or in upper case, and with a blank approval; with both it goes on',
  repeat('P0001 the ledger holds ' || :'ledger_rows' || ' rows: set hid.undo_export_sha256 to the export''s sha256 and '
         || 'hid.undo_owner_approval to the owner''s written approval first; undo nothing | ', 6) || 'passes',
  concat_ws(' | ', pg_temp.undo_guard(null, null), pg_temp.undo_guard(repeat('0a', 32), null),
            pg_temp.undo_guard(null, 'e4 suite approval'), pg_temp.undo_guard(left(repeat('0a', 32), 63), 'e4 suite approval'),
            pg_temp.undo_guard(upper(repeat('0a', 32)), 'e4 suite approval'), pg_temp.undo_guard(repeat('0a', 32), '   '),
            pg_temp.undo_guard(repeat('0a', 32), 'e4 suite approval')));
select pg_temp.expect('15f no setting outlives a case', 'null null',
  coalesce(nullif(current_setting('hid.undo_export_sha256', true), ''), 'null') || ' '
  || coalesce(nullif(current_setting('hid.undo_owner_approval', true), ''), 'null'));

rollback;

\if :e4_dblink_available
\if :e4_dblink_create
drop extension dblink;
\endif
\endif
\echo 'EARN-1 E4 migration suite passed'
