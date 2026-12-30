\set ON_ERROR_STOP on
-- 0181, owner decision 33.3 ("two-person lab check default; a single-person
-- facility may release with a typed, logged reason"; the clinical owner's
-- design note on hid-system#258, 7214807340, porting #387's 0111, whose
-- suite this extends). Rollback-only, apart from the dblink extension below.
-- Fictional data only: uuid prefixes b11 and c178, .invalid addresses.
--
-- A. The migration (0181 run as written, psql \ir, as the runner runs it
--    inside its transaction, as the owner of schema identity):
--    1. as the runner left it: the two tables (owner, row-level security
--       forced, no privilege), their foreign keys (no foreign key to
--       auth.accounts: the member key covers the account), their two
--       triggers in 0152's form, their eight policies in full, the four
--       functions (owner, attributes, EXECUTE), lab.result_verifications'
--       two columns and two constraints, the governance body (md5, the three
--       triggers in full, 0077's refusal in the same-person path with the
--       DETAIL only as DETAIL, the setting held FOR SHARE for a self-check
--       and for a release by the person who made it, that release's refusal
--       after 0077's own, the whole whitespace set trimmed);
--    2. back to the state before 0181 for this transaction (renames and
--       drops of what 0181 made only, 0077's governance body back), and
--       0181 applies again, as written, to the same catalog; run with jit
--       on and with jit off, the runner's setting is the same after it;
--    3. pg_locks before commit against the header's Locks paragraph: every
--       table 0181 locks, at the strongest mode held, and nothing else;
--    4. the preconditions refuse, nothing applied: a pinned body replaced,
--       a governance trigger with a WHEN clause or disabled,
--       organization.manage held by the lab role, a column or a constraint
--       of lab.result_verifications changed (the constraint print runs
--       under the locks, section 1b); the post-checks refuse a privilege on
--       a new table or function (default privileges); a second run answers
--       "0181: already applied";
--    5. the busy refusal while this transaction holds an earlier file's
--       locks (dblink holds lab.results, which the governance body's
--       compile opens; then auth.role_permissions, which section 1b reads
--       under the locks, never section 0): at once, "... so it does not
--       wait ...", the runner's busy refusal (the 5-second one is proven by
--       the runner in the build, as this transaction always holds the state
--       before 0181's locks).
-- B. The data path (#387's suite). A facility is two-person until its
--    administrator (organization.manage at the session facility) switches
--    One-person lab on, with a typed reason, as the Identity runtime with
--    the session DatabaseService sets. Every Lab write runs as the Lab API
--    runtime with the Lab API's session and its INSERT statements: today's
--    (lab-executions.service.ts:164, no self_check column) and the new
--    Lab API's (self_check named). The note's refusal table, when the
--    person checking entered the version, each message compared to the
--    string:
--      off, no self_check: 23514 0077's message, no DETAIL;
--      on, no self_check:  23514 0077's message, DETAIL
--                          LAB_RESULT_SELF_CHECK_REASON_REQUIRED (today's
--                          insert and the new one alike);
--      off, self_check:    23514 LAB_RESULT_SECOND_CHECK_REQUIRED;
--      on, self_check:     accepted, the setting in force recorded (never the
--                          client's value); a reason outside 10-500
--                          characters after trimming 22023
--                          LAB_RESULT_SELF_CHECK_REASON_INVALID.
--    Someone else asking a self-check: 23514 LAB_RESULT_SELF_CHECK_NOT_YOURS.
--    A version marked entered in error keeps 0077's message, no DETAIL,
--    whoever checks it, whatever is asked, on or off.
--    The release of a version its own author checked: by that person only
--    while the switch is on (as the facility is at the release, not as it was
--    at the self-check), off 23514 LAB_RESULT_SECOND_PERSON_RELEASE_REQUIRED,
--    after every refusal 0077 gives (each keeps its code, and a version
--    already released its key's 23505); by anyone else as before, on or off.
--    A version a second person checked is released as before, by its author
--    too, on or off.
--    The table's CHECK and keys past the trigger, and the member key in
--    place of a foreign key to auth.accounts.
--
-- Fixtures are inserted with session_replication_role = replica (no
-- triggers or foreign-key checks; CHECK constraints still apply).
-- services/ehr-api/scripts/lab-one-person-race-checks.mjs commits the block
-- between "-- Fixture: begin" and "-- Fixture: end" on a disposable database.

-- dblink is needed for A5's second session. Creating it inside the suite's
-- transaction would lock its objects at ACCESS EXCLUSIVE, so it is created
-- before the transaction (when the server has it and it is not there yet)
-- and dropped again at the end.
select exists (select 1 from pg_available_extensions where name = 'dblink') as q179_dblink_available,
       not exists (select 1 from pg_extension where extname = 'dblink') as q179_dblink_create \gset
\if :q179_dblink_available
\if :q179_dblink_create
create extension dblink with schema public;
\endif
\endif

-- Runs 0181 as written, as the runner runs it inside its transaction, and keeps what it answered (SQLSTATE and
-- message, or 'applied'). psql stops an included file at its first error while ON_ERROR_STOP is on, and reads
-- ON_ERROR_STOP for a line before the line runs; so the line before turns it off for the line that includes 0181
-- (this suite goes on), and this line turns it on for 0181's own lines (0181 stops at its first error, as the
-- runner's one transaction does). Each run is followed by "\set ON_ERROR_STOP on" and "\set QUIET off".
\set run0181 '\\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\set ON_ERROR_STOP on \\ir ../migrations/0181_lab_one_person_check.sql'

begin;

-- A case of part A stops the suite at once when it fails. Passes are counted in a sequence, which keeps its count
-- across ROLLBACK TO SAVEPOINT.
create temporary sequence q179_passed;
grant usage on sequence q179_passed to public;
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $f$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception E'0181 lab one-person check suite failed: %:\n  expected [%]\n  got      [%]', case_name,
      expected, coalesce(actual, 'null');
  end if;
  perform nextval('pg_temp.q179_passed');
end
$f$;
grant execute on function pg_temp.expect(text, text, text) to public;
-- The runner's test for a file's own busy refusal (dry-run-attempts.mjs).
create function pg_temp.busy_refusal(sqlstate text, message text) returns text language sql immutable as $f$
  select case when sqlstate = '55P03' and message ~ '^0181: '
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              else sqlstate || ' ' || message end;
$f$;
create function pg_temp.run_outcome(sqlstate text, message text) returns text language sql as $f$
  select case when message = 'applied' then 'applied' else sqlstate || ' ' || message end
$f$;
-- What 0181 makes, printed without oids: the two tables (columns, constraints, indexes, policies, triggers, row-level
-- security, privileges), the four functions (body md5, owner, attributes, EXECUTE), lab.result_verifications' columns
-- and constraints, and the governance body and triggers. 'none' parts when 0181 is not applied.
create function pg_temp.catalog_print() returns text language sql as $f$
  select concat_ws(E'\n',
    -- The privileges as granted (a NULL ACL is the default one, as after a dump and restore, so read through
    -- acldefault): any grantee but the owner is printed.
    (select string_agg(format('%s rls %s %s owner %s acl %s', relation.oid::regclass, relation.relrowsecurity,
              relation.relforcerowsecurity, case when relation.relowner = (select nspowner from pg_namespace
                where nspname = 'identity') then 'identity owner' else 'other' end,
              coalesce((select string_agg(case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end
                                          || ':' || acl.privilege_type, ',' order by acl.grantee, acl.privilege_type)
                          from aclexplode(coalesce(relation.relacl, acldefault('r', relation.relowner))) acl
                         where acl.grantee <> relation.relowner), 'owner only')), E'\n' order by relation.relname)
       from pg_class relation
      where relation.oid in (to_regclass('identity.facility_lab_check_settings'),
                             to_regclass('identity.facility_lab_check_current'))),
    (select string_agg(format('%s.%s %s %s %s', attribute_row.attrelid::regclass, attribute_row.attname,
              format_type(attribute_row.atttypid, attribute_row.atttypmod), attribute_row.attnotnull,
              coalesce(pg_get_expr(default_row.adbin, default_row.adrelid), '-')), E'\n'
              order by attribute_row.attrelid::regclass::text, attribute_row.attnum)
       from pg_attribute attribute_row
       left join pg_attrdef default_row
         on default_row.adrelid = attribute_row.attrelid and default_row.adnum = attribute_row.attnum
      where attribute_row.attrelid in (to_regclass('identity.facility_lab_check_settings'),
                                       to_regclass('identity.facility_lab_check_current'),
                                       'lab.result_verifications'::regclass)
        and attribute_row.attnum > 0 and not attribute_row.attisdropped),
    (select string_agg(format('%s %s %s %s', constraint_row.conrelid::regclass, constraint_row.conname,
              constraint_row.convalidated, md5(pg_get_constraintdef(constraint_row.oid))), E'\n'
              order by constraint_row.conrelid::regclass::text, constraint_row.conname)
       from pg_constraint constraint_row
      where constraint_row.conrelid in (to_regclass('identity.facility_lab_check_settings'),
                                        to_regclass('identity.facility_lab_check_current'),
                                        'lab.result_verifications'::regclass)),
    (select string_agg(pg_get_indexdef(index_row.indexrelid), E'\n' order by pg_get_indexdef(index_row.indexrelid))
       from pg_index index_row
      where index_row.indrelid in (to_regclass('identity.facility_lab_check_settings'),
                                   to_regclass('identity.facility_lab_check_current'))),
    (select string_agg(format('%s %s %s %s %s %s %s', policy_row.polrelid::regclass, policy_row.polname,
              policy_row.polcmd, policy_row.polpermissive, policy_row.polroles,
              coalesce(pg_get_expr(policy_row.polqual, policy_row.polrelid), '-'),
              coalesce(pg_get_expr(policy_row.polwithcheck, policy_row.polrelid), '-')), E'\n'
              order by policy_row.polname)
       from pg_policy policy_row
      where policy_row.polrelid in (to_regclass('identity.facility_lab_check_settings'),
                                    to_regclass('identity.facility_lab_check_current'))),
    (select string_agg(format('%s %s %s %s %s %s %s %s', trigger_row.tgrelid::regclass, trigger_row.tgname,
              trigger_row.tgtype, trigger_row.tgfoid::regprocedure, trigger_row.tgenabled, trigger_row.tgqual is null,
              trigger_row.tgattr = ''::int2vector, trigger_row.tgnargs), E'\n'
              order by trigger_row.tgname)
       from pg_trigger trigger_row
      where not trigger_row.tgisinternal
        and (trigger_row.tgrelid in (to_regclass('identity.facility_lab_check_settings'),
                                     to_regclass('identity.facility_lab_check_current'))
             or trigger_row.tgfoid = 'lab.validate_result_governance()'::regprocedure)),
    (select string_agg(format('%s md5 %s %s %s %s %s %s', proc.oid::regprocedure, md5(proc.prosrc),
              case when proc.proowner = (select nspowner from pg_namespace where nspname = 'identity')
                then 'identity owner' else 'other' end,
              proc.prosecdef, proc.provolatile, proc.proconfig,
              coalesce((select string_agg(case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end
                                          || ':' || acl.privilege_type, ',' order by acl.grantee)
                          from aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                         where acl.grantee <> proc.proowner), 'owner only')), E'\n'
              order by proc.oid::regprocedure::text)
       from pg_proc proc
      where proc.oid in (to_regprocedure('identity.set_facility_one_person_lab(boolean,text)'),
                         to_regprocedure('identity.facility_one_person_lab_state()'),
                         to_regprocedure('lab.one_person_lab_enabled()'),
                         to_regprocedure('identity.demo_one_person_lab_install()'),
                         'lab.validate_result_governance()'::regprocedure)));
$f$;
grant execute on function pg_temp.busy_refusal(text, text), pg_temp.run_outcome(text, text),
  pg_temp.catalog_print() to public;
select pg_get_userbyid(namespace.nspowner) as q179_owner from pg_namespace namespace
 where namespace.nspname = 'identity' \gset
select pg_temp.catalog_print() as q179_applied \gset

-- A1. As the runner left it.
select pg_temp.expect('A1a the two tables: the identity owner''s, row-level security forced, no privilege for anyone',
  'identity.facility_lab_check_current t t identity owner none | '
  || 'identity.facility_lab_check_settings t t identity owner none',
  (select string_agg(format('%s %s %s %s %s', relation.oid::regclass, relation.relrowsecurity,
            relation.relforcerowsecurity,
            case when relation.relowner = (select nspowner from pg_namespace where nspname = 'identity')
              then 'identity owner' else 'other' end,
            coalesce((select string_agg(pg_get_userbyid(acl.grantee), ',') from aclexplode(relation.relacl) acl
                       where acl.grantee <> relation.relowner), 'none')), ' | ' order by relation.relname)
     from pg_class relation
    where relation.oid in ('identity.facility_lab_check_settings'::regclass,
                           'identity.facility_lab_check_current'::regclass)));
-- No foreign key to auth.accounts (the note's nit): the setting's account is checked by the member key, which names
-- the membership, its facility and its account together.
select pg_temp.expect('A1b the foreign keys: the facility, the member (with its account), the setting; none to auth.accounts',
  'identity.facility_lab_check_current facility_lab_check_current_setting_fk -> identity.facility_lab_check_settings '
  || '(setting_id, facility_id) | identity.facility_lab_check_settings facility_lab_check_settings_facility_fk -> '
  || 'identity.facilities (facility_id, organization_id) | identity.facility_lab_check_settings '
  || 'facility_lab_check_settings_member_fk -> identity.staff_facility_memberships (set_by_membership_id, facility_id, '
  || 'set_by_account_id) | lab.result_verifications result_verifications_one_person_setting_fk -> '
  || 'identity.facility_lab_check_settings (one_person_setting_id, facility_id) | to auth.accounts: 0',
  (select string_agg(format('%s %s -> %s (%s)', constraint_row.conrelid::regclass, constraint_row.conname,
            constraint_row.confrelid::regclass,
            (select string_agg(attribute_row.attname, ', ' order by key.ordinality)
               from unnest(constraint_row.conkey) with ordinality key(attnum, ordinality)
               join pg_attribute attribute_row
                 on attribute_row.attrelid = constraint_row.conrelid and attribute_row.attnum = key.attnum)),
            ' | ' order by constraint_row.conrelid::regclass::text, constraint_row.conname)
     from pg_constraint constraint_row
    where constraint_row.contype = 'f'
      and (constraint_row.conrelid in ('identity.facility_lab_check_settings'::regclass,
                                       'identity.facility_lab_check_current'::regclass)
           or constraint_row.conname = 'result_verifications_one_person_setting_fk'))
  || ' | to auth.accounts: ' || (select count(*) from pg_constraint constraint_row
                                   where constraint_row.confrelid = 'auth.accounts'::regclass
                                     and constraint_row.conrelid in ('identity.facility_lab_check_settings'::regclass,
                                                                     'identity.facility_lab_check_current'::regclass)));
select pg_temp.expect('A1c the two triggers in 0152''s form: tgtype 27 and 11, platform.reject_mutation(), enabled O, '
  || 'no WHEN, no column list, no arguments; no other trigger on either table',
  'identity.facility_lab_check_current facility_lab_check_current_no_delete 11 platform.reject_mutation() O t t 0 | '
  || 'identity.facility_lab_check_settings facility_lab_check_settings_no_mutation 27 platform.reject_mutation() O t t 0',
  (select string_agg(format('%s %s %s %s %s %s %s %s', trigger_row.tgrelid::regclass, trigger_row.tgname,
            trigger_row.tgtype, trigger_row.tgfoid::regprocedure, trigger_row.tgenabled, trigger_row.tgqual is null,
            trigger_row.tgattr = ''::int2vector, trigger_row.tgnargs), ' | ' order by trigger_row.tgname)
     from pg_trigger trigger_row
    where not trigger_row.tgisinternal
      and trigger_row.tgrelid in ('identity.facility_lab_check_settings'::regclass,
                                  'identity.facility_lab_check_current'::regclass)));
select pg_temp.expect('A1d the eight policies by name, command, permissive flag, roles and both expressions',
  'facility_lab_check_current_command_delete d t PUBLIC true - | '
  || 'facility_lab_check_current_command_insert a t PUBLIC - true | '
  || 'facility_lab_check_current_command_read r t PUBLIC true - | '
  || 'facility_lab_check_current_command_update w t PUBLIC true true | '
  || 'facility_lab_check_settings_command_delete d t PUBLIC true - | '
  || 'facility_lab_check_settings_command_insert a t PUBLIC - true | '
  || 'facility_lab_check_settings_command_read r t PUBLIC true - | '
  || 'facility_lab_check_settings_command_update w t PUBLIC true true',
  (select string_agg(format('%s %s %s %s %s %s', policy_row.polname, policy_row.polcmd, policy_row.polpermissive,
            case when policy_row.polroles = array[0::oid] then 'PUBLIC' else policy_row.polroles::text end,
            coalesce(pg_get_expr(policy_row.polqual, policy_row.polrelid), '-'),
            coalesce(pg_get_expr(policy_row.polwithcheck, policy_row.polrelid), '-')), ' | ' order by policy_row.polname)
     from pg_policy policy_row
    where policy_row.polrelid in ('identity.facility_lab_check_settings'::regclass,
                                 'identity.facility_lab_check_current'::regclass)));
select pg_temp.expect('A1e the functions: the identity owner''s, SECURITY DEFINER, EXECUTE only for their runtime (the '
  || 'demo install for no one)',
  'identity.demo_one_person_lab_install() t v {"search_path=pg_catalog, pg_temp"} owner only | '
  || 'identity.facility_one_person_lab_state() t s {"search_path=pg_catalog, identity, auth, audit, platform, pg_temp"} '
  || 'hid_identity_runtime | identity.set_facility_one_person_lab(boolean,text) t v {"search_path=pg_catalog, identity, '
  || 'auth, audit, platform, pg_temp"} hid_identity_runtime | lab.one_person_lab_enabled() t s {"search_path=pg_catalog, '
  || 'identity, platform, pg_temp"} hid_lab_runtime',
  (select string_agg(format('%s %s %s %s %s', proc.oid::regprocedure, proc.prosecdef, proc.provolatile, proc.proconfig,
            coalesce((select string_agg(case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end,
                                        ',' order by acl.grantee)
                        from aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                       where acl.grantee <> proc.proowner), 'owner only')), ' | ' order by proc.oid::regprocedure::text)
     from pg_proc proc
    where proc.oid in ('identity.set_facility_one_person_lab(boolean,text)'::regprocedure,
                       'identity.facility_one_person_lab_state()'::regprocedure,
                       'lab.one_person_lab_enabled()'::regprocedure,
                       'identity.demo_one_person_lab_install()'::regprocedure)
      and proc.proowner = (select nspowner from pg_namespace where nspname = 'identity')));
-- No runtime role holds a privilege on the tables or runs a function it should not (#387's section 0).
do $$
begin
  if exists (select 1 from pg_roles role_row
              cross join (values ('identity.facility_lab_check_settings'), ('identity.facility_lab_check_current')) t(name)
              cross join (values ('select'), ('insert'), ('update'), ('delete')) p(privilege)
             where role_row.rolname like 'hid\_%' and not role_row.rolsuper
               and not pg_has_role(role_row.oid, (select nspowner from pg_namespace where nspname = 'identity'), 'MEMBER')
               and has_table_privilege(role_row.oid, t.name, p.privilege)) then
    raise exception 'onepl: a runtime role holds a privilege on a one-person lab table';
  end if;
  if not has_function_privilege('hid_identity_api_runtime', 'identity.set_facility_one_person_lab(boolean,text)', 'execute')
     or not has_function_privilege('hid_identity_api_runtime', 'identity.facility_one_person_lab_state()', 'execute')
     or not has_function_privilege('hid_lab_api_runtime', 'lab.one_person_lab_enabled()', 'execute')
     or has_function_privilege('hid_lab_api_runtime', 'identity.set_facility_one_person_lab(boolean,text)', 'execute')
     or has_function_privilege('hid_identity_api_runtime', 'lab.one_person_lab_enabled()', 'execute')
     or has_function_privilege('hid_ehr_api_runtime', 'identity.set_facility_one_person_lab(boolean,text)', 'execute')
     or has_function_privilege('hid_ehr_api_runtime', 'lab.one_person_lab_enabled()', 'execute') then
    raise exception 'onepl: EXECUTE on the one-person lab functions is not exactly the runtimes''';
  end if;
  perform nextval('pg_temp.q179_passed');
end $$;
select pg_temp.expect('A1f lab.result_verifications: self_check boolean not null default false and '
  || 'one_person_setting_id uuid null; the CHECK and the key, validated, as printed',
  'self_check boolean t false | one_person_setting_id uuid f - | result_verifications_one_person_setting_fk t '
  || 'FOREIGN KEY (one_person_setting_id, facility_id) REFERENCES identity.facility_lab_check_settings(id, facility_id) | '
  || 'result_verifications_self_check_ck t '
  || 'CHECK (((self_check = (one_person_setting_id IS NOT NULL)) AND ((NOT self_check) OR ((length(btrim(reason, '
  || quote_literal(U&' \0009\000A\000B\000C\000D\00A0\1680\2000\2001\2002\2003\2004\2005\2006\2007\2008\2009\200A\2028\2029\202F\205F\3000\FEFF')
  || '::text)) >= 10) AND (length(btrim(reason, '
  || quote_literal(U&' \0009\000A\000B\000C\000D\00A0\1680\2000\2001\2002\2003\2004\2005\2006\2007\2008\2009\200A\2028\2029\202F\205F\3000\FEFF')
  || '::text)) <= 500)))))',
  (select string_agg(format('%s %s %s %s', attribute_row.attname,
            format_type(attribute_row.atttypid, attribute_row.atttypmod), attribute_row.attnotnull,
            coalesce(pg_get_expr(default_row.adbin, default_row.adrelid), '-')), ' | ' order by attribute_row.attnum)
     from pg_attribute attribute_row
     left join pg_attrdef default_row
       on default_row.adrelid = attribute_row.attrelid and default_row.adnum = attribute_row.attnum
    where attribute_row.attrelid = 'lab.result_verifications'::regclass
      and attribute_row.attname in ('self_check', 'one_person_setting_id'))
  || ' | ' || (select string_agg(format('%s %s %s', constraint_row.conname, constraint_row.convalidated,
                  pg_get_constraintdef(constraint_row.oid)), ' | ' order by constraint_row.conname)
                 from pg_constraint constraint_row
                where constraint_row.conrelid = 'lab.result_verifications'::regclass
                  and constraint_row.conname in ('result_verifications_one_person_setting_fk',
                                                 'result_verifications_self_check_ck')));
-- The governance body: 0181's md5 (its post-check pins it too), its three triggers exactly, and in the text: 0077's
-- message raised three times (an invalidated version, and a same-person check without self_check, with and without
-- the DETAIL), LAB_RESULT_SELF_CHECK_REASON_REQUIRED only as a DETAIL, the setting held FOR SHARE twice (the exclusion
-- of a switch-off and a self-check, or a release by the person who made it, rests on that row lock:
-- lab-one-person-race-checks.mjs), LAB_RESULT_SECOND_PERSON_RELEASE_REQUIRED raised once and after 0077's refusal of a
-- release without a valid check, and every reason rule trimming the whole whitespace set.
select pg_temp.expect('A1g the governance body and its three triggers',
  'md5 8fb4f23d623d06677f25b1904d90696c | 0077''s message 3 | as DETAIL 1 | as message 0 | for share 2 | '
  || 'second-person release 1, after 0077''s release refusal 1 | '
  || 'lab_invalidation_validate, lab_release_validate, lab_verification_validate | trims 2',
  (select 'md5 ' || md5(proc.prosrc)
          || ' | 0077''s message ' || (select count(*) from regexp_matches(proc.prosrc,
               'message=''Result verifier must be independent and result must be eligible''', 'g'))
          || ' | as DETAIL ' || (select count(*) from regexp_matches(proc.prosrc,
               'detail=''LAB_RESULT_SELF_CHECK_REASON_REQUIRED''', 'g'))
          || ' | as message ' || (select count(*) from regexp_matches(proc.prosrc,
               'message=''LAB_RESULT_SELF_CHECK_REASON_REQUIRED''', 'g'))
          || ' | for share ' || (select count(*) from regexp_matches(proc.prosrc,
               'from identity\.facility_lab_check_current current_state[^;]*for share of current_state;', 'g'))
          || ' | second-person release ' || (select count(*) from regexp_matches(proc.prosrc,
               'errcode=''23514'',message=''LAB_RESULT_SECOND_PERSON_RELEASE_REQUIRED''', 'g'))
          || ', after 0077''s release refusal ' || (select count(*) from regexp_matches(proc.prosrc,
               'message=''Release requires exact valid verification''.*LAB_RESULT_SECOND_PERSON_RELEASE_REQUIRED', 'g'))
     from pg_proc proc where proc.oid = 'lab.validate_result_governance()'::regprocedure)
  || ' | ' || (select string_agg(trigger_row.tgname, ', ' order by trigger_row.tgname) from pg_trigger trigger_row
                where trigger_row.tgfoid = 'lab.validate_result_governance()'::regprocedure
                  and trigger_row.tgenabled = 'O' and not trigger_row.tgisinternal and trigger_row.tgqual is null
                  and pg_get_triggerdef(trigger_row.oid) = format('CREATE TRIGGER %s BEFORE INSERT ON %s FOR EACH ROW '
                        || 'EXECUTE FUNCTION lab.validate_result_governance()', trigger_row.tgname,
                        trigger_row.tgrelid::regclass))
  || ' | trims ' || (select count(*) from pg_constraint constraint_row
                      where constraint_row.conname in ('facility_lab_check_settings_reason_check',
                                                       'result_verifications_self_check_ck')
                        and pg_get_constraintdef(constraint_row.oid) like '%' || chr(9) || '%'
                        and pg_get_constraintdef(constraint_row.oid) like '%' || chr(12288) || '%'
                        and pg_get_constraintdef(constraint_row.oid) like '%' || chr(65279) || '%'));

-- A2. The state before 0181 for this transaction, for A3-A5: what 0181 made under other names (renames only: a DROP
-- of the tables would hold every table they reference), its two columns and their constraints dropped, and 0077's
-- governance body back, word for word (its md5 is 0181's precondition pin).
create function pg_temp.before_0181() returns void language plpgsql as $f$
declare
  name text;
  kept text;
begin
  alter table lab.result_verifications drop constraint result_verifications_self_check_ck,
    drop constraint result_verifications_one_person_setting_fk, drop column self_check,
    drop column one_person_setting_id;
  alter table identity.facility_lab_check_current rename to facility_lab_check_current_q179_kept;
  alter table identity.facility_lab_check_settings rename to facility_lab_check_settings_q179_kept;
  -- Index names are unique in the schema, so the kept tables' indexes (and the keys they back) go too.
  foreach name in array array['facility_lab_check_settings_pkey', 'facility_lab_check_settings_id_facility_key',
                              'facility_lab_check_settings_facility_idx', 'facility_lab_check_current_pkey'] loop
    execute format('alter index identity.%I rename to %I', name, name || '_q179_kept');
  end loop;
  -- Constraint names are chosen unique in the schema, so the kept tables' other constraints' names go too.
  for name, kept in select constraint_row.conname, constraint_row.conrelid::regclass::text from pg_constraint constraint_row
               where constraint_row.conrelid in ('identity.facility_lab_check_settings_q179_kept'::regclass,
                                                 'identity.facility_lab_check_current_q179_kept'::regclass)
                 and constraint_row.conname not like '%\_q179\_kept' loop
    execute format('alter table %s rename constraint %I to %I', kept, name, name || '_q179_kept');
  end loop;
  foreach name in array array['identity.set_facility_one_person_lab(boolean,text)',
      'identity.facility_one_person_lab_state()', 'lab.one_person_lab_enabled()',
      'identity.demo_one_person_lab_install()'] loop
    execute format('alter function %s rename to %I', name,
      (select proc.proname from pg_proc proc where proc.oid = name::regprocedure) || '_q179_kept');
  end loop;
  create or replace function lab.validate_result_governance()
  returns trigger language plpgsql security definer
  set search_path = lab, platform, pg_temp as $governance$
declare head lab.results%rowtype; rev lab.result_revisions%rowtype; verifier uuid;
  session_facility uuid := platform.current_facility_id();
  actor_account uuid := platform.current_account_id();
  actor_membership uuid := platform.current_membership_id();
begin
  select * into head from lab.results where id=new.result_id;
  select * into rev from lab.result_revisions where result_id=new.result_id and version=new.result_version;
  if head.id is null or rev.id is null or session_facility is null
     or head.execution_id is distinct from new.execution_id
     or head.patient_id is distinct from new.patient_id
     or head.facility_id is distinct from new.facility_id
     or head.current_version is distinct from new.result_version
     or new.facility_id is distinct from session_facility then
    raise exception using errcode='23514',message='Governance command must bind the exact current result version';
  end if;
  if tg_table_name='result_verifications' then
    if actor_account is null or actor_membership is null
       or new.verified_by is distinct from actor_account
       or new.verified_by_membership_id is distinct from actor_membership then
      raise exception using errcode='42501',message='Verifier must match authenticated database context';
    end if;
    if rev.entered_by is not distinct from new.verified_by
       or exists(select 1 from lab.result_invalidations i where i.result_id=new.result_id and i.result_version=new.result_version) then
      raise exception using errcode='23514',message='Result verifier must be independent and result must be eligible';
    end if;
  elsif tg_table_name='result_releases' then
    if actor_account is null or actor_membership is null
       or new.released_by is distinct from actor_account
       or new.released_by_membership_id is distinct from actor_membership then
      raise exception using errcode='42501',message='Release actor must match authenticated database context';
    end if;
    select verified_by into verifier from lab.result_verifications
     where id=new.verification_id and result_id=new.result_id and result_version=new.result_version;
    if verifier is null
       or exists(select 1 from lab.result_invalidations i where i.result_id=new.result_id and i.result_version=new.result_version) then
      raise exception using errcode='23514',message='Release requires exact valid verification';
    end if;
  else
    if actor_account is null or actor_membership is null
       or new.actor_id is distinct from actor_account
       or new.actor_membership_id is distinct from actor_membership then
      raise exception using errcode='42501',message='Invalidation actor must match authenticated database context';
    end if;
  end if;
  return new;
end
$governance$;
  if (select md5(proc.prosrc) from pg_proc proc where proc.oid = 'lab.validate_result_governance()'::regprocedure)
     is distinct from '6bf52a22ce45e834d4f2a194a06babad' then
    raise exception 'onepl: the state before 0181 does not have 0077''s governance body';
  end if;
end
$f$;

-- A2b. From the state before, 0181 applies again, as written, to the same catalog.
savepoint again;
select pg_temp.before_0181();
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
reset role;
select pg_temp.expect('A2 from the state before 0181 it applies again, as written, to the same catalog',
  'applied | as made', pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || case when pg_temp.catalog_print() = :'q179_applied' then 'as made' else 'not as made' end);
rollback to savepoint again;

-- A2c. JIT (the clinical owner's call C2): 0181 turns it off for its lock step's attempts and for its one ALTER TABLE
-- on lab.result_verifications only (dry-run-attempts.test.mjs pins where) and puts the runner's own setting back right
-- after each, so the rest of the file and every later file in the runner's transaction run with the runner's value: on
-- stays on, off stays off. The ALTER TABLE's saved copy is the value the runner had, so the lock step had put it back.
savepoint jit;
select pg_temp.before_0181();
set local jit = on;
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
select pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | jit ' || current_setting('jit')
       || ' | saved ' || current_setting('lab_one_person_0181.jit', true) as q179_jit_on \gset
reset role;
rollback to savepoint jit;
select pg_temp.before_0181();
set local jit = off;
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
select pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | jit ' || current_setting('jit')
       || ' | saved ' || current_setting('lab_one_person_0181.jit', true) as q179_jit_off \gset
reset role;
rollback to savepoint jit;
select pg_temp.expect('A2c JIT: the runner''s setting is the same after 0181 as before it (on stays on, off stays off)',
  'applied | jit on | saved on // applied | jit off | saved off', :'q179_jit_on' || ' // ' || :'q179_jit_off');

-- A3. The locks: every table lock 0181 adds to those the state before 0181 holds, and the strongest mode held on
-- each table it locks (lab.result_verifications is held ACCESS EXCLUSIVE by A2's drops already; 0181's own ACCESS
-- EXCLUSIVE, last in its attempt, is pinned by the attempt's statement, dry-run-attempts.test.mjs). On a database
-- without rds_superuser, so without the Amazon RDS branch (measured once with it, in the build). Then rolled back.
savepoint locks;
select pg_temp.before_0181();
create temporary table locks_before on commit drop as
  select lock_row.relation, lock_row.mode from pg_locks lock_row
   where lock_row.pid = pg_backend_pid() and lock_row.granted and lock_row.locktype = 'relation';
grant select on locks_before to public;
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
reset role;
create temporary table locks_after on commit drop as
  select lock_row.relation, lock_row.mode from pg_locks lock_row
   where lock_row.pid = pg_backend_pid() and lock_row.granted and lock_row.locktype = 'relation';
create function pg_temp.lock_rank(mode text) returns integer language sql immutable as $f$
  select array_position(array['AccessShareLock', 'RowShareLock', 'RowExclusiveLock', 'ShareUpdateExclusiveLock',
    'ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock'], mode);
$f$;
select pg_temp.expect('A3 the locks: the tables and modes 0181''s Locks paragraph declares, nothing else, nothing stronger',
  'applied | auth.permissions AccessShareLock, auth.role_permissions AccessShareLock, '
  || 'identity.facilities ShareRowExclusiveLock, identity.facility_lab_check_current AccessExclusiveLock, '
  || 'identity.facility_lab_check_settings AccessExclusiveLock, identity.staff_facility_memberships ShareRowExclusiveLock, '
  || 'lab.accessions AccessShareLock, lab.result_revisions AccessShareLock, lab.result_verifications AccessExclusiveLock, '
  || 'lab.results AccessShareLock, lab.test_executions AccessShareLock, lab.work_items AccessShareLock',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || (select string_agg(table_name || ' ' || strongest, ', ' order by table_name)
        from (select namespace.nspname || '.' || class.relname as table_name,
                     (array_agg(locks_after.mode order by pg_temp.lock_rank(locks_after.mode) desc))[1] as strongest
                from locks_after
                join pg_class class on class.oid = locks_after.relation and class.relkind in ('r', 'p')
                join pg_namespace namespace on namespace.oid = class.relnamespace
               where namespace.nspname not in ('pg_catalog', 'information_schema', 'migration')
                 and namespace.nspname not like 'pg_temp%' and namespace.nspname not like 'pg_toast%'
                 and class.relname not like '%\_q179\_kept'
                 and (exists (select 1 from locks_after added
                               where added.relation = locks_after.relation
                                 and not exists (select 1 from locks_before
                                                  where locks_before.relation = added.relation
                                                    and locks_before.mode = added.mode))
                      or locks_after.relation = 'lab.result_verifications'::regclass)
               group by namespace.nspname, class.relname) held));
rollback to savepoint locks;

-- A4. The preconditions and post-checks refuse, nothing applied; "already applied". Each in a savepoint of its own,
-- on the state before 0181, as the owner of schema identity. "nothing applied": no table of 0181's names.
create function pg_temp.made() returns text language sql as $f$
  select 'tables ' || (select count(*) from pg_class where oid in (to_regclass('identity.facility_lab_check_settings'),
                                                                   to_regclass('identity.facility_lab_check_current')))
         || ' columns ' || (select count(*) from pg_attribute where attrelid = 'lab.result_verifications'::regclass
                             and attname in ('self_check', 'one_person_setting_id') and not attisdropped)
         || ' body ' || (select md5(prosrc) from pg_proc where oid = 'lab.validate_result_governance()'::regprocedure);
$f$;
grant execute on function pg_temp.made() to public;
savepoint tamper;
select pg_temp.before_0181();
create or replace function platform.reject_mutation() returns trigger language plpgsql as $f$
begin
  raise exception using errcode = '55000', message = tg_table_schema || '.' || tg_table_name || ' is append-only (tampered)';
end
$f$;
savepoint run;
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q179_made \gset
rollback to savepoint tamper;
select pg_temp.expect('A4a a pinned body replaced (platform.reject_mutation): refused, nothing applied',
  '55000 0181: an object this migration relies on differs from the migrations before it: platform.reject_mutation() md5 ? | '
  || 'tables 0 columns 0 body 6bf52a22ce45e834d4f2a194a06babad',
  regexp_replace(pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'), 'md5 [0-9a-f]{32}', 'md5 ?')
  || ' | ' || :'q179_made');
savepoint tamper;
select pg_temp.before_0181();
create or replace function identity.sealed_demo_facility(requested_facility_id uuid) returns boolean language sql
  stable as $f$ select true $f$;
savepoint run;
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q179_made \gset
rollback to savepoint tamper;
select pg_temp.expect('A4b 0098''s sealed_demo_facility replaced: refused, nothing applied',
  '55000 0181: an object this migration relies on differs from the migrations before it: identity.sealed_demo_facility(uuid) md5 ? | '
  || 'tables 0 columns 0 body 6bf52a22ce45e834d4f2a194a06babad',
  regexp_replace(pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'), 'md5 [0-9a-f]{32}', 'md5 ?')
  || ' | ' || :'q179_made');
savepoint tamper;
select pg_temp.before_0181();
create or replace function identity.staff_record_name(shown_name text, registered_name text) returns text language sql
  immutable set search_path = pg_catalog, pg_temp as $f$ select shown_name $f$;
savepoint run;
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q179_made \gset
rollback to savepoint tamper;
select pg_temp.expect('A4b2 0173''s staff_record_name replaced: refused, nothing applied',
  '55000 0181: an object this migration relies on differs from the migrations before it: identity.staff_record_name(text,text) md5 ? | '
  || 'tables 0 columns 0 body 6bf52a22ce45e834d4f2a194a06babad',
  regexp_replace(pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'), 'md5 [0-9a-f]{32}', 'md5 ?')
  || ' | ' || :'q179_made');
savepoint tamper;
select pg_temp.before_0181();
drop trigger lab_release_validate on lab.result_releases;
create trigger lab_release_validate before insert on lab.result_releases for each row when (true)
  execute function lab.validate_result_governance();
savepoint run;
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q179_made \gset
rollback to savepoint tamper;
select pg_temp.expect('A4c a governance trigger with a WHEN clause (not printed, so no table opened): refused',
  '55000 0181: an object this migration relies on differs from the migrations before it: the three triggers of '
  || 'lab.validate_result_governance() | tables 0 columns 0 body 6bf52a22ce45e834d4f2a194a06babad',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q179_made');
savepoint tamper;
select pg_temp.before_0181();
alter table lab.result_invalidations disable trigger lab_invalidation_validate;
savepoint run;
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q179_made \gset
rollback to savepoint tamper;
select pg_temp.expect('A4d a governance trigger disabled: refused, nothing applied',
  '55000 0181: an object this migration relies on differs from the migrations before it: the three triggers of '
  || 'lab.validate_result_governance() | tables 0 columns 0 body 6bf52a22ce45e834d4f2a194a06babad',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q179_made');
savepoint tamper;
select pg_temp.before_0181();
insert into auth.role_permissions (role_code, permission_code) values ('lab', 'organization.manage');
savepoint run;
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q179_made \gset
rollback to savepoint tamper;
select pg_temp.expect('A4e the lab role holds organization.manage: refused, nothing applied',
  '55000 0181: an object this migration relies on differs from the migrations before it: organization.manage (missing, inactive, or '
  || 'held by the lab role) | tables 0 columns 0 body 6bf52a22ce45e834d4f2a194a06babad',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q179_made');
savepoint tamper;
select pg_temp.before_0181();
alter table lab.result_verifications add column checked_twice boolean;
savepoint run;
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q179_made \gset
rollback to savepoint tamper;
select pg_temp.expect('A4f a column added to lab.result_verifications: refused, nothing applied',
  '55000 0181: an object this migration relies on differs from the migrations before it: the columns of lab.result_verifications | '
  || 'tables 0 columns 0 body 6bf52a22ce45e834d4f2a194a06babad',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q179_made');
savepoint tamper;
select pg_temp.before_0181();
alter table lab.result_verifications drop constraint result_verifications_reason_check,
  add constraint result_verifications_reason_check check (length(btrim(reason)) between 1 and 500) not valid;
savepoint run;
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q179_made \gset
rollback to savepoint tamper;
select pg_temp.expect('A4g a constraint of lab.result_verifications printed otherwise (section 1b, under the locks): '
  || 'refused, nothing applied',
  '55000 0181: an object this migration relies on differs from the migrations before it: the constraints of lab.result_verifications | '
  || 'tables 0 columns 0 body 6bf52a22ce45e834d4f2a194a06babad',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q179_made');
-- The new objects: default privileges that would grant a new table or a new function to a runtime are caught by the
-- post-checks (section 3), and nothing is applied.
savepoint tamper;
select pg_temp.before_0181();
alter default privileges for role :"q179_owner" in schema identity grant select on tables to hid_lab_runtime;
savepoint run;
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q179_made \gset
rollback to savepoint tamper;
select pg_temp.expect('A4h a new table granted by default privileges: the post-check refuses, nothing applied',
  '55000 0181: post-check failed: the owner, row-level security or privileges of a new table | '
  || 'tables 0 columns 0 body 6bf52a22ce45e834d4f2a194a06babad',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q179_made');
savepoint tamper;
select pg_temp.before_0181();
alter default privileges for role :"q179_owner" in schema lab grant execute on functions to hid_ehr_runtime;
savepoint run;
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q179_made \gset
rollback to savepoint tamper;
select pg_temp.expect('A4i a new function granted to another runtime by default privileges: the post-check refuses',
  '55000 0181: post-check failed: the owner, attributes or EXECUTE of a new function | '
  || 'tables 0 columns 0 body 6bf52a22ce45e834d4f2a194a06babad',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q179_made');
-- A schema the applier may not use (another owner's, no USAGE) is no reason to stop: the comparison with the state
-- before goes by object id. (A superuser applier never met it; an ordinary owner did, with a bare 42501.)
savepoint tamper;
select pg_temp.before_0181();
create schema q179_not_the_owners;
create table q179_not_the_owners.kept (note text);
revoke all on schema q179_not_the_owners from public;
savepoint run;
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint tamper;
select pg_temp.expect('A4k a schema the applier may not use: applied', 'applied',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
savepoint tamper;
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint tamper;
select pg_temp.expect('A4j a second run answers "0181: already applied" (55000); nothing changed',
  '55000 0181: already applied | as made',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || case when pg_temp.catalog_print() = :'q179_applied' then 'as made' else 'not as made' end);

-- A5. The busy refusal while this transaction holds an earlier file's locks (here A2's drops' ACCESS EXCLUSIVE on
-- lab.result_verifications): another session holds lab.results (ACCESS EXCLUSIVE, as DDL would; the governance
-- body's compile opens it, so it is in 0181's attempt), and 0181 refuses at once.
\if :q179_dblink_available
savepoint busy;
select pg_temp.before_0181();
select public.dblink_connect('q179_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_exec('q179_blocker', 'begin') as began \gset
select public.dblink_exec('q179_blocker', 'lock table lab.results in access exclusive mode') as blocked \gset
savepoint run;
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q179_made \gset
rollback to savepoint busy;
select public.dblink_exec('q179_blocker', 'rollback') as ended \gset
select public.dblink_disconnect('q179_blocker') as disconnected \gset
select pg_temp.expect('A5 lab.results held by another session, and this transaction holds an earlier file''s locks: '
  || '0181 refuses at once, as the runner retries; nothing applied',
  'busy refusal: so it does not wait | tables 0 columns 0 body 6bf52a22ce45e834d4f2a194a06babad',
  pg_temp.busy_refusal(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q179_made');
-- A5b. The same with auth.role_permissions held instead (DDL on a permission table): 0181 reads organization.manage
-- only under its locks (section 1b), so it refuses at once with its busy refusal, never the server's lock timeout
-- after 5 seconds (which the runner does not retry). The runner's lock_timeout, 5 s, is set for the run.
savepoint busy;
select pg_temp.before_0181();
select public.dblink_connect('q179_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_exec('q179_blocker', 'begin') as began \gset
select public.dblink_exec('q179_blocker', 'lock table auth.role_permissions in access exclusive mode') as blocked \gset
savepoint run;
set local lock_timeout = '5s';
set local role :"q179_owner";
\set ON_ERROR_STOP off
:run0181
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q179_made \gset
rollback to savepoint busy;
select public.dblink_exec('q179_blocker', 'rollback') as ended \gset
select public.dblink_disconnect('q179_blocker') as disconnected \gset
select pg_temp.expect('A5b auth.role_permissions held by another session: section 0 reads no table, so 0181 refuses '
  || 'at once with its busy refusal, not the lock timeout; nothing applied',
  'busy refusal: so it does not wait | tables 0 columns 0 body 6bf52a22ce45e834d4f2a194a06babad',
  pg_temp.busy_refusal(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q179_made');
\else
\echo '0181 suite: dblink is not available on this server, so A5 and A5b (the busy refusals) are skipped'
\endif
select pg_temp.expect('A after part A the catalog is as the runner left it', 'as made',
  case when pg_temp.catalog_print() = :'q179_applied' then 'as made' else 'not as made' end);

-- B. The data path.
-- Organizations O1 (facility F1, a laboratory) and O2 (facility F2). Members:
-- 1 ADM (admin, F1), 2 A (lab, F1, the enterer), 3 B (lab, F1),
-- 4 W (org_admin_awaiting_review, F1), 5 I (admin, F1, inactive membership),
-- 6 ADM2 (admin, F2), 7 G (lab, F2). Patient P; A, B and G hold write
-- consents at their facility for direct care.
-- Lab chains 1-8, one result each, at version 1 entered by A (1-5, 7, 8; F1)
-- or by G (6, F2): R1 default-off checks, R2 the self-check, release and
-- correction, R3 off again, R4 invalidated, R5 the release guard and the
-- direct constraint inserts, R6 the other facility, R7 today's insert with
-- the switch on, R8 the new insert without self_check with the switch on, then
-- a self-check released before the switch goes off.
-- Fixture: begin
set local session_replication_role = replica;
insert into identity.purpose_of_use_codes (code, display, source_system)
values ('direct-care', 'Direct patient care', 'one-person-lab-test') on conflict (code) do nothing;
insert into identity.organizations (id, name, slug) values
  ('b1100000-0000-4000-8000-000000000001', 'One Person Lab Org', 'one-person-lab-org'),
  ('b1100000-0000-4000-8000-000000000002', 'Two Person Lab Org', 'two-person-lab-org');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('b1100000-0000-4000-8000-000000000011', 'b1100000-0000-4000-8000-000000000001', 'One Person Lab F1',
   'ONE-PERSON-F1', 'Africa/Lagos', true, 'verified'),
  ('b1100000-0000-4000-8000-000000000012', 'b1100000-0000-4000-8000-000000000002', 'Two Person Lab F2',
   'ONE-PERSON-F2', 'Africa/Lagos', true, 'verified');
create temporary table onepl_members (n int primary key, name text unique, role_code text, facility uuid,
  organization uuid, active boolean) on commit drop;
insert into onepl_members values
  (1, 'ADM', 'admin', 'b1100000-0000-4000-8000-000000000011', 'b1100000-0000-4000-8000-000000000001', true),
  (2, 'A', 'lab', 'b1100000-0000-4000-8000-000000000011', 'b1100000-0000-4000-8000-000000000001', true),
  (3, 'B', 'lab', 'b1100000-0000-4000-8000-000000000011', 'b1100000-0000-4000-8000-000000000001', true),
  (4, 'W', 'org_admin_awaiting_review', 'b1100000-0000-4000-8000-000000000011',
   'b1100000-0000-4000-8000-000000000001', true),
  (5, 'I', 'admin', 'b1100000-0000-4000-8000-000000000011', 'b1100000-0000-4000-8000-000000000001', false),
  (6, 'ADM2', 'admin', 'b1100000-0000-4000-8000-000000000012', 'b1100000-0000-4000-8000-000000000002', true),
  (7, 'G', 'lab', 'b1100000-0000-4000-8000-000000000012', 'b1100000-0000-4000-8000-000000000002', true);
grant select on onepl_members to public;
insert into auth.accounts (id, subject, email, display_name, status)
select ('b1110000-0000-4000-8000-00000000000' || n)::uuid, 'synthetic:onepl-' || lower(name),
       'onepl-' || lower(name) || '@example.invalid', 'One Person ' || name, 'active'
  from onepl_members;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select ('b1120000-0000-4000-8000-00000000000' || n)::uuid, ('b1110000-0000-4000-8000-00000000000' || n)::uuid,
       'Staff ' || name, 'onepl-' || lower(name) || '@example.invalid', 'verified', role_code
  from onepl_members;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active)
select ('b1130000-0000-4000-8000-00000000000' || n)::uuid, ('b1120000-0000-4000-8000-00000000000' || n)::uuid,
       ('b1110000-0000-4000-8000-00000000000' || n)::uuid, organization, facility, role_code, role_code, true, active
  from onepl_members;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select ('b1140000-0000-4000-8000-00000000000' || n)::uuid, ('b1110000-0000-4000-8000-00000000000' || n)::uuid,
       role_code, 'facility', ('b1130000-0000-4000-8000-00000000000' || n)::uuid, facility,
       'Synthetic one-person lab test'
  from onepl_members;
insert into identity.patients (id, hid_code, first_name, last_name, full_name, status) values
  ('b1150000-0000-4000-8000-000000000001', 'HID-SNGLLAB2', 'One', 'Person', 'One Person Patient', 'active');
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope,
  status, reason, starts_at, expires_at, break_glass, purpose_of_use)
select ('b1160000-0000-4000-8000-00000000000' || n)::uuid, 'b1150000-0000-4000-8000-000000000001',
       ('b1120000-0000-4000-8000-00000000000' || n)::uuid, ('b1110000-0000-4000-8000-00000000000' || n)::uuid,
       ('b1130000-0000-4000-8000-00000000000' || n)::uuid, facility, 'write_records', 'active',
       'Synthetic one-person lab consent', clock_timestamp() - interval '1 hour', clock_timestamp() + interval '1 day',
       false, 'direct-care'
  from onepl_members where n in (2, 3, 7);
create temporary table onepl_chain (n int primary key, facility uuid, enterer int, accepter int) on commit drop;
insert into onepl_chain select n,
  (case when n = 6 then 'b1100000-0000-4000-8000-000000000012' else 'b1100000-0000-4000-8000-000000000011' end)::uuid,
  case when n = 6 then 7 else 2 end, case when n = 6 then 7 else 3 end
  from generate_series(1, 8) n;
grant select on onepl_chain to public;
insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type,
  status, started_at)
select ('b1180000-0000-4000-8000-00000000000' || n)::uuid, 'b1150000-0000-4000-8000-000000000001', facility,
       ('b1110000-0000-4000-8000-00000000000' || accepter)::uuid,
       ('b1130000-0000-4000-8000-00000000000' || accepter)::uuid, 'ambulatory', 'in_progress', clock_timestamp()
  from onepl_chain;
insert into ehr.lab_requests (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  test_code_system, test_code, test_display, priority, status, clinical_information, created_at)
select ('b1190000-0000-4000-8000-00000000000' || n)::uuid, ('b1180000-0000-4000-8000-00000000000' || n)::uuid,
       'b1150000-0000-4000-8000-000000000001', facility, ('b1110000-0000-4000-8000-00000000000' || accepter)::uuid,
       ('b1130000-0000-4000-8000-00000000000' || accepter)::uuid, 'http://loinc.org', '718-7', 'Haemoglobin',
       'routine', 'active', 'Synthetic one-person lab order', '2026-10-01 09:00:00+00'
  from onepl_chain;
insert into lab.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_order_id,
  source_ehr_order_version, source_encounter_id, priority, test_code_system, test_code, test_name,
  clinical_indication, requested_by, requested_at, accepted_by, accepted_by_membership_id, idempotency_key,
  request_sha256, correlation_id)
select ('b11a0000-0000-4000-8000-00000000000' || n)::uuid, 'b1150000-0000-4000-8000-000000000001', facility,
       facility, ('b1190000-0000-4000-8000-00000000000' || n)::uuid, 1,
       ('b1180000-0000-4000-8000-00000000000' || n)::uuid, 'routine', 'http://loinc.org', '718-7', 'Haemoglobin',
       'Synthetic one-person lab order', ('b1110000-0000-4000-8000-00000000000' || accepter)::uuid,
       '2026-10-01 09:00:00+00', ('b1110000-0000-4000-8000-00000000000' || accepter)::uuid,
       ('b1130000-0000-4000-8000-00000000000' || accepter)::uuid, 'onepl-fixture-work-' || n, repeat('a', 64),
       'onepl-fixture'
  from onepl_chain;
insert into lab.work_item_requested_tests (id, work_item_id, facility_id, patient_id, ordinal, code_system, code,
  name)
select ('b11a0000-0000-4000-8000-00000000001' || n)::uuid, ('b11a0000-0000-4000-8000-00000000000' || n)::uuid,
       facility, 'b1150000-0000-4000-8000-000000000001', 1, 'http://loinc.org', '718-7', 'Haemoglobin'
  from onepl_chain;
insert into lab.accessions (id, work_item_id, patient_id, facility_id, priority, created_by, created_by_membership_id,
  idempotency_key, request_sha256, correlation_id)
select ('b11b0000-0000-4000-8000-00000000000' || n)::uuid, ('b11a0000-0000-4000-8000-00000000000' || n)::uuid,
       'b1150000-0000-4000-8000-000000000001', facility, 'routine',
       ('b1110000-0000-4000-8000-00000000000' || accepter)::uuid,
       ('b1130000-0000-4000-8000-00000000000' || accepter)::uuid, 'onepl-fixture-accession-' || n,
       repeat('a', 64), 'onepl-fixture'
  from onepl_chain;
insert into lab.specimen_requirements (id, accession_id, patient_id, facility_id, ordinal, specimen_type)
select ('b11b0000-0000-4000-8000-00000000001' || n)::uuid, ('b11b0000-0000-4000-8000-00000000000' || n)::uuid,
       'b1150000-0000-4000-8000-000000000001', facility, 1, 'whole blood'
  from onepl_chain;
insert into lab.specimens (id, requirement_id, accession_id, patient_id, facility_id, specimen_type, status,
  collected_at, collected_by, collected_by_membership_id, received_at, received_by, received_by_membership_id,
  row_version)
select ('b11b0000-0000-4000-8000-00000000002' || n)::uuid, ('b11b0000-0000-4000-8000-00000000001' || n)::uuid,
       ('b11b0000-0000-4000-8000-00000000000' || n)::uuid, 'b1150000-0000-4000-8000-000000000001', facility,
       'whole blood', 'received', clock_timestamp(), ('b1110000-0000-4000-8000-00000000000' || accepter)::uuid,
       ('b1130000-0000-4000-8000-00000000000' || accepter)::uuid, clock_timestamp(),
       ('b1110000-0000-4000-8000-00000000000' || accepter)::uuid,
       ('b1130000-0000-4000-8000-00000000000' || accepter)::uuid, 3
  from onepl_chain;
insert into lab.test_executions (id, accession_id, specimen_id, requested_test_id, patient_id, facility_id, status,
  started_by, started_by_membership_id, started_at, completed_by, completed_by_membership_id, completed_at,
  idempotency_key, request_sha256, correlation_id, row_version)
select ('b11c0000-0000-4000-8000-00000000000' || n)::uuid, ('b11b0000-0000-4000-8000-00000000000' || n)::uuid,
       ('b11b0000-0000-4000-8000-00000000002' || n)::uuid, ('b11a0000-0000-4000-8000-00000000001' || n)::uuid,
       'b1150000-0000-4000-8000-000000000001', facility, 'completed',
       ('b1110000-0000-4000-8000-00000000000' || enterer)::uuid,
       ('b1130000-0000-4000-8000-00000000000' || enterer)::uuid, clock_timestamp(),
       ('b1110000-0000-4000-8000-00000000000' || enterer)::uuid,
       ('b1130000-0000-4000-8000-00000000000' || enterer)::uuid, clock_timestamp(),
       'onepl-fixture-execution-' || n, repeat('a', 64), 'onepl-fixture', 2
  from onepl_chain;
insert into lab.results (id, execution_id, patient_id, facility_id, created_by, created_by_membership_id)
select ('b11c0000-0000-4000-8000-00000000001' || n)::uuid, ('b11c0000-0000-4000-8000-00000000000' || n)::uuid,
       'b1150000-0000-4000-8000-000000000001', facility, ('b1110000-0000-4000-8000-00000000000' || enterer)::uuid,
       ('b1130000-0000-4000-8000-00000000000' || enterer)::uuid
  from onepl_chain;
insert into lab.result_revisions (id, result_id, execution_id, patient_id, facility_id, version, result_type,
  numeric_value, unit, entered_by, entered_by_membership_id, idempotency_key, request_sha256, correlation_id,
  revision_kind)
select ('b11c0000-0000-4000-8000-00000000002' || n)::uuid, ('b11c0000-0000-4000-8000-00000000001' || n)::uuid,
       ('b11c0000-0000-4000-8000-00000000000' || n)::uuid, 'b1150000-0000-4000-8000-000000000001', facility, 1,
       'numeric', 12.5, 'g/dL', ('b1110000-0000-4000-8000-00000000000' || enterer)::uuid,
       ('b1130000-0000-4000-8000-00000000000' || enterer)::uuid, 'onepl-fixture-result-' || n, repeat('a', 64),
       'onepl-fixture', 'original'
  from onepl_chain;
-- R4 version 1 was marked entered in error by B.
insert into lab.result_invalidations (id, result_id, execution_id, patient_id, facility_id, result_version,
  disposition, actor_id, actor_membership_id, reason, idempotency_key, request_sha256, correlation_id) values
  ('b11d0000-0000-4000-8000-000000000004', 'b11c0000-0000-4000-8000-000000000014',
   'b11c0000-0000-4000-8000-000000000004', 'b1150000-0000-4000-8000-000000000001',
   'b1100000-0000-4000-8000-000000000011', 1, 'entered_in_error', 'b1110000-0000-4000-8000-000000000003',
   'b1130000-0000-4000-8000-000000000003', 'Synthetic entered in error', 'onepl-fixture-invalidation',
   repeat('a', 64), 'onepl-fixture');
set local session_replication_role = origin;
-- Fixture: end

-- Sessions as the services' DatabaseService sets them (actor_subject,
-- facility_id, correlation_id, membership_id, purpose_of_use; '' is missing).
create function pg_temp.onepl_session(member text, purpose text, want_facility text default null,
  want_membership text default null, correlation text default 'onepl-suite-correlation-0001') returns void
language sql as $$
  select set_config('app.actor_subject', 'synthetic:onepl-' || lower(coalesce(m.name, member)), true),
         set_config('app.facility_id', coalesce(want_facility, m.facility::text, ''), true),
         set_config('app.correlation_id', correlation, true),
         set_config('app.membership_id', coalesce(want_membership, 'b1130000-0000-4000-8000-00000000000' || m.n, ''), true),
         set_config('app.purpose_of_use', purpose, true)
    from (select 1) single_row left join onepl_members m on m.name = member
$$;
-- The outcome of one statement: 'ok', or its SQLSTATE and message, and its
-- DETAIL when it has one (" | DETAIL ...").
create function pg_temp.onepl_try(statement text) returns text language plpgsql as $$
declare
  detail text;
begin
  execute statement;
  return 'ok';
exception when others then
  get stacked diagnostics detail = pg_exception_detail;
  return sqlstate || ' ' || sqlerrm || case when coalesce(detail, '') <> '' then ' | DETAIL ' || detail else '' end;
end $$;
create function pg_temp.onepl_expect(label text, actual text, expected text) returns void language plpgsql as $$
begin
  if actual is distinct from expected then
    raise exception 'onepl: %: expected [%], got [%]', label, expected, actual;
  end if;
  perform nextval('pg_temp.q179_passed');
end $$;
-- 0077's refusal, word for word (0077:648): what today's Lab API maps to 409
-- LAB_RESULT_VERIFIER_NOT_INDEPENDENT (lab-executions.service.ts:41, :50-54).
create function pg_temp.refusal_0077() returns text language sql immutable as $$
  select '23514 Result verifier must be independent and result must be eligible'
$$;
-- services/lab-api/src/lab/lab-executions.service.ts govern(verify): today's
-- insert, word for word (:164; no self_check column).
create function pg_temp.onepl_verify_today(chain int, version int, member text, reason text) returns text
language sql as $$
  select format($i$insert into lab.result_verifications(result_id,execution_id,patient_id,facility_id,result_version,verified_by,verified_by_membership_id,verified_at,reason,idempotency_key,request_sha256,correlation_id) values(%L,%L,'b1150000-0000-4000-8000-000000000001',%L,%s,%L,%L,clock_timestamp(),%L,%L,repeat('b',64),'onepl-suite-correlation-0001')$i$,
    'b11c0000-0000-4000-8000-00000000001' || chain, 'b11c0000-0000-4000-8000-00000000000' || chain, c.facility,
    version, 'b1110000-0000-4000-8000-00000000000' || m.n, 'b1130000-0000-4000-8000-00000000000' || m.n, reason,
    'onepl-today-' || chain || '-' || version || '-' || m.n || '-' || md5(coalesce(reason, '')))
    from onepl_chain c, onepl_members m where c.n = chain and m.name = member
$$;
-- The new Lab API's insert, with self_check (and, for the forged-id case, a
-- client-supplied one_person_setting_id).
create function pg_temp.onepl_verify(chain int, version int, member text, self_check boolean, reason text,
  forged_setting uuid default null) returns text language sql as $$
  select format($i$insert into lab.result_verifications(result_id,execution_id,patient_id,facility_id,result_version,
    verified_by,verified_by_membership_id,verified_at,reason,idempotency_key,request_sha256,correlation_id,self_check,
    one_person_setting_id)
    values(%L,%L,'b1150000-0000-4000-8000-000000000001',%L,%s,%L,%L,clock_timestamp(),%L,%L,repeat('b',64),
      'onepl-suite-correlation-0001',%L,%L)$i$,
    'b11c0000-0000-4000-8000-00000000001' || chain, 'b11c0000-0000-4000-8000-00000000000' || chain, c.facility,
    version, 'b1110000-0000-4000-8000-00000000000' || m.n, 'b1130000-0000-4000-8000-00000000000' || m.n, reason,
    'onepl-verify-' || chain || '-' || version || '-' || m.n || '-' || md5(coalesce(reason, '') || self_check::text),
    self_check, forged_setting)
    from onepl_chain c, onepl_members m where c.n = chain and m.name = member
$$;
create function pg_temp.onepl_release(chain int, version int, member text) returns text language sql as $$
  select format($i$insert into lab.result_releases(verification_id,result_id,execution_id,patient_id,facility_id,
    result_version,released_by,released_by_membership_id,released_at,reason,idempotency_key,request_sha256,
    correlation_id)
    values(%L,%L,%L,'b1150000-0000-4000-8000-000000000001',%L,%s,%L,%L,clock_timestamp(),'Synthetic release',
      %L,repeat('b',64),'onepl-suite-correlation-0001')$i$,
    coalesce(current_setting('onepl.verification_' || chain || '_' || version, true), gen_random_uuid()::text),
    'b11c0000-0000-4000-8000-00000000001' || chain, 'b11c0000-0000-4000-8000-00000000000' || chain, c.facility,
    version, 'b1110000-0000-4000-8000-00000000000' || m.n, 'b1130000-0000-4000-8000-00000000000' || m.n,
    'onepl-release-' || chain || '-' || version)
    from onepl_chain c, onepl_members m where c.n = chain and m.name = member
$$;
create function pg_temp.onepl_set(enabled boolean, reason text) returns text language sql as $$
  select format('select * from identity.set_facility_one_person_lab(%L, %L)', enabled, reason)
$$;
grant execute on function pg_temp.onepl_session(text,text,text,text,text), pg_temp.onepl_try(text),
  pg_temp.onepl_expect(text,text,text), pg_temp.refusal_0077(), pg_temp.onepl_verify_today(int,int,text,text),
  pg_temp.onepl_verify(int,int,text,boolean,text,uuid), pg_temp.onepl_release(int,int,text),
  pg_temp.onepl_set(boolean,text) to public;
create temporary table onepl_counts (settings bigint, audit bigint) on commit drop;
grant all on onepl_counts to public;
create function pg_temp.onepl_snapshot() returns void language sql security definer as $$
  delete from onepl_counts;
  insert into onepl_counts select (select count(*) from identity.facility_lab_check_settings),
    (select count(*) from audit.events where action like 'identity.facility.one-person-lab.%');
$$;
create function pg_temp.onepl_unchanged(label text) returns void language plpgsql security definer as $$
begin
  if (select row(settings, audit) from onepl_counts) is distinct from
     row((select count(*) from identity.facility_lab_check_settings),
         (select count(*) from audit.events where action like 'identity.facility.one-person-lab.%')) then
    raise exception 'onepl: % wrote a setting or an audit row', label;
  end if;
end $$;

-- 1. Default off (no setting row): the note's first and third rows. Today's
-- insert and the new one without self_check both get 0077's message, word
-- for word, with no DETAIL; asking a self-check is
-- LAB_RESULT_SECOND_CHECK_REQUIRED.
set local role hid_lab_api_runtime;
select pg_temp.onepl_session('A', 'direct-care');
select pg_temp.onepl_expect('1 off: lab read', lab.one_person_lab_enabled()::text, 'false');
select pg_temp.onepl_expect('1 off (row 1): today''s insert, A checks own R1', pg_temp.onepl_try(
  pg_temp.onepl_verify_today(1, 1, 'A', 'Manual result verified')), pg_temp.refusal_0077());
select pg_temp.onepl_expect('1 off (row 1): the new insert without self_check, A checks own R1', pg_temp.onepl_try(
  pg_temp.onepl_verify(1, 1, 'A', false, 'Manual result verified')),
  '23514 Result verifier must be independent and result must be eligible');
select pg_temp.onepl_expect('1 off (row 3): A asks a self-check of R1', pg_temp.onepl_try(pg_temp.onepl_verify(1, 1, 'A',
  true, 'I am the only scientist here today')), '23514 LAB_RESULT_SECOND_CHECK_REQUIRED');
select pg_temp.onepl_session('B', 'direct-care');
select pg_temp.onepl_expect('1 off: B checks R1 with today''s insert', pg_temp.onepl_try(pg_temp.onepl_verify_today(1, 1,
  'B', 'Manual result verified')), 'ok');
reset role;
select pg_temp.onepl_expect('1 off: B''s row', (select self_check::text || ' ' || coalesce(one_person_setting_id::text, 'null')
  from lab.result_verifications where result_id = 'b11c0000-0000-4000-8000-000000000011'), 'false null');

-- 2. Switching it.
select pg_temp.onepl_snapshot();
set local role hid_identity_api_runtime;
do $$
declare
  attempt record;
begin
  for attempt in select * from (values
    ('A', 'healthcare-operations', null, null, 'onepl-suite-correlation-0001', 'Only one scientist works here',
     '42501 FACILITY_SETTING_PERMISSION_DENIED', 'a lab scientist'),
    ('W', 'healthcare-operations', null, null, 'onepl-suite-correlation-0001', 'Only one scientist works here',
     '42501 FACILITY_SETTING_PERMISSION_DENIED', 'an administrator awaiting review'),
    ('I', 'healthcare-operations', null, null, 'onepl-suite-correlation-0001', 'Only one scientist works here',
     '42501 FACILITY_SETTING_PERMISSION_DENIED', 'an inactive membership'),
    ('ADM2', 'healthcare-operations', 'b1100000-0000-4000-8000-000000000011', null, 'onepl-suite-correlation-0001',
     'Only one scientist works here', '42501 FACILITY_SETTING_PERMISSION_DENIED', 'another facility''s administrator'),
    ('ADM', 'healthcare-operations', null, '', 'onepl-suite-correlation-0001', 'Only one scientist works here',
     '42501 FACILITY_SETTING_PERMISSION_DENIED', 'no membership'),
    ('ADM', 'healthcare-operations', '', null, 'onepl-suite-correlation-0001', 'Only one scientist works here',
     '42501 FACILITY_SETTING_PERMISSION_DENIED', 'no facility'),
    ('ADM', 'healthcare-operations', null, null, '', 'Only one scientist works here',
     '42501 FACILITY_SETTING_PERMISSION_DENIED', 'no correlation id'),
    ('ADM', 'direct-care', null, null, 'onepl-suite-correlation-0001', 'Only one scientist works here',
     '42501 FACILITY_SETTING_PERMISSION_DENIED', 'purpose direct-care'),
    ('nobody', 'healthcare-operations', 'b1100000-0000-4000-8000-000000000011', 'b1130000-0000-4000-8000-000000000001',
     'onepl-suite-correlation-0001', 'Only one scientist works here', '42501 FACILITY_SETTING_PERMISSION_DENIED',
     'an unknown subject with the administrator''s membership'),
    ('ADM', 'healthcare-operations', null, null, 'onepl-suite-correlation-0001', repeat('x', 9),
     '22023 FACILITY_SETTING_REASON_INVALID', 'a reason of 9 characters'),
    ('ADM', 'healthcare-operations', null, null, 'onepl-suite-correlation-0001', repeat('x', 501),
     '22023 FACILITY_SETTING_REASON_INVALID', 'a reason of 501 characters'),
    ('ADM', 'healthcare-operations', null, null, 'onepl-suite-correlation-0001', '   too short    ',
     '22023 FACILITY_SETTING_REASON_INVALID', 'a padded reason of 9 characters'),
    ('ADM', 'healthcare-operations', null, null, 'onepl-suite-correlation-0001', repeat(E'\t', 12),
     '22023 FACILITY_SETTING_REASON_INVALID', 'a reason of 12 tabs'),
    ('ADM', 'healthcare-operations', null, null, 'onepl-suite-correlation-0001', repeat(E'\n', 12),
     '22023 FACILITY_SETTING_REASON_INVALID', 'a reason of 12 line breaks'),
    ('ADM', 'healthcare-operations', null, null, 'onepl-suite-correlation-0001', repeat(U&'\00A0\3000\FEFF\2028', 4),
     '22023 FACILITY_SETTING_REASON_INVALID', 'a reason of 16 Unicode spaces'),
    ('ADM', 'healthcare-operations', null, null, 'onepl-suite-correlation-0001', E'\t\r\n too short \f' || chr(11),
     '22023 FACILITY_SETTING_REASON_INVALID', 'a reason of 9 characters padded with tabs and line breaks'),
    ('ADM', 'healthcare-operations', null, null, 'onepl-suite-correlation-0001', null,
     '22023 FACILITY_SETTING_REASON_INVALID', 'no reason'),
    ('ADM', 'healthcare-operations', null, null, 'onepl-suite-correlation-0001', 'Only one scientist works here',
     '22023 FACILITY_SETTING_INVALID', 'no value'),
    ('ADM', 'healthcare-operations', null, null, 'onepl-suite-correlation-0001', 'Only one scientist works here',
     'P0001 FACILITY_SETTING_UNCHANGED', 'off again while off'))
      s(member, purpose, facility, membership, correlation, reason, expected, what)
  loop
    perform pg_temp.onepl_session(attempt.member, attempt.purpose, attempt.facility, attempt.membership,
      attempt.correlation);
    perform pg_temp.onepl_expect('2 refused: ' || attempt.what,
      pg_temp.onepl_try(case when attempt.what = 'no value'
        then 'select * from identity.set_facility_one_person_lab(null, ' || quote_literal(attempt.reason) || ')'
        else pg_temp.onepl_set(attempt.what not like 'off again%', attempt.reason) end), attempt.expected);
    perform pg_temp.onepl_unchanged('2 refused: ' || attempt.what);
    if attempt.expected like '42501%' then
      perform pg_temp.onepl_expect('2 state refused: ' || attempt.what,
        pg_temp.onepl_try('select * from identity.facility_one_person_lab_state()'), attempt.expected);
    end if;
  end loop;
end $$;
-- The administrator's state read before any switch.
select pg_temp.onepl_session('ADM', 'healthcare-operations');
select pg_temp.onepl_expect('2 state before', (select row(enabled, changed_at, changed_by_name, reason)::text
  from identity.facility_one_person_lab_state()), '(f,,,)');
-- The administrator switches it on (the target state; the reason is trimmed).
select pg_temp.onepl_expect('2 on', pg_temp.onepl_try(pg_temp.onepl_set(true, '  Only one scientist works here  ')), 'ok');
-- Who switched it is named as records name staff (0173, rename B): the registered name too where the two differ.
select pg_temp.onepl_expect('2 state after', (select row(enabled, changed_at is not null, changed_by_name, reason)::text
  from identity.facility_one_person_lab_state()),
  '(t,t,"One Person ADM (registered as Staff ADM)","Only one scientist works here")');
select pg_temp.onepl_snapshot();
select pg_temp.onepl_expect('2 on again: a repeat writes nothing', pg_temp.onepl_try(pg_temp.onepl_set(true,
  'Only one scientist works here')), 'P0001 FACILITY_SETTING_UNCHANGED');
select pg_temp.onepl_unchanged('2 on again');
-- Another facility's administrator switches only their own.
select pg_temp.onepl_session('ADM2', 'healthcare-operations');
select pg_temp.onepl_expect('2 F2 state', (select enabled::text from identity.facility_one_person_lab_state()), 'false');
select pg_temp.onepl_expect('2 F2 on', pg_temp.onepl_try(pg_temp.onepl_set(true, 'Trial of the switch at F2')), 'ok');
select pg_temp.onepl_expect('2 F2 off', pg_temp.onepl_try(pg_temp.onepl_set(false, 'Trial over, two people again')), 'ok');
-- Runtime roles cannot touch the tables.
do $$
declare
  statement text;
begin
  foreach statement in array array[
    'select 1 from identity.facility_lab_check_settings',
    'insert into identity.facility_lab_check_settings (facility_id) values (null)',
    'update identity.facility_lab_check_settings set reason = reason',
    'delete from identity.facility_lab_check_settings',
    'select 1 from identity.facility_lab_check_current',
    'update identity.facility_lab_check_current set row_version = row_version',
    'delete from identity.facility_lab_check_current'] loop
    perform pg_temp.onepl_expect('2 identity runtime: ' || statement, left(pg_temp.onepl_try(statement), 5), '42501');
  end loop;
end $$;
set local role hid_lab_api_runtime;
select pg_temp.onepl_expect('2 lab runtime select', left(pg_temp.onepl_try(
  'select 1 from identity.facility_lab_check_settings'), 5), '42501');
select pg_temp.onepl_expect('2 lab runtime insert', left(pg_temp.onepl_try(
  'insert into identity.facility_lab_check_current (facility_id, setting_id) values (null, null)'), 5), '42501');
reset role;
-- The rows: F1 one setting and one audit row with exactly these columns; F2 two.
select pg_temp.onepl_expect('2 F1 setting', (select string_agg(row(one_person, reason, set_by_account_id,
    set_by_membership_id, organization_id, correlation_id)::text, ';')
  from identity.facility_lab_check_settings where facility_id = 'b1100000-0000-4000-8000-000000000011'),
  '(t,"Only one scientist works here",b1110000-0000-4000-8000-000000000001,b1130000-0000-4000-8000-000000000001,'
  || 'b1100000-0000-4000-8000-000000000001,onepl-suite-correlation-0001)');
select pg_temp.onepl_expect('2 F1 audit', (select string_agg(row(event.correlation_id, event.actor_type,
    event.actor_subject, event.actor_account_id, event.actor_membership_id, event.organization_id,
    event.facility_id, event.patient_id, event.action, event.outcome, event.resource_type, event.resource_id,
    event.purpose_of_use, event.reason, event.provenance, event.source_system,
    event.details = jsonb_build_object('settingId', setting.id, 'onePersonLab', true, 'previous', false))::text, ';')
  from audit.events event join identity.facility_lab_check_settings setting
    on setting.facility_id = event.facility_id
 where event.action like 'identity.facility.one-person-lab.%'
   and event.facility_id = 'b1100000-0000-4000-8000-000000000011'),
  '(onepl-suite-correlation-0001,staff,synthetic:onepl-adm,b1110000-0000-4000-8000-000000000001,'
  || 'b1130000-0000-4000-8000-000000000001,b1100000-0000-4000-8000-000000000001,'
  || 'b1100000-0000-4000-8000-000000000011,,identity.facility.one-person-lab.on,success,facility,'
  || 'b1100000-0000-4000-8000-000000000011,healthcare-operations,"Only one scientist works here",application,'
  || 'identity-api,t)');
select pg_temp.onepl_expect('2 F2 rows', (select count(*)::text || ' ' || string_agg(event.action || ':'
    || (event.details ->> 'previous'), ',' order by event.sequence_id)
  from audit.events event where event.action like 'identity.facility.one-person-lab.%'
   and event.facility_id = 'b1100000-0000-4000-8000-000000000012'),
  '2 identity.facility.one-person-lab.on:false,identity.facility.one-person-lab.off:true');
select pg_temp.onepl_expect('2 F2 settings', (select count(*)::text from identity.facility_lab_check_settings
  where facility_id = 'b1100000-0000-4000-8000-000000000012'), '2');
-- The owner cannot change or delete a setting row, nor delete the current row.
select pg_temp.onepl_expect('2 owner update', pg_temp.onepl_try(
  'update identity.facility_lab_check_settings set reason = reason'),
  '55000 identity.facility_lab_check_settings is append-only');
select pg_temp.onepl_expect('2 owner delete', pg_temp.onepl_try('delete from identity.facility_lab_check_settings'),
  '55000 identity.facility_lab_check_settings is append-only');
select pg_temp.onepl_expect('2 owner delete current', pg_temp.onepl_try('delete from identity.facility_lab_check_current'),
  '55000 identity.facility_lab_check_current is append-only');
-- No foreign key to auth.accounts: the member key still refuses a setting whose account is not the membership's
-- (as the owner, past the setter), and names it.
select pg_temp.onepl_expect('2 the member key checks the account', pg_temp.onepl_try($i$insert into
  identity.facility_lab_check_settings (facility_id, organization_id, one_person, reason, set_by_account_id,
  set_by_membership_id, correlation_id) values ('b1100000-0000-4000-8000-000000000011',
  'b1100000-0000-4000-8000-000000000001', true, 'A setting written past the setter', 'b1110000-0000-4000-8000-000000000002',
  'b1130000-0000-4000-8000-000000000001', 'onepl-suite-correlation-0001')$i$),
  '23503 insert or update on table "facility_lab_check_settings" violates foreign key constraint '
  || '"facility_lab_check_settings_member_fk" | DETAIL Key (set_by_membership_id, facility_id, set_by_account_id)='
  || '(b1130000-0000-4000-8000-000000000001, b1100000-0000-4000-8000-000000000011, '
  || 'b1110000-0000-4000-8000-000000000002) is not present in table "staff_facility_memberships".');
select set_config('onepl.setting_on', (select setting_id::text from identity.facility_lab_check_current
  where facility_id = 'b1100000-0000-4000-8000-000000000011'), true);
select set_config('onepl.setting_f2', (select setting_id::text from identity.facility_lab_check_current
  where facility_id = 'b1100000-0000-4000-8000-000000000012'), true);

-- 3. On: the note's second and fourth rows.
set local role hid_lab_api_runtime;
select pg_temp.onepl_session('A', 'direct-care');
select pg_temp.onepl_expect('3 lab read at F1', lab.one_person_lab_enabled()::text, 'true');
select pg_temp.onepl_expect('3 on (row 2): today''s insert, A checks own R7: 0077''s message, word for word, with the '
  || 'DETAIL', pg_temp.onepl_try(pg_temp.onepl_verify_today(7, 1, 'A', 'Manual result verified')),
  '23514 Result verifier must be independent and result must be eligible | DETAIL LAB_RESULT_SELF_CHECK_REASON_REQUIRED');
select pg_temp.onepl_expect('3 on (row 2): the message alone is 0077''s, which today''s Lab API maps to 409',
  split_part(pg_temp.onepl_try(pg_temp.onepl_verify_today(7, 1, 'A', 'Manual result verified')), ' | ', 1),
  pg_temp.refusal_0077());
select pg_temp.onepl_expect('3 on (row 2): the new insert without self_check, A checks own R8', pg_temp.onepl_try(
  pg_temp.onepl_verify(8, 1, 'A', false, 'Manual result verified')),
  '23514 Result verifier must be independent and result must be eligible | DETAIL LAB_RESULT_SELF_CHECK_REASON_REQUIRED');
select pg_temp.onepl_expect('3 A with a 7-character reason', pg_temp.onepl_try(pg_temp.onepl_verify(2, 1, 'A', true,
  'checked')), '22023 LAB_RESULT_SELF_CHECK_REASON_INVALID');
select pg_temp.onepl_expect('3 A with a padded reason', pg_temp.onepl_try(pg_temp.onepl_verify(2, 1, 'A', true,
  '    checked     ')), '22023 LAB_RESULT_SELF_CHECK_REASON_INVALID');
select pg_temp.onepl_expect('3 A with 12 tabs', pg_temp.onepl_try(pg_temp.onepl_verify(2, 1, 'A', true,
  repeat(E'\t', 12))), '22023 LAB_RESULT_SELF_CHECK_REASON_INVALID');
select pg_temp.onepl_expect('3 A with 12 line breaks', pg_temp.onepl_try(pg_temp.onepl_verify(2, 1, 'A', true,
  repeat(E'\n', 12))), '22023 LAB_RESULT_SELF_CHECK_REASON_INVALID');
select pg_temp.onepl_expect('3 A with 16 Unicode spaces', pg_temp.onepl_try(pg_temp.onepl_verify(2, 1, 'A', true,
  repeat(U&'\00A0\3000\FEFF\2028', 4))), '22023 LAB_RESULT_SELF_CHECK_REASON_INVALID');
select pg_temp.onepl_expect('3 A with a 501-character reason', pg_temp.onepl_try(pg_temp.onepl_verify(2, 1, 'A', true,
  repeat('y', 501))), '22023 LAB_RESULT_SELF_CHECK_REASON_INVALID');
-- B (not the enterer) may not ask a self-check.
select pg_temp.onepl_session('B', 'direct-care');
select pg_temp.onepl_expect('3 B asks a self-check of A''s version: LAB_RESULT_SELF_CHECK_NOT_YOURS',
  pg_temp.onepl_try(pg_temp.onepl_verify(2, 1, 'B', true, 'I would like to check this myself')),
  '23514 LAB_RESULT_SELF_CHECK_NOT_YOURS');
-- B's ordinary check with a forged setting id: the id is dropped.
select pg_temp.onepl_expect('3 B with a forged setting id', pg_temp.onepl_try(pg_temp.onepl_verify(3, 1, 'B', false,
  'Manual result verified', current_setting('onepl.setting_on')::uuid)), 'ok');
-- A's self-check with the other facility's setting id: replaced by F1's (the note's row 4).
select pg_temp.onepl_session('A', 'direct-care');
select pg_temp.onepl_expect('3 on (row 4): A self-check', pg_temp.onepl_try(pg_temp.onepl_verify(2, 1, 'A', true,
  '  I am the only scientist at this lab  ', current_setting('onepl.setting_f2')::uuid)), 'ok');
reset role;
select pg_temp.onepl_expect('3 the self-check row', (select row(self_check, one_person_setting_id::text =
    current_setting('onepl.setting_on'), reason, verified_by)::text
  from lab.result_verifications where result_id = 'b11c0000-0000-4000-8000-000000000012' and result_version = 1),
  '(t,t,"  I am the only scientist at this lab  ",b1110000-0000-4000-8000-000000000002)');
select pg_temp.onepl_expect('3 B''s row', (select self_check::text || ' ' || coalesce(one_person_setting_id::text, 'null')
  from lab.result_verifications where result_id = 'b11c0000-0000-4000-8000-000000000013'), 'false null');
select set_config('onepl.verification_2_1', (select id::text from lab.result_verifications
  where result_id = 'b11c0000-0000-4000-8000-000000000012' and result_version = 1), true);
-- A releases the self-checked version while the switch is on.
set local role hid_lab_api_runtime;
select pg_temp.onepl_session('A', 'direct-care');
select pg_temp.onepl_expect('3 A releases', pg_temp.onepl_try(pg_temp.onepl_release(2, 1, 'A')), 'ok');
reset role;
-- A correction v2 by A needs its own self-check.
set local session_replication_role = replica;
update lab.results set current_version = 2 where id = 'b11c0000-0000-4000-8000-000000000012';
insert into lab.result_revisions (id, result_id, execution_id, patient_id, facility_id, version, result_type,
  numeric_value, unit, entered_by, entered_by_membership_id, idempotency_key, request_sha256, correlation_id,
  revision_kind, supersedes_version, correction_reason) values
  ('b11c0000-0000-4000-8000-000000000032', 'b11c0000-0000-4000-8000-000000000012',
   'b11c0000-0000-4000-8000-000000000002', 'b1150000-0000-4000-8000-000000000001',
   'b1100000-0000-4000-8000-000000000011', 2, 'numeric', 13.1, 'g/dL', 'b1110000-0000-4000-8000-000000000002',
   'b1130000-0000-4000-8000-000000000002', 'onepl-fixture-correction-2', repeat('a', 64), 'onepl-fixture',
   'correction', 1, 'Transcription error corrected');
set local session_replication_role = origin;
set local role hid_lab_api_runtime;
select pg_temp.onepl_session('A', 'direct-care');
select pg_temp.onepl_expect('3 v2 without self_check', pg_temp.onepl_try(pg_temp.onepl_verify(2, 2, 'A', false,
  'Manual result verified')),
  '23514 Result verifier must be independent and result must be eligible | DETAIL LAB_RESULT_SELF_CHECK_REASON_REQUIRED');
select pg_temp.onepl_expect('3 v2 self-check', pg_temp.onepl_try(pg_temp.onepl_verify(2, 2, 'A', true,
  'Rechecked the corrected value myself')), 'ok');
-- A record merged into another (0175): the lab finishes the work it already holds on it (0175's Q10 A), and a
-- self-check there is the same check. The merge is written as 0175's approval leaves it (status merged, the source's
-- grants ended). Two-person rules hold there too: without self_check, 0077's refusal with the DETAIL.
reset role;
savepoint merged_record;
set local session_replication_role = replica;
insert into identity.patients (id, hid_code, first_name, last_name, full_name, status) values
  ('b1150000-0000-4000-8000-000000000002', 'HID-SNGLLAB3', 'One', 'Kept', 'One Kept Patient', 'active');
insert into identity.patient_merges (id, facility_id, source_patient_id, target_patient_id, requested_by_account_id,
  requested_by_membership_id, reason, status, request_idempotency_key, request_sha256, decided_by_account_id,
  decided_by_membership_id, decided_at, decision_reason, decision_idempotency_key, decision_request_sha256, merged_at,
  undo_until)
values ('b1170000-0000-4000-8000-000000000001', 'b1100000-0000-4000-8000-000000000011',
  'b1150000-0000-4000-8000-000000000001', 'b1150000-0000-4000-8000-000000000002',
  'b1110000-0000-4000-8000-000000000003', 'b1130000-0000-4000-8000-000000000003', 'Same fictional person', 'merged',
  'onepl-fixture-merge-request', repeat('a', 64), 'b1110000-0000-4000-8000-000000000001',
  'b1130000-0000-4000-8000-000000000001', clock_timestamp(), 'Same fictional person', 'onepl-fixture-merge-decide-1',
  repeat('b', 64), now(), now() + interval '30 days');
update identity.patients set status = 'merged' where id = 'b1150000-0000-4000-8000-000000000001';
update identity.consent_grants set status = 'revoked', revoked_at = clock_timestamp()
 where patient_id = 'b1150000-0000-4000-8000-000000000001';
set local session_replication_role = origin;
set local role hid_lab_api_runtime;
select pg_temp.onepl_session('A', 'direct-care');
select set_config('app.own_facility_work', '0133', true);
select pg_temp.onepl_expect('3 merged record: no grant opens it for writing', lab.context_allows(
  'b1150000-0000-4000-8000-000000000001', 'b1100000-0000-4000-8000-000000000011', 'write_records')::text, 'false');
select pg_temp.onepl_expect('3 merged record: A without self_check', pg_temp.onepl_try(pg_temp.onepl_verify(8, 1, 'A',
  false, 'Manual result verified')),
  '23514 Result verifier must be independent and result must be eligible | DETAIL LAB_RESULT_SELF_CHECK_REASON_REQUIRED');
select pg_temp.onepl_expect('3 merged record: A''s self-check', pg_temp.onepl_try(pg_temp.onepl_verify(8, 1, 'A', true,
  'I am the only scientist at this lab')), 'ok');
reset role;
select pg_temp.onepl_expect('3 merged record: the self-check row', (select row(self_check, one_person_setting_id::text =
    current_setting('onepl.setting_on'), patient_id)::text
  from lab.result_verifications where result_id = 'b11c0000-0000-4000-8000-000000000018' and result_version = 1),
  '(t,t,b1150000-0000-4000-8000-000000000001)');
rollback to savepoint merged_record;
-- The checked versions parts 4 and 5 release: R8 v1, checked by A alone and released by A now; R2 v2, checked by A alone
-- and not released yet; R1 v1 and R3 v1, entered by A, checked by B and not released yet.
set local role hid_lab_api_runtime;
select pg_temp.onepl_session('A', 'direct-care');
select pg_temp.onepl_expect('3 R8 self-check', pg_temp.onepl_try(pg_temp.onepl_verify(8, 1, 'A', true,
  'I am the only scientist at this lab')), 'ok');
reset role;
select set_config('onepl.verification_1_1', (select id::text from lab.result_verifications
  where result_id = 'b11c0000-0000-4000-8000-000000000011' and result_version = 1 and not self_check), true);
select set_config('onepl.verification_2_2', (select id::text from lab.result_verifications
  where result_id = 'b11c0000-0000-4000-8000-000000000012' and result_version = 2 and self_check), true);
select set_config('onepl.verification_3_1', (select id::text from lab.result_verifications
  where result_id = 'b11c0000-0000-4000-8000-000000000013' and result_version = 1 and not self_check), true);
select set_config('onepl.verification_8_1', (select id::text from lab.result_verifications
  where result_id = 'b11c0000-0000-4000-8000-000000000018' and result_version = 1 and self_check), true);
set local role hid_lab_api_runtime;
select pg_temp.onepl_expect('3 A releases R8', pg_temp.onepl_try(pg_temp.onepl_release(8, 1, 'A')), 'ok');
-- The other facility is off: G may not check G's own result.
select pg_temp.onepl_session('G', 'direct-care');
select pg_temp.onepl_expect('3 lab read at F2', lab.one_person_lab_enabled()::text, 'false');
select pg_temp.onepl_expect('3 G self-check at F2 (off there)', pg_temp.onepl_try(pg_temp.onepl_verify(6, 1, 'G', true,
  'I am the only scientist at this lab')), '23514 LAB_RESULT_SECOND_CHECK_REQUIRED');
select pg_temp.onepl_expect('3 G with today''s insert at F2 (off there): no DETAIL', pg_temp.onepl_try(
  pg_temp.onepl_verify_today(6, 1, 'G', 'Manual result verified')), pg_temp.refusal_0077());
-- The read reveals nothing without an active membership at the facility.
select pg_temp.onepl_session('A', 'direct-care', null, '');
select pg_temp.onepl_expect('3 lab read without membership', lab.one_person_lab_enabled()::text, 'false');
select pg_temp.onepl_session('G', 'direct-care', 'b1100000-0000-4000-8000-000000000011');
select pg_temp.onepl_expect('3 lab read at F1 with an F2 membership', lab.one_person_lab_enabled()::text, 'false');
select pg_temp.onepl_session('I', 'direct-care');
select pg_temp.onepl_expect('3 lab read with an inactive membership', lab.one_person_lab_enabled()::text, 'false');
select pg_temp.onepl_session('nobody', 'direct-care', 'b1100000-0000-4000-8000-000000000011',
  'b1130000-0000-4000-8000-000000000002');
select pg_temp.onepl_expect('3 lab read by an unknown subject', lab.one_person_lab_enabled()::text, 'false');
reset role;

-- 4. Off again.
set local role hid_identity_api_runtime;
select pg_temp.onepl_session('ADM', 'healthcare-operations');
select pg_temp.onepl_expect('4 off', pg_temp.onepl_try(pg_temp.onepl_set(false, 'A second scientist has joined')), 'ok');
select pg_temp.onepl_expect('4 state', (select row(enabled, reason)::text from identity.facility_one_person_lab_state()),
  '(f,"A second scientist has joined")');
set local role hid_lab_api_runtime;
select pg_temp.onepl_session('A', 'direct-care');
select pg_temp.onepl_expect('4 lab read', lab.one_person_lab_enabled()::text, 'false');
select pg_temp.onepl_expect('4 off (row 3): A self-check', pg_temp.onepl_try(pg_temp.onepl_verify(5, 1, 'A', true,
  'I am the only scientist at this lab')), '23514 LAB_RESULT_SECOND_CHECK_REQUIRED');
select pg_temp.onepl_expect('4 off (row 1): A without self_check, no DETAIL once off', pg_temp.onepl_try(
  pg_temp.onepl_verify(1, 1, 'A', false, 'Manual result verified')), pg_temp.refusal_0077());
select pg_temp.onepl_expect('4 off (row 1): today''s insert, no DETAIL once off', pg_temp.onepl_try(
  pg_temp.onepl_verify_today(7, 1, 'A', 'Manual result verified')), pg_temp.refusal_0077());
reset role;
select pg_temp.onepl_expect('4 the earlier self-check is kept', (select row(self_check, one_person_setting_id::text =
    current_setting('onepl.setting_on'))::text
  from lab.result_verifications where result_id = 'b11c0000-0000-4000-8000-000000000012' and result_version = 1),
  '(t,t)');
select pg_temp.onepl_expect('4 the earlier self-check is immutable', left(pg_temp.onepl_try(
  'update lab.result_verifications set self_check = false, one_person_setting_id = null where result_id = '
  || quote_literal('b11c0000-0000-4000-8000-000000000012')), 5), '55000');
select pg_temp.onepl_expect('4 audit F1', (select string_agg(event.action || ':' || (event.details ->> 'previous'), ','
    order by event.sequence_id)
  from audit.events event where event.action like 'identity.facility.one-person-lab.%'
   and event.facility_id = 'b1100000-0000-4000-8000-000000000011'),
  'identity.facility.one-person-lab.on:false,identity.facility.one-person-lab.off:true');

-- 4b. Off: a version its own author checked needs someone else to release it. R2 v2 was entered and checked by A.
set local role hid_lab_api_runtime;
select pg_temp.onepl_session('A', 'direct-care');
select pg_temp.onepl_expect('4b off: A releases R2 v2, which A checked alone', pg_temp.onepl_try(
  pg_temp.onepl_release(2, 2, 'A')), '23514 LAB_RESULT_SECOND_PERSON_RELEASE_REQUIRED');
-- Every refusal before 0181 keeps its code: the version, the actor, the exact check, and the released version's key.
select pg_temp.onepl_expect('4b off: A releases R2 v1, no longer the current version', pg_temp.onepl_try(
  pg_temp.onepl_release(2, 1, 'A')), '23514 Governance command must bind the exact current result version');
select pg_temp.onepl_expect('4b off: A releases R2 v2 as another member', pg_temp.onepl_try(replace(
  pg_temp.onepl_release(2, 2, 'A'), 'b1130000-0000-4000-8000-000000000002', 'b1130000-0000-4000-8000-000000000003')),
  '42501 Release actor must match authenticated database context');
select pg_temp.onepl_expect('4b off: A releases R2 v2 naming another check', pg_temp.onepl_try(replace(
  pg_temp.onepl_release(2, 2, 'A'), current_setting('onepl.verification_2_2'),
  current_setting('onepl.verification_8_1'))), '23514 Release requires exact valid verification');
-- (With a key of its own: the first release's key would break a second unique index, and which one PostgreSQL names
-- depends on the order the indexes were made in.)
select pg_temp.onepl_expect('4b off: A releases R8 again, already released', split_part(pg_temp.onepl_try(replace(
  pg_temp.onepl_release(8, 1, 'A'), 'onepl-release-8-1', 'onepl-release-8-1-again')), ' | DETAIL', 1),
  '23505 duplicate key value violates unique constraint "result_releases_result_id_result_version_key"');
reset role;
savepoint entered_in_error;
set local session_replication_role = replica;
insert into lab.result_invalidations (id, result_id, execution_id, patient_id, facility_id, result_version,
  disposition, actor_id, actor_membership_id, reason, idempotency_key, request_sha256, correlation_id) values
  ('b11d0000-0000-4000-8000-000000000002', 'b11c0000-0000-4000-8000-000000000012',
   'b11c0000-0000-4000-8000-000000000002', 'b1150000-0000-4000-8000-000000000001',
   'b1100000-0000-4000-8000-000000000011', 2, 'entered_in_error', 'b1110000-0000-4000-8000-000000000003',
   'b1130000-0000-4000-8000-000000000003', 'Synthetic entered in error', 'onepl-suite-invalidation-2',
   repeat('a', 64), 'onepl-fixture');
set local session_replication_role = origin;
set local role hid_lab_api_runtime;
select pg_temp.onepl_session('A', 'direct-care');
select pg_temp.onepl_expect('4b off: A releases R2 v2 once it is marked entered in error', pg_temp.onepl_try(
  pg_temp.onepl_release(2, 2, 'A')), '23514 Release requires exact valid verification');
select pg_temp.onepl_session('B', 'direct-care');
select pg_temp.onepl_expect('4b off: B releases R2 v2 once it is marked entered in error', pg_temp.onepl_try(
  pg_temp.onepl_release(2, 2, 'B')), '23514 Release requires exact valid verification');
reset role;
rollback to savepoint entered_in_error;
-- A version B checked is released as before, by A who entered it (R3) and by B who checked it (R1).
set local role hid_lab_api_runtime;
select pg_temp.onepl_session('A', 'direct-care');
select pg_temp.onepl_expect('4b off: A releases R3, which A entered and B checked', pg_temp.onepl_try(
  pg_temp.onepl_release(3, 1, 'A')), 'ok');
select pg_temp.onepl_session('B', 'direct-care');
select pg_temp.onepl_expect('4b off: B releases R1, which A entered and B checked', pg_temp.onepl_try(
  pg_temp.onepl_release(1, 1, 'B')), 'ok');
-- R2 v2: B cannot check it (it is checked once), and releases it. Undone, so part 5 releases it with the switch on again.
reset role;
savepoint second_person;
set local role hid_lab_api_runtime;
select pg_temp.onepl_expect('4b off: B cannot check R2 v2 a second time', split_part(pg_temp.onepl_try(
  pg_temp.onepl_verify(2, 2, 'B', false, 'Manual result verified')), ' | DETAIL', 1),
  '23505 duplicate key value violates unique constraint "result_verifications_result_id_result_version_key"');
select pg_temp.onepl_expect('4b off: B releases R2 v2, which A checked alone', pg_temp.onepl_try(
  pg_temp.onepl_release(2, 2, 'B')), 'ok');
reset role;
select pg_temp.onepl_expect('4b R2 v2: checked by A, released by B', (select verification.self_check || ' '
    || verification.verified_by || ' ' || release.released_by
  from lab.result_verifications verification join lab.result_releases release on release.verification_id = verification.id
 where verification.result_id = 'b11c0000-0000-4000-8000-000000000012' and verification.result_version = 2),
  'true b1110000-0000-4000-8000-000000000002 b1110000-0000-4000-8000-000000000003');
rollback to savepoint second_person;
select pg_temp.onepl_expect('4b the versions released', (select string_agg(right(release.result_id::text, 1) || ' v'
    || release.result_version, ', ' order by release.result_id, release.result_version) from lab.result_releases release
 where release.result_id::text like 'b11c0000-%'), '1 v1, 2 v1, 3 v1, 8 v1');

-- 5. An invalidated version keeps 0077's message, no DETAIL, off and on, whoever checks it and whatever is asked;
-- the rest of governance is unchanged.
set local role hid_lab_api_runtime;
select pg_temp.onepl_session('A', 'direct-care');
select pg_temp.onepl_expect('5 invalidated, off: A without self_check', pg_temp.onepl_try(pg_temp.onepl_verify(4, 1, 'A',
  false, 'Manual result verified')), pg_temp.refusal_0077());
select pg_temp.onepl_expect('5 invalidated, off: A asks a self-check', pg_temp.onepl_try(pg_temp.onepl_verify(4, 1, 'A',
  true, 'I am the only scientist at this lab')), pg_temp.refusal_0077());
set local role hid_identity_api_runtime;
select pg_temp.onepl_session('ADM', 'healthcare-operations');
select pg_temp.onepl_expect('5 on', pg_temp.onepl_try(pg_temp.onepl_set(true, 'Second scientist left again')), 'ok');
set local role hid_lab_api_runtime;
-- On again: the switch as it is now decides, so A releases R2 v2, checked under an earlier setting.
select pg_temp.onepl_session('A', 'direct-care');
select pg_temp.onepl_expect('5 on again: A releases R2 v2, which A checked alone', pg_temp.onepl_try(
  pg_temp.onepl_release(2, 2, 'A')), 'ok');
select pg_temp.onepl_session('B', 'direct-care');
select pg_temp.onepl_expect('5 invalidated, on: another person', pg_temp.onepl_try(pg_temp.onepl_verify(4, 1, 'B', false,
  'Manual result verified')), pg_temp.refusal_0077());
select pg_temp.onepl_expect('5 invalidated, on: another person asks a self-check (not NOT_YOURS)', pg_temp.onepl_try(
  pg_temp.onepl_verify(4, 1, 'B', true, 'I would like to check this myself')), pg_temp.refusal_0077());
select pg_temp.onepl_session('A', 'direct-care');
select pg_temp.onepl_expect('5 invalidated, on: A asks a self-check', pg_temp.onepl_try(pg_temp.onepl_verify(4, 1, 'A',
  true, 'I am the only scientist at this lab')), pg_temp.refusal_0077());
select pg_temp.onepl_expect('5 invalidated, on: A without self_check (no DETAIL)', pg_temp.onepl_try(
  pg_temp.onepl_verify(4, 1, 'A', false, 'Manual result verified')), pg_temp.refusal_0077());
select pg_temp.onepl_expect('5 invalidated, on: today''s insert (no DETAIL)', pg_temp.onepl_try(
  pg_temp.onepl_verify_today(4, 1, 'A', 'Manual result verified')), pg_temp.refusal_0077());
select pg_temp.onepl_expect('5 wrong version', pg_temp.onepl_try(pg_temp.onepl_verify(5, 2, 'A', true,
  'I am the only scientist at this lab')), '23514 Governance command must bind the exact current result version');
select pg_temp.onepl_expect('5 another verifier', pg_temp.onepl_try(replace(pg_temp.onepl_verify(5, 1, 'A', true,
  'I am the only scientist at this lab'), 'b1110000-0000-4000-8000-000000000002', 'b1110000-0000-4000-8000-000000000003')),
  '42501 Verifier must match authenticated database context');
select pg_temp.onepl_expect('5 release without verification', pg_temp.onepl_try(pg_temp.onepl_release(5, 1, 'A')),
  '23514 Release requires exact valid verification');
select pg_temp.onepl_expect('5 release by another actor', pg_temp.onepl_try(replace(pg_temp.onepl_release(2, 2, 'A'),
  'b1130000-0000-4000-8000-000000000002', 'b1130000-0000-4000-8000-000000000003')),
  '42501 Release actor must match authenticated database context');
select pg_temp.onepl_expect('5 invalidation by another actor', pg_temp.onepl_try(format(
  $i$insert into lab.result_invalidations(result_id,execution_id,patient_id,facility_id,result_version,disposition,
    actor_id,actor_membership_id,reason,idempotency_key,request_sha256,correlation_id)
    values('b11c0000-0000-4000-8000-000000000015','b11c0000-0000-4000-8000-000000000005',
    'b1150000-0000-4000-8000-000000000001','b1100000-0000-4000-8000-000000000011',1,'entered_in_error',
    'b1110000-0000-4000-8000-000000000003','b1130000-0000-4000-8000-000000000003','Synthetic entered in error',
    'onepl-suite-invalidation',repeat('b',64),'onepl-suite-correlation-0001')$i$)),
  '42501 Invalidation actor must match authenticated database context');
reset role;
-- The check constraint and the foreign key, past the governance trigger
-- (disabled for these inserts only): a self-check needs a setting of its
-- facility and a reason of 10-500 characters, and a setting needs a
-- self-check.
alter table lab.result_verifications disable trigger lab_verification_validate;
select pg_temp.onepl_expect('5 self_check without a setting', split_part(pg_temp.onepl_try(pg_temp.onepl_verify(5, 1, 'A', true,
  'I am the only scientist at this lab')), ' | DETAIL', 1),
  '23514 new row for relation "result_verifications" violates check constraint "result_verifications_self_check_ck"');
select pg_temp.onepl_expect('5 a setting without self_check', split_part(pg_temp.onepl_try(pg_temp.onepl_verify(5, 1, 'B', false,
  'I am the only scientist at this lab', current_setting('onepl.setting_on')::uuid)), ' | DETAIL', 1),
  '23514 new row for relation "result_verifications" violates check constraint "result_verifications_self_check_ck"');
select pg_temp.onepl_expect('5 a self-check with a short reason', split_part(pg_temp.onepl_try(pg_temp.onepl_verify(5, 1, 'A', true,
  'checked', current_setting('onepl.setting_on')::uuid)), ' | DETAIL', 1),
  '23514 new row for relation "result_verifications" violates check constraint "result_verifications_self_check_ck"');
select pg_temp.onepl_expect('5 another facility''s setting', left(pg_temp.onepl_try(pg_temp.onepl_verify(5, 1, 'A', true,
  'I am the only scientist at this lab', current_setting('onepl.setting_f2')::uuid)), 5), '23503');
alter table lab.result_verifications enable trigger lab_verification_validate;

do $$
begin
  raise notice '0181 lab one-person check suite: % cases passed', currval('pg_temp.q179_passed');
end $$;

rollback;
\if :q179_dblink_available
\if :q179_dblink_create
drop extension dblink;
\endif
\endif
