\set ON_ERROR_STOP on
-- EARN-1 E1 (provisional 0210; owner decision Q-O4 A): the partner codes,
-- roles and schema, the file itself, run as written (psql \ir) the way the
-- runner runs it inside its transaction. Rollback-only, apart from the dblink
-- extension below. On a migrated database E1 has run already:
--   1. busy refusals, first, before this transaction locks any table: a
--      second session (dblink) writes auth.role_permissions (ROW EXCLUSIVE:
--      E1's SHARE ROW EXCLUSIVE cannot be had), holds audit.events in SHARE
--      mode, or holds identity.patients (each locked NOWAIT, not left to the
--      statement that uses it): E1 tries for about 5 seconds (timed) and
--      refuses with 55P03 "earn1a: ... stayed busy for 5 seconds; nothing
--      applied; run the release again at a quieter time"; when this
--      transaction already holds another file's strong lock it refuses at
--      once ("... so it does not wait; ..."). Both are the messages the
--      runner's dry run retries (dry-run-attempts.mjs reads E1's tag), and
--      nothing is applied;
--   2. a second run answers "earn1a: already applied" (55000);
--   3. E1 taken away for this transaction (its rows, roles, codes, audit
--      rows and schema; the platform role command back to the body the
--      no-self-grant rule leaves, 0064's with that rule): the
--      half states (the schema alone, a role alone, a code with a row) and the
--      preconditions (the command's body changed, granted to PUBLIC or to
--      another runtime, its search_path changed, made STABLE; the super admin
--      without platform.admin.access)
--      refuse, nothing applied;
--   4. E1 applies on that body within its declared locks, holding every one
--      of them: the three codes and two roles, exactly the nine rows, no
--      other role row changed, the command's new body (md5: the body it found
--      with the two roles added to the list and nothing else, the no-self-grant
--      rule kept right after the permission check) with its owner,
--      ACL, SECURITY DEFINER and settings unchanged, schema partner with USAGE
--      for the two runtimes only, the 14 audit rows as the system actor; it
--      answers "already applied" again, and everything but one piece (an
--      audit row, the command's body) is not "already applied";
--   5. the command gives and takes partner_admin and partner_finance_admin,
--      and still refuses platform_admin and an unknown role; it refuses the
--      caller's own grant and revoke of a partner role (42501
--      ADMIN_SELF_ROLE_CHANGE_REFUSED), with nothing written;
--   6. with hid_schema_test_runtime absent (renamed away for the case), E1
--      gives USAGE to hid_identity_runtime alone and its post-checks hold;
--   7. as on a new database, where runtime-grants.sql runs after the
--      migrations, neither runtime may execute the command: E1 applies and
--      leaves the command's ACL as it found it.
-- Synthetic values only.
set plpgsql.variable_conflict = error;

-- dblink is created before the transaction (creating it inside would lock its
-- result type at ACCESS EXCLUSIVE, which E1 reads as "this transaction holds
-- an earlier migration's locks") and dropped again at the end.
select exists (select 1 from pg_available_extensions where name = 'dblink') as e1_dblink_available,
       not exists (select 1 from pg_extension where extname = 'dblink') as e1_dblink_create \gset
\if :e1_dblink_available
\if :e1_dblink_create
create extension dblink with schema public;
\endif
\endif

begin;

\set runE1 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0210_partner_codes_and_schema.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'

-- A case: stops the suite at once when it fails. (Functions only until 1 is
-- done: a temporary table or sequence would be a relation this transaction
-- holds at ACCESS EXCLUSIVE.)
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception 'EARN-1 E1 migration suite failed: %: expected [%] got [%]', case_name, expected,
      coalesce(actual, 'null');
  end if;
  raise notice 'EARN-1 E1 suite: % passed', case_name;
end
$$;
-- The runner's test for a file's own busy refusal (dry-run-attempts.mjs: E1's tag), or the answer.
create function pg_temp.answer(sqlstate text, message text) returns text language sql immutable as $$
  select case when sqlstate = '55P03' and message ~ '^earn1a: '
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              when sqlstate = '00000' then 'applied'
              else sqlstate || ' ' || message end;
$$;
-- What E1 makes, in one line.
create function pg_temp.made() returns text language sql as $$
  select (select count(*) from auth.permissions where code like 'platform.partner.%') || ' codes, '
      || (select count(*) from auth.roles where code in ('partner_admin', 'partner_finance_admin')) || ' roles, '
      || (select count(*) from auth.role_permissions
           where role_code in ('partner_admin', 'partner_finance_admin') or permission_code like 'platform.partner.%')
      || ' rows, '
      || (select count(*) from audit.events where correlation_id = 'earn1-partner-codes') || ' audit rows, '
      || case when to_regnamespace('partner') is null then 'no schema' else 'schema' end || ', body '
      || (select left(md5(prosrc), 8) from pg_proc
           where oid = 'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure);
$$;
-- The command's owner, ACL, SECURITY DEFINER, volatility and settings.
create function pg_temp.command_settings() returns text language sql as $$
  select proowner::text || ':' || coalesce(proacl::text, '') || ':' || prosecdef || ':' || provolatile::text || ':'
         || coalesce(proconfig::text, '')
    from pg_proc where oid = 'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure;
$$;

-- 1. Busy refusals. Each run is timed: a busy refusal waits about 5 seconds (50 tries 100 ms apart) unless this
-- transaction holds an earlier file's lock, when it refuses at once. A lock E1 did not take NOWAIT would wait for
-- lock_timeout on each try instead. lock_timeout raises 55P03, the code a NOWAIT miss raises, so E1 retries it and
-- ends with the same busy refusal; only the time tells them apart. So lock_timeout is short (1 s: 50 tries take at
-- least 50 s) and anything from 6.5 s is 'too long', which no case expects.
\if :e1_dblink_available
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
select public.dblink_connect('e1_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select pg_temp.made() as made_before_busy \gset
select public.dblink_exec('e1_blocker', 'begin') as began \gset
select public.dblink_exec('e1_blocker', 'lock table auth.role_permissions in row exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE1
select pg_temp.expect('1b auth.role_permissions written by another session: E1 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
savepoint holding;
lock table ehr.catalog_versions in share mode;
select extract(epoch from clock_timestamp()) as started \gset
:runE1
select pg_temp.elapsed(:started) as elapsed_holding \gset
select pg_temp.made() as made_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1c the same while this transaction holds an earlier file''s lock: E1 refuses at once',
  'busy refusal: so it does not wait | at once | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'elapsed_holding' || ' | '
  || :'made_holding');
select public.dblink_exec('e1_blocker', 'rollback') as ended \gset
select public.dblink_exec('e1_blocker', 'begin') as began \gset
select public.dblink_exec('e1_blocker', 'lock table audit.events in share mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE1
select pg_temp.expect('1d audit.events held in SHARE mode by another session: E1 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e1_blocker', 'rollback') as ended \gset
select public.dblink_exec('e1_blocker', 'begin') as began \gset
select public.dblink_exec('e1_blocker', 'lock table identity.patients in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:runE1
select pg_temp.expect('1e identity.patients held by another session: E1 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || :'made_before_busy',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made());
select public.dblink_exec('e1_blocker', 'rollback') as ended \gset
select public.dblink_disconnect('e1_blocker') as disconnected \gset
set local lock_timeout = 0;
\else
\echo 'EARN-1 E1 suite: dblink is not available; the busy refusals (1) are skipped'
\endif

-- 2. Already applied.
:runE1
\set already '55000 earn1a: already applied'
select pg_temp.expect('2 a second run', :'already', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.expect('2 what E1 made', '3 codes, 2 roles, 9 rows, 14 audit rows, schema, body a693c58d',
  pg_temp.made());
select pg_temp.command_settings() as settings_applied \gset

-- 3. E1 taken away for this transaction. The audit rows go with session_replication_role = replica (audit.events'
-- triggers refuse every delete otherwise), set back at once.
set local session_replication_role = replica;
delete from audit.events where correlation_id = 'earn1-partner-codes';
set local session_replication_role = origin;
delete from auth.role_permissions
 where role_code in ('partner_admin', 'partner_finance_admin') or permission_code like 'platform.partner.%';
delete from auth.roles where code in ('partner_admin', 'partner_finance_admin');
delete from auth.permissions where code like 'platform.partner.%';
-- With CASCADE: on a database where E2-E5 are applied, their tables and functions go with the schema in this
-- transaction (cases 6 and 7 below run after 4, on E1's schema alone).
drop schema partner cascade;
do $$
declare
  definition text := pg_get_functiondef(
    'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure);
begin
  execute replace(definition, '''security_auditor'', ''support_admin'',' || chr(10)
    || '      ''partner_admin'', ''partner_finance_admin'')', '''security_auditor'', ''support_admin'')');
end
$$;
select pg_temp.expect('3a E1 taken away', '0 codes, 0 roles, 0 rows, 0 audit rows, no schema, body 63b56ecb',
  pg_temp.made());
select prosrc as body_found from pg_proc
 where oid = 'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure \gset
select pg_temp.expect('3a the command''s settings are as E1 found them', :'settings_applied',
  pg_temp.command_settings());
\set reviewed '55000 earn1a: the role table is not in the reviewed state (schema partner, a partner code or role, a row of one, or an audit row of this file, exists with other content than this file leaves); nothing applied'

savepoint half;
create schema partner;
:runE1
select pg_temp.expect('3b schema partner alone', :'reviewed', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
insert into auth.roles (code, description) values ('partner_admin', 'Partner administrator (synthetic)');
:runE1
select pg_temp.expect('3c a role alone', :'reviewed', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
insert into auth.permissions (code, description) values ('platform.partner.read', 'Read (synthetic)');
insert into auth.role_permissions (role_code, permission_code) values ('platform_admin', 'platform.partner.read');
:runE1
select pg_temp.expect('3d a code given to another role', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
do $$
begin
  execute replace(pg_get_functiondef('auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure),
    '''support_admin'')', '''support_admin'', ''platform_admin'')');
end
$$;
:runE1
select pg_temp.expect('3e the command''s body changed',
  '55000 earn1a: auth.admin_change_platform_role is missing or not as the no-self-grant rule left it; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
\set settings_refusal '55000 earn1a: auth.admin_change_platform_role''s SECURITY DEFINER, volatility or search_path differs from 0064''s, or a role other than its owner and the two runtimes may execute it; nothing applied'
grant execute on function auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character) to public;
:runE1
select pg_temp.expect('3f the command granted to PUBLIC', :'settings_refusal',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter function auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)
  set search_path = auth, platform, public, pg_temp;
:runE1
select pg_temp.expect('3g the command''s search_path changed', :'settings_refusal',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
alter function auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character) stable;
:runE1
select pg_temp.expect('3h the command made STABLE', :'settings_refusal',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
grant execute on function auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)
  to hid_ehr_runtime;
:runE1
select pg_temp.expect('3k the command granted to another runtime', :'settings_refusal',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
delete from auth.role_permissions where role_code = 'platform_super_admin' and permission_code = 'platform.admin.access';
:runE1
select pg_temp.expect('3i the super admin without platform.admin.access',
  '55000 earn1a: platform.admin.access, or platform_super_admin holding it, is missing or inactive; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
insert into audit.events (correlation_id, actor_type, action, outcome, resource_type, resource_id, purpose_of_use,
  reason, provenance, source_system, details)
values ('earn1-partner-codes', 'system', 'auth.role.add', 'success', 'role', 'partner_admin', 'healthcare-operations',
  'Synthetic: an audit row the undo note leaves', 'migration', 'hid-earn1', '{}'::jsonb);
:runE1
select pg_temp.expect('3l E1''s audit rows alone (as after the undo note)', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
select pg_temp.expect('3j nothing applied by any refusal', '0 codes, 0 roles, 0 rows, 0 audit rows, no schema, body 63b56ecb',
  pg_temp.made());

-- 4. E1 applies within its declared locks. The locks this transaction already holds (from 3) are read first; after
-- the run every declared lock is held, and no other table is locked.
select string_agg(relation.oid::regclass::text || ' ' || held.mode, ',' order by relation.oid::regclass::text, held.mode)
         as locks_before
  from pg_locks held join pg_class relation on relation.oid = held.relation
 where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted and relation.relkind in ('r', 'p')
   and relation.relnamespace not in ('pg_catalog'::regnamespace, 'information_schema'::regnamespace)
\gset
select string_agg(grant_row.role_code || ' ' || grant_row.permission_code || ' ' || grant_row.granted_at::text, ','
                  order by grant_row.role_code collate "C", grant_row.permission_code collate "C") as rows_before
  from auth.role_permissions grant_row \gset
:runE1
select pg_temp.expect('4a E1 applies', 'applied', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.expect('4b every declared lock is held', '',
  coalesce((select string_agg(wanted.name || ' ' || wanted.mode, ', ')
              from (values ('auth.roles', 'ShareRowExclusiveLock'), ('auth.permissions', 'ShareRowExclusiveLock'),
                           ('auth.role_permissions', 'ShareRowExclusiveLock'), ('audit.events', 'RowExclusiveLock'),
                           ('auth.accounts', 'RowShareLock'), ('identity.staff_facility_memberships', 'RowShareLock'),
                           ('identity.organizations', 'RowShareLock'), ('identity.facilities', 'RowShareLock'),
                           ('identity.patients', 'RowShareLock')) wanted(name, mode)
             where not exists (select 1 from pg_locks held
                                where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
                                  and held.relation = wanted.name::regclass and held.mode = wanted.mode)), ''));
select pg_temp.expect('4c no other table is locked', '',
  coalesce((select string_agg(relation.oid::regclass::text || ' ' || held.mode, ', ')
              from pg_locks held join pg_class relation on relation.oid = held.relation
             where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
               and relation.relkind in ('r', 'p')
               and relation.relnamespace not in ('pg_catalog'::regnamespace, 'information_schema'::regnamespace)
               and relation.oid::regclass::text not in ('auth.roles', 'auth.permissions', 'auth.role_permissions',
                 'audit.events', 'auth.accounts', 'identity.staff_facility_memberships', 'identity.organizations',
                 'identity.facilities', 'identity.patients')
               and (relation.oid::regclass::text || ' ' || held.mode) <> all (string_to_array(coalesce(:'locks_before', ''), ','))),
           ''));
select pg_temp.expect('4d what E1 made', '3 codes, 2 roles, 9 rows, 14 audit rows, schema, body a693c58d',
  pg_temp.made());
select pg_temp.expect('4d the body it found with the two roles added and nothing else; the no-self-grant rule kept, '
  || 'once, right after the permission check', 'true 1',
  (select (proc.prosrc = replace(:'body_found', '''security_auditor'', ''support_admin'')',
             '''security_auditor'', ''support_admin'',' || chr(10)
             || '      ''partner_admin'', ''partner_finance_admin'')'))::text
          || ' ' || ((length(proc.prosrc) - length(replace(proc.prosrc, rule.text, ''))) / length(rule.text))::text
     from pg_proc proc,
          (select E'    raise exception using errcode = ''42501'', message = ''ADMIN_PERMISSION_DENIED'';\n'
                  || E'  end if;\n'
                  || E'  if requested_account_id = actor_account then\n'
                  || E'    raise exception using errcode = ''42501'', message = ''ADMIN_SELF_ROLE_CHANGE_REFUSED'';\n'
                  || E'  end if;\n' as text) rule
    where proc.oid = 'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure));
select pg_temp.expect('4e the nine rows',
  'partner_admin platform.admin.access,partner_admin platform.partner.manage,partner_admin platform.partner.read,'
  || 'partner_finance_admin platform.admin.access,partner_finance_admin platform.partner.ledger,'
  || 'partner_finance_admin platform.partner.read,platform_super_admin platform.partner.ledger,'
  || 'platform_super_admin platform.partner.manage,platform_super_admin platform.partner.read',
  (select string_agg(role_code || ' ' || permission_code, ',' order by role_code collate "C", permission_code collate "C")
     from auth.role_permissions
    where role_code in ('partner_admin', 'partner_finance_admin') or permission_code like 'platform.partner.%'));
select pg_temp.expect('4f no other role row changed', :'rows_before',
  (select string_agg(grant_row.role_code || ' ' || grant_row.permission_code || ' ' || grant_row.granted_at::text, ','
                     order by grant_row.role_code collate "C", grant_row.permission_code collate "C")
     from auth.role_permissions grant_row
    where grant_row.role_code not in ('partner_admin', 'partner_finance_admin')
      and grant_row.permission_code not like 'platform.partner.%'));
select pg_temp.expect('4g the codes and roles, active, with the contract''s text',
  'platform.partner.ledger true Preview and record partner transactions, adjustments, payments and reversals'
  || ' | platform.partner.manage true Manage partner members, invitations, services, categories, commission rules, leads and customer links, agreements and settings'
  || ' | platform.partner.read true Read every partner network, ledger, acceptance and report'
  || ' | partner_admin true Partner administrator: manages the partner network and its configuration; records no money'
  || ' | partner_finance_admin true Partner finance administrator: records partner transactions, adjustments and payments; changes no configuration',
  (select string_agg(code || ' ' || active || ' ' || description, ' | ' order by kind, code collate "C")
     from (select 1 as kind, code, active, description from auth.permissions where code like 'platform.partner.%'
           union all
           select 2, code, active, description from auth.roles where code in ('partner_admin', 'partner_finance_admin'))
          listed));
select pg_temp.expect('4h the command''s owner, ACL, SECURITY DEFINER and settings unchanged', :'settings_applied',
  pg_temp.command_settings());
select pg_temp.expect('4i schema partner: owner the applier, USAGE for the two runtimes only',
  current_user || ' | hid_identity_runtime:USAGE,hid_schema_test_runtime:USAGE',
  (select pg_get_userbyid(nspowner) from pg_namespace where nspname = 'partner') || ' | '
  || (select string_agg(granted.entry, ',' order by granted.entry collate "C")
        from (select case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end
                       || ':' || acl.privilege_type as entry
                from pg_namespace namespace,
                     lateral aclexplode(coalesce(namespace.nspacl, acldefault('n', namespace.nspowner))) acl
               where namespace.nspname = 'partner' and acl.grantee <> namespace.nspowner) granted));
select pg_temp.expect('4j the 14 audit rows, as the system actor, naming nobody',
  'auth.permission.add permission 3 | auth.role-permission.add role-permission 9 | auth.role.add role 2',
  (select string_agg(action || ' ' || resource_type || ' ' || n, ' | ' order by action collate "C")
     from (select action, resource_type, count(*) as n from audit.events
            where correlation_id = 'earn1-partner-codes' and actor_type = 'system' and actor_subject is null
              and actor_account_id is null and actor_membership_id is null and facility_id is null
              and organization_id is null and patient_id is null and provenance = 'migration'
              and source_system = 'hid-earn1' and outcome = 'success'
              and details ? 'decision' and not details ? 'migration'
            group by action, resource_type) counted));
:runE1
select pg_temp.expect('4k a second run', :'already', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
savepoint half;
set local session_replication_role = replica;
delete from audit.events
 where correlation_id = 'earn1-partner-codes' and resource_id = 'platform_super_admin/platform.partner.read';
set local session_replication_role = origin;
:runE1
select pg_temp.expect('4l an audit row missing: not "already applied"', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;
do $$
begin
  execute replace(pg_get_functiondef('auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure),
    '''security_auditor'', ''support_admin'',' || chr(10) || '      ''partner_admin'', ''partner_finance_admin'')',
    '''security_auditor'', ''support_admin'')');
end
$$;
:runE1
select pg_temp.expect('4m the command''s old body with everything else: not "already applied"', :'reviewed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint half;

-- 5. The command gives and takes the two roles, and still refuses platform_admin and an unknown role.
insert into auth.accounts (id, subject) values
  ('e1000000-0000-4000-8000-000000000001', 'staff:e1-suite-super-admin'),
  ('e1000000-0000-4000-8000-000000000002', 'staff:e1-suite-partner-staff');
insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason) values
  ('e1000000-0000-4000-8000-000000000011', 'e1000000-0000-4000-8000-000000000001', 'platform_super_admin', 'platform',
   'EARN-1 E1 suite: synthetic super admin');
select set_config('app.actor_subject', 'staff:e1-suite-super-admin', true) as actor \gset
create function pg_temp.command(role_code text, action text, key text) returns text language plpgsql as $$
declare
  answer text;
begin
  select changed.role_code || ' ' || changed.active
    into answer
    from auth.admin_change_platform_role('e1000000-0000-4000-8000-000000000002',
           (select row_version from auth.accounts where id = 'e1000000-0000-4000-8000-000000000002'),
           role_code, action, 'EARN-1 E1 suite: synthetic change', key, repeat('e', 64)::character(64)) changed;
  return answer;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
select pg_temp.expect('5a grant partner_admin', 'partner_admin true', pg_temp.command('partner_admin', 'grant', 'e1-suite-1'));
select pg_temp.expect('5b grant partner_finance_admin', 'partner_finance_admin true',
  pg_temp.command('partner_finance_admin', 'grant', 'e1-suite-2'));
select pg_temp.expect('5c revoke partner_admin', 'partner_admin false',
  pg_temp.command('partner_admin', 'revoke', 'e1-suite-3'));
select pg_temp.expect('5d platform_admin is still refused', '22023 ADMIN_INVALID_ROLE_COMMAND',
  pg_temp.command('platform_admin', 'grant', 'e1-suite-4'));
select pg_temp.expect('5e an unknown role is refused', '22023 ADMIN_INVALID_ROLE_COMMAND',
  pg_temp.command('partner_owner', 'grant', 'e1-suite-5'));
select pg_temp.expect('5f the account holds partner_finance_admin only, at platform scope',
  'partner_finance_admin platform',
  (select string_agg(role_code || ' ' || scope_type, ',') from auth.account_roles
    where account_id = 'e1000000-0000-4000-8000-000000000002' and revoked_at is null));
select pg_temp.expect('5g partner_finance_admin holds the admin, read and ledger codes and not manage',
  'true true true false',
  auth.account_has_platform_permission('e1000000-0000-4000-8000-000000000002', 'platform.admin.access') || ' '
  || auth.account_has_platform_permission('e1000000-0000-4000-8000-000000000002', 'platform.partner.read') || ' '
  || auth.account_has_platform_permission('e1000000-0000-4000-8000-000000000002', 'platform.partner.ledger') || ' '
  || auth.account_has_platform_permission('e1000000-0000-4000-8000-000000000002', 'platform.partner.manage'));
-- The no-self-grant rule (0209), kept by E1: the caller's own grant and revoke of a partner role are refused, with
-- nothing written (no role row, no version change, no idempotency record, no audit row). For the revoke the caller
-- holds partner_finance_admin, given directly for the case, and taken away again with the savepoint.
savepoint self_change;
create function pg_temp.self_command(role_code text, action text, key text) returns text language plpgsql as $$
declare
  answer text;
begin
  select changed.role_code || ' ' || changed.active
    into answer
    from auth.admin_change_platform_role('e1000000-0000-4000-8000-000000000001',
           (select row_version from auth.accounts where id = 'e1000000-0000-4000-8000-000000000001'),
           role_code, action, 'EARN-1 E1 suite: synthetic self change', key, repeat('f', 64)::character(64)) changed;
  return answer;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
create function pg_temp.self_state() returns text language sql as $$
  select (select string_agg(role_code || ' ' || (revoked_at is null), ',' order by role_code collate "C")
            from auth.account_roles where account_id = 'e1000000-0000-4000-8000-000000000001') || ' | '
      || (select row_version from auth.accounts where id = 'e1000000-0000-4000-8000-000000000001') || ' | '
      || (select count(*) from audit.events where actor_account_id = 'e1000000-0000-4000-8000-000000000001'
             or resource_id like 'e1000000-0000-4000-8000-000000000001%');
$$;
select pg_temp.self_state() as self_before \gset
select pg_temp.expect('5h the caller''s own grant of partner_admin is refused, nothing written',
  '42501 ADMIN_SELF_ROLE_CHANGE_REFUSED | ' || :'self_before',
  pg_temp.self_command('partner_admin', 'grant', 'e1-suite-6') || ' | ' || pg_temp.self_state());
insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason) values
  ('e1000000-0000-4000-8000-000000000012', 'e1000000-0000-4000-8000-000000000001', 'partner_finance_admin', 'platform',
   'EARN-1 E1 suite: synthetic partner role');
select pg_temp.self_state() as self_before \gset
select pg_temp.expect('5i the caller''s own revoke of partner_finance_admin is refused, nothing written',
  '42501 ADMIN_SELF_ROLE_CHANGE_REFUSED | ' || :'self_before',
  pg_temp.self_command('partner_finance_admin', 'revoke', 'e1-suite-7') || ' | ' || pg_temp.self_state());
select pg_temp.expect('5j neither self key was recorded', '0',
  (select count(*)::text from auth.admin_command_idempotency
    where idempotency_key in ('e1-suite-6', 'e1-suite-7')));
rollback to savepoint self_change;
select set_config('app.actor_subject', '', true) as actor \gset

-- 6. A database without hid_schema_test_runtime (renamed away for the case, its grant on the command taken back):
-- E1 gives USAGE to hid_identity_runtime alone, and its post-checks hold.
savepoint absent;
set local session_replication_role = replica;
delete from audit.events where correlation_id = 'earn1-partner-codes';
set local session_replication_role = origin;
delete from auth.account_roles where account_id = 'e1000000-0000-4000-8000-000000000002';
delete from auth.role_permissions
 where role_code in ('partner_admin', 'partner_finance_admin') or permission_code like 'platform.partner.%';
delete from auth.roles where code in ('partner_admin', 'partner_finance_admin');
delete from auth.permissions where code like 'platform.partner.%';
drop schema partner;
do $$
begin
  execute replace(pg_get_functiondef('auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure),
    '''security_auditor'', ''support_admin'',' || chr(10) || '      ''partner_admin'', ''partner_finance_admin'')',
    '''security_auditor'', ''support_admin'')');
end
$$;
revoke execute on function auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)
  from hid_schema_test_runtime;
alter role hid_schema_test_runtime rename to e1_suite_absent_runtime;
:runE1
select pg_temp.expect('6a E1 applies without hid_schema_test_runtime', 'applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.expect('6b USAGE on schema partner for hid_identity_runtime alone', 'hid_identity_runtime:USAGE',
  (select string_agg(granted.entry, ',' order by granted.entry collate "C")
     from (select case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end
                    || ':' || acl.privilege_type as entry
             from pg_namespace namespace,
                  lateral aclexplode(coalesce(namespace.nspacl, acldefault('n', namespace.nspowner))) acl
            where namespace.nspname = 'partner' and acl.grantee <> namespace.nspowner) granted));
rollback to savepoint absent;
select pg_temp.expect('6c the role is back', '1',
  (select count(*)::text from pg_roles where rolname = 'hid_schema_test_runtime'));

-- 7. A new database, where the migrations run before runtime-grants.sql: neither runtime may execute the command
-- yet. E1 applies, and the command's ACL stays as it found it (the owner's alone).
savepoint fresh;
set local session_replication_role = replica;
delete from audit.events where correlation_id = 'earn1-partner-codes';
set local session_replication_role = origin;
delete from auth.account_roles where account_id = 'e1000000-0000-4000-8000-000000000002';
delete from auth.role_permissions
 where role_code in ('partner_admin', 'partner_finance_admin') or permission_code like 'platform.partner.%';
delete from auth.roles where code in ('partner_admin', 'partner_finance_admin');
delete from auth.permissions where code like 'platform.partner.%';
drop schema partner;
do $$
begin
  execute replace(pg_get_functiondef('auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure),
    '''security_auditor'', ''support_admin'',' || chr(10) || '      ''partner_admin'', ''partner_finance_admin'')',
    '''security_auditor'', ''support_admin'')');
end
$$;
revoke execute on function auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)
  from hid_identity_runtime, hid_schema_test_runtime;
select pg_temp.command_settings() as settings_fresh \gset
:runE1
select pg_temp.expect('7a E1 applies where no runtime may execute the command yet', 'applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.expect('7b the command''s ACL is as E1 found it, the owner''s alone',
  :'settings_fresh' || ' | ' || pg_get_userbyid((select proowner from pg_proc
    where oid = 'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure)),
  pg_temp.command_settings() || ' | ' || (select string_agg(pg_get_userbyid(acl.grantee), ',')
     from pg_proc proc, aclexplode(proc.proacl) acl
    where proc.oid = 'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure));
rollback to savepoint fresh;

rollback;

\if :e1_dblink_available
\if :e1_dblink_create
drop extension dblink;
\endif
\endif
\echo 'EARN-1 E1 migration suite passed'
