-- EARN-1 E1 (Partner Hub, provisional 0210): the partner codes and roles, the
-- schema partner, and the platform role command that can give the two roles.
-- Written on feature/earn1-partner-codes at staging-novu-ci-20261005 f1c068f9
-- (0001-0164 applied); since 9 Dec it also holds staging 9cff1f1a (0165) and
-- the no-self-grant rule's provisional 0209, which it applies after. The
-- number is provisional: EARN-1 holds the block
-- 0210-0214 for E1-E5 on #258 and is renumbered at integration, in release
-- order (docs/PARTNER_HUB_CONTRACT.md, section 16, Q-R3). No number appears
-- in this file's DO tag, refusals, correlation id, source system, audit
-- details, pins or preconditions: renumbering renames the file and changes
-- only the comments that name its number (the header's first lines and the
-- undo note's file name), and so the sha256; no statement changes. The declaration in config/production-schema-compatibility.json
-- stays as it is until the owner signs this file.
--
-- Owner decisions, verbatim: "EARN-1: I approve Q-O1–Q-O13 at the recommended
-- options." Q-O4 A: platform_super_admin holds all three partner codes; new
-- grantable roles partner_admin (read, manage) and partner_finance_admin (read,
-- ledger). The contract (docs/PARTNER_HUB_CONTRACT.md, merged in #360) is what
-- this builds: 4.2 (codes, roles, rows, the command) and 5.1 (the schema and
-- its USAGE grant).
--
-- WHAT IT DOES (nothing else)
-- P1 schema partner, owned by the applier, no privilege for PUBLIC;
--    USAGE for hid_identity_runtime and hid_schema_test_runtime, each only
--    where the role exists (runtime-grants.sql gives the same at the end of
--    the file). Nothing is created in it here: E2-E5 add its tables and
--    functions. Calling a function in a schema needs USAGE on it even when the
--    function is SECURITY DEFINER; without it identity-api's start-up probe
--    to_regprocedure('partner.session_member(uuid)') raises 42501 (5.1).
-- P2 auth.permissions: three codes, with the contract's text:
--      platform.partner.read    Read every partner network, ledger,
--                               acceptance and report
--      platform.partner.manage  Manage partner members, invitations,
--                               services, categories, commission rules, leads
--                               and customer links, agreements and settings
--      platform.partner.ledger  Preview and record partner transactions,
--                               adjustments, payments and reversals (nothing
--                               is imported: Q-O8 A, 7 Dec)
-- P3 auth.roles: partner_admin ("Partner administrator: manages the partner
--    network and its configuration; records no money") and
--    partner_finance_admin ("Partner finance administrator: records partner
--    transactions, adjustments and payments; changes no configuration").
-- P4 auth.role_permissions: nine rows, exactly 4.2's:
--      platform_super_admin   platform.partner.read, .manage, .ledger
--      partner_admin          platform.admin.access, platform.partner.read,
--                             platform.partner.manage
--      partner_finance_admin  platform.admin.access, platform.partner.read,
--                             platform.partner.ledger
--    platform_super_admin's platform.admin.access row (0027) is not touched,
--    and no other role's row changes. platform_admin gets no partner code
--    (Q-O4 A names platform_super_admin only). No account is given either
--    role.
-- P5 auth.admin_change_platform_role (0064, with the no-self-grant rule of
--    the provisional 0209) can give and take the two roles: its allowed list
--    ('platform_super_admin', 'platform_operations_admin',
--    'identity_review_admin', 'facility_review_admin', 'security_auditor',
--    'support_admin') gains 'partner_admin' and 'partner_finance_admin' at its
--    end, on a new line, and nothing else changes. The no-self-grant rule
--    stays exactly as 0209 left it, its three lines right after the
--    permission check, so a change to the caller's own platform roles, these
--    two included, is still refused (42501 ADMIN_SELF_ROLE_CHANGE_REFUSED).
--    platform_admin stays refused (22023 ADMIN_INVALID_ROLE_COMMAND). The
--    live body is pinned before (md5 of pg_proc.prosrc
--    63b56ecb4ddef601eaa535e986c3e0ef, 0064's body with the rule, as 0209
--    leaves it) and after (a693c58d8234a3cc801cb84df7048b42), and the
--    command is the live definition (pg_get_functiondef) with exactly that
--    one insertion, run as CREATE OR REPLACE with the same signature, so its
--    owner, ACL, SECURITY DEFINER, volatility and search_path (auth, platform,
--    pg_temp) stay as they are; both are pinned too. Until identity-api
--    widens PlatformRoleCommandDto (L2), the route refuses both roles with
--    400 before it calls the function.
-- P6 audit.events, as the system actor (no account, membership, facility or
--    patient), correlation earn1-partner-codes, source hid-earn1, provenance
--    migration: one auth.permission.add per code (resource permission), one
--    auth.role.add per role (resource role) and one auth.role-permission.add
--    per row (resource role-permission, <role>/<code>): 14 rows. Details hold
--    the codes and the decision, never a name.
--
-- Locks, taken first, NOWAIT, in one attempt made up to 50 times 100 ms apart
-- (about 5 seconds), so the file never waits for one of its locks while
-- holding the others; then 55P03 "earn1a: ... stayed busy for 5 seconds;
-- nothing applied; run the release again at a quieter time". When this
-- transaction already holds an earlier migration's locks that stop other
-- sessions (the runner's dry run applies every pending file in one
-- transaction), one attempt, no sleep ("... so it does not wait; nothing
-- applied; ..."). Measured with pg_locks before commit
-- (partner-codes-migration.integration.sql compares them):
--   SHARE ROW EXCLUSIVE: auth.roles, auth.permissions, auth.role_permissions
--     (other writers of the role table wait; every reader, each request's
--     permission check included, goes on);
--   ROW EXCLUSIVE: audit.events (the audit rows);
--   ROW SHARE: auth.accounts, identity.staff_facility_memberships,
--     identity.organizations, identity.facilities, identity.patients (the
--     audit rows' foreign key checks open every table they reference).
-- Besides tables it locks only indexes, the audit rows' identity sequence, the
-- new schema and the replaced function's catalog row. Those waits (and a row
-- of auth.roles or auth.permissions another session holds FOR UPDATE, which
-- the new rows' foreign key checks meet) are not NOWAIT: the runner's
-- lock_timeout (5 s) ends each (55P03 lock timeout: not a busy refusal;
-- nothing applied). A platform role command in flight does not block the
-- replacement and is not blocked by it: each call runs the body it started
-- with.
--
-- Old services on this schema: nothing they read changes. Release K's
-- identity-api refuses the two roles in PlatformRoleCommandDto (400) and never
-- probes schema partner. The admin session and every admin route need
-- platform.admin.access, which both roles hold, so an account given only a
-- new role reaches what that code alone gives (4.2: the admin session, the
-- overview counts, OCR usage reads, the maintenance and portal bypass on every
-- host but earn.) and nothing partner-specific until E2-E5 and L2 serve it.
--
-- Undo (not in the ledger; docs/rollback/0210_partner_codes_and_schema.md;
-- by hand, only if the owner signs it, and only before E2): revoke any
-- assignment of the two roles, restore auth.admin_change_platform_role from
-- its pinned body (the reverse replacement), delete the nine rows, the two
-- roles and the three codes, and drop schema partner (empty, RESTRICT). The
-- audit rows stay (audit.events is append-only).
--
-- The whole file is one statement (do $earn1a$), so whatever raises in it,
-- however the file is run, applies nothing:
-- 0. The locks (above).
-- 1. Preconditions (55000, or 42501 for ownership; nothing applied):
--    a. not applied yet: "earn1a: already applied" when everything it leaves
--       is there (schema partner, the three codes and two roles active, the
--       nine rows, the function's new body, the 14 audit rows), whatever
--       other files have added since; "earn1a: ... not in the reviewed state"
--       when schema partner, a code, a role, a row of either new role or an
--       audit row of this file's correlation exists otherwise (so a re-apply
--       after the undo note, which keeps the 14 audit rows, refuses here);
--    b. auth.admin_change_platform_role exactly as the no-self-grant rule
--       left it (0064's function with that rule): the body's md5, SECURITY
--       DEFINER, volatile, search_path (0064's), the role list once in it,
--       and no EXECUTE for PUBLIC or for any role but
--       hid_identity_runtime and hid_schema_test_runtime. Which of those two
--       hold it is not pinned: migrations never grant on this function, and
--       runtime-grants.sql gives both after the migrations run, so a new
--       database applies E1 with neither (live has both);
--    c. platform.admin.access active, and platform_super_admin active and
--       holding it (0027);
--    d. the applier owns the function, or inherits from and can SET ROLE to
--       its owner (CREATE OR REPLACE needs it); the applier may create a
--       schema in this database.
-- 2. P1-P6.
-- 3. Post-checks: the nine rows exactly; every other row of the role table
--    exactly as before step 2 (compared row by row within this transaction,
--    never with a pinned count, so another lane's rows landing first do not
--    break it); no other row names a new code or role; the function's body,
--    owner, attributes and ACL (as read before step 2); schema partner's
--    owner and ACL; the 14 audit rows.

do $earn1a$
declare
  attempt integer := 0;
  holding boolean := exists (
    select 1 from pg_locks held
      join pg_class relation on relation.oid = held.relation
      join pg_namespace namespace on namespace.oid = relation.relnamespace
     where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
       and held.database = (select database_row.oid from pg_database database_row
                             where database_row.datname = current_database())
       and held.mode in ('ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock')
       and namespace.nspname <> 'migration');
  applier oid := (select role_row.oid from pg_roles role_row where role_row.rolname = current_user);
  correlation constant text := 'earn1-partner-codes';
  decision constant text := 'Q-O4 A (owner, EARN-1: "I approve Q-O1–Q-O13 at the recommended options")';
  reason_text constant text := 'EARN-1 Partner Hub, owner decision Q-O4 A: the partner codes and roles';
  command constant text := 'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)';
  body_before_md5 constant text := '63b56ecb4ddef601eaa535e986c3e0ef';
  body_after_md5 constant text := 'a693c58d8234a3cc801cb84df7048b42';
  list_before constant text := '''security_auditor'', ''support_admin'')';
  list_after constant text := '''security_auditor'', ''support_admin'',' || chr(10)
    || '      ''partner_admin'', ''partner_finance_admin'')';
  -- prosecdef|provolatile|proconfig, and the only roles but the owner that may hold EXECUTE on it.
  command_settings constant text := 'true|v|search_path=auth, platform, pg_temp';
  command_grantees constant text[] := array['hid_identity_runtime', 'hid_schema_test_runtime'];
  new_codes constant jsonb := '[
    ["platform.partner.read", "Read every partner network, ledger, acceptance and report"],
    ["platform.partner.manage", "Manage partner members, invitations, services, categories, commission rules, leads and customer links, agreements and settings"],
    ["platform.partner.ledger", "Preview and record partner transactions, adjustments, payments and reversals"]
  ]';
  new_roles constant jsonb := '[
    ["partner_admin", "Partner administrator: manages the partner network and its configuration; records no money"],
    ["partner_finance_admin", "Partner finance administrator: records partner transactions, adjustments and payments; changes no configuration"]
  ]';
  new_rows constant text :=
    'partner_admin platform.admin.access,partner_admin platform.partner.manage,partner_admin platform.partner.read,'
    || 'partner_finance_admin platform.admin.access,partner_finance_admin platform.partner.ledger,'
    || 'partner_finance_admin platform.partner.read,platform_super_admin platform.partner.ledger,'
    || 'platform_super_admin platform.partner.manage,platform_super_admin platform.partner.read';
  usage_roles constant text[] := array['hid_identity_runtime', 'hid_schema_test_runtime'];
  command_oid oid;
  command_before text;
  definition text;
  rows_before text;
  granted_to text[] := array[]::text[];
  runtime_role text;
  missing text;
begin
  -- 0. The locks, NOWAIT.
  loop
  attempt := attempt + 1;
  begin
  lock table auth.roles, auth.permissions, auth.role_permissions in share row exclusive mode nowait;
  lock table audit.events in row exclusive mode nowait;
  lock table auth.accounts, identity.staff_facility_memberships, identity.organizations, identity.facilities,
             identity.patients
    in row share mode nowait;
  exit;
  exception when lock_not_available then
    if holding then
      raise exception using errcode = '55P03',
        message = 'earn1a: the role table, audit events or a table the audit rows reference is busy, and this '
          || 'transaction already holds an earlier migration''s locks, so it does not wait; nothing applied; run the '
          || 'release again at a quieter time';
    end if;
    if attempt >= 50 then
      raise exception using errcode = '55P03',
        message = 'earn1a: the role table, audit events or a table the audit rows reference stayed busy for 5 '
          || 'seconds; nothing applied; run the release again at a quieter time';
    end if;
    perform pg_sleep(0.1);
  end;
  end loop;

  -- 1. Preconditions.
  -- a. Not applied yet.
  command_oid := to_regprocedure(command);
  if to_regnamespace('partner') is not null
     or exists (select 1 from auth.permissions
                 where code in (select value->>0 from jsonb_array_elements(new_codes)))
     or exists (select 1 from auth.roles where code in (select value->>0 from jsonb_array_elements(new_roles)))
     or exists (select 1 from auth.role_permissions
                 where role_code in (select value->>0 from jsonb_array_elements(new_roles))
                    or permission_code in (select value->>0 from jsonb_array_elements(new_codes)))
     or exists (select 1 from audit.events event_row where event_row.correlation_id = correlation) then
    if to_regnamespace('partner') is not null
       and (select count(*) from auth.permissions
             where code in (select value->>0 from jsonb_array_elements(new_codes)) and active) = 3
       and (select count(*) from auth.roles
             where code in (select value->>0 from jsonb_array_elements(new_roles)) and active) = 2
       and (select string_agg(grant_row.role_code || ' ' || grant_row.permission_code, ','
                              order by grant_row.role_code collate "C", grant_row.permission_code collate "C")
              from auth.role_permissions grant_row
             where grant_row.role_code in (select value->>0 from jsonb_array_elements(new_roles))
                or grant_row.permission_code in (select value->>0 from jsonb_array_elements(new_codes)))
           = new_rows
       and (select md5(proc.prosrc) from pg_proc proc where proc.oid = command_oid) = body_after_md5
       and (select count(*) from audit.events event_row where event_row.correlation_id = correlation) = 14 then
      raise exception using errcode = '55000', message = 'earn1a: already applied';
    end if;
    raise exception using errcode = '55000',
      message = 'earn1a: the role table is not in the reviewed state (schema partner, a partner code or role, a '
        || 'row of one, or an audit row of this file, exists with other content than this file leaves); nothing applied';
  end if;

  -- b. The platform role command as the no-self-grant rule left it.
  if command_oid is null
     or (select md5(proc.prosrc) from pg_proc proc where proc.oid = command_oid) is distinct from body_before_md5 then
    raise exception using errcode = '55000',
      message = 'earn1a: auth.admin_change_platform_role is missing or not as the no-self-grant rule left it; '
        || 'nothing applied';
  end if;
  select proc.prosecdef::text || '|' || proc.provolatile::text || '|'
         || coalesce(array_to_string(proc.proconfig, ';'), '') || '|' || pg_get_userbyid(proc.proowner) || '|'
         || coalesce(array_to_string(proc.proacl, ','), '')
    into command_before from pg_proc proc where proc.oid = command_oid;
  if split_part(command_before, '|', 1) || '|' || split_part(command_before, '|', 2) || '|'
       || split_part(command_before, '|', 3) is distinct from command_settings
     or exists (select 1 from pg_proc proc,
                       aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                 where proc.oid = command_oid and acl.grantee <> proc.proowner
                   and (acl.grantee = 0 or acl.privilege_type <> 'EXECUTE' or acl.is_grantable
                        or pg_get_userbyid(acl.grantee) <> all (command_grantees))) then
    raise exception using errcode = '55000',
      message = 'earn1a: auth.admin_change_platform_role''s SECURITY DEFINER, volatility or search_path differs '
        || 'from 0064''s, or a role other than its owner and the two runtimes may execute it; nothing applied';
  end if;
  definition := pg_get_functiondef(command_oid);
  if (length(definition) - length(replace(definition, list_before, ''))) / length(list_before) <> 1 then
    raise exception using errcode = '55000',
      message = 'earn1a: auth.admin_change_platform_role''s role list is not found exactly once; nothing applied';
  end if;

  -- c. The admin code and the super admin's row (0027).
  if not exists (select 1 from auth.permissions where code = 'platform.admin.access' and active)
     or not exists (select 1 from auth.roles where code = 'platform_super_admin' and active)
     or not exists (select 1 from auth.role_permissions
                     where role_code = 'platform_super_admin' and permission_code = 'platform.admin.access') then
    raise exception using errcode = '55000',
      message = 'earn1a: platform.admin.access, or platform_super_admin holding it, is missing or inactive; '
        || 'nothing applied';
  end if;

  -- d. Ownership.
  if not (applier = (select proc.proowner from pg_proc proc where proc.oid = command_oid)
          or (pg_has_role(applier, (select proc.proowner from pg_proc proc where proc.oid = command_oid), 'USAGE')
              and pg_has_role(applier, (select proc.proowner from pg_proc proc where proc.oid = command_oid), 'SET')))
  then
    raise exception using errcode = '42501',
      message = format('earn1a: %s must own, or inherit from and be able to SET ROLE to, %s, the owner of '
        || 'auth.admin_change_platform_role; nothing applied', current_user,
        pg_get_userbyid((select proc.proowner from pg_proc proc where proc.oid = command_oid)));
  end if;
  if not has_database_privilege(applier, current_database(), 'CREATE') then
    raise exception using errcode = '42501',
      message = format('earn1a: %s may not create a schema in this database; nothing applied', current_user);
  end if;

  select string_agg(grant_row.role_code || ' ' || grant_row.permission_code || ' ' || grant_row.granted_at::text, ','
                    order by grant_row.role_code collate "C", grant_row.permission_code collate "C")
    into rows_before from auth.role_permissions grant_row;

  -- 2. P1 the schema and its USAGE grant, each runtime only where it exists.
  create schema partner;
  revoke all on schema partner from public;
  comment on schema partner is
    'EARN-1 Partner Hub (docs/PARTNER_HUB_CONTRACT.md, section 5). Tables are read and written only by its SECURITY '
    'DEFINER functions.';
  foreach runtime_role in array usage_roles loop
    if exists (select 1 from pg_roles where rolname = runtime_role) then
      execute format('grant usage on schema partner to %I', runtime_role);
      granted_to := granted_to || runtime_role;
    end if;
  end loop;

  -- P2 the codes, P3 the roles, P4 the rows.
  insert into auth.permissions (code, description)
  select value->>0, value->>1 from jsonb_array_elements(new_codes);
  insert into auth.roles (code, description)
  select value->>0, value->>1 from jsonb_array_elements(new_roles);
  insert into auth.role_permissions (role_code, permission_code)
  select split_part(item, ' ', 1), split_part(item, ' ', 2) from unnest(string_to_array(new_rows, ',')) row_item(item);

  -- P5 the platform role command: the live definition with the two roles added to its list.
  execute replace(definition, list_before, list_after);

  -- P6 the audit rows.
  insert into audit.events (correlation_id, actor_type, action, outcome, resource_type, resource_id, purpose_of_use,
    reason, provenance, source_system, details)
  select correlation, 'system', 'auth.permission.add', 'success', 'permission', value->>0, 'healthcare-operations',
         reason_text, 'migration', 'hid-earn1',
         jsonb_build_object('permissionCode', value->>0, 'change', 'EARN-1 E1', 'decision', decision)
    from jsonb_array_elements(new_codes);
  insert into audit.events (correlation_id, actor_type, action, outcome, resource_type, resource_id, purpose_of_use,
    reason, provenance, source_system, details)
  select correlation, 'system', 'auth.role.add', 'success', 'role', value->>0, 'healthcare-operations', reason_text,
         'migration', 'hid-earn1', jsonb_build_object('roleCode', value->>0, 'change', 'EARN-1 E1', 'decision', decision)
    from jsonb_array_elements(new_roles);
  insert into audit.events (correlation_id, actor_type, action, outcome, resource_type, resource_id, purpose_of_use,
    reason, provenance, source_system, details)
  select correlation, 'system', 'auth.role-permission.add', 'success', 'role-permission',
         split_part(item, ' ', 1) || '/' || split_part(item, ' ', 2), 'healthcare-operations', reason_text, 'migration',
         'hid-earn1', jsonb_build_object('roleCode', split_part(item, ' ', 1), 'permissionCode', split_part(item, ' ', 2),
           'change', 'EARN-1 E1', 'decision', decision)
    from unnest(string_to_array(new_rows, ',')) row_item(item)
   order by item collate "C";

  -- 3. Post-checks.
  if (select string_agg(grant_row.role_code || ' ' || grant_row.permission_code, ','
                        order by grant_row.role_code collate "C", grant_row.permission_code collate "C")
        from auth.role_permissions grant_row
       where grant_row.role_code in (select value->>0 from jsonb_array_elements(new_roles))
          or grant_row.permission_code in (select value->>0 from jsonb_array_elements(new_codes)))
     is distinct from new_rows
     or (select string_agg(grant_row.role_code || ' ' || grant_row.permission_code || ' ' || grant_row.granted_at::text,
                           ',' order by grant_row.role_code collate "C", grant_row.permission_code collate "C")
           from auth.role_permissions grant_row
          where (grant_row.role_code || ' ' || grant_row.permission_code) <> all (string_to_array(new_rows, ',')))
        is distinct from rows_before
     or (select count(*) from auth.permissions
          where code in (select value->>0 from jsonb_array_elements(new_codes)) and active) <> 3
     or (select count(*) from auth.roles
          where code in (select value->>0 from jsonb_array_elements(new_roles)) and active) <> 2 then
    raise exception using errcode = '55000', message = 'earn1a: post-check failed: the role table';
  end if;
  if (select md5(proc.prosrc) from pg_proc proc where proc.oid = to_regprocedure(command)) is distinct from body_after_md5
     or to_regprocedure(command) is distinct from command_oid
     or (select proc.prosecdef::text || '|' || proc.provolatile::text || '|'
                || coalesce(array_to_string(proc.proconfig, ';'), '') || '|' || pg_get_userbyid(proc.proowner) || '|'
                || coalesce(array_to_string(proc.proacl, ','), '')
           from pg_proc proc where proc.oid = command_oid) is distinct from command_before then
    raise exception using errcode = '55000', message = 'earn1a: post-check failed: auth.admin_change_platform_role';
  end if;
  if (select nspowner from pg_namespace where nspname = 'partner') is distinct from applier
     or (select string_agg(granted.entry, ',' order by granted.entry collate "C")
           from (select case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end
                          || ':' || acl.privilege_type || case when acl.is_grantable then '*' else '' end as entry
                   from pg_namespace namespace,
                        lateral aclexplode(coalesce(namespace.nspacl, acldefault('n', namespace.nspowner))) acl
                  where namespace.nspname = 'partner' and acl.grantee <> namespace.nspowner) granted)
        is distinct from (select string_agg(granted.role_name || ':USAGE', ',' order by granted.role_name collate "C")
                            from unnest(granted_to) granted(role_name)) then
    raise exception using errcode = '55000', message = 'earn1a: post-check failed: schema partner';
  end if;
  if (select count(*) from audit.events event_row
       where event_row.correlation_id = correlation and event_row.actor_type = 'system'
         and event_row.actor_account_id is null and event_row.actor_membership_id is null
         and event_row.actor_subject is null and event_row.organization_id is null
         and event_row.facility_id is null and event_row.patient_id is null
         and event_row.source_system = 'hid-earn1' and event_row.provenance = 'migration') <> 14
     or (select count(*) from audit.events event_row where event_row.correlation_id = correlation) <> 14 then
    raise exception using errcode = '55000', message = 'earn1a: post-check failed: the audit rows';
  end if;

  raise notice 'earn1a: schema partner (USAGE: %), 3 partner codes, roles partner_admin and partner_finance_admin, '
    '9 role rows, 14 audit rows; auth.admin_change_platform_role can give and take the two roles.',
    coalesce(nullif(array_to_string(granted_to, ', '), ''), 'no runtime role exists yet');
end
$earn1a$;
