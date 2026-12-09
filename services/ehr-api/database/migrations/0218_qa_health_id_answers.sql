-- QA items 16 and 18 (provisional 0218): a desk learns whether a Health ID
-- exists only on its own side of the seals, whatever the Health ID's shape at
-- a QA desk; and support's applications list can tell a QA application.
-- Written on staging-novu-ci-20261005 at dc90a888 (0001-0169). It applies
-- there (its own branch) and after 0170 (j-int), release J's 0171-0174 and QA
-- items 1, 5 and 4 (0215-0217): none of them replaces a body, table or index
-- this file reads (measured on copies at 0169 and at 0217: the four seal
-- helpers' md5s, identity.patients' Health ID column, index and row-level
-- security, and identity.organization_applications' two columns are the
-- same). The number is provisional. No migration number appears inside a
-- function body this file writes, so renumbering keeps every md5; its
-- messages start with the number, as 0215's do. The declaration in
-- config/production-schema-compatibility.json is not part of this file.
--
-- Why: the owner, through the coordinator on 5 December 2026 (hid-system
-- #258, comment 7427961297; assignment 7427965685): "make everything work on
-- QAs. accross all apps", with the Demo tenant kept sealed. QA patients made
-- in the app or at a QA desk (QA item 1) get ordinary 6-character Health
-- IDs. Identity answers "No such patient" at a desk only when it can tell
-- that no patient has the Health ID (Q100 B), and today it asks
-- identity.support_health_id_matches (0109), which counts every patient on
-- every side. So today a QA desk gets that answer only for HID-ZQA shapes,
-- and a real desk could learn that a QA patient's ordinary Health ID exists.
-- Identity's runtime cannot tell which side a Health ID's patient is on, and
-- may not read identity.organization_applications at all.
--
-- WHAT IT DOES (nothing else)
-- A1 identity.desk_health_id_issued(requested_facility_id uuid, candidate
--    text) returns boolean: whether a patient record of any status on that
--    facility's side of the seals has the Health ID. The side is read from
--    0098's identity.sealed_demo_facility and 0123's
--    identity.sealed_qa_facility, as Identity reads it: at a QA facility only
--    a sealed QA patient counts, at the demo facility only a sealed demo
--    patient, at any other facility only a patient in neither seal. So a QA
--    desk never learns whether a real or demo Health ID exists, and a real
--    desk never learns whether a QA or demo one does. The candidate is HID-
--    and 6 to 32 Health ID characters, upper case, as 0109 takes them; a
--    null facility, a null candidate or any other candidate raises 22023
--    "Desk Health ID check: ...", and a facility both seals mark (0123's
--    triggers never allow one) raises 55000. The match is
--    upper(hid_code) = candidate, which uses 0002's unique index
--    patients_hid_code_ci_uq, so at most one patient is looked at. Nothing
--    else about any patient is answered.
-- A2 identity.sealed_qa_application(requested_application_id uuid) returns
--    boolean: whether an organization application is a sealed QA facility's
--    (0098's identity.sealed_demo_application, for QA). The applications list
--    marks it qa.
-- Both are plpgsql (no table is opened when they are created), STABLE,
-- SECURITY DEFINER, search_path pg_catalog, pg_temp (every name
-- schema-qualified), owned by the owner of identity.patients, which owns
-- identity.organization_applications and the four helpers they call (they
-- read past row-level security as 0109's check does: identity.patients is
-- not FORCE ROW LEVEL SECURITY). EXECUTE is revoked from PUBLIC; A1 is
-- granted to hid_identity_runtime only (as 0109), A2 to hid_identity_runtime
-- and hid_schema_test_runtime (as 0098's application marker), each only where
-- the role exists (a fresh build creates the runtime roles after the
-- migrations; runtime-grants.sql grants them then). Two comments. No table,
-- column, index, policy, trigger, role, row or other function changes, and
-- no audit row is written.
--
-- Locks: none on any relation outside the catalogs. The preconditions read
-- the catalogs only (no printed default, check or policy), and a plpgsql body
-- is not analysed when it is created, so no table is opened. Measured with
-- pg_locks before commit (qa-health-id-answers-migration.integration.sql).
-- So this file never waits for a busy table and has no busy refusal.
--
-- Old services on this schema: today's Identity never calls either function,
-- so this file changes nothing until Identity's QA items 16-18 are deployed.
-- That Identity calls both, so it is deployed after this file is live: before
-- it, its desk check fails closed (today's 404, never "No such patient") and
-- its applications list fails (503).
--
-- Undo (not in the ledger; by hand, only if the owner signs it): drop the two
-- functions after an Identity that does not call them is deployed. Nothing
-- else was written.
--
-- The whole file is one statement (do $qaanswers$), so whatever raises in it,
-- however the file is run, applies nothing:
-- 0. The applier is the owner of identity.patients or inherits from it
--    (42501); markers of the files whose objects it uses (55000): 0098 and
--    0123 (the four helpers and both members tables), identity.patients and
--    identity.organization_applications; one owner for the two tables and the
--    four helpers, with CREATE on schema identity (42501).
-- 1. Preconditions (55000; nothing applied):
--    a. not applied yet: "0218: already applied" when both functions are as
--       this file leaves them (body, settings, grants and comment); "0218:
--       the schema is not in the reviewed state" when either exists
--       otherwise;
--    b. the four helpers at their md5s;
--    c. identity.patients with id uuid and hid_code text NOT NULL, the valid
--       unique index patients_hid_code_ci_uq on upper(hid_code), row-level
--       security not forced; identity.organization_applications with id uuid
--       NOT NULL and facility_id uuid.
-- 2. A1, A2, their owner, comments and grants.
-- 3. Post-checks: each body at its md5; owner, language, volatility, SECURITY
--    DEFINER, search_path, arguments, result and comment; EXECUTE for the
--    listed runtime roles only (no PUBLIC, no grant option, granted by the
--    owner); the helpers and the two tables' checked shape unchanged.

do $qaanswers$
declare
  applier oid := (select role_row.oid from pg_roles role_row where role_row.rolname = current_user);
  owner_oid oid;
  -- The four helpers the new bodies call, unchanged: md5 of pg_proc.prosrc.
  helpers constant text[][] := array[
    ['identity.sealed_demo_facility(uuid)', 'd91d91c1d3e1a455e49c5960f313a6e7'],
    ['identity.sealed_qa_facility(uuid)', 'fe9846d94cd744bf37c3f72053d9931f'],
    ['identity.sealed_demo_patient(uuid)', '18fc6ced32fbc0803f56b4870b1de762'],
    ['identity.sealed_qa_patient(uuid)', '1728c2ed495d2255accfba6260571a97']];
  -- The two functions: signature, md5 of pg_proc.prosrc, result, the runtime roles granted EXECUTE.
  targets constant text[][] := array[
    ['identity.desk_health_id_issued(uuid,text)', 'b4b07b4d9fb6f4ff3f547e95cfe999ad',
     'requested_facility_id uuid, candidate text', 'hid_identity_runtime'],
    ['identity.sealed_qa_application(uuid)', '13efc6b29ab57d2cdcf9c4dcc0b351d5',
     'requested_application_id uuid', 'hid_identity_runtime,hid_schema_test_runtime']];
  desk_source constant text := $desk$create function identity.desk_health_id_issued(requested_facility_id uuid, candidate text)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, pg_temp
as $body$
declare
  desk_demo boolean;
  desk_qa boolean;
begin
  if requested_facility_id is null or candidate is null or candidate !~ '^HID-[A-HJ-NP-Z2-9]{6,32}$' then
    raise exception using errcode = '22023',
      message = 'Desk Health ID check: a facility and one Health ID, HID- and 6 to 32 Health ID characters';
  end if;
  -- The desk's side: the sealed demo tenant, the sealed QA tenant or real (neither).
  desk_demo := identity.sealed_demo_facility(requested_facility_id);
  desk_qa := identity.sealed_qa_facility(requested_facility_id);
  if desk_demo and desk_qa then
    raise exception using errcode = '55000', message = 'Desk Health ID check: the facility is on both sealed sides';
  end if;
  -- Only a patient on the desk's side counts, of any status: a QA desk never learns whether a real or demo
  -- Health ID exists, and a real desk never learns whether a QA or demo one does.
  return exists (select 1 from identity.patients patient
                  where pg_catalog.upper(patient.hid_code) = candidate
                    and identity.sealed_demo_patient(patient.id) = desk_demo
                    and identity.sealed_qa_patient(patient.id) = desk_qa);
end
$body$$desk$;
  application_source constant text := $application$create function identity.sealed_qa_application(requested_application_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, pg_temp
as $body$
begin
  return exists (select 1 from identity.organization_applications application
                  where application.id = requested_application_id
                    and identity.sealed_qa_facility(application.facility_id));
end
$body$$application$;
  desk_comment constant text := 'QA item 18 (5 December 2026): whether a patient record of any status on the given '
    || 'facility''s side of the seals has the Health ID (HID- and 6 to 32 Health ID characters, upper case; anything '
    || 'else raises 22023). At a sealed QA facility only a QA patient counts, at the sealed demo facility only a demo '
    || 'patient, elsewhere only a patient in neither seal, so no desk learns whether another side''s Health ID '
    || 'exists. One boolean, nothing else about any patient. Executed by Identity''s runtime alone, for the staff '
    || 'Health ID lookup''s "No such patient" answer.';
  application_comment constant text := 'QA item 16 (5 December 2026): whether an organization application belongs '
    || 'to a sealed QA facility (the admin applications list marks it qa), as 0098''s '
    || 'identity.sealed_demo_application does for the demo.';
  comments text[];
  sources text[];
  missing text;
  helpers_before text;
  tables_before text;
  runtime_role text;
  n integer;
begin
  comments := array[desk_comment, application_comment];
  sources := array[desk_source, application_source];

  -- 0. The applier: the owner of identity.patients (read from the catalogs by name), or a role that inherits from
  -- it. Then the markers, and one owner for the two tables and the four helpers.
  owner_oid := (select relation.relowner from pg_class relation
                 where relation.relnamespace = (select namespace.oid from pg_namespace namespace
                                                 where namespace.nspname = 'identity')
                   and relation.relname = 'patients' and relation.relkind in ('r', 'p'));
  if owner_oid is not null and not (applier = owner_oid or pg_has_role(applier, owner_oid, 'USAGE')) then
    raise exception using errcode = '42501',
      message = format('0218: %s must own, or inherit from, %s', current_user, pg_get_userbyid(owner_oid));
  end if;
  if owner_oid is null or to_regclass('identity.organization_applications') is null
     or to_regclass('identity.sealed_demo_members') is null or to_regclass('identity.sealed_qa_members') is null
     or exists (select 1 from generate_series(1, array_length(helpers, 1)) h
                 where to_regprocedure(helpers[h][1]) is null) then
    raise exception using errcode = '55000', message = '0218: 0098 and 0123 must be applied first';
  end if;
  select string_agg(owned.what, ', ' order by owned.what) into missing
    from (select 'identity.organization_applications' as what
           where (select relation.relowner from pg_class relation
                   where relation.oid = 'identity.organization_applications'::regclass) <> owner_oid
          union all
          select helpers[h][1] from generate_series(1, array_length(helpers, 1)) h
           where (select proc.proowner from pg_proc proc where proc.oid = to_regprocedure(helpers[h][1])) <> owner_oid
         ) owned;
  if missing is not null then
    raise exception using errcode = '42501',
      message = format('0218: these are not owned by %s, the owner of identity.patients: %s',
        pg_get_userbyid(owner_oid), missing);
  end if;
  if not has_schema_privilege(owner_oid, 'identity', 'CREATE') then
    raise exception using errcode = '42501',
      message = format('0218: %s, the owner of identity.patients, has no CREATE on schema identity',
        pg_get_userbyid(owner_oid));
  end if;

  -- 1. Preconditions.
  -- a. Not applied yet. Applied exactly: both functions as this file leaves them.
  if to_regprocedure(targets[1][1]) is not null or to_regprocedure(targets[2][1]) is not null then
    if not exists (
         select 1 from generate_series(1, 2) t
           left join pg_proc proc on proc.oid = to_regprocedure(targets[t][1])
          where proc.oid is null
             or md5(proc.prosrc) is distinct from targets[t][2]
             or proc.proowner <> owner_oid
             or obj_description(proc.oid, 'pg_proc') is distinct from comments[t]
             or (select string_agg(granted.entry, ',' order by granted.entry collate "C")
                   from (select case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end
                                || ':' || acl.privilege_type || case when acl.is_grantable then '*' else '' end as entry
                           from aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                          where acl.grantee <> proc.proowner) granted)
                is distinct from (select string_agg(role_row.rolname || ':EXECUTE', ','
                                                    order by role_row.rolname collate "C")
                                    from pg_roles role_row
                                   where role_row.rolname = any (string_to_array(targets[t][4], ','))))
    then
      raise exception using errcode = '55000', message = '0218: already applied';
    end if;
    raise exception using errcode = '55000',
      message = '0218: the schema is not in the reviewed state (identity.desk_health_id_issued or '
        || 'identity.sealed_qa_application exists, with other content, settings, grants or comment than this file '
        || 'leaves); nothing applied';
  end if;

  -- b. The four helpers at their md5s.
  select string_agg(helpers[h][1], ', ' order by h) into missing
    from generate_series(1, array_length(helpers, 1)) h
    join pg_proc proc on proc.oid = to_regprocedure(helpers[h][1])
   where md5(proc.prosrc) is distinct from helpers[h][2];
  if missing is not null then
    raise exception using errcode = '55000',
      message = '0218: these seal helpers are not as 0098 and 0123 made them: ' || missing || '; nothing applied';
  end if;

  -- c. The two tables' columns this file reads, the Health ID index and identity.patients' row-level security.
  tables_before := concat_ws(' | ',
    (select string_agg(relation.relname || '.' || attribute.attname || ' ' || format_type(attribute.atttypid,
                         attribute.atttypmod) || case when attribute.attnotnull then ' not null' else '' end,
                       ', ' order by relation.relname, attribute.attname)
       from pg_attribute attribute
       join pg_class relation on relation.oid = attribute.attrelid
      where (attribute.attrelid, attribute.attname) in (('identity.patients'::regclass, 'id'),
              ('identity.patients'::regclass, 'hid_code'), ('identity.organization_applications'::regclass, 'id'),
              ('identity.organization_applications'::regclass, 'facility_id'))
        and not attribute.attisdropped),
    (select string_agg(index_row.indisunique::text || ' ' || index_row.indisvalid::text || ' '
                       || pg_get_indexdef(index_row.indexrelid), ', ')
       from pg_index index_row
      where index_row.indexrelid = to_regclass('identity.patients_hid_code_ci_uq')
        and index_row.indrelid = 'identity.patients'::regclass),
    (select 'rls ' || relation.relrowsecurity::text || ', forced ' || relation.relforcerowsecurity::text
       from pg_class relation where relation.oid = 'identity.patients'::regclass));
  if tables_before is distinct from concat_ws(' | ',
       'organization_applications.facility_id uuid, organization_applications.id uuid not null, '
         || 'patients.hid_code text not null, patients.id uuid not null',
       'true true CREATE UNIQUE INDEX patients_hid_code_ci_uq ON identity.patients USING btree (upper(hid_code))',
       'rls true, forced false') then
    raise exception using errcode = '55000',
      message = '0218: identity.patients (id, hid_code, its unique Health ID index, row-level security not forced) '
        || 'or identity.organization_applications (id, facility_id) is not as this file reads it; nothing applied';
  end if;
  select string_agg(md5(proc.prosrc), ',' order by h) into helpers_before
    from generate_series(1, array_length(helpers, 1)) h
    join pg_proc proc on proc.oid = to_regprocedure(helpers[h][1]);

  -- 2. A1 and A2: created, owned by identity.patients' owner, commented, EXECUTE for the listed runtime roles only.
  for n in 1 .. 2 loop
    execute sources[n];
    if applier <> owner_oid then
      execute format('alter function %s owner to %I', targets[n][1], pg_get_userbyid(owner_oid));
    end if;
    execute format('comment on function %s is %L', targets[n][1], comments[n]);
    execute format('revoke all on function %s from public', targets[n][1]);
    for runtime_role in select role_row.rolname from pg_roles role_row
                         where role_row.rolname = any (string_to_array(targets[n][4], ','))
                         order by role_row.rolname loop
      execute format('grant execute on function %s to %I', targets[n][1], runtime_role);
    end loop;
  end loop;

  -- 3. Post-checks.
  missing := null;
  for n in 1 .. 2 loop
    if not exists (
         select 1 from pg_proc proc
           join pg_language language_row on language_row.oid = proc.prolang
          where proc.oid = to_regprocedure(targets[n][1])
            and md5(proc.prosrc) = targets[n][2]
            and proc.proowner = owner_oid
            and language_row.lanname = 'plpgsql' and proc.provolatile = 's' and proc.prosecdef
            and not proc.proisstrict and not proc.proretset and proc.prokind = 'f'
            and proc.proconfig = '{"search_path=pg_catalog, pg_temp"}'::text[]
            and proc.prorettype = 'boolean'::regtype
            and pg_get_function_arguments(proc.oid) = targets[n][3]
            and obj_description(proc.oid, 'pg_proc') = comments[n]
            and strpos(proc.prosrc, '0218') = 0
            and (select coalesce(string_agg(granted.entry, ',' order by granted.entry collate "C"), '')
                   from (select case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end
                                || ':' || acl.privilege_type
                                || case when acl.is_grantable then '*' else '' end || '/'
                                || case when acl.grantor = proc.proowner then 'owner'
                                        else pg_get_userbyid(acl.grantor) end as entry
                           from aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                          where acl.grantee <> proc.proowner) granted)
                = coalesce((select string_agg(role_row.rolname || ':EXECUTE/owner', ','
                                              order by role_row.rolname collate "C")
                              from pg_roles role_row
                             where role_row.rolname = any (string_to_array(targets[n][4], ','))), '')) then
      missing := coalesce(missing || ', ', '') || targets[n][1];
    end if;
  end loop;
  if missing is not null then
    raise exception using errcode = '55000', message = '0218: post-check failed: ' || missing;
  end if;
  if (select string_agg(md5(proc.prosrc), ',' order by h)
        from generate_series(1, array_length(helpers, 1)) h
        join pg_proc proc on proc.oid = to_regprocedure(helpers[h][1])) is distinct from helpers_before
     or concat_ws(' | ',
          (select string_agg(relation.relname || '.' || attribute.attname || ' ' || format_type(attribute.atttypid,
                               attribute.atttypmod) || case when attribute.attnotnull then ' not null' else '' end,
                             ', ' order by relation.relname, attribute.attname)
             from pg_attribute attribute
             join pg_class relation on relation.oid = attribute.attrelid
            where (attribute.attrelid, attribute.attname) in (('identity.patients'::regclass, 'id'),
                    ('identity.patients'::regclass, 'hid_code'), ('identity.organization_applications'::regclass, 'id'),
                    ('identity.organization_applications'::regclass, 'facility_id'))
              and not attribute.attisdropped),
          (select string_agg(index_row.indisunique::text || ' ' || index_row.indisvalid::text || ' '
                             || pg_get_indexdef(index_row.indexrelid), ', ')
             from pg_index index_row
            where index_row.indexrelid = to_regclass('identity.patients_hid_code_ci_uq')
              and index_row.indrelid = 'identity.patients'::regclass),
          (select 'rls ' || relation.relrowsecurity::text || ', forced ' || relation.relforcerowsecurity::text
             from pg_class relation where relation.oid = 'identity.patients'::regclass)) is distinct from tables_before then
    raise exception using errcode = '55000', message = '0218: post-check failed: the seal helpers or the two tables';
  end if;

  raise notice '0218: identity.desk_health_id_issued (a desk''s own side of the seals only) and identity.sealed_qa_application installed; nothing else changed.';
end
$qaanswers$;
