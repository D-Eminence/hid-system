\set ON_ERROR_STOP on
-- 0186 (billing gap 2A; owner answer 3 of 4 December 2026): a standalone
-- pharmacy or laboratory with no payment settings row takes money at the
-- counter. Rollback-only, apart from the dblink extension below (created
-- before the transaction where the server has it and it is not there, and
-- dropped at the end). Fictional data only: uuid prefix b186, .invalid
-- addresses, CAC numbers RC0000000000000186xxx. On a migrated database 0186
-- has run already; where a case needs it, the file is run here as written
-- (psql \ir, as the runner runs it inside its transaction, as the owner of
-- schema commercial) and stops at its first error (see run0186 below).
--   A. Busy refusals, first, while this transaction holds no strong lock
--      (dblink): another session holds commercial.tills ACCESS EXCLUSIVE,
--      and 0186 tries for about 5 seconds, then refuses 55P03 "0186: ...
--      stayed busy for 5 seconds; nothing applied; ..."; while this
--      transaction holds an earlier file's strong lock, it refuses at once
--      ("... so it does not wait; ..."); both are the runner's busy refusal.
--      Another session writing all four tables (EXCLUSIVE) does not stop it:
--      it answers "0186: already applied".
--   B. As migrated: commercial.default_where_paid (body md5, plpgsql,
--      STABLE, not SECURITY DEFINER, search_path, the commercial owner's,
--      text from one uuid) executed by its owner alone (no runtime role, not
--      PUBLIC); settings_json and payment_record at their new md5s, each
--      0158's and 0160's body with exactly one replacement, with their
--      owner, language, volatility, SECURITY DEFINER, search_path and grants
--      (payment_record: hid_ehr_runtime and hid_schema_test_runtime).
--   C. What it answers, on fictional organisations with no settings row, as
--      the EHR runtime with the app.* settings ehr-api sets: a pharmacy-only
--      organisation's settings answer counter and its pharmacist records a
--      cash payment on a counter sale; a laboratory-only organisation the
--      same with its lab scientist (on a walk-in bill its front desk made); a
--      hospital, a clinic, an organisation with no recorded kind (Q91 A), a
--      pharmacy that is also a hospital, a laboratory that is also a clinic,
--      and a legacy-promoted organisation with a pharmacy application stay
--      cashier, and their pharmacist or lab scientist is refused
--      PAYMENT_AT_CASHIER_ONLY; a pharmacy that is also a laboratory, and an
--      'other' application with the pharmacy product, are counter; the
--      settings answer keeps every other default (version 0) and writes no
--      row; a saved row always wins (a pharmacy that saved cashier is
--      refused, a hospital that saved counter takes the payment); facilities
--      sealed as QA (0123's seal) behave as real ones of the same kinds, and
--      so do 0123's own QA Pharmacy, QA Laboratory and QA Hospital, installed
--      here as the 0123 and 0134 suites install them (QA Pharmacy's
--      pharmacist takes a payment).
--   D. The file as written: back to the state before 0186 with the header's
--      undo, word for word (dry-run-attempts.test.mjs compares them), which
--      gives back 0158's and 0160's bodies and the cashier answers; then the
--      preconditions refuse, nothing applied (each body pinned or relied on
--      changed, the replaced bodies' settings or grants changed, 0126
--      missing, organization_id not a uuid, the owner unable to execute the
--      kinds, the applier not the owner, and both half states), and a
--      payment settings row written while it runs (an event trigger stands
--      in for one) is refused by its post-check; with every
--      precondition met it applies, writes no settings row, and answers
--      counter again; a second run answers "0186: already applied", and a run
--      after a change to what it made answers "not in the reviewed state".
-- After an ownership transfer (the rehearsal's non-superuser definer check),
-- the Billing tables' facility_owner_rows policies and 0123's owner policies
-- name the old owner; inside this transaction only, each such policy is
-- re-pointed to its table's current owner first (as 0179's suite does), so the
-- definer functions read and write as on any build the runner made.
-- Each case records its outcome; the suite fails at the end listing every
-- case whose outcome differs.

select exists (select 1 from pg_available_extensions where name = 'dblink') as b186_dblink_available,
       not exists (select 1 from pg_extension where extname = 'dblink') as b186_dblink_create \gset
\if :b186_dblink_available
\if :b186_dblink_create
create extension dblink with schema public;
\endif
\endif

-- Runs 0186 as written, as the runner runs it inside its transaction, and keeps what it answered (SQLSTATE and
-- message, or 'applied'). psql reads ON_ERROR_STOP for a line before the line runs: the line before each run turns it
-- off (this suite goes on), and this macro turns it on for 0186's own lines (0186 stops at its first error, as the
-- runner's one transaction does). Each run is followed by "\set ON_ERROR_STOP on" and "\set QUIET off".
\set run0186 '\\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\set ON_ERROR_STOP on \\ir ../migrations/0186_billing_counter_default.sql'

begin;
set constraints all deferred;

-- The SQLSTATE and message of a statement, or 'ok'.
create function pg_temp.outcome(statement text) returns text language plpgsql as $f$
begin
  execute statement;
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
-- The runner's test for a file's own busy refusal (dry-run-attempts.mjs).
create function pg_temp.busy_refusal(sqlstate text, message text) returns text language sql immutable as $f$
  select case when sqlstate = '55P03' and message ~ '^0186: '
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              else sqlstate || ' ' || message end;
$f$;
-- What 0186 makes, and whether it is there: the new function's body (or none) and the two bodies' md5s.
create function pg_temp.made() returns text language sql stable as $f$
  select concat_ws(' | ',
    'helper ' || coalesce((select md5(proc.prosrc) from pg_proc proc
                            where proc.oid = to_regprocedure('commercial.default_where_paid(uuid)')), 'none'),
    'settings ' || (select md5(proc.prosrc) from pg_proc proc where proc.oid = 'commercial.settings_json(uuid)'::regprocedure),
    'payment ' || (select md5(proc.prosrc) from pg_proc proc
                    where proc.oid = 'commercial.payment_record(uuid,jsonb,bigint,text,text)'::regprocedure));
$f$;
select 'helper none | settings 49d373b14f8c3a4c851e06690b43cdf1 | payment 60a18efffc086786dd9910808049b6a0' as b186_before,
       'helper 32b498cb02a64b83f1dd5cefff549927 | settings db4a68e4975486d418818d030d8066e4 | payment 5d2475a456a85edd9a04bf29e38cd900'
         as b186_after \gset
select pg_get_userbyid(namespace.nspowner) as b186_owner,
       (select role_row.rolsuper from pg_roles role_row where role_row.oid = namespace.nspowner) as b186_owner_super,
       pg_get_userbyid(namespace.nspowner) = session_user as b186_owner_is_session
  from pg_namespace namespace where namespace.nspname = 'commercial' \gset

-- A. Busy refusals, before this transaction takes any strong lock. After a refused run the transaction is rolled back
-- to the savepoint before anything else runs, as the runner rolls back.
\if :b186_dblink_available
select public.dblink_connect('b186_holder',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
-- A1. Another session holds commercial.tills ACCESS EXCLUSIVE (DDL in flight): 0186 tries for about 5 seconds.
select public.dblink_exec('b186_holder', 'begin') as began \gset
select public.dblink_exec('b186_holder', 'lock table commercial.tills in access exclusive mode') as holding \gset
savepoint busy_five;
select clock_timestamp() as b186_t0 \gset
set local role :"b186_owner";
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint busy_five;
select pg_temp.busy_refusal(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as b186_busy_five,
       extract(epoch from clock_timestamp() - :'b186_t0'::timestamptz) between 4.5 and 8 as b186_busy_five_timed,
       pg_temp.made() as b186_made_busy_five \gset
select public.dblink_exec('b186_holder', 'rollback') as ended \gset
-- A2. This transaction holds an earlier file's strong lock (as the runner's dry run of several files does), and the
-- other session holds commercial.bills ACCESS EXCLUSIVE: 0186 refuses at once.
select public.dblink_exec('b186_holder', 'begin') as began \gset
select public.dblink_exec('b186_holder', 'lock table commercial.bills in access exclusive mode') as holding \gset
savepoint busy_once;
lock table identity.organizations in share mode;
select clock_timestamp() as b186_t0 \gset
set local role :"b186_owner";
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint busy_once;
select pg_temp.busy_refusal(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as b186_busy_once,
       extract(epoch from clock_timestamp() - :'b186_t0'::timestamptz) < 1 as b186_busy_once_timed,
       pg_temp.made() as b186_made_busy_once \gset
select public.dblink_exec('b186_holder', 'rollback') as ended \gset
-- A3. The other session writes all four tables (EXCLUSIVE: every write and row lock waits for it, reads do not):
-- 0186 takes its ACCESS SHARE and goes on to its preconditions.
select public.dblink_exec('b186_holder', 'begin') as began \gset
select public.dblink_exec('b186_holder', 'lock table commercial.payment_settings, commercial.facility_hmos, '
  || 'commercial.tills, commercial.bills in exclusive mode') as holding \gset
savepoint busy_writers;
set local role :"b186_owner";
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint busy_writers;
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' as b186_busy_writers \gset
select public.dblink_exec('b186_holder', 'rollback') as ended \gset
select public.dblink_disconnect('b186_holder') as disconnected \gset
\else
\echo '0186 suite: dblink is not available on this server, so A1-A3 (the busy refusals) are skipped'
\endif

-- The outcomes, kept from here (creating a temporary table takes ACCESS EXCLUSIVE on it, which 0186's lock step
-- would read as an earlier file's strong lock, so section A records into psql variables first).
create temporary table b186_outcomes (seq serial, name text primary key, expected text not null, actual text)
  on commit drop;
create function pg_temp.check_case(case_name text, expected text, actual text) returns void language sql as $f$
  insert into pg_temp.b186_outcomes (name, expected, actual) values (case_name, expected, coalesce(actual, '(null)'))
$f$;
\if :b186_dblink_available
select pg_temp.check_case('A1 another session holds commercial.tills ACCESS EXCLUSIVE: the 5-second busy refusal',
  'busy refusal: stayed busy for 5 seconds | t', :'b186_busy_five' || ' | ' || :'b186_busy_five_timed');
select pg_temp.check_case('A1 nothing applied', :'b186_after', :'b186_made_busy_five');
select pg_temp.check_case('A2 holding an earlier file''s strong lock, commercial.bills busy: refused at once',
  'busy refusal: so it does not wait | t', :'b186_busy_once' || ' | ' || :'b186_busy_once_timed');
select pg_temp.check_case('A2 nothing applied', :'b186_after', :'b186_made_busy_once');
select pg_temp.check_case('A3 another session writing the four tables does not stop it',
  '55000 0186: already applied', :'b186_busy_writers');
\endif

-- After an ownership transfer, re-point the owner policies that name another role than their table's owner (inside
-- this transaction only). On any build the runner made nothing matches and nothing changes.
do $repoint$
declare
  stranded record;
begin
  for stranded in
    select policy_row.polname, policy_row.polrelid::regclass::text as relation_name, owner_row.rolname as owner_name,
           pg_get_expr(policy_row.polqual, policy_row.polrelid) as using_clause,
           pg_get_expr(policy_row.polwithcheck, policy_row.polrelid) as check_clause
      from pg_policy policy_row
      join pg_class relation on relation.oid = policy_row.polrelid
      join pg_roles owner_row on owner_row.oid = relation.relowner
     where (pg_get_expr(policy_row.polqual, policy_row.polrelid) ~ '^\(CURRENT_USER = ''[a-z0-9_]+''::name\)$'
            or pg_get_expr(policy_row.polqual, policy_row.polrelid)
               ~ '^\(\(CURRENT_USER = ''[a-z0-9_]+''::name\) AND \(facility_id = platform\.current_facility_id\(\)\)\)$')
       and pg_get_expr(policy_row.polqual, policy_row.polrelid) !~ format('CURRENT_USER = %L::name', owner_row.rolname)
  loop
    if stranded.using_clause ~ 'facility_id' then
      execute format('alter policy %I on %s using (current_user = %L::name and facility_id = platform.current_facility_id())%s',
        stranded.polname, stranded.relation_name, stranded.owner_name,
        case when stranded.check_clause = stranded.using_clause
             then format(' with check (current_user = %L::name and facility_id = platform.current_facility_id())',
                         stranded.owner_name) else '' end);
    else
      execute format('alter policy %I on %s using (current_user = %L::name)%s', stranded.polname,
        stranded.relation_name, stranded.owner_name,
        case when stranded.check_clause = stranded.using_clause
             then format(' with check (current_user = %L::name)', stranded.owner_name) else '' end);
    end if;
  end loop;
end
$repoint$;

-- B. As migrated.
select pg_temp.check_case('B1 commercial.default_where_paid as made: body, plpgsql, STABLE, not SECURITY DEFINER, '
  || 'search_path, the commercial owner''s, text from one uuid',
  '32b498cb02a64b83f1dd5cefff549927 plpgsql s f {"search_path=pg_catalog, pg_temp"} t text {requested_facility}',
  (select format('%s %s %s %s %s %s %s %s', md5(proc.prosrc), language_row.lanname, proc.provolatile, proc.prosecdef,
            proc.proconfig, proc.proowner = (select nspowner from pg_namespace where nspname = 'commercial'),
            proc.prorettype::regtype, proc.proargnames)
     from pg_proc proc join pg_language language_row on language_row.oid = proc.prolang
    where proc.oid = to_regprocedure('commercial.default_where_paid(uuid)')));
select pg_temp.check_case('B2 the new function: executed by its owner alone, not PUBLIC, no runtime role',
  'none | none',
  (select coalesce((select string_agg(case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end, ',')
                      from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                     where proc.oid = to_regprocedure('commercial.default_where_paid(uuid)')
                       and acl.grantee <> proc.proowner), 'none')
          || ' | ' || coalesce((select string_agg(role_row.rolname, ',' order by role_row.rolname)
                                  from pg_roles role_row
                                 where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                                   and not pg_has_role(role_row.oid, (select nspowner from pg_namespace
                                                                       where nspname = 'commercial'), 'MEMBER')
                                   and to_regprocedure('commercial.default_where_paid(uuid)') is not null
                                   and has_function_privilege(role_row.oid, 'commercial.default_where_paid(uuid)',
                                                              'EXECUTE')), 'none')));
select pg_temp.check_case('B3 settings_json and payment_record as 0186 leaves them: md5, language, volatility, '
  || 'SECURITY DEFINER, search_path, the commercial owner''s',
  'commercial.payment_record(uuid,jsonb,bigint,text,text) 5d2475a456a85edd9a04bf29e38cd900 plpgsql v t {"search_path=pg_catalog, pg_temp"} t; '
  || 'commercial.settings_json(uuid) db4a68e4975486d418818d030d8066e4 sql s f {"search_path=pg_catalog, pg_temp"} t',
  (select string_agg(format('%s %s %s %s %s %s %s', replace(proc.oid::regprocedure::text, ' ', ''), md5(proc.prosrc),
            language_row.lanname, proc.provolatile, proc.prosecdef, proc.proconfig,
            proc.proowner = (select nspowner from pg_namespace where nspname = 'commercial')), '; '
            order by proc.oid::regprocedure::text)
     from pg_proc proc join pg_language language_row on language_row.oid = proc.prolang
    where proc.oid in ('commercial.settings_json(uuid)'::regprocedure,
                       'commercial.payment_record(uuid,jsonb,bigint,text,text)'::regprocedure)));
select pg_temp.check_case('B4 the grants kept: settings_json its owner''s alone, payment_record the EHR and schema '
  || 'test runtimes'' (EXECUTE)',
  'settings_json: none | payment_record: hid_ehr_runtime:EXECUTE,hid_schema_test_runtime:EXECUTE',
  (select 'settings_json: ' || coalesce((select string_agg(pg_get_userbyid(acl.grantee) || ':' || acl.privilege_type, ','
                                                           order by pg_get_userbyid(acl.grantee))
                                          from pg_proc proc, lateral aclexplode(coalesce(proc.proacl,
                                                 acldefault('f', proc.proowner))) acl
                                         where proc.oid = 'commercial.settings_json(uuid)'::regprocedure
                                           and acl.grantee <> proc.proowner), 'none')
          || ' | payment_record: ' || coalesce((select string_agg(case when acl.grantee = 0 then 'PUBLIC'
                                                   else pg_get_userbyid(acl.grantee) end || ':' || acl.privilege_type,
                                                 ',' order by pg_get_userbyid(acl.grantee))
                                          from pg_proc proc, lateral aclexplode(coalesce(proc.proacl,
                                                 acldefault('f', proc.proowner))) acl
                                         where proc.oid = 'commercial.payment_record(uuid,jsonb,bigint,text,text)'::regprocedure
                                           and acl.grantee <> proc.proowner), '')));
select pg_temp.check_case('B5 each body is 0158''s or 0160''s with exactly one replacement and nothing else',
  '49d373b14f8c3a4c851e06690b43cdf1 60a18efffc086786dd9910808049b6a0',
  (select md5(replace(proc.prosrc, 'coalesce(settings.where_paid, commercial.default_where_paid(facility.id))',
                      'coalesce(settings.where_paid, ''cashier'')'))
     from pg_proc proc where proc.oid = 'commercial.settings_json(uuid)'::regprocedure)
  || ' ' || (select md5(replace(proc.prosrc, 'coalesce(settings.where_paid, commercial.default_where_paid(actor.facility_id))',
                                'coalesce(settings.where_paid, ''cashier'')'))
               from pg_proc proc where proc.oid = 'commercial.payment_record(uuid,jsonb,bigint,text,text)'::regprocedure));

-- C. Fictional organisations, one facility each, no settings row. Each case's applications as 0126's suite writes
-- them (approved; a product row for each).
set local session_replication_role = replica;
insert into identity.purpose_of_use_codes (code, display, source_system) values
  ('direct-care', 'Direct patient care', 'billing-counter-default-suite'),
  ('healthcare-operations', 'Healthcare operations', 'billing-counter-default-suite')
  on conflict (code) do update set active = true;
create temporary table b186_case (key text primary key, n integer not null unique, legacy boolean not null default false,
  qa boolean not null default false, organization_id uuid, facility_id uuid) on commit drop;
insert into b186_case (key, n, legacy, qa) values
  ('pharmacy', 1, false, false), ('lab', 2, false, false), ('hospital', 3, false, false), ('clinic', 4, false, false),
  ('none', 5, false, false), ('pharmacy_hospital', 6, false, false), ('lab_clinic', 7, false, false),
  ('pharmacy_lab', 8, false, false), ('other_pharmacy', 9, false, false), ('legacy_pharmacy', 10, true, false),
  ('qa_pharmacy', 11, false, true), ('qa_lab', 12, false, true), ('qa_hospital', 13, false, true),
  ('saved_pharmacy', 14, false, false), ('saved_hospital', 15, false, false);
update b186_case set organization_id = ('b1860001-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
                     facility_id = ('b1860002-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid;
insert into identity.organizations (id, name, slug, source_system)
select organization_id, 'Counter Default ' || key, 'counter-default-' || replace(key, '_', '-'),
       case when legacy then 'legacy_identity' else 'hid' end
  from b186_case;
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
select facility_id, organization_id, 'Counter Default ' || key, 'CD-' || upper(replace(key, '_', '-')), 'Africa/Lagos',
       true, 'verified'
  from b186_case;
insert into auth.accounts (id, subject, email, display_name, status) values
  ('b1860006-0000-4000-8000-000000000001', 'synthetic:counter-default:reviewer', 'counter-default-reviewer@example.invalid',
   'Counter Default Reviewer', 'active');
create temporary table b186_application (case_key text, n integer, product text, kind text) on commit drop;
insert into b186_application values
  ('pharmacy', 1, 'pharmacy', 'pharmacy'), ('lab', 2, 'laboratory', 'laboratory'), ('hospital', 3, 'ehr', 'hospital'),
  ('clinic', 4, 'migrate', 'clinic'), ('pharmacy_hospital', 5, 'pharmacy', 'pharmacy'),
  ('pharmacy_hospital', 6, 'ehr', 'hospital'), ('lab_clinic', 7, 'laboratory', 'laboratory'),
  ('lab_clinic', 8, 'migrate', 'clinic'), ('pharmacy_lab', 9, 'pharmacy', 'pharmacy'),
  ('pharmacy_lab', 10, 'laboratory', 'laboratory'), ('other_pharmacy', 11, 'pharmacy', 'other'),
  ('legacy_pharmacy', 12, 'pharmacy', 'pharmacy'), ('qa_pharmacy', 13, 'pharmacy', 'pharmacy'),
  ('qa_lab', 14, 'laboratory', 'laboratory'), ('saved_pharmacy', 15, 'pharmacy', 'pharmacy'),
  ('saved_hospital', 16, 'ehr', 'hospital');
insert into identity.organization_applications (id, product_code, organization_name, organization_type,
  cac_registration_number, administrator_name, administrator_email, status, verification_result, verified_at,
  organization_id, facility_id, first_admin_account_id, reviewed_by_account_id, review_reason, reviewed_at,
  verified_organization_name, approval_mode)
select ('b1860007-0000-4000-8000-' || lpad(application.n::text, 12, '0'))::uuid, application.product,
       'Counter Default ' || application.case_key, application.kind,
       'RC0000000000000186' || lpad(application.n::text, 3, '0'), 'Counter Default Admin',
       'counter-default-admin@example.invalid', 'approved', 'verified', clock_timestamp(), target.organization_id,
       target.facility_id, 'b1860006-0000-4000-8000-000000000001', 'b1860006-0000-4000-8000-000000000001',
       'Counter default suite application', clock_timestamp(), 'Counter Default ' || application.case_key, 'admin_review'
  from b186_application application join b186_case target on target.key = application.case_key;
insert into identity.organization_products (organization_id, product_code, facility_id, status, source_application_id)
select target.organization_id, application.product, target.facility_id, 'active',
       ('b1860007-0000-4000-8000-' || lpad(application.n::text, 12, '0'))::uuid
  from b186_application application join b186_case target on target.key = application.case_key;
-- The QA cases are sealed as 0123 seals its own (organisation, facility and every account there).
insert into identity.sealed_qa_members (member_kind, member_id)
select 'organization', organization_id from b186_case where qa
union all select 'facility', facility_id from b186_case where qa;
-- Staff: at each facility an administrator (the price list and the settings), its counter member (a pharmacist, or a
-- lab scientist where the case is a laboratory) and a front desk (a walk-in lab bill).
create temporary table b186_member (n integer primary key, case_key text not null, role_code text not null,
  name text not null) on commit drop;
insert into b186_member
select b186_case.n * 10 + slot.k, b186_case.key, slot.role_code, initcap(replace(b186_case.key, '_', ' ')) || ' ' || slot.title
  from b186_case
 cross join lateral (values
   (1, 'admin', 'Admin'),
   (2, case when b186_case.key in ('lab', 'lab_clinic', 'qa_lab') then 'lab' else 'pharmacist' end, 'Counter'),
   (3, 'receptionist', 'Desk')) slot(k, role_code, title);
insert into auth.accounts (id, subject, email, display_name, status)
select ('b1860003-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'synthetic:counter-default-' || n,
       'counter-default-' || n || '@example.invalid', name, 'active'
  from b186_member;
insert into identity.sealed_qa_members (member_kind, member_id)
select 'account', ('b1860003-0000-4000-8000-' || lpad(member.n::text, 12, '0'))::uuid
  from b186_member member join b186_case on b186_case.key = member.case_key where b186_case.qa;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select ('b1860004-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       ('b1860003-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, name, 'counter-default-' || n || '@example.invalid',
       'verified', role_code
  from b186_member;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active)
select ('b1860005-0000-4000-8000-' || lpad(member.n::text, 12, '0'))::uuid,
       ('b1860004-0000-4000-8000-' || lpad(member.n::text, 12, '0'))::uuid,
       ('b1860003-0000-4000-8000-' || lpad(member.n::text, 12, '0'))::uuid, b186_case.organization_id,
       b186_case.facility_id, member.role_code, member.role_code, true, true
  from b186_member member join b186_case on b186_case.key = member.case_key;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select gen_random_uuid(), ('b1860003-0000-4000-8000-' || lpad(member.n::text, 12, '0'))::uuid, member.role_code,
       'facility', ('b1860005-0000-4000-8000-' || lpad(member.n::text, 12, '0'))::uuid, b186_case.facility_id,
       'Synthetic counter default suite role'
  from b186_member member join b186_case on b186_case.key = member.case_key;
set local session_replication_role = origin;

create temporary table b186_saved (label text primary key, value jsonb) on commit drop;
-- A member's session, as ehr-api sets it for a billing route.
create function pg_temp.as_member(n integer) returns void language sql as $f$
  select set_config('app.actor_subject', 'synthetic:counter-default-' || n, true),
    set_config('app.membership_id', ('b1860005-0000-4000-8000-' || lpad(n::text, 12, '0')), true),
    set_config('app.facility_id', (select b186_case.facility_id::text from pg_temp.b186_member member
                                     join pg_temp.b186_case on b186_case.key = member.case_key
                                    where member.n = as_member.n), true),
    set_config('app.correlation_id', 'counter-default-suite-' || n || '-' || (random() * 1e9)::bigint, true),
    set_config('app.purpose_of_use', 'healthcare-operations', true);
$f$;
-- Runs one command as member n under the EHR runtime. Success keeps the answer under label and answers 'ok'; a
-- refusal answers its SQLSTATE and code.
create function pg_temp.ehr(saved_as text, n integer, statement text) returns text language plpgsql as $f$
declare
  answer jsonb;
begin
  perform pg_temp.as_member(n);
  set local role hid_ehr_runtime;
  execute statement into answer;
  reset role;
  insert into pg_temp.b186_saved as saved (label, value) values (saved_as, answer)
    on conflict on constraint b186_saved_pkey do update set value = excluded.value;
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
create function pg_temp.v(wanted text) returns jsonb language sql stable as $f$
  select saved.value from pg_temp.b186_saved saved where saved.label = wanted
$f$;
create function pg_temp.k(label text) returns text language sql immutable as $f$ select 'k' || md5(label) $f$;
create function pg_temp.h(label text) returns text language sql immutable as $f$
  select md5(label) || md5(label || '/')
$f$;
-- A priced item (the administrator), the counter member's open day, a bill (a counter sale made by the pharmacist, or
-- a walk-in lab bill made by the front desk) and the counter member's cash payment for it. Answers each step's
-- outcome; the last is the payment's.
create function pg_temp.counter_payment(case_key text, run text) returns text language plpgsql as $f$
declare
  base integer := (select n from pg_temp.b186_case where key = case_key) * 10;
  lab_case boolean := (select role_code = 'lab' from pg_temp.b186_member where n = base + 2);
  step text;
  bill jsonb;
begin
  step := pg_temp.ehr(run || ':item', base + 1, format($s$select commercial.catalogue_create('{"kind":"other","name":"Counter item %s","prices":{"cashKobo":250000,"hmo":[]}}', %L, %L)$s$,
    run, pg_temp.k(run || ':item'), pg_temp.h(run || ':item')));
  if step <> 'ok' then return 'item: ' || step; end if;
  step := pg_temp.ehr(run || ':day', base + 2, format('select commercial.day_open(null, 0, %L, %L)',
    pg_temp.k(run || ':day'), pg_temp.h(run || ':day')));
  if step <> 'ok' and step !~ 'SHIFT_ALREADY_OPEN' then return 'day: ' || step; end if;
  step := pg_temp.ehr(run || ':bill', case when lab_case then base + 3 else base + 2 end,
    format($s$select commercial.bill_create('{"source":"%s","patient":{"anonymous":true,"name":"Walk-in buyer"},"lines":[{"catalogueItemId":"%s","quantity":1}]}', %L, %L)$s$,
      case when lab_case then 'lab' else 'pharmacy' end, pg_temp.v(run || ':item')->>'id', pg_temp.k(run || ':bill'),
      pg_temp.h(run || ':bill')));
  if step <> 'ok' then return 'bill: ' || step; end if;
  bill := pg_temp.v(run || ':bill')->'bill';
  return pg_temp.ehr(run || ':paid', base + 2, format($s$select commercial.payment_record(%L, '{"method":"cash","amountKobo":250000}', %s, %L, %L)$s$,
    bill->>'id', bill->>'version', pg_temp.k(run || ':paid'), pg_temp.h(run || ':paid')));
end
$f$;

-- C1. What the new function answers, as the suite's owner (the owner of schema commercial or a superuser).
-- (Called by name inside EXECUTE, so a database without 0186 answers each case with its error and the suite goes on.)
create function pg_temp.default_for(facility uuid) returns text language plpgsql as $f$
declare
  answer text;
begin
  execute 'select commercial.default_where_paid($1)' into answer using facility;
  return answer;
exception when others then
  return 'error ' || sqlstate;
end
$f$;
select pg_temp.check_case('C1 the default for each fictional organisation (no settings row)',
  'pharmacy counter, lab counter, hospital cashier, clinic cashier, none cashier, pharmacy_hospital cashier, '
  || 'lab_clinic cashier, pharmacy_lab counter, other_pharmacy counter, legacy_pharmacy cashier, qa_pharmacy counter, '
  || 'qa_lab counter, qa_hospital cashier, saved_pharmacy counter, saved_hospital cashier',
  (select string_agg(key || ' ' || pg_temp.default_for(facility_id), ', ' order by n) from b186_case));
select pg_temp.check_case('C1 the kinds behind them, as 0126 reads them',
  'pharmacy {pharmacy}, lab {laboratory}, hospital {hospital}, clinic {clinic}, none {}, pharmacy_hospital '
  || '{hospital,pharmacy}, lab_clinic {clinic,laboratory}, pharmacy_lab {laboratory,pharmacy}, other_pharmacy '
  || '{pharmacy}, legacy_pharmacy {hospital,pharmacy}, qa_pharmacy {pharmacy}, qa_lab {laboratory}, qa_hospital {}, '
  || 'saved_pharmacy {pharmacy}, saved_hospital {hospital}',
  (select string_agg(key || ' ' || kinds.organization_kinds::text, ', ' order by n)
     from b186_case cross join lateral identity.organization_staff_kinds(organization_id) kinds));
select pg_temp.check_case('C1 no facility, or one that is not there: cashier',
  'cashier cashier',
  pg_temp.default_for(null) || ' ' || pg_temp.default_for('b1860002-0000-4000-8000-0000000000ff'));

-- C2. The settings each counter member reads (Payment setup's preload), with no row.
select pg_temp.ehr('settings:' || key, n * 10 + 2, 'select commercial.settings_get()') from b186_case order by n;
select pg_temp.check_case('C2 settings with no row: wherePaid by the organisation''s kinds',
  'pharmacy counter, lab counter, hospital cashier, clinic cashier, none cashier, pharmacy_hospital cashier, '
  || 'lab_clinic cashier, pharmacy_lab counter, other_pharmacy counter, legacy_pharmacy cashier, qa_pharmacy counter, '
  || 'qa_lab counter, qa_hospital cashier, saved_pharmacy counter, saved_hospital cashier',
  (select string_agg(key || ' ' || coalesce(pg_temp.v('settings:' || key)->>'wherePaid', 'error'), ', ' order by n)
     from b186_case));
select pg_temp.check_case('C2 every other default as before, version 0, at a counter facility',
  '["cash", "pos", "transfer"]/{"lab": false, "pharmacy": false}/["emergency"]/facility/[]/[]/0',
  (select format('%s/%s/%s/%s/%s/%s/%s', v->'methods', v->'payBefore', v->'allowDeferredFor', v->>'dayCloseBy',
            v->'hmos', v->'tills', v->>'version')
     from pg_temp.v('settings:pharmacy') v));
select pg_temp.check_case('C2 reading the settings writes no row (a row would switch 0162''s hooks on)', '0',
  (select count(*)::text from commercial.payment_settings settings
     join b186_case on b186_case.facility_id = settings.facility_id));

-- C3. The two saved rows: a pharmacy that chose the cashier, a hospital that chose the counter.
select pg_temp.check_case('C3 the pharmacy saves wherePaid cashier', 'ok',
  pg_temp.ehr('saved:saved_pharmacy', 141, format($s$select commercial.settings_put('{"wherePaid":"cashier","methods":["cash","pos","transfer"],"payBefore":{"pharmacy":false,"lab":false},"allowDeferredFor":["emergency"],"transferAccount":null,"hmos":[],"tills":[],"dayCloseBy":"facility","receiptFooter":null,"checkInChargeItemId":null}', 0, false, false, %L, %L)$s$,
    pg_temp.k('saved_pharmacy'), pg_temp.h('saved_pharmacy'))));
select pg_temp.check_case('C3 the hospital saves wherePaid counter', 'ok',
  pg_temp.ehr('saved:saved_hospital', 151, format($s$select commercial.settings_put('{"wherePaid":"counter","methods":["cash","pos","transfer"],"payBefore":{"pharmacy":false,"lab":false},"allowDeferredFor":["emergency"],"transferAccount":null,"hmos":[],"tills":[],"dayCloseBy":"facility","receiptFooter":null,"checkInChargeItemId":null}', 0, false, false, %L, %L)$s$,
    pg_temp.k('saved_hospital'), pg_temp.h('saved_hospital'))));
select pg_temp.ehr('settings2:' || key, n * 10 + 2, 'select commercial.settings_get()')
  from b186_case where key in ('saved_pharmacy', 'saved_hospital') order by n;
select pg_temp.check_case('C3 a saved row always wins', 'saved_pharmacy cashier 1, saved_hospital counter 1',
  (select string_agg(key || ' ' || coalesce(pg_temp.v('settings2:' || key)->>'wherePaid', 'error') || ' '
                     || coalesce(pg_temp.v('settings2:' || key)->>'version', 'error'), ', ' order by n)
     from b186_case where key in ('saved_pharmacy', 'saved_hospital')));

-- C4. The counter member's cash payment at each facility.
select pg_temp.check_case('C4 ' || key || ': the ' || case when key in ('lab', 'lab_clinic', 'qa_lab') then 'lab scientist'
                                                         else 'pharmacist' end || '''s payment',
  case when key in ('pharmacy', 'lab', 'pharmacy_lab', 'other_pharmacy', 'qa_pharmacy', 'qa_lab', 'saved_hospital')
       then 'ok' else 'HB403 PAYMENT_AT_CASHIER_ONLY' end,
  pg_temp.counter_payment(key, 'c4:' || key))
  from b186_case order by n;
select pg_temp.check_case('C4 the paid bills are paid, with one receipt each',
  'pharmacy paid R, lab paid R, pharmacy_lab paid R, other_pharmacy paid R, qa_pharmacy paid R, qa_lab paid R, '
  || 'saved_hospital paid R',
  (select string_agg(key || ' ' || coalesce(pg_temp.v('c4:' || key || ':paid')->>'status', 'error') || ' '
                     || coalesce(left(pg_temp.v('c4:' || key || ':paid')->'payments'->0->>'receiptNumber', 1), '-'),
                     ', ' order by n)
     from b186_case
    where key in ('pharmacy', 'lab', 'pharmacy_lab', 'other_pharmacy', 'qa_pharmacy', 'qa_lab', 'saved_hospital')));
select pg_temp.check_case('C4 no settings row was written but the two saved ones',
  'saved_hospital, saved_pharmacy',
  (select string_agg(b186_case.key, ', ' order by b186_case.key) from commercial.payment_settings settings
     join b186_case on b186_case.facility_id = settings.facility_id));

-- C5. 0123's own QA tenant, installed as the 0123 and 0134 suites install it (as the owner; inserts only, so nothing
-- on a database that has it): QA Pharmacy and QA Laboratory answer counter and QA Hospital cashier, and QA Pharmacy's
-- pharmacist sells and takes the payment with no settings row (the QA Facility Admin prices the item). Rolled back.
savepoint qa_tenant;
do $$
begin
  if not (select role_row.rolsuper or role_row.rolbypassrls from pg_proc proc
            join pg_roles role_row on role_row.oid = proc.proowner
           where proc.oid = 'platform.control_enabled(text)'::regprocedure) then
    alter table platform.control_settings no force row level security;
  end if;
end $$;
update platform.control_settings set enabled = true where control_key = 'outreach_organiser_signup_enabled';
select pg_temp.outcome('select identity.sealed_qa_install()') as b186_qa_installed \gset
update auth.accounts set status = 'active'
 where email in ('pharmacy@healthidentitydirectory.com', 'admin@healthidentitydirectory.com');
select coalesce(string_agg(facility.name || ' ' || pg_temp.default_for(facility.id), ', ' order by facility.name),
                'none') as b186_qa_defaults
  from identity.facilities facility
 where facility.id in ('c0a00002-0000-4000-8000-000000000001', 'c0a00002-0000-4000-8000-000000000002',
                       'c0a00002-0000-4000-8000-000000000003') \gset
-- A QA login's command at QA Pharmacy, by its 0123 membership there, as the EHR runtime.
create function pg_temp.qa(email text, statement text) returns jsonb language plpgsql as $f$
declare
  answer jsonb;
  login record;
begin
  select account.subject, membership.id as membership_id into login
    from identity.staff_facility_memberships membership join auth.accounts account on account.id = membership.account_id
   where membership.facility_id = 'c0a00002-0000-4000-8000-000000000003' and account.email = qa.email;
  perform set_config('app.actor_subject', login.subject, true),
    set_config('app.membership_id', login.membership_id::text, true),
    set_config('app.facility_id', 'c0a00002-0000-4000-8000-000000000003', true),
    set_config('app.correlation_id', 'counter-default-suite-qa-' || (random() * 1e9)::bigint, true),
    set_config('app.purpose_of_use', 'healthcare-operations', true);
  set local role hid_ehr_runtime;
  execute statement into answer;
  reset role;
  return answer;
exception when others then
  return jsonb_build_object('refused', sqlstate || ' ' || sqlerrm);
end
$f$;
create function pg_temp.qa_counter_payment() returns text language plpgsql as $f$
declare
  item jsonb;
  day jsonb;
  bill jsonb;
  paid jsonb;
begin
  item := pg_temp.qa('admin@healthidentitydirectory.com', format($s$select commercial.catalogue_create('{"kind":"other","name":"QA counter item","prices":{"cashKobo":120000,"hmo":[]}}', %L, %L)$s$,
    pg_temp.k('qa:item'), pg_temp.h('qa:item')));
  if item ? 'refused' then return 'item: ' || (item->>'refused'); end if;
  day := pg_temp.qa('pharmacy@healthidentitydirectory.com', format('select commercial.day_open(null, 0, %L, %L)',
    pg_temp.k('qa:day'), pg_temp.h('qa:day')));
  if day ? 'refused' then return 'day: ' || (day->>'refused'); end if;
  bill := pg_temp.qa('pharmacy@healthidentitydirectory.com',
    format($s$select commercial.bill_create('{"source":"pharmacy","patient":{"anonymous":true},"lines":[{"catalogueItemId":"%s","quantity":1}]}', %L, %L)$s$,
      item->>'id', pg_temp.k('qa:bill'), pg_temp.h('qa:bill')));
  if bill ? 'refused' then return 'bill: ' || (bill->>'refused'); end if;
  paid := pg_temp.qa('pharmacy@healthidentitydirectory.com',
    format($s$select commercial.payment_record(%L, '{"method":"cash","amountKobo":120000}', %s, %L, %L)$s$,
      bill->'bill'->>'id', bill->'bill'->>'version', pg_temp.k('qa:paid'), pg_temp.h('qa:paid')));
  return coalesce(paid->>'status', paid->>'refused');
end
$f$;
select coalesce(pg_temp.qa('pharmacy@healthidentitydirectory.com', 'select commercial.settings_get()')->>'wherePaid',
                'refused') || ' ' || pg_temp.qa_counter_payment() as b186_qa_paid \gset
rollback to savepoint qa_tenant;
select pg_temp.check_case('C5 0123''s QA tenant: QA Pharmacy and QA Laboratory counter, QA Hospital cashier',
  'QA Hospital cashier, QA Laboratory counter, QA Pharmacy counter', :'b186_qa_defaults');
select pg_temp.check_case('C5 the QA Pharmacist reads counter and is paid on a counter sale, with no settings row',
  'counter paid', :'b186_qa_paid');

-- D. The file as written. Back to the state before 0186 for this transaction with the header's undo, as the owner of
-- schema commercial; then the preconditions, the apply and the re-runs. Rolled back.
-- Every outcome of D1-D3 is noted in the psql variable b186_d (a savepoint's rollback would take rows of a table with
-- it) and recorded after the rollback of file_runs.
create function pg_temp.note(notes text, case_name text, expected text, actual text) returns text language sql immutable
as $f$
  select (coalesce(nullif(notes, ''), '[]')::jsonb
          || jsonb_build_array(jsonb_build_array(case_name, expected, coalesce(actual, '(null)'))))::text
$f$;
\set b186_d '[]'
savepoint file_runs;
savepoint undo;
set local role :"b186_owner";
-- Where the undo fails (a database without 0186), the cases below say so; the suite goes on.
\set ON_ERROR_STOP off
-- The header's undo, word for word (dry-run-attempts.test.mjs compares them):
lock table commercial.payment_settings, commercial.facility_hmos, commercial.tills, commercial.bills
  in access share mode nowait;
do $undo0186$
declare
  done constant text := 'coalesce(settings.where_paid, ''cashier'')';
begin
  execute replace(pg_get_functiondef('commercial.settings_json(uuid)'::regprocedure),
    'coalesce(settings.where_paid, commercial.default_where_paid(facility.id))', done);
  execute replace(pg_get_functiondef('commercial.payment_record(uuid,jsonb,bigint,text,text)'::regprocedure),
    'coalesce(settings.where_paid, commercial.default_where_paid(actor.facility_id))', done);
  if (select md5(prosrc) from pg_proc where oid = 'commercial.settings_json(uuid)'::regprocedure)
       is distinct from '49d373b14f8c3a4c851e06690b43cdf1'
     or (select md5(prosrc) from pg_proc where oid = 'commercial.payment_record(uuid,jsonb,bigint,text,text)'::regprocedure)
       is distinct from '60a18efffc086786dd9910808049b6a0' then
    raise exception using errcode = '55000', message = 'undo 0186: a body is not as 0158 and 0160 made it; nothing changed';
  end if;
  drop function commercial.default_where_paid(uuid);
end
$undo0186$;
-- The end of the header's undo.
\set ON_ERROR_STOP on
\if :ERROR
rollback to savepoint undo;
\endif
reset role;
select pg_temp.made() as b186_made_undone \gset
select pg_temp.ehr('undone:pharmacy', 12, 'select commercial.settings_get()');
-- The pharmacist's next sale after the undo: refused at the cashier again.
select coalesce(pg_temp.v('undone:pharmacy')->>'wherePaid', 'error') || ' '
       || pg_temp.counter_payment('pharmacy', 'd-undone') as b186_undone \gset
select pg_temp.note(:'b186_d', 'D1 the undo gives back 0158''s and 0160''s bodies and drops the new function',
  :'b186_before', :'b186_made_undone') as b186_d \gset
select pg_temp.note(:'b186_d', 'D1 after the undo the pharmacy answers cashier and its pharmacist is refused',
  'cashier HB403 PAYMENT_AT_CASHIER_ONLY', :'b186_undone') as b186_d \gset

-- D2. Each precondition changed in its own savepoint ("tamper"): 0186, run as the owner, refuses with its own words.
-- The run is rolled back with the change, so the state after each is the undone one.
\set tamper 'savepoint tamper;'
\set run_as_owner 'set local role :"b186_owner";'
\set refused 'rollback to savepoint tamper; select pg_temp.note(:''b186_d'', :''b186_name'', :''b186_expected'' || '' | '' || :''b186_before'', :''LAST_ERROR_SQLSTATE'' || '' '' || :''LAST_ERROR_MESSAGE'' || '' | '' || pg_temp.made()) as b186_d \\gset'
\set b186_name 'D2 settings_json not 0158''s'
\set b186_expected '55000 0186: these functions are not the ones this file replaces or relies on: commercial.settings_json(uuid); nothing applied'
:tamper
do $t$ begin execute replace(pg_get_functiondef('commercial.settings_json(uuid)'::regprocedure), '''version'', coalesce', '''version'',  coalesce'); end $t$;
:run_as_owner
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b186_name 'D2 payment_record not 0160''s'
\set b186_expected '55000 0186: these functions are not the ones this file replaces or relies on: commercial.payment_record(uuid,jsonb,bigint,text,text); nothing applied'
:tamper
do $t$ begin execute replace(pg_get_functiondef('commercial.payment_record(uuid,jsonb,bigint,text,text)'::regprocedure), 'message = ''PAYMENT_AT_CASHIER_ONLY'';', 'message = ''PAYMENT_AT_CASHIER_ONLY'' ;'); end $t$;
:run_as_owner
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b186_name 'D2 counter_staff_only not 0160''s'
\set b186_expected '55000 0186: these functions are not the ones this file replaces or relies on: commercial.counter_staff_only(uuid); nothing applied'
:tamper
do $t$ begin execute replace(pg_get_functiondef('commercial.counter_staff_only(uuid)'::regprocedure), '''reading_starter''', '''reading_starter'', ''receptionist'''); end $t$;
:run_as_owner
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b186_name 'D2 organization_staff_kinds not 0126''s'
\set b186_expected '55000 0186: these functions are not the ones this file replaces or relies on: identity.organization_staff_kinds(uuid); nothing applied'
:tamper
do $t$ begin execute replace(pg_get_functiondef('identity.organization_staff_kinds(uuid)'::regprocedure), 'then ''hospital''', 'then ''clinic'''); end $t$;
:run_as_owner
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b186_name 'D2 payment_record not SECURITY DEFINER'
\set b186_expected '55000 0186: commercial.settings_json or commercial.payment_record is not owned or set as 0158 and 0160 made them; nothing applied'
:tamper
alter function commercial.payment_record(uuid, jsonb, bigint, text, text) security invoker;
:run_as_owner
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b186_name 'D2 settings_json''s search_path changed'
:tamper
alter function commercial.settings_json(uuid) set search_path = pg_catalog, public, pg_temp;
:run_as_owner
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b186_name 'D2 settings_json granted to the EHR runtime'
\set b186_expected '55000 0186: commercial.settings_json or commercial.payment_record is granted to another role than 0158, 0160 and runtime-grants.sql grant it; nothing applied'
:tamper
grant execute on function commercial.settings_json(uuid) to hid_ehr_runtime;
:run_as_owner
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b186_name 'D2 payment_record executable by PUBLIC'
:tamper
grant execute on function commercial.payment_record(uuid, jsonb, bigint, text, text) to public;
:run_as_owner
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b186_name 'D2 0126 missing'
\set b186_expected '55000 0186: 0126, 0158 and 0160 must be applied first; nothing applied'
:tamper
alter function identity.organization_staff_kinds(uuid) rename to organization_staff_kinds_set_aside;
:run_as_owner
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
:refused
select format('55000 0186: identity.facilities has no uuid organization_id, or %s (the owner of schema commercial) may '
  || 'not read it or execute identity.organization_staff_kinds(uuid); nothing applied', :'b186_owner') as b186_expected \gset
\set b186_name 'D2 identity.facilities.organization_id not a uuid'
:tamper
alter table identity.facilities rename column organization_id to organization_ref;
alter table identity.facilities add column organization_id text;
:run_as_owner
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
:refused
-- A superuser owner may execute anything, so there the run applies (and is rolled back).
select case when :'b186_owner_super' then '00000 applied' else :'b186_expected' end as b186_expected \gset
\set b186_name 'D2 the owner may not execute the kinds'
:tamper
revoke execute on function identity.organization_staff_kinds(uuid) from public, :"b186_owner";
:run_as_owner
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
:refused
-- This session's own role, where it is not the owner (where it is, the run applies and is rolled back).
select case when :'b186_owner_is_session' then '00000 applied'
            else format('42501 0186: apply 0186 as %s, the owner of schema commercial (the role that applied '
              || '0157-0162), not %s; nothing applied', :'b186_owner', session_user) end as b186_expected \gset
\set b186_name 'D2 the applier is not the owner of schema commercial'
:tamper
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b186_name 'D2 half state: another commercial.default_where_paid alone'
\set b186_expected '55000 0186: commercial.default_where_paid or a body as 0186 leaves it is there, but not all of 0186 (the functions (commercial.default_where_paid(uuid), commercial.payment_record(uuid,jsonb,bigint,text,text), commercial.settings_json(uuid)); the grants (commercial.default_where_paid(uuid))); not in the reviewed state; nothing applied'
:tamper
:run_as_owner
create or replace function commercial.default_where_paid(requested_facility uuid) returns text language sql stable
  set search_path = pg_catalog, pg_temp as $$ select 'cashier' $$;
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b186_name 'D2 half state: payment_record put back alone'
\set b186_expected '55000 0186: commercial.default_where_paid or a body as 0186 leaves it is there, but not all of 0186 (the functions (commercial.payment_record(uuid,jsonb,bigint,text,text))); not in the reviewed state; nothing applied'
:tamper
:run_as_owner
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP off
\set QUIET off
do $t$ begin execute replace(pg_get_functiondef('commercial.payment_record(uuid,jsonb,bigint,text,text)'::regprocedure), 'coalesce(settings.where_paid, commercial.default_where_paid(actor.facility_id))', 'coalesce(settings.where_paid, ''cashier'')'); end $t$;
:run0186
\set ON_ERROR_STOP on
\set QUIET off
:refused
reset role;
-- A payment settings row written while the file runs, which it must never do (a settings row switches 0162's hooks
-- on): an event trigger stands in for such a write and updates the saved pharmacy's row (C3) once the new function is
-- made. Every precondition holds and steps 2 and 3 run; step 4's post-check refuses, nothing applied. An event trigger
-- needs a superuser, as the rehearsal's session is (it runs this folder as its cluster's superuser on each copy);
-- elsewhere the case says it did not run.
\set b186_name 'D2 a payment settings row written while it runs'
\set b186_expected '55000 0186: a payment settings row was written; it must write none'
select rolsuper as b186_session_super from pg_roles where rolname = session_user \gset
\if :b186_session_super
:tamper
create function public.b186_settings_written() returns event_trigger language plpgsql security definer
  set search_path = pg_catalog, pg_temp as $f$
begin
  if exists (select 1 from pg_event_trigger_ddl_commands() command
              where command.objid = to_regprocedure('commercial.default_where_paid(uuid)')) then
    update commercial.payment_settings set receipt_footer = receipt_footer
     where facility_id = 'b1860002-0000-4000-8000-000000000014';
  end if;
end
$f$;
create event trigger b186_settings_written on ddl_command_end when tag in ('CREATE FUNCTION')
  execute function public.b186_settings_written();
:run_as_owner
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
:refused
reset role;
\else
\echo '0186 suite: this session is not a superuser, so the event trigger of "D2 a payment settings row written while it runs" is not made'
select pg_temp.note(:'b186_d', :'b186_name', 'not run: no superuser', 'not run: no superuser') as b186_d \gset
\endif

-- D3. With every precondition met it applies, writes no settings row, and answers counter again.
select count(*) as b186_rows_before from commercial.payment_settings \gset
savepoint apply;
set local role :"b186_owner";
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
\if :ERROR
rollback to savepoint apply;
\endif
reset role;
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' || ' | ' || pg_temp.made() as b186_applied,
       (select count(*) from commercial.payment_settings) - :b186_rows_before as b186_rows_written \gset
select pg_temp.note(:'b186_d', 'D3 0186 as written applies on 0158''s and 0160''s bodies', '00000 applied | ' || :'b186_after',
  :'b186_applied') as b186_d \gset
select pg_temp.note(:'b186_d', 'D3 it writes no payment settings row', '0', :'b186_rows_written') as b186_d \gset
select pg_temp.ehr('reapplied:pharmacy', 12, 'select commercial.settings_get()');
select pg_temp.note(:'b186_d', 'D3 the pharmacy answers counter again and its pharmacist is paid',
  'counter ok', coalesce(pg_temp.v('reapplied:pharmacy')->>'wherePaid', 'error') || ' '
    || pg_temp.counter_payment('pharmacy', 'd-reapplied')) as b186_d \gset
-- D4. A second run, and a run after a change to what it made.
savepoint second;
set local role :"b186_owner";
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint second;
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' as b186_second \gset
savepoint changed;
select pg_temp.outcome('grant execute on function commercial.default_where_paid(uuid) to hid_ehr_runtime') as granted \gset
set local role :"b186_owner";
\set ON_ERROR_STOP off
:run0186
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint changed;
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' as b186_changed \gset
rollback to savepoint file_runs;
insert into pg_temp.b186_outcomes (name, expected, actual)
select noted->>0, noted->>1, noted->>2 from jsonb_array_elements(:'b186_d'::jsonb) with ordinality listed(noted, n) order by n;
select pg_temp.check_case('D4 a second run answers already applied', '55000 0186: already applied', :'b186_second');
select pg_temp.check_case('D4 a run after the new function is granted to a runtime: not in the reviewed state',
  '55000 0186: commercial.default_where_paid or a body as 0186 leaves it is there, but not all of 0186 (the grants '
  || '(commercial.default_where_paid(uuid))); not in the reviewed state; nothing applied', :'b186_changed');
select pg_temp.check_case('D the state after the rolled-back runs is the migrated one', :'b186_after', pg_temp.made());

-- The report.
do $report$
declare
  failed text;
  total integer;
begin
  select count(*) into total from pg_temp.b186_outcomes;
  select string_agg(format(E'  %s\n    expected [%s]\n    got      [%s]', name, expected, actual), E'\n' order by seq)
    into failed from pg_temp.b186_outcomes where expected is distinct from actual;
  if failed is not null then
    raise exception E'0186 billing counter default suite: % of % cases failed:\n%',
      (select count(*) from pg_temp.b186_outcomes where expected is distinct from actual), total, failed;
  end if;
  raise notice '0186 billing counter default suite: all % cases passed', total;
end
$report$;

rollback;

-- Rolled back, the fixtures and commands still leave dead rows: about 50 in auth.accounts, auth.account_roles,
-- identity.staff and identity.staff_facility_memberships (and more in audit.events and the commercial tables), past
-- autovacuum's threshold on a small table. Autovacuum would then take SHARE UPDATE EXCLUSIVE on them while a later
-- suite runs a migration file as written, whose NOWAIT lock step refuses at once when its transaction already holds
-- strong locks (0147's suite, narrow-roles-0136-counted, after this one in a run of every suite on one database). So
-- they are vacuumed here, in this session (a role that may not vacuum a table gets a warning and goes on).
vacuum auth.accounts, auth.account_roles, identity.staff, identity.staff_facility_memberships, identity.organizations,
  identity.facilities, identity.organization_applications, identity.organization_products, identity.sealed_qa_members,
  identity.purpose_of_use_codes, identity.patients, identity.patient_identifiers, identity.patient_assurance_states,
  identity.consent_grants, identity.patient_consent_shares, platform.control_settings, audit.events,
  commercial.payment_settings, commercial.catalogue_items, commercial.catalogue_item_prices, commercial.catalogue_events,
  commercial.commands, commercial.number_counters, commercial.till_days, commercial.bills, commercial.bill_lines,
  commercial.bill_events, commercial.payments;

\if :b186_dblink_create
\if :b186_dblink_available
drop extension dblink;
\endif
\endif
