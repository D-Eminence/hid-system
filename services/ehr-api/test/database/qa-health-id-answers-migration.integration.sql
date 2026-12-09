\set ON_ERROR_STOP on
-- QA items 16, 17 and 18 (provisional 0218): a desk learns whether a Health
-- ID exists only on its own side of the seals (identity.desk_health_id_issued),
-- support's applications list can tell a QA application
-- (identity.sealed_qa_application), and Identity's new seal reads. The file
-- itself, run as written (psql \ir), the way the runner runs it inside its
-- transaction. Rollback-only. On a migrated database 0218 has run already.
-- Every case stops the suite when it fails.
--   1. a second run answers "0218: already applied" and changes nothing;
--   2. 0218 taken away (both functions dropped in this transaction), first,
--      before this transaction locks any table: it applies, taking no lock on
--      any relation outside the catalogs, and leaves exactly what the
--      migrated database had (bodies, owner, settings, grants, comments);
--   3. half states and every precondition refuse, nothing applied: one
--      function alone, another body, another comment, EXECUTE for PUBLIC,
--      with grant option or for another runtime, a changed seal helper, the
--      markers, identity.patients' Health ID index or forced row-level
--      security, identity.organization_applications' facility column, and,
--      superuser only, another owner and an applier that does not inherit the
--      owner;
--   4. behaviour, as Identity's runtime role (as the applier when it cannot
--      take that role), with fictional patients of every side: a QA desk
--      finds QA patients only, whatever the Health ID's shape and status, and
--      answers a real or demo patient's Health ID as one nobody has; a real
--      desk finds real patients only (a QA patient's ordinary Health ID reads
--      as nobody's); the demo desk finds demo patients only; bad input
--      raises 22023; a facility on both sides raises 55000; the QA
--      application marker marks a QA facility's application only;
--   5. the callers: EXECUTE for the listed runtime roles only, another
--      runtime refused; and Identity's new statements word for word
--      (sealed-qa-flags.ts, session-facility-seals.ts,
--      patient-lookup-miss.service.ts): the QA facility and account ids, the
--      audit page's QA facilities and subjects, the QA applications among
--      listed ids, the session facilities' seals and the desk check.
-- Fictional data only; ids start e218.
set plpgsql.variable_conflict = error;

select (select rolsuper from pg_roles where rolname = current_user) as qh_superuser,
       pg_has_role(current_user, 'hid_identity_runtime', 'SET') as qh_as_runtime \gset

begin;

\set run0218 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0218_qa_health_id_answers.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'

-- A case: stops the suite at once when it fails.
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception 'qa health id answers suite failed: %: expected [%] got [%]', case_name, expected,
      coalesce(actual, 'null');
  end if;
  raise notice 'qa health id answers suite: % passed', case_name;
end
$$;
-- The run's answer: applied, or the SQLSTATE and message it raised.
create function pg_temp.answer(sqlstate text, message text) returns text language sql immutable as $$
  select case when sqlstate = '00000' then 'applied' else sqlstate || ' ' || message end;
$$;
-- Where each of 0218's functions stands: absent, after (its md5) or other.
create function pg_temp.made0218() returns text language sql as $$
  select string_agg(target.key || ' ' || case when proc.oid is null then 'absent'
                                              when md5(proc.prosrc) = target.after_md5 then 'after' else 'other' end,
                    ', ' order by target.n)
    from (values (1, 'desk', 'identity.desk_health_id_issued(uuid,text)', 'b4b07b4d9fb6f4ff3f547e95cfe999ad'),
                 (2, 'application', 'identity.sealed_qa_application(uuid)', '13efc6b29ab57d2cdcf9c4dcc0b351d5'))
         target(n, key, signature, after_md5)
    left join pg_proc proc on proc.oid = to_regprocedure(target.signature);
$$;
-- Their owner, language, volatility, SECURITY DEFINER, settings, ACL and comment (md5).
create function pg_temp.settings0218() returns text language sql as $$
  select string_agg(coalesce(pg_get_userbyid(proc.proowner) || ':' || (select language_row.lanname::text from pg_language language_row where language_row.oid = proc.prolang) || ':'
                    || proc.provolatile::text || ':' || proc.prosecdef::text || ':' || coalesce(proc.proconfig::text, '')
                    || ':' || coalesce(proc.proacl::text, '') || ':'
                    || md5(coalesce(obj_description(proc.oid, 'pg_proc'), '')), 'absent'), ' ; ' order by target.n)
    from (values (1, 'identity.desk_health_id_issued(uuid,text)'), (2, 'identity.sealed_qa_application(uuid)'))
         target(n, signature)
    left join pg_proc proc on proc.oid = to_regprocedure(target.signature);
$$;
-- 0218 taken away: both functions dropped.
create function pg_temp.drop0218() returns void language plpgsql as $$
begin
  drop function if exists identity.desk_health_id_issued(uuid, text);
  drop function if exists identity.sealed_qa_application(uuid);
end
$$;
-- The relation locks this transaction holds outside the catalogs, by mode.
create function pg_temp.relation_locks() returns text language sql as $$
  select coalesce(string_agg(namespace.nspname || '.' || relation.relname || ' ' || held.mode, ', '
                             order by namespace.nspname, relation.relname, held.mode), 'none')
    from pg_locks held
    join pg_class relation on relation.oid = held.relation
    join pg_namespace namespace on namespace.oid = relation.relnamespace
   where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
     and namespace.nspname not in ('pg_catalog', 'information_schema')
     and namespace.nspname not like 'pg_temp%' and namespace.nspname not like 'pg_toast%';
$$;

-- What the migrated database has.
select pg_temp.made0218() as made_migrated, pg_temp.settings0218() as settings_migrated \gset
select pg_temp.expect('0 the migrated database has both functions at their md5s', 'desk after, application after',
  :'made_migrated');

-- 2 first (before this transaction locks any table): taken away, 0218 applies and takes no relation lock.
savepoint s2;
select pg_temp.drop0218();
select pg_temp.expect('2a 0218 taken away', 'desk absent, application absent', pg_temp.made0218());
select pg_temp.relation_locks() as locks_before \gset
:run0218
select pg_temp.expect('2b 0218 applies on the taken-away state', 'applied | desk after, application after',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0218());
select pg_temp.expect('2c 0218 takes no lock on a relation outside the catalogs', :'locks_before' || ' | none',
  pg_temp.relation_locks() || ' | ' || :'locks_before');
select pg_temp.expect('2d owner, language, volatility, SECURITY DEFINER, settings, grants and comments are the migrated '
  || 'database''s', :'settings_migrated', pg_temp.settings0218());
rollback to savepoint s2;
-- The owner is read from identity.patients (the migrated database may be owned by another login).
select pg_temp.expect('2e the owner is identity.patients'' owner; plpgsql, stable, SECURITY DEFINER, search_path '
  || 'pg_catalog, pg_temp',
  'owner|plpgsql|s|true|{"search_path=pg_catalog, pg_temp"} ; owner|plpgsql|s|true|{"search_path=pg_catalog, pg_temp"}',
  (select string_agg(case when proc.proowner = (select relation.relowner from pg_class relation
                                                 where relation.oid = 'identity.patients'::regclass)
                          then 'owner' else pg_get_userbyid(proc.proowner) end || '|' || (select language_row.lanname::text from pg_language language_row where language_row.oid = proc.prolang)
                     || '|' || proc.provolatile::text || '|' || proc.prosecdef::text || '|' || proc.proconfig::text,
                     ' ; ' order by proc.proname)
     from pg_proc proc where proc.oid in ('identity.desk_health_id_issued(uuid,text)'::regprocedure,
                                          'identity.sealed_qa_application(uuid)'::regprocedure)));
select pg_temp.expect('2f EXECUTE for the Identity runtime only (desk) and the Identity and schema test runtimes '
  || '(application); no PUBLIC, no grant option',
  'desk: hid_identity_runtime=X | application: hid_identity_runtime=X,hid_schema_test_runtime=X',
  (select string_agg(target.key || ': ' || (select string_agg(pg_get_userbyid(acl.grantee) || '='
                                                              || case acl.privilege_type when 'EXECUTE' then 'X' else acl.privilege_type end
                                                              || case when acl.is_grantable then '*' else '' end, ','
                                                              order by pg_get_userbyid(acl.grantee))
                                               from aclexplode(proc.proacl) acl where acl.grantee <> proc.proowner),
                     ' | ' order by target.n)
     from (values (1, 'desk', 'identity.desk_health_id_issued(uuid,text)'),
                  (2, 'application', 'identity.sealed_qa_application(uuid)')) target(n, key, signature)
     join pg_proc proc on proc.oid = to_regprocedure(target.signature)));

-- 1. A second run.
:run0218
select pg_temp.expect('1 a second run answers already applied and changes nothing',
  '55000 0218: already applied | desk after, application after | same',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0218() || ' | '
  || case when pg_temp.settings0218() = :'settings_migrated' then 'same' else 'changed' end);

-- 3. Half states and preconditions, each in a savepoint: refused, nothing applied.
create function pg_temp.refused(case_name text, expected text, sqlstate text, message text) returns void
language plpgsql as $$
begin
  perform pg_temp.expect(case_name, expected, pg_temp.answer(sqlstate, message));
end
$$;
savepoint s3;
select pg_temp.drop0218();
create function identity.sealed_qa_application(requested_application_id uuid) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $body$
begin
  return false;
end
$body$;
:run0218
select pg_temp.refused('3a another body under the application marker''s name',
  '55000 0218: the schema is not in the reviewed state (identity.desk_health_id_issued or '
  || 'identity.sealed_qa_application exists, with other content, settings, grants or comment than this file '
  || 'leaves); nothing applied', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE');
rollback to savepoint s3;
savepoint s3;
drop function identity.sealed_qa_application(uuid);
:run0218
select pg_temp.refused('3b one function alone (the desk check)',
  '55000 0218: the schema is not in the reviewed state (identity.desk_health_id_issued or '
  || 'identity.sealed_qa_application exists, with other content, settings, grants or comment than this file '
  || 'leaves); nothing applied', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE');
select pg_temp.expect('3b nothing applied', 'desk after, application absent', pg_temp.made0218());
rollback to savepoint s3;
savepoint s3;
comment on function identity.desk_health_id_issued(uuid, text) is 'another comment';
:run0218
select pg_temp.refused('3c another comment', '55000 0218: the schema is not in the reviewed state (identity.desk_health_id_issued or '
  || 'identity.sealed_qa_application exists, with other content, settings, grants or comment than this file '
  || 'leaves); nothing applied', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE');
rollback to savepoint s3;
savepoint s3;
grant execute on function identity.desk_health_id_issued(uuid, text) to public;
:run0218
select pg_temp.refused('3d EXECUTE for PUBLIC', '55000 0218: the schema is not in the reviewed state (identity.desk_health_id_issued or '
  || 'identity.sealed_qa_application exists, with other content, settings, grants or comment than this file '
  || 'leaves); nothing applied', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE');
rollback to savepoint s3;
savepoint s3;
grant execute on function identity.desk_health_id_issued(uuid, text) to hid_ehr_runtime;
:run0218
select pg_temp.refused('3e EXECUTE for another runtime', '55000 0218: the schema is not in the reviewed state (identity.desk_health_id_issued or '
  || 'identity.sealed_qa_application exists, with other content, settings, grants or comment than this file '
  || 'leaves); nothing applied', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE');
rollback to savepoint s3;
savepoint s3;
revoke execute on function identity.sealed_qa_application(uuid) from hid_identity_runtime;
grant execute on function identity.sealed_qa_application(uuid) to hid_identity_runtime with grant option;
:run0218
select pg_temp.refused('3f EXECUTE with grant option', '55000 0218: the schema is not in the reviewed state (identity.desk_health_id_issued or '
  || 'identity.sealed_qa_application exists, with other content, settings, grants or comment than this file '
  || 'leaves); nothing applied', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE');
rollback to savepoint s3;
-- The rest on the taken-away state.
savepoint s3;
select pg_temp.drop0218();
create or replace function identity.sealed_qa_patient(requested_patient_id uuid)
returns boolean
language sql stable security definer
set search_path = pg_catalog, pg_temp
as $$
  select false
$$;
:run0218
select pg_temp.refused('3g a changed seal helper (identity.sealed_qa_patient)',
  '55000 0218: these seal helpers are not as 0098 and 0123 made them: identity.sealed_qa_patient(uuid); nothing applied',
  :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE');
select pg_temp.expect('3g nothing applied', 'desk absent, application absent', pg_temp.made0218());
rollback to savepoint s3;
savepoint s3;
select pg_temp.drop0218();
alter table identity.sealed_qa_members rename to sealed_qa_members_e218;
:run0218
select pg_temp.refused('3h a marker missing (identity.sealed_qa_members)',
  '55000 0218: 0098 and 0123 must be applied first', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE');
rollback to savepoint s3;
savepoint s3;
select pg_temp.drop0218();
alter index identity.patients_hid_code_ci_uq rename to patients_hid_code_ci_uq_e218;
:run0218
select pg_temp.refused('3i identity.patients'' Health ID index missing',
  '55000 0218: identity.patients (id, hid_code, its unique Health ID index, row-level security not forced) or '
  || 'identity.organization_applications (id, facility_id) is not as this file reads it; nothing applied',
  :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE');
rollback to savepoint s3;
savepoint s3;
select pg_temp.drop0218();
alter table identity.patients force row level security;
:run0218
select pg_temp.refused('3j identity.patients forces row-level security (its owner would see no patient)',
  '55000 0218: identity.patients (id, hid_code, its unique Health ID index, row-level security not forced) or '
  || 'identity.organization_applications (id, facility_id) is not as this file reads it; nothing applied',
  :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE');
rollback to savepoint s3;
savepoint s3;
select pg_temp.drop0218();
alter table identity.organization_applications rename column facility_id to facility_id_e218;
:run0218
select pg_temp.refused('3k identity.organization_applications without facility_id',
  '55000 0218: identity.patients (id, hid_code, its unique Health ID index, row-level security not forced) or '
  || 'identity.organization_applications (id, facility_id) is not as this file reads it; nothing applied',
  :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE');
rollback to savepoint s3;
\if :qh_superuser
savepoint s3;
select pg_temp.drop0218();
create role e218_other_owner nologin;
alter table identity.organization_applications owner to e218_other_owner;
:run0218
select pg_temp.refused('3l another owner for identity.organization_applications (superuser only)',
  '42501 0218: these are not owned by ' || pg_get_userbyid((select relation.relowner from pg_class relation
    where relation.oid = 'identity.patients'::regclass)) || ', the owner of identity.patients: '
  || 'identity.organization_applications', :'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE');
rollback to savepoint s3;
savepoint s3;
select pg_temp.drop0218();
create role e218_applier nologin;
grant usage, create on schema identity to e218_applier;
set local role e218_applier;
:run0218
reset role;
select pg_temp.refused('3m an applier that does not inherit the owner (superuser only)',
  '42501 0218: e218_applier must own, or inherit from, ' || pg_get_userbyid((select relation.relowner
    from pg_class relation where relation.oid = 'identity.patients'::regclass)), :'LAST_ERROR_SQLSTATE',
  :'LAST_ERROR_MESSAGE');
select pg_temp.expect('3m nothing applied', 'desk absent, application absent', pg_temp.made0218());
rollback to savepoint s3;
\endif
select pg_temp.expect('3 after the refusals, the migrated functions are as they were', 'desk after, application after | same',
  pg_temp.made0218() || ' | ' || case when pg_temp.settings0218() = :'settings_migrated' then 'same' else 'changed' end);

-- 4. Behaviour. Fixtures, written as the applier with every trigger and check enforced: one real, one demo and one
-- QA facility, their organisations' applications, an account of each side, and patients of each side and shape.
-- Superuser only, a facility marked by both seals (0123's triggers never allow one, so session_replication_role
-- replica writes it).
insert into identity.organizations (id, name, slug) values
  ('e2180001-0000-4000-8000-000000000001', 'E218 Real Hospital Ltd', 'e218-real-hospital'),
  ('e2180001-0000-4000-8000-000000000002', 'E218 Demo Hospital Ltd', 'e218-demo-hospital'),
  ('e2180001-0000-4000-8000-000000000003', 'E218 QA Hospital Ltd', 'e218-qa-hospital');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('e2180002-0000-4000-8000-000000000001', 'e2180001-0000-4000-8000-000000000001', 'E218 Real Hospital', 'E218-REAL',
   'Africa/Lagos', true, 'verified'),
  ('e2180002-0000-4000-8000-000000000002', 'e2180001-0000-4000-8000-000000000002', 'E218 Demo Hospital', 'E218-DEMO',
   'Africa/Lagos', true, 'verified'),
  ('e2180002-0000-4000-8000-000000000003', 'e2180001-0000-4000-8000-000000000003', 'E218 QA Hospital', 'E218-QA',
   'Africa/Lagos', true, 'verified');
insert into auth.accounts (id, subject, email, display_name, status, email_verified_at) values
  ('e2180003-0000-4000-8000-000000000001', 'synthetic:e218:real', 'e218-real@example.invalid', 'E218 Real', 'active',
   clock_timestamp()),
  ('e2180003-0000-4000-8000-000000000002', 'synthetic:e218:demo', 'e218-demo@example.invalid', 'E218 Demo', 'active',
   clock_timestamp()),
  ('e2180003-0000-4000-8000-000000000003', 'synthetic:e218:qa', 'e218-qa@example.invalid', 'E218 QA', 'active',
   clock_timestamp());
insert into identity.organization_applications (id, product_code, organization_name, organization_type,
  cac_registration_number, administrator_name, administrator_email, status, verification_result, verified_at,
  organization_id, facility_id, reviewed_by_account_id, review_reason, reviewed_at, verified_organization_name)
values
  ('e2180007-0000-4000-8000-000000000001', 'ehr', 'E218 Real Hospital Ltd', 'hospital', 'RC9821801', 'E218 Real',
   'e218-real@example.invalid', 'approved', 'verified', clock_timestamp(), 'e2180001-0000-4000-8000-000000000001',
   'e2180002-0000-4000-8000-000000000001', 'e2180003-0000-4000-8000-000000000001', 'Governed approval for the suite',
   clock_timestamp(), 'E218 Real Hospital Ltd'),
  ('e2180007-0000-4000-8000-000000000002', 'ehr', 'E218 Demo Hospital Ltd', 'hospital', 'RC9821802', 'E218 Demo',
   'e218-demo@example.invalid', 'approved', 'verified', clock_timestamp(), 'e2180001-0000-4000-8000-000000000002',
   'e2180002-0000-4000-8000-000000000002', 'e2180003-0000-4000-8000-000000000001', 'Governed approval for the suite',
   clock_timestamp(), 'E218 Demo Hospital Ltd'),
  ('e2180007-0000-4000-8000-000000000003', 'ehr', 'E218 QA Hospital Ltd', 'hospital', 'RC9821803', 'E218 QA',
   'e218-qa@example.invalid', 'approved', 'verified', clock_timestamp(), 'e2180001-0000-4000-8000-000000000003',
   'e2180002-0000-4000-8000-000000000003', 'e2180003-0000-4000-8000-000000000001', 'Governed approval for the suite',
   clock_timestamp(), 'E218 QA Hospital Ltd');
insert into identity.organization_applications (id, product_code, organization_name, organization_type,
  cac_registration_number, administrator_name, administrator_email, status)
values ('e2180007-0000-4000-8000-000000000004', 'laboratory', 'E218 Pending Lab Ltd', 'laboratory', 'RC9821804',
  'E218 QA', 'e218-qa@example.invalid', 'pending_verification');
insert into identity.patients (id, hid_code, first_name, last_name, full_name, gender, dob, status) values
  ('e2180009-0000-4000-8000-000000000001', 'HID-E2RL2A', 'Rafa', 'Realpatient', 'Rafa Realpatient', 'male',
   '1980-02-02', 'active'),
  ('e2180009-0000-4000-8000-000000000002', 'HID-ZDEME2A2', 'Dara', 'Demopatient', 'Dara Demopatient', 'female',
   '1981-03-03', 'active'),
  ('e2180009-0000-4000-8000-000000000003', 'HID-ZQAE2AA2', 'Quin', 'Qapatient', 'Quin Qapatient', 'female',
   '1982-04-04', 'active'),
  -- A QA patient made in the app or at a QA desk: an ordinary 6-character Health ID.
  ('e2180009-0000-4000-8000-000000000004', 'HID-E2QA4B', 'Quade', 'Qadesk', 'Quade Qadesk', 'male',
   '1983-05-05', 'active'),
  -- A QA patient that is not active: a Health ID stays personal once issued.
  ('e2180009-0000-4000-8000-000000000005', 'HID-E2QA5C', 'Quella', 'Qamerged', 'Quella Qamerged', 'female',
   '1984-06-06', 'merged'),
  -- A real patient with a long Health ID.
  ('e2180009-0000-4000-8000-000000000006', 'HID-E2RLABCDEFGH2345', 'Remi', 'Reallong', 'Remi Reallong', 'male',
   '1985-07-07', 'deceased');
insert into identity.sealed_demo_members (member_kind, member_id) values
  ('facility', 'e2180002-0000-4000-8000-000000000002'), ('account', 'e2180003-0000-4000-8000-000000000002'),
  ('patient', 'e2180009-0000-4000-8000-000000000002');
insert into identity.sealed_qa_members (member_kind, member_id) values
  ('facility', 'e2180002-0000-4000-8000-000000000003'), ('account', 'e2180003-0000-4000-8000-000000000003'),
  ('patient', 'e2180009-0000-4000-8000-000000000003'), ('patient', 'e2180009-0000-4000-8000-000000000004'),
  ('patient', 'e2180009-0000-4000-8000-000000000005');
\if :qh_superuser
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('e2180002-0000-4000-8000-000000000004', 'e2180001-0000-4000-8000-000000000003', 'E218 Both Sides', 'E218-BOTH',
   'Africa/Lagos', true, 'verified');
set local session_replication_role = replica;
insert into identity.sealed_demo_members (member_kind, member_id) values ('facility', 'e2180002-0000-4000-8000-000000000004');
insert into identity.sealed_qa_members (member_kind, member_id) values ('facility', 'e2180002-0000-4000-8000-000000000004');
set local session_replication_role = origin;
\endif

-- Identity's statements, word for word (the identity-api specs hold each body equal to the TypeScript constant).
-- patient-lookup-miss.service.ts DESK_HEALTH_ID_ISSUED_SQL:
create function pg_temp.desk_health_id_issued_sql(uuid, text) returns table (issued boolean) language sql as $$
select identity.desk_health_id_issued($1::uuid, $2::text) as issued
$$;
-- sealed-qa-flags.ts QA_FACILITY_IDS_SQL:
create function pg_temp.qa_facility_ids_sql() returns table (ids text[]) language sql as $$
select identity.sealed_qa_ids('facility')::text[] as ids
$$;
-- sealed-qa-flags.ts QA_ACCOUNT_IDS_SQL:
create function pg_temp.qa_account_ids_sql() returns table (ids text[]) language sql as $$
select identity.sealed_qa_ids('account')::text[] as ids
$$;
-- sealed-qa-flags.ts QA_AUDIT_SQL:
create function pg_temp.qa_audit_sql() returns table (facilities text[], subjects text[]) language sql as $$
select identity.sealed_qa_ids('facility')::text[] as facilities,
          array(select account.subject from auth.accounts account
                 where account.id = any((select identity.sealed_qa_ids('account'))::uuid[])) as subjects
$$;
-- sealed-qa-flags.ts QA_APPLICATIONS_SQL:
create function pg_temp.qa_applications_sql(uuid[]) returns table (id text) language sql as $$
select application.id::text as id
          from unnest($1::uuid[]) as application(id)
         where identity.sealed_qa_application(application.id)
$$;
-- session-facility-seals.ts SESSION_FACILITY_SEALS_SQL:
create function pg_temp.session_facility_seals_sql(uuid[]) returns table (id text, demo boolean, qa boolean)
language sql as $$
select facility.id::text as id,
          identity.sealed_demo_facility(facility.id) as demo,
          identity.sealed_qa_facility(facility.id) as qa
     from unnest($1::uuid[]) as facility(id)
$$;

-- Runs a statement as run_as (the applier when it is null): its answer as text, or the SQLSTATE and message it raised.
create function pg_temp.run_as(run_as text, statement text) returns text language plpgsql as $$
declare outcome text;
begin
  if run_as is not null then execute format('set local role %I', run_as); end if;
  begin
    execute statement into outcome;
  exception when others then
    outcome := sqlstate || ' ' || sqlerrm;
  end;
  if run_as is not null then reset role; end if;
  return coalesce(outcome, 'null');
end
$$;
-- Identity's runtime role when this login may take it, else the applier (null).
\if :qh_as_runtime
select set_config('qh.runtime', 'hid_identity_runtime', true) as qh_runtime_set \gset
\else
select set_config('qh.runtime', '', true) as qh_runtime_set \gset
\endif
create function pg_temp.runtime() returns text language sql stable as $$
  select nullif(current_setting('qh.runtime', true), '');
$$;
create function pg_temp.desk(facility text, health_id text) returns text language sql as $$
  select pg_temp.run_as(pg_temp.runtime(), format('select string_agg(issued::text, '','') '
    || 'from pg_temp.desk_health_id_issued_sql(%L::uuid, %L)', facility, health_id));
$$;

-- a. A QA desk: QA patients only, whatever the shape and status.
select pg_temp.expect('4a1 QA desk, a QA patient''s ordinary Health ID: issued', 'true',
  pg_temp.desk('e2180002-0000-4000-8000-000000000003', 'HID-E2QA4B'));
select pg_temp.expect('4a2 QA desk, a QA patient''s HID-ZQA Health ID: issued', 'true',
  pg_temp.desk('e2180002-0000-4000-8000-000000000003', 'HID-ZQAE2AA2'));
select pg_temp.expect('4a3 QA desk, a merged QA patient''s Health ID: issued (any status)', 'true',
  pg_temp.desk('e2180002-0000-4000-8000-000000000003', 'HID-E2QA5C'));
select pg_temp.expect('4a4 QA desk, a real patient''s Health ID: as nobody''s (never revealed)', 'false',
  pg_temp.desk('e2180002-0000-4000-8000-000000000003', 'HID-E2RL2A'));
select pg_temp.expect('4a5 QA desk, a real patient''s long Health ID: as nobody''s', 'false',
  pg_temp.desk('e2180002-0000-4000-8000-000000000003', 'HID-E2RLABCDEFGH2345'));
select pg_temp.expect('4a6 QA desk, a demo patient''s Health ID: as nobody''s', 'false',
  pg_temp.desk('e2180002-0000-4000-8000-000000000003', 'HID-ZDEME2A2'));
select pg_temp.expect('4a7 QA desk, a Health ID nobody has: not issued', 'false',
  pg_temp.desk('e2180002-0000-4000-8000-000000000003', 'HID-E2NN2E'));
-- b. A real desk: real patients only.
select pg_temp.expect('4b1 real desk, a real patient''s Health ID: issued', 'true',
  pg_temp.desk('e2180002-0000-4000-8000-000000000001', 'HID-E2RL2A'));
select pg_temp.expect('4b2 real desk, a deceased real patient''s long Health ID: issued', 'true',
  pg_temp.desk('e2180002-0000-4000-8000-000000000001', 'HID-E2RLABCDEFGH2345'));
select pg_temp.expect('4b3 real desk, a QA patient''s ordinary Health ID: as nobody''s (never revealed)', 'false',
  pg_temp.desk('e2180002-0000-4000-8000-000000000001', 'HID-E2QA4B'));
select pg_temp.expect('4b4 real desk, a QA patient''s HID-ZQA Health ID: as nobody''s', 'false',
  pg_temp.desk('e2180002-0000-4000-8000-000000000001', 'HID-ZQAE2AA2'));
select pg_temp.expect('4b5 real desk, a demo patient''s Health ID: as nobody''s', 'false',
  pg_temp.desk('e2180002-0000-4000-8000-000000000001', 'HID-ZDEME2A2'));
select pg_temp.expect('4b6 real desk, a Health ID nobody has: not issued', 'false',
  pg_temp.desk('e2180002-0000-4000-8000-000000000001', 'HID-E2NN2E'));
select pg_temp.expect('4b7 a facility neither seal marks and no row names is real: real patients only', 'true,false',
  pg_temp.desk('e2180002-0000-4000-8000-0000000000ff', 'HID-E2RL2A') || ','
  || pg_temp.desk('e2180002-0000-4000-8000-0000000000ff', 'HID-E2QA4B'));
-- c. The demo desk: demo patients only.
select pg_temp.expect('4c1 demo desk, a demo patient''s Health ID: issued', 'true',
  pg_temp.desk('e2180002-0000-4000-8000-000000000002', 'HID-ZDEME2A2'));
select pg_temp.expect('4c2 demo desk, a real or a QA patient''s Health ID: as nobody''s', 'false,false,false',
  pg_temp.desk('e2180002-0000-4000-8000-000000000002', 'HID-E2RL2A') || ','
  || pg_temp.desk('e2180002-0000-4000-8000-000000000002', 'HID-E2QA4B') || ','
  || pg_temp.desk('e2180002-0000-4000-8000-000000000002', 'HID-ZQAE2AA2'));
-- d. Refusals.
select pg_temp.expect('4d1 a lower-case Health ID raises 22023 (Identity sends upper case)',
  '22023 Desk Health ID check: a facility and one Health ID, HID- and 6 to 32 Health ID characters',
  pg_temp.desk('e2180002-0000-4000-8000-000000000003', 'hid-e2qa4b'));
select pg_temp.expect('4d2 a malformed Health ID raises 22023',
  '22023 Desk Health ID check: a facility and one Health ID, HID- and 6 to 32 Health ID characters',
  pg_temp.desk('e2180002-0000-4000-8000-000000000003', 'HID-OOOO11'));
select pg_temp.expect('4d3 no facility raises 22023',
  '22023 Desk Health ID check: a facility and one Health ID, HID- and 6 to 32 Health ID characters',
  pg_temp.desk(null, 'HID-E2QA4B'));
select pg_temp.expect('4d4 no Health ID raises 22023',
  '22023 Desk Health ID check: a facility and one Health ID, HID- and 6 to 32 Health ID characters',
  pg_temp.desk('e2180002-0000-4000-8000-000000000003', null));
\if :qh_superuser
select pg_temp.expect('4d5 a facility on both sealed sides raises 55000 (superuser only)',
  '55000 Desk Health ID check: the facility is on both sealed sides',
  pg_temp.desk('e2180002-0000-4000-8000-000000000004', 'HID-E2QA4B'));
\endif

-- e. The QA application marker, through Identity's statement: a QA facility's application only.
select pg_temp.expect('4e1 QA applications among the listed ids: the QA facility''s only',
  'e2180007-0000-4000-8000-000000000003',
  pg_temp.run_as(pg_temp.runtime(), 'select string_agg(id, '','' order by id) from pg_temp.qa_applications_sql(array['
    || '''e2180007-0000-4000-8000-000000000001'', ''e2180007-0000-4000-8000-000000000002'', '
    || '''e2180007-0000-4000-8000-000000000003'', ''e2180007-0000-4000-8000-000000000004'', '
    || '''e2180007-0000-4000-8000-0000000000ff'']::uuid[])'));
select pg_temp.expect('4e2 no listed id: no row', 'null',
  pg_temp.run_as(pg_temp.runtime(), 'select string_agg(id, '','') from pg_temp.qa_applications_sql(array[]::uuid[])'));

-- 5. The callers.
\if :qh_superuser
select pg_temp.expect('5a another runtime (EHR) may not run the desk check',
  '42501 permission denied for function desk_health_id_issued',
  pg_temp.run_as('hid_ehr_runtime', 'select identity.desk_health_id_issued(''e2180002-0000-4000-8000-000000000003''::uuid, ''HID-E2QA4B'')::text'));
select pg_temp.expect('5b the schema test runtime may not run the desk check',
  '42501 permission denied for function desk_health_id_issued',
  pg_temp.run_as('hid_schema_test_runtime', 'select identity.desk_health_id_issued(''e2180002-0000-4000-8000-000000000003''::uuid, ''HID-E2QA4B'')::text'));
select pg_temp.expect('5c the schema test runtime may run the QA application marker; the EHR runtime may not',
  'true | 42501 permission denied for function sealed_qa_application',
  pg_temp.run_as('hid_schema_test_runtime', 'select identity.sealed_qa_application(''e2180007-0000-4000-8000-000000000003'')::text')
  || ' | '
  || pg_temp.run_as('hid_ehr_runtime', 'select identity.sealed_qa_application(''e2180007-0000-4000-8000-000000000003'')::text'));
\endif
-- Identity's seal reads (item 16), as its runtime role: the QA side only, never a demo or real member.
select pg_temp.expect('5d QA_FACILITY_IDS_SQL: the QA facility, no demo or real one',
  'qa yes, demo no, real no',
  pg_temp.run_as(pg_temp.runtime(), 'select concat_ws('', '','
    || '''qa '' || case when ''e2180002-0000-4000-8000-000000000003'' = any(ids) then ''yes'' else ''no'' end,'
    || '''demo '' || case when ''e2180002-0000-4000-8000-000000000002'' = any(ids) then ''yes'' else ''no'' end,'
    || '''real '' || case when ''e2180002-0000-4000-8000-000000000001'' = any(ids) then ''yes'' else ''no'' end)'
    || ' from pg_temp.qa_facility_ids_sql()'));
select pg_temp.expect('5e QA_ACCOUNT_IDS_SQL: the QA account, no demo or real one', 'qa yes, demo no, real no',
  pg_temp.run_as(pg_temp.runtime(), 'select concat_ws('', '','
    || '''qa '' || case when ''e2180003-0000-4000-8000-000000000003'' = any(ids) then ''yes'' else ''no'' end,'
    || '''demo '' || case when ''e2180003-0000-4000-8000-000000000002'' = any(ids) then ''yes'' else ''no'' end,'
    || '''real '' || case when ''e2180003-0000-4000-8000-000000000001'' = any(ids) then ''yes'' else ''no'' end)'
    || ' from pg_temp.qa_account_ids_sql()'));
select pg_temp.expect('5f QA_AUDIT_SQL: the QA facilities and the QA login''s subject, no demo or real one',
  'facility yes, demo facility no, subject yes, demo subject no, real subject no',
  pg_temp.run_as(pg_temp.runtime(), 'select concat_ws('', '','
    || '''facility '' || case when ''e2180002-0000-4000-8000-000000000003'' = any(facilities) then ''yes'' else ''no'' end,'
    || '''demo facility '' || case when ''e2180002-0000-4000-8000-000000000002'' = any(facilities) then ''yes'' else ''no'' end,'
    || '''subject '' || case when ''synthetic:e218:qa'' = any(subjects) then ''yes'' else ''no'' end,'
    || '''demo subject '' || case when ''synthetic:e218:demo'' = any(subjects) then ''yes'' else ''no'' end,'
    || '''real subject '' || case when ''synthetic:e218:real'' = any(subjects) then ''yes'' else ''no'' end)'
    || ' from pg_temp.qa_audit_sql()'));
-- The session facilities' seals (item 17): demo, QA or neither, one row per listed facility.
select pg_temp.expect('5g SESSION_FACILITY_SEALS_SQL: real neither, demo demo, QA qa, an unknown facility neither',
  'e2180002-0000-4000-8000-000000000001 false false; e2180002-0000-4000-8000-000000000002 true false; '
  || 'e2180002-0000-4000-8000-000000000003 false true; e2180002-0000-4000-8000-0000000000ff false false',
  pg_temp.run_as(pg_temp.runtime(), 'select string_agg(id || '' '' || demo || '' '' || qa, ''; '' order by id) '
    || 'from pg_temp.session_facility_seals_sql(array[''e2180002-0000-4000-8000-000000000001'', '
    || '''e2180002-0000-4000-8000-000000000002'', ''e2180002-0000-4000-8000-000000000003'', '
    || '''e2180002-0000-4000-8000-0000000000ff'']::uuid[])'));
\if :qh_as_runtime
select pg_temp.expect('5h the runtime reads no patient row directly past row-level security (the desk check is the '
  || 'only way)', '0',
  pg_temp.run_as(pg_temp.runtime(), 'select count(*)::text from identity.patients where id::text like ''e2180009-%'''));
\endif

\echo qa health id answers suite: all cases passed
rollback;
