-- 0209 the no-self-grant rule: auth.admin_change_platform_role refuses a
-- change to the caller's own platform roles. Written on
-- feature/no-self-platform-role at staging 9cff1f1a (0001-0165) as
-- provisional 0209, the number CHW-1 held before it became 0174; it closes up
-- at integration. No migration number appears inside the function body, so
-- renumbering keeps its md5. The declaration in
-- config/production-schema-compatibility.json is not part of this file.
--
-- Why: the owner's decision of 7 December 2026, relayed by the coordinator:
-- "Add the no-self-grant rule to auth.admin_change_platform_role: refuse when
-- the actor is the target. It's its own small item." It lands before EARN-1
-- E2 opens the partner screens.
--
-- WHAT IT DOES (nothing else)
-- auth.admin_change_platform_role(uuid, bigint, text, text, text, text, char)
-- (0064) gains one rule, inserted right after its permission check (the block
-- that raises 42501 ADMIN_PERMISSION_DENIED), and nothing else changes:
--   if requested_account_id = actor_account then
--     raise exception using errcode = '42501', message = 'ADMIN_SELF_ROLE_CHANGE_REFUSED';
--   end if;
-- A caller without platform.role.manage still gets ADMIN_PERMISSION_DENIED
-- first. A change to the caller's own account is refused for a grant and for a
-- revoke, for every role code. It is refused before the command is checked,
-- before its idempotency key is looked up (so a replay of a self change is
-- refused too) and before the account row is locked. A null account falls
-- through as before (ADMIN_ACCOUNT_NOT_FOUND). Rows already written stay as
-- they are.
-- The last Super Admin guard (23514 ADMIN_LAST_SUPER_ADMIN) stays as it is.
-- With this rule it is reached only when two administrators revoke each
-- other's Super Admin role at the same time. The second waits for the first
-- to commit (at its target's account row, or else at the guard's advisory
-- lock), and then sees the first's revocation.
-- CREATE OR REPLACE from the live definition (pg_get_functiondef) with that
-- one insertion. The body is pinned before (md5 of pg_proc.prosrc
-- 887c26b3905bb2224f70b96d9dd5cef4, 0064's, measured on a copy of staging at
-- 0165) and after (63b56ecb4ddef601eaa535e986c3e0ef). Owner, ACL, SECURITY
-- DEFINER, volatility, search_path (auth, platform, pg_temp), argument names,
-- result type and grants stay as they are.
--
-- What waits for it: EARN-1 E1 (provisional 0210, on another branch)
-- replaces this function after this file. E1 is to pin the body this file
-- leaves (63b56ecb4ddef601eaa535e986c3e0ef) instead of 0064's, and keep the
-- rule.
--
-- Locks: it locks no table, so it has no NOWAIT step. Measured with pg_locks
-- before commit: the function's catalog row (and its toast), and share locks
-- on schema auth and on language plpgsql. Only another change to this function
-- (or to that schema or language) waits for it or makes it wait; the runner's
-- lock_timeout (5 s) ends such a wait (55P03 lock timeout: not a busy refusal;
-- nothing applied). A platform role command in flight does not block the
-- replacement and is not blocked by it: each call runs the body it started
-- with.
--
-- Old services on this schema: nothing they read changes. Today's identity-api
-- does not know the new message, so it answers a refused self change 503
-- ADMIN_COMMAND_UNAVAILABLE. identity-api with this change answers 403
-- SELF_ROLE_CHANGE_REFUSED. Nothing is written in either case.
--
-- Undo (not in the ledger; by hand, only if the owner signs it): restore
-- 0064's body byte for byte (md5 887c26b3905bb2224f70b96d9dd5cef4). Run CREATE
-- OR REPLACE from the live definition with the three lines taken out (the
-- post-check's reverse replacement), so owner, ACL, SECURITY DEFINER and
-- search_path stay as they are. Once E1 has applied, take the same three lines
-- out of E1's body instead.
--
-- The whole file is one statement (do $noself$), so whatever raises in it,
-- however the file is run, applies nothing:
-- 1. Preconditions (55000, or 42501 for ownership; nothing applied):
--    a. the function exists with exactly 0064's signature: argument types and
--       names, result and language;
--    b. not applied yet ("noself: already applied" when the body is at the
--       after-md5);
--    c. the body at 0064's md5;
--    d. SECURITY DEFINER and VOLATILE;
--    e. search_path auth, platform, pg_temp and no other setting;
--    f. no EXECUTE for PUBLIC, and none for any role but its owner,
--       hid_identity_runtime and hid_schema_test_runtime; theirs is EXECUTE
--       alone, from the owner, without grant option. Which of the two hold it
--       is not pinned: migrations never grant on this function, and
--       runtime-grants.sql gives both after the migrations run, so a new
--       database has neither and staging has both;
--    g. the applier owns the function or inherits from its owner (CREATE OR
--       REPLACE needs it).
-- 2. The replacement (the permission check found exactly once first).
-- 3. Post-checks: the after-md5; the new body is the old body with exactly
--    the one insertion, and the old body once it is taken out; the same
--    function, with its owner, ACL, SECURITY DEFINER, volatility, settings,
--    argument names and result as before step 2.

do $noself$
declare
  applier oid := (select role_row.oid from pg_roles role_row where role_row.rolname = current_user);
  target_signature constant text := 'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)';
  -- 0064's argument names and types, result and language.
  target_shape constant text := 'requested_account_id uuid, expected_account_version bigint, requested_role_code text, '
    || 'requested_action text, requested_reason text, requested_idempotency_key text, requested_sha256 character|'
    || 'TABLE(account_id uuid, role_code text, active boolean, account_version bigint, replayed boolean)|plpgsql';
  -- md5 of pg_proc.prosrc: 0064's body, and the body this file leaves.
  body_before_md5 constant text := '887c26b3905bb2224f70b96d9dd5cef4';
  body_after_md5 constant text := '63b56ecb4ddef601eaa535e986c3e0ef';
  search_path_setting constant text := 'search_path=auth, platform, pg_temp';
  -- The only roles but the owner that may hold EXECUTE on it.
  runtime_grantees constant text[] := array['hid_identity_runtime', 'hid_schema_test_runtime'];
  -- The permission check, exactly once in the body, and the rule that goes right after it.
  permission_check constant text := E'  if actor_account is null\n'
    || E'     or not auth.account_has_platform_permission(actor_account, ''platform.role.manage'') then\n'
    || E'    raise exception using errcode = ''42501'', message = ''ADMIN_PERMISSION_DENIED'';\n'
    || E'  end if;\n';
  self_rule constant text := E'  if requested_account_id = actor_account then\n'
    || E'    raise exception using errcode = ''42501'', message = ''ADMIN_SELF_ROLE_CHANGE_REFUSED'';\n'
    || E'  end if;\n';
  target_oid oid;
  owner_oid oid;
  before_state jsonb;
  after_state jsonb;
  old_source text;
  definition text;
  extra_grants text;
begin
  -- 1. Preconditions.
  -- a. The function with exactly 0064's signature.
  target_oid := to_regprocedure(target_signature);
  if target_oid is null
     or (select pg_get_function_arguments(proc.oid) || '|' || pg_get_function_result(proc.oid) || '|'
                || language_row.lanname
           from pg_proc proc join pg_language language_row on language_row.oid = proc.prolang
          where proc.oid = target_oid) is distinct from target_shape then
    raise exception using errcode = '55000',
      message = 'noself: auth.admin_change_platform_role(uuid, bigint, text, text, text, text, char) is missing, or '
        || 'its argument names, result or language differ from 0064''s; nothing applied';
  end if;

  -- b. Not applied yet.
  if (select md5(proc.prosrc) from pg_proc proc where proc.oid = target_oid) = body_after_md5 then
    raise exception using errcode = '55000', message = 'noself: already applied';
  end if;

  -- c. The body as 0064 made it.
  if (select md5(proc.prosrc) from pg_proc proc where proc.oid = target_oid) is distinct from body_before_md5 then
    raise exception using errcode = '55000',
      message = 'noself: auth.admin_change_platform_role''s body is not as 0064 made it; nothing applied';
  end if;

  -- d. SECURITY DEFINER and VOLATILE.
  if (select proc.prosecdef and proc.provolatile = 'v' from pg_proc proc where proc.oid = target_oid) is not true then
    raise exception using errcode = '55000',
      message = 'noself: auth.admin_change_platform_role is not SECURITY DEFINER and VOLATILE as 0064 made it; '
        || 'nothing applied';
  end if;

  -- e. search_path auth, platform, pg_temp, and no other setting.
  if (select proc.proconfig from pg_proc proc where proc.oid = target_oid) is distinct from array[search_path_setting]
  then
    raise exception using errcode = '55000',
      message = 'noself: auth.admin_change_platform_role''s settings are not search_path auth, platform, pg_temp '
        || 'alone, as 0064 set them; nothing applied';
  end if;

  -- f. EXECUTE for its owner and at most the two runtimes: EXECUTE alone, from the owner, without grant option.
  select string_agg(case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end || ':'
                    || acl.privilege_type || case when acl.is_grantable then '*' else '' end || '/'
                    || case when acl.grantor = proc.proowner then 'owner' else pg_get_userbyid(acl.grantor) end,
                    ', ' order by case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end
                                  collate "C", acl.privilege_type collate "C")
    into extra_grants
    from pg_proc proc, aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
   where proc.oid = target_oid and acl.grantee <> proc.proowner
     and (acl.grantee = 0 or acl.privilege_type <> 'EXECUTE' or acl.is_grantable or acl.grantor <> proc.proowner
          or pg_get_userbyid(acl.grantee) <> all (runtime_grantees));
  if extra_grants is not null then
    raise exception using errcode = '55000',
      message = 'noself: auth.admin_change_platform_role may be executed beyond its owner and the two runtimes '
        || '(EXECUTE alone, from the owner): ' || extra_grants || '; nothing applied';
  end if;

  -- g. Ownership: CREATE OR REPLACE needs it.
  owner_oid := (select proc.proowner from pg_proc proc where proc.oid = target_oid);
  if not (applier = owner_oid or pg_has_role(applier, owner_oid, 'USAGE')) then
    raise exception using errcode = '42501',
      message = format('noself: %s must own, or inherit from, %s, the owner of auth.admin_change_platform_role; '
        || 'nothing applied', current_user, pg_get_userbyid(owner_oid));
  end if;

  -- What the post-check compares: the body, and everything else about the function.
  select proc.prosrc,
         jsonb_build_object('owner', proc.proowner::text, 'acl', coalesce(proc.proacl::text, ''),
           'definer', proc.prosecdef, 'volatile', proc.provolatile, 'config', coalesce(proc.proconfig::text, ''),
           'arguments', pg_get_function_arguments(proc.oid), 'result', pg_get_function_result(proc.oid))
    into old_source, before_state
    from pg_proc proc where proc.oid = target_oid;

  -- 2. The live definition with the rule right after the permission check.
  definition := pg_get_functiondef(target_oid);
  if (length(definition) - length(replace(definition, permission_check, ''))) / length(permission_check) <> 1 then
    raise exception using errcode = '55000',
      message = 'noself: the permission check of auth.admin_change_platform_role is not found exactly once; '
        || 'nothing applied';
  end if;
  execute replace(definition, permission_check, permission_check || self_rule);

  -- 3. Post-checks.
  select jsonb_build_object('owner', proc.proowner::text, 'acl', coalesce(proc.proacl::text, ''),
           'definer', proc.prosecdef, 'volatile', proc.provolatile, 'config', coalesce(proc.proconfig::text, ''),
           'arguments', pg_get_function_arguments(proc.oid), 'result', pg_get_function_result(proc.oid))
    into after_state
    from pg_proc proc where proc.oid = target_oid;
  if to_regprocedure(target_signature) is distinct from target_oid
     or (select md5(proc.prosrc) from pg_proc proc where proc.oid = target_oid) is distinct from body_after_md5
     or (select proc.prosrc from pg_proc proc where proc.oid = target_oid)
        is distinct from replace(old_source, permission_check, permission_check || self_rule)
     or (select replace(proc.prosrc, self_rule, '') from pg_proc proc where proc.oid = target_oid)
        is distinct from old_source
     or after_state is distinct from before_state then
    raise exception using errcode = '55000', message = 'noself: post-check failed: auth.admin_change_platform_role';
  end if;

  raise notice 'noself: auth.admin_change_platform_role refuses a change to the caller''s own platform roles '
    '(42501 ADMIN_SELF_ROLE_CHANGE_REFUSED).';
end
$noself$;
