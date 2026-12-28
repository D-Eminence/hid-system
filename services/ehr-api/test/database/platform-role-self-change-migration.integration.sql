\set ON_ERROR_STOP on
-- Provisional 0209 (the no-self-grant rule, the owner's decision of 7
-- December 2026): auth.admin_change_platform_role refuses a change to the
-- caller's own platform roles. The file itself, run as written (psql \ir) the
-- way the runner runs it inside its transaction. Rollback-only. On a migrated
-- database the file has run already:
--   1. a second run answers "noself: already applied" (55000) and changes
--      nothing;
--   2. the rule taken away for this transaction (the function back to 0064's
--      body, md5 checked): each precondition refuses on its own, nothing
--      applied: the function renamed away, its argument names changed, its
--      body changed (with or without the rule), SECURITY INVOKER, STABLE,
--      another search_path, an extra setting, EXECUTE for PUBLIC, for another
--      role or with grant option, an applier that neither owns the function
--      nor inherits from its owner (only where this session may create a
--      role), and an applier that may SET ROLE to the owner but does not
--      inherit from it (superuser only);
--   3. with both runtimes given EXECUTE first, the file applies on 0064's
--      body and takes no table lock. It leaves the body the migrated database
--      has (md5): 0064's body but for the one insertion right after the
--      permission check, with the last Super Admin guard still in it, and
--      owner, ACL (both runtimes keep EXECUTE), SECURITY DEFINER, volatility,
--      settings, argument names and result as just before the run. A second
--      run answers "already applied";
--   4. the function as an administrator calls it. A change to the caller's
--      own roles is refused (42501 ADMIN_SELF_ROLE_CHANGE_REFUSED) with
--      nothing written: a grant, a revoke, every role code (and an unknown
--      code, action or short reason, which it meets first), and a replay,
--      even of a key used before. A caller without platform.role.manage still
--      gets ADMIN_PERMISSION_DENIED, and a null account still
--      ADMIN_ACCOUNT_NOT_FOUND. A grant and a revoke of another account still
--      work (the row given or taken by the caller, the version bumped, a
--      replay answering replayed), revoking another administrator's Super
--      Admin role among them (the guard's path, passed). The last Super Admin
--      guard still refuses (23514 ADMIN_LAST_SUPER_ADMIN) with nothing
--      written.
-- With real roles the guard is reached only when two administrators revoke
-- each other at the same time: only a Super Admin or a platform_admin holds
-- platform.role.manage, and the guard counts both. One session reaches it
-- here by lending platform.role.manage to support_admin for the transaction.
-- test-platform-administration.mjs runs the real race on two connections.
-- Synthetic values only.
set plpgsql.variable_conflict = error;

begin;

\set runNoself '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0209_platform_role_no_self_change.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'
\set before_md5 887c26b3905bb2224f70b96d9dd5cef4
\set after_md5 63b56ecb4ddef601eaa535e986c3e0ef
\set refused_signature '55000 noself: auth.admin_change_platform_role(uuid, bigint, text, text, text, text, char) is missing, or its argument names, result or language differ from 0064''s; nothing applied'
\set refused_body '55000 noself: auth.admin_change_platform_role''s body is not as 0064 made it; nothing applied'
\set refused_definer '55000 noself: auth.admin_change_platform_role is not SECURITY DEFINER and VOLATILE as 0064 made it; nothing applied'
\set refused_settings '55000 noself: auth.admin_change_platform_role''s settings are not search_path auth, platform, pg_temp alone, as 0064 set them; nothing applied'
\set refused_grants '55000 noself: auth.admin_change_platform_role may be executed beyond its owner and the two runtimes (EXECUTE alone, from the owner): '
\set self_refused '42501 ADMIN_SELF_ROLE_CHANGE_REFUSED'

-- A case: stops the suite at once when it fails.
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception 'no-self platform role migration suite failed: %: expected [%] got [%]', case_name, expected,
      coalesce(actual, 'null');
  end if;
  raise notice 'no-self suite: % passed', case_name;
end
$$;
create function pg_temp.answer(sqlstate text, message text) returns text language sql immutable as $$
  select case when sqlstate = '00000' then 'applied' else sqlstate || ' ' || message end;
$$;
-- The function's body (md5), and its owner, ACL, SECURITY DEFINER, volatility, settings, argument names and result.
create function pg_temp.body_md5() returns text language sql as $$
  select md5(proc.prosrc) from pg_proc proc
   where proc.oid = to_regprocedure('auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)');
$$;
create function pg_temp.settings() returns text language sql as $$
  select pg_get_userbyid(proc.proowner) || ':' || coalesce(proc.proacl::text, '') || ':' || proc.prosecdef || ':'
         || proc.provolatile::text || ':' || coalesce(proc.proconfig::text, '') || ':'
         || pg_get_function_arguments(proc.oid) || ':' || pg_get_function_result(proc.oid)
    from pg_proc proc
   where proc.oid = to_regprocedure('auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)');
$$;
-- The permission check, and the rule the file puts right after it.
create function pg_temp.permission_check() returns text language sql immutable as $$
  select E'  if actor_account is null\n'
      || E'     or not auth.account_has_platform_permission(actor_account, ''platform.role.manage'') then\n'
      || E'    raise exception using errcode = ''42501'', message = ''ADMIN_PERMISSION_DENIED'';\n'
      || E'  end if;\n';
$$;
create function pg_temp.self_rule() returns text language sql immutable as $$
  select E'  if requested_account_id = actor_account then\n'
      || E'    raise exception using errcode = ''42501'', message = ''ADMIN_SELF_ROLE_CHANGE_REFUSED'';\n'
      || E'  end if;\n';
$$;
-- The function with the rule taken out (the header's undo).
create function pg_temp.drop_rule() returns void language plpgsql as $$
begin
  execute replace(pg_get_functiondef('auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure),
    pg_temp.self_rule(), '');
end
$$;
-- The function's text changed (find and replace, first occurrence).
create function pg_temp.edit_function(find text, replacement text) returns void language plpgsql as $$
begin
  execute regexp_replace(
    pg_get_functiondef('auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure),
    find, replacement);
end
$$;
create temporary table saved_bodies (label text primary key, body text not null);

-- Where EARN-1 E1 has run since (it replaces the function from its live definition, adding partner_admin and
-- partner_finance_admin to the role list and keeping the rule), the list is put back for this transaction, so the
-- cases below see the body this file leaves.
do $$
declare
  definition text := pg_get_functiondef(
    'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure);
  e1_list constant text := '''security_auditor'', ''support_admin'',' || chr(10)
    || '      ''partner_admin'', ''partner_finance_admin'')';
begin
  if position(e1_list in definition) > 0 then
    execute replace(definition, e1_list, '''security_auditor'', ''support_admin'')');
  end if;
end
$$;

-- 1. Already applied.
select pg_temp.expect('1a the migrated database holds the rule (the body at the after-md5)', :'after_md5',
  pg_temp.body_md5());
select pg_temp.settings() as settings_applied \gset
select pg_get_userbyid(proc.proowner) as function_owner from pg_proc proc
 where proc.oid = 'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure \gset
insert into saved_bodies select 'applied', proc.prosrc from pg_proc proc
 where proc.oid = 'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure;
:runNoself
select pg_temp.expect('1b a second run: already applied, nothing changed',
  '55000 noself: already applied | ' || :'after_md5' || ' | ' || :'settings_applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.body_md5() || ' | '
  || pg_temp.settings());

-- 2. The rule taken away for this transaction, then each precondition on its own.
select pg_temp.drop_rule();
select pg_temp.expect('2a the rule taken away: 0064''s body again, everything else as the runner left it',
  :'before_md5' || ' | ' || :'settings_applied', pg_temp.body_md5() || ' | ' || pg_temp.settings());
insert into saved_bodies select '0064', proc.prosrc from pg_proc proc
 where proc.oid = 'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure;
savepoint s0;
alter function auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)
  rename to admin_change_platform_role_moved;
:runNoself
select pg_temp.expect('2b the function renamed away: refused, nothing applied',
  :'refused_signature' || ' | ' || :'before_md5',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || (select md5(proc.prosrc) from pg_proc proc
       where proc.oid = 'auth.admin_change_platform_role_moved(uuid,bigint,text,text,text,text,character)'::regprocedure));
rollback to savepoint s0;
alter function auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)
  rename to admin_change_platform_role_moved;
create function auth.admin_change_platform_role(
  account uuid, expected_account_version bigint, requested_role_code text, requested_action text,
  requested_reason text, requested_idempotency_key text, requested_sha256 char(64)
) returns table (account_id uuid, role_code text, active boolean, account_version bigint, replayed boolean)
language plpgsql security definer set search_path = auth, platform, pg_temp as $$
begin
  return;
end
$$;
:runNoself
select pg_temp.expect('2c the same types under another argument name: refused', :'refused_signature',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint s0;
select pg_temp.edit_function('\mbegin\M', 'begin /* changed */');
:runNoself
select pg_temp.expect('2d the body changed: refused, nothing applied', :'refused_body' || ' | changed',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || case when pg_temp.body_md5() in (:'before_md5', :'after_md5') then 'not changed' else 'changed' end);
rollback to savepoint s0;
select pg_temp.edit_function('\mbegin\M', 'begin /* changed */');
do $$
begin
  execute replace(pg_get_functiondef('auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure),
    pg_temp.permission_check(), pg_temp.permission_check() || pg_temp.self_rule());
end
$$;
:runNoself
select pg_temp.expect('2e the rule there but the body changed otherwise: refused, not already applied',
  :'refused_body', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint s0;
alter function auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character) security invoker;
:runNoself
select pg_temp.expect('2f SECURITY INVOKER: refused, nothing applied', :'refused_definer' || ' | ' || :'before_md5',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.body_md5());
rollback to savepoint s0;
alter function auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character) stable;
:runNoself
select pg_temp.expect('2g STABLE: refused', :'refused_definer', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint s0;
alter function auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)
  set search_path = auth, pg_temp;
:runNoself
select pg_temp.expect('2h another search_path: refused, nothing applied', :'refused_settings' || ' | ' || :'before_md5',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.body_md5());
rollback to savepoint s0;
alter function auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character) set work_mem = '4MB';
:runNoself
select pg_temp.expect('2i a setting besides search_path: refused', :'refused_settings',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint s0;
grant execute on function auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character) to public;
:runNoself
select pg_temp.expect('2j EXECUTE for PUBLIC: refused, nothing applied',
  :'refused_grants' || 'PUBLIC:EXECUTE/owner; nothing applied | ' || :'before_md5',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.body_md5());
rollback to savepoint s0;
grant execute on function auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)
  to hid_ehr_runtime;
:runNoself
select pg_temp.expect('2k EXECUTE for a role other than the two runtimes: refused',
  :'refused_grants' || 'hid_ehr_runtime:EXECUTE/owner; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint s0;
grant execute on function auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)
  to hid_identity_runtime with grant option;
:runNoself
select pg_temp.expect('2l a runtime''s EXECUTE WITH GRANT OPTION: refused',
  :'refused_grants' || 'hid_identity_runtime:EXECUTE*/owner; nothing applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint s0;
-- An applier that neither owns the function nor inherits from its owner, given USAGE on schema auth so that the
-- file reaches its own check. A role is made for the case, so only a session that may create one runs it.
select (role_row.rolsuper or role_row.rolcreaterole) as may_create_role, role_row.rolsuper as is_superuser
  from pg_roles role_row
 where role_row.rolname = current_user \gset
\if :may_create_role
create role noself_suite_stranger nologin;
grant usage on schema auth to noself_suite_stranger;
do $$
begin
  execute format('grant noself_suite_stranger to %I with inherit false, set true', current_user);
end
$$;
set local role noself_suite_stranger;
:runNoself
reset role;
select pg_temp.expect('2m an applier that neither owns the function nor inherits from its owner: refused (42501)',
  '42501 noself: noself_suite_stranger must own, or inherit from, ' || :'function_owner'
  || ', the owner of auth.admin_change_platform_role; nothing applied | ' || :'before_md5',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.body_md5());
rollback to savepoint s0;
\else
\echo 'no-self suite: this session may not create a role, so 2m (an applier that does not own the function) is skipped'
\endif
-- An applier that may SET ROLE to the owner but does not inherit from it (INHERIT FALSE): CREATE OR REPLACE would
-- fail with PostgreSQL's own error, so the file refuses it first. Only a superuser may make a role a member of the
-- owner, so only a superuser session runs it.
\if :is_superuser
create role noself_suite_set_member nologin;
grant usage on schema auth to noself_suite_set_member;
select format('grant %I to noself_suite_set_member with inherit false, set true', :'function_owner') \gexec
set local role noself_suite_set_member;
:runNoself
reset role;
select pg_temp.expect('2n an applier that may SET ROLE to the owner but does not inherit from it: refused (42501)',
  '42501 noself: noself_suite_set_member must own, or inherit from, ' || :'function_owner'
  || ', the owner of auth.admin_change_platform_role; nothing applied | ' || :'before_md5',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.body_md5());
rollback to savepoint s0;
\else
\echo 'no-self suite: only a superuser may make a role a member of the owner, so 2n (an applier that may SET ROLE to the owner but does not inherit from it) is skipped'
\endif
release savepoint s0;

-- 3. The file on 0064's body, with both runtimes given EXECUTE first (precondition f allows them), so that 3d does not
-- depend on what the migrated database already had.
grant execute on function auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)
  to hid_identity_runtime, hid_schema_test_runtime;
select pg_temp.settings() as settings_before_run \gset
create temporary table locks_seen (label text, table_name text, mode text);
create function pg_temp.record_locks(label text) returns void language sql as $$
  insert into locks_seen
  select label, namespace.nspname || '.' || relation.relname, held.mode
    from pg_locks held
    join pg_class relation on relation.oid = held.relation
    join pg_namespace namespace on namespace.oid = relation.relnamespace
   where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
     and relation.relkind in ('r', 'p', 'v', 'm')
     and namespace.nspname not in ('pg_catalog', 'information_schema')
     and namespace.nspname not like 'pg_temp%' and namespace.nspname not like 'pg_toast%';
$$;
select pg_temp.record_locks('before');
:runNoself
select pg_temp.record_locks('after');
select pg_temp.expect('3a the file applies on 0064''s body', 'applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.expect('3b it takes no table lock', '',
  (select coalesce(string_agg(added.table_name || ' ' || added.mode, ', ' order by added.table_name, added.mode), '')
     from (select after_run.table_name, after_run.mode from locks_seen after_run where after_run.label = 'after'
           except
           select before_run.table_name, before_run.mode from locks_seen before_run where before_run.label = 'before')
          added));
select pg_temp.expect('3c the body the migrated database has (the after-md5)', :'after_md5' || ' | true',
  pg_temp.body_md5() || ' | ' || ((select proc.prosrc from pg_proc proc
    where proc.oid = 'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure)
    = (select saved.body from saved_bodies saved where saved.label = 'applied'))::text);
select pg_temp.expect('3d owner, ACL, SECURITY DEFINER, volatility, settings, argument names and result as just before '
  || 'the run; both runtimes keep EXECUTE', :'settings_before_run' || ' | true | true',
  pg_temp.settings() || ' | '
  || has_function_privilege('hid_identity_runtime',
       'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)', 'EXECUTE')::text || ' | '
  || has_function_privilege('hid_schema_test_runtime',
       'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)', 'EXECUTE')::text);
select pg_temp.expect('3e 0064''s body but for the one insertion, once, right after the permission check',
  'true | true | 1',
  (select (replace(proc.prosrc, pg_temp.self_rule(), '') = (select saved.body from saved_bodies saved
                                                             where saved.label = '0064'))::text
          || ' | ' || (proc.prosrc = replace((select saved.body from saved_bodies saved where saved.label = '0064'),
                         pg_temp.permission_check(), pg_temp.permission_check() || pg_temp.self_rule()))::text
          || ' | ' || ((length(proc.prosrc) - length(replace(proc.prosrc, 'ADMIN_SELF_ROLE_CHANGE_REFUSED', '')))
                       / length('ADMIN_SELF_ROLE_CHANGE_REFUSED'))::text
     from pg_proc proc
    where proc.oid = 'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure));
select pg_temp.expect('3f the rule comes after the permission check and before the command check, the key lookup and '
  || 'the row lock; the last Super Admin guard is still there', 'true',
  (select (strpos(proc.prosrc, 'ADMIN_PERMISSION_DENIED') < strpos(proc.prosrc, 'ADMIN_SELF_ROLE_CHANGE_REFUSED')
           and strpos(proc.prosrc, 'ADMIN_SELF_ROLE_CHANGE_REFUSED') < strpos(proc.prosrc, 'ADMIN_INVALID_ROLE_COMMAND')
           and strpos(proc.prosrc, 'ADMIN_SELF_ROLE_CHANGE_REFUSED')
               < strpos(proc.prosrc, 'from auth.admin_command_idempotency')
           and strpos(proc.prosrc, 'ADMIN_SELF_ROLE_CHANGE_REFUSED') < strpos(proc.prosrc, 'for update')
           and proc.prosrc like '%hid.platform.last-super-admin%'
           and proc.prosrc like '%''ADMIN_LAST_SUPER_ADMIN''%')::text
     from pg_proc proc
    where proc.oid = 'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure));
:runNoself
select pg_temp.expect('3g a second run: already applied', '55000 noself: already applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));

-- 4. The function as an administrator calls it. Two Super Admins (a and b), an account with no platform role
-- (ordinary) and a target with none.
insert into auth.accounts (id, subject, email, status) values
  ('7a000000-0000-4000-8000-00000000000a', 'noself-suite:admin-a', 'noself-admin-a@example.test', 'active'),
  ('7a000000-0000-4000-8000-00000000000b', 'noself-suite:admin-b', 'noself-admin-b@example.test', 'active'),
  ('7a000000-0000-4000-8000-00000000000c', 'noself-suite:ordinary', 'noself-ordinary@example.test', 'active'),
  ('7a000000-0000-4000-8000-00000000000d', 'noself-suite:target', 'noself-target@example.test', 'active');
insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason) values
  ('7b000000-0000-4000-8000-00000000000a', '7a000000-0000-4000-8000-00000000000a', 'platform_super_admin', 'platform',
   'Synthetic Super Admin a for the no-self suite'),
  ('7b000000-0000-4000-8000-00000000000b', '7a000000-0000-4000-8000-00000000000b', 'platform_super_admin', 'platform',
   'Synthetic Super Admin b for the no-self suite');
\set admin_a '7a000000-0000-4000-8000-00000000000a'
\set admin_b '7a000000-0000-4000-8000-00000000000b'
\set target '7a000000-0000-4000-8000-00000000000d'
-- The actor, as identity-api binds it for the transaction.
create function pg_temp.bind(subject text) returns void language sql as $$
  select set_config('app.actor_subject', coalesce(subject, ''), true);
$$;
-- One command at the account's current version: its answer, or its refusal (SQLSTATE and message).
create function pg_temp.change(for_account uuid, role_name text, change_kind text, reason_text text, key_text text,
                               digest_text text) returns text language plpgsql as $$
declare
  answer_row record;
begin
  select * into answer_row from auth.admin_change_platform_role(for_account,
    (select account_row.row_version from auth.accounts account_row where account_row.id = for_account),
    role_name, change_kind, reason_text, key_text, digest_text::character(64));
  return 'active ' || answer_row.active || ', version ' || answer_row.account_version || ', replayed '
         || answer_row.replayed;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
-- What a command could have written for an account: its role rows (all, and active), its version, and the
-- commands recorded with it as the actor.
create function pg_temp.footprint(for_account uuid) returns text language sql as $$
  select (select count(*) from auth.account_roles assignment where assignment.account_id = for_account) || ' role rows ('
      || (select count(*) from auth.account_roles assignment
           where assignment.account_id = for_account and assignment.revoked_at is null) || ' active), version '
      || (select account_row.row_version from auth.accounts account_row where account_row.id = for_account) || ', '
      || (select count(*) from auth.admin_command_idempotency command where command.actor_account_id = for_account)
      || ' commands';
$$;

-- Each command runs in a statement of its own (\gset), so what it wrote is read by the next one.

select pg_temp.bind('noself-suite:admin-a');
select pg_temp.footprint(:'admin_a') as footprint_a \gset
select pg_temp.change(:'admin_a', 'support_admin', 'grant', 'Self grant of a platform role', 'noself-suite-self-grant',
  repeat('1', 64)) as answer \gset
select pg_temp.expect('4a a Super Admin grants a role to itself: refused, nothing written',
  :'self_refused' || ' | ' || :'footprint_a', :'answer' || ' | ' || pg_temp.footprint(:'admin_a'));
select pg_temp.change(:'admin_a', 'platform_super_admin', 'revoke', 'Self revoke of a platform role',
  'noself-suite-self-revoke', repeat('2', 64)) as answer \gset
select pg_temp.expect('4b a Super Admin revokes its own Super Admin role (another remains): refused, nothing written',
  :'self_refused' || ' | ' || :'footprint_a', :'answer' || ' | ' || pg_temp.footprint(:'admin_a'));
select string_agg(distinct answers.answer, ' / ') as answer
  from (select pg_temp.change(:'admin_a', code, kind, 'Self change of every role code',
                 'noself-suite-every-' || code || '-' || kind, repeat('3', 64)) as answer
          from unnest(array['platform_super_admin', 'platform_operations_admin', 'identity_review_admin',
                            'facility_review_admin', 'security_auditor', 'support_admin', 'platform_admin',
                            'unknown_role']) code,
               unnest(array['grant', 'revoke', 'promote']) kind
        union all
        select pg_temp.change(:'admin_a', 'support_admin', 'grant', 'short', 'noself-suite-short', repeat('3', 64)))
       answers \gset
select pg_temp.expect('4c every role code, grant and revoke (and an unknown code, action or short reason): the same '
  || 'refusal, nothing written', :'self_refused' || ' | ' || :'footprint_a',
  :'answer' || ' | ' || pg_temp.footprint(:'admin_a'));
-- A replay: a key the caller used for another account's change, sent again for a change to itself, with the same
-- digest and with another.
select pg_temp.change(:'target', 'support_admin', 'grant', 'Grant to another account', 'noself-suite-key-used',
  repeat('4', 64)) as answer \gset
select pg_temp.expect('4d a grant to another account under a new key works',
  'active true, version 2, replayed false', :'answer');
select pg_temp.footprint(:'admin_a') as footprint_a \gset
select pg_temp.change(:'admin_a', 'support_admin', 'grant', 'Grant to another account', 'noself-suite-key-used',
  repeat('4', 64)) || ' | '
  || pg_temp.change(:'admin_a', 'support_admin', 'grant', 'Grant to another account', 'noself-suite-key-used',
  repeat('5', 64)) as answer \gset
select pg_temp.expect('4e that key sent again for a change to the caller itself, same digest and another: refused, '
  || 'not replayed', :'self_refused' || ' | ' || :'self_refused' || ' | ' || :'footprint_a',
  :'answer' || ' | ' || pg_temp.footprint(:'admin_a'));
-- A self change made while the function had 0064's body (the rule taken away for it), then replayed with its key
-- and digest once the file has applied again.
select pg_temp.drop_rule();
select pg_temp.change(:'admin_a', 'support_admin', 'grant', 'Self grant before the rule', 'noself-suite-self-before',
  repeat('6', 64)) as answer \gset
select pg_temp.expect('4f under 0064''s body a Super Admin could grant itself a role',
  'active true, version 2, replayed false', :'answer');
:runNoself
select pg_temp.expect('4g the file applies again', 'applied | ' || :'after_md5',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.body_md5());
select pg_temp.footprint(:'admin_a') as footprint_a \gset
select pg_temp.change(:'admin_a', 'support_admin', 'grant', 'Self grant before the rule', 'noself-suite-self-before',
  repeat('6', 64)) as answer \gset
select pg_temp.expect('4h the replay of that self change, same key and digest: refused; the earlier grant stays',
  :'self_refused' || ' | ' || :'footprint_a' || ' | 1',
  :'answer' || ' | ' || pg_temp.footprint(:'admin_a') || ' | '
  || (select count(*) from auth.account_roles assignment
       where assignment.account_id = :'admin_a' and assignment.role_code = 'support_admin'
         and assignment.revoked_at is null)::text);
-- Callers without platform.role.manage, and a null account.
select pg_temp.bind('noself-suite:ordinary');
select pg_temp.change('7a000000-0000-4000-8000-00000000000c', 'support_admin', 'grant', 'Unauthorised self grant',
  'noself-suite-ordinary', repeat('7', 64)) as answer \gset
select pg_temp.expect('4i an account with no platform role changes its own roles: ADMIN_PERMISSION_DENIED first',
  '42501 ADMIN_PERMISSION_DENIED', :'answer');
select pg_temp.bind(null);
select pg_temp.change(:'admin_a', 'support_admin', 'grant', 'Grant with no actor bound', 'noself-suite-no-actor',
  repeat('7', 64)) as answer \gset
select pg_temp.expect('4j no actor bound: ADMIN_PERMISSION_DENIED', '42501 ADMIN_PERMISSION_DENIED', :'answer');
select pg_temp.bind('noself-suite:admin-a');
select pg_temp.change(null, 'support_admin', 'grant', 'Grant to no account', 'noself-suite-null', repeat('8', 64))
  as answer \gset
select pg_temp.expect('4k a null account: ADMIN_ACCOUNT_NOT_FOUND, as before', 'P0002 ADMIN_ACCOUNT_NOT_FOUND',
  :'answer');
-- Another account: a grant and a revoke, each replayed.
select pg_temp.change(:'target', 'security_auditor', 'grant', 'Grant of the auditor role', 'noself-suite-grant',
  repeat('9', 64)) as answer \gset
select pg_temp.expect('4l a grant to another account: written, given by the caller, the version bumped',
  'active true, version 3, replayed false | 1 | 3',
  :'answer' || ' | '
  || (select count(*) from auth.account_roles assignment
       where assignment.account_id = :'target' and assignment.role_code = 'security_auditor'
         and assignment.revoked_at is null and assignment.granted_by = :'admin_a')::text || ' | '
  || (select account_row.row_version from auth.accounts account_row where account_row.id = :'target')::text);
select pg_temp.footprint(:'target') as footprint_target \gset
select pg_temp.change(:'target', 'security_auditor', 'grant', 'Grant of the auditor role', 'noself-suite-grant',
  repeat('9', 64)) as answer \gset
select pg_temp.expect('4m its replay: replayed, nothing written',
  'active true, version 3, replayed true | ' || :'footprint_target',
  :'answer' || ' | ' || pg_temp.footprint(:'target'));
select pg_temp.change(:'target', 'security_auditor', 'revoke', 'Revoke of the auditor role', 'noself-suite-revoke',
  repeat('a', 64)) as answer \gset
select pg_temp.expect('4n a revoke from another account: taken by the caller, the version bumped',
  'active false, version 4, replayed false | 1 | 4',
  :'answer' || ' | '
  || (select count(*) from auth.account_roles assignment
       where assignment.account_id = :'target' and assignment.role_code = 'security_auditor'
         and assignment.revoked_at is not null and assignment.revoked_by = :'admin_a')::text || ' | '
  || (select account_row.row_version from auth.accounts account_row where account_row.id = :'target')::text);
select pg_temp.footprint(:'target') as footprint_target \gset
select pg_temp.change(:'target', 'security_auditor', 'revoke', 'Revoke of the auditor role', 'noself-suite-revoke',
  repeat('a', 64)) as answer \gset
select pg_temp.expect('4o its replay: replayed, nothing written',
  'active false, version 4, replayed true | ' || :'footprint_target',
  :'answer' || ' | ' || pg_temp.footprint(:'target'));
select pg_temp.change(:'admin_b', 'platform_super_admin', 'revoke', 'Revoke of the other Super Admin',
  'noself-suite-revoke-admin', repeat('b', 64)) as answer \gset
select pg_temp.expect('4p another administrator''s Super Admin role revoked: the guard passes, as the caller remains',
  'active false, version 2, replayed false | 1',
  :'answer' || ' | '
  || (select count(*) from auth.account_roles assignment
       where assignment.account_id = :'admin_b' and assignment.role_code = 'platform_super_admin'
         and assignment.revoked_at is not null and assignment.revoked_by = :'admin_a')::text);
select pg_temp.bind('noself-suite:admin-b');
select pg_temp.change(:'admin_a', 'platform_super_admin', 'revoke', 'Revoke after losing the role',
  'noself-suite-after', repeat('c', 64)) as answer \gset
select pg_temp.expect('4q in one session b, its role taken, cannot then take a''s: ADMIN_PERMISSION_DENIED, not the '
  || 'guard', '42501 ADMIN_PERMISSION_DENIED', :'answer');
-- The last Super Admin guard in one session. For this transaction every other account holding platform_super_admin
-- or platform_admin is disabled until tomorrow (a is then the only active Super Admin; 4p took b's role), and
-- support_admin is lent platform.role.manage. The target (support_admin since 4d) then revokes a's role.
update auth.accounts account_row set disabled_until = clock_timestamp() + interval '1 day'
 where account_row.id <> :'admin_a'
   and exists (select 1 from auth.account_roles assignment
                where assignment.account_id = account_row.id and assignment.scope_type = 'platform'
                  and assignment.revoked_at is null
                  and assignment.role_code in ('platform_super_admin', 'platform_admin'));
insert into auth.role_permissions (role_code, permission_code) values ('support_admin', 'platform.role.manage');
create function pg_temp.active_super_admins() returns bigint language sql as $$
  select count(distinct account_row.id)
    from auth.accounts account_row
    join auth.account_roles assignment on assignment.account_id = account_row.id
   where assignment.scope_type = 'platform' and assignment.revoked_at is null
     and assignment.role_code in ('platform_super_admin', 'platform_admin') and account_row.status = 'active'
     and (account_row.disabled_until is null or account_row.disabled_until <= current_timestamp);
$$;
select pg_temp.bind('noself-suite:target');
select pg_temp.footprint(:'admin_a') as footprint_a \gset
select pg_temp.change(:'admin_a', 'platform_super_admin', 'revoke', 'Revoke of the last Super Admin',
  'noself-suite-last', repeat('d', 64)) as answer \gset
select pg_temp.expect('4r another account revokes the last active Super Admin''s role: ADMIN_LAST_SUPER_ADMIN, '
  || 'nothing written', '23514 ADMIN_LAST_SUPER_ADMIN | ' || :'footprint_a' || ' | 1',
  :'answer' || ' | ' || pg_temp.footprint(:'admin_a') || ' | ' || pg_temp.active_super_admins()::text);

rollback;
