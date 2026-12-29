\set ON_ERROR_STOP on
-- 0184 (billing 2c, the referred-test functions; owner answers 1, 2 and 6 of 4 December 2026): the performing lab bills
-- a test another facility referred to it, per test; a referred test marked other than routine is deferred and never
-- waits for payment; a lab work item may be a manual bill's basis; and a referred patient's bill shows the name and
-- Health ID only while the referral is open. Rollback-only, apart from the dblink extension below (created before the
-- transaction where the server has it and it is not there, and dropped at the end). Fictional data only: uuid prefix
-- b189, .invalid addresses, Health IDs HID-RF..., fictional lab codes LAB-RF*. On a migrated database 0184 has run
-- already; where a case needs it, the file is run here as written (psql \ir, as the runner runs it inside its
-- transaction, as the owner of schema commercial) and stops at its first error (see run0184).
--   A. Busy refusals, first, while this transaction holds no strong lock (dblink): another session holds ACCESS
--      EXCLUSIVE on a table a replaced body opens, and 0184 tries for about 5 seconds, then refuses 55P03 "0184: ...
--      stayed busy for 5 seconds; nothing applied; ..."; while this transaction holds an earlier file's strong lock, it
--      refuses at once ("... so it does not wait; ..."); both are the runner's busy refusal. Another session writing
--      the ten tables (ROW EXCLUSIVE) does not stop it: it answers "0184: already applied".
--   B. As migrated: the two new functions (body md5, language, volatility, no SECURITY DEFINER, search_path, the
--      commercial owner's, signatures) executable by no runtime; the seven replaced bodies at their new md5s with
--      their owner, settings and grants kept.
--   C. What it does, at a fictional laboratory L that uses billing, a hospital R that refers tests to it and another
--      laboratory X with no payment settings, through the hook (a lab work item inserted as route acceptance inserts
--      it, with 0086's validator off for the transaction) and as the EHR runtime with the app.* settings ehr-api sets:
--      a routine referred test is billed on a bill of its own (per test), the patient's to pay, and its badge shows
--      to the Lab runtime; two tests of one request group are two bills; stat, urgent and asap ones are deferred
--      (emergency, by the system), a routine one is not, nor an own stat one; an unpriced one is counted and not
--      billed; X, with no settings, bills nothing; a referred test of a patient with a visit open here joins the
--      visit's bill, and a stat one there does not defer the visit's bill; the referring facility and an HMO can be
--      named payer (0183's command); pay-before never holds a stat, urgent or asap referred test (deferred or not,
--      whoever pays); for a routine one it reads who pays (Ola's call 2): held when the patient pays, not held when
--      the facility that referred it pays (named from its route), while an own test and another facility's referral
--      on a visit's bill that facility pays are held; held when an HMO pays until that HMO's cover stands on the
--      test's own line (pending claim; claimed and accepted, simulated as claims will add them), never on another
--      HMO's cover, a cancelled one, a rejected one or a cover of another line of the bill (a visit's other tests, a
--      medicine, a cover left over the bill); a role without billing.bill.defer cannot lift it by naming an HMO with
--      any reference; a medicine (Ola's call 4) by the same line rule: held until the payer HMO's cover stands on its
--      own live line, never on a cover of the test's line or another medicine's, another HMO's cover, a cancelled one
--      or one left over its reversed line, and held when the patient or the referring facility pays (a referral is for
--      a test); the basis with the referring facility as payer goes ahead; billing writes no order notice (0168); the
--      referral-open rule in every read
--      (the read, the list and its search, a command's answer, the receipt, outstanding and HMO receivables, the HMO
--      reference and a cover's approval code, which receivables keep for the claim) once the referral closes, also
--      for a bill whose referred line was cancelled, while a visit's bill keeps the name; and POST /commercial/bills
--      with a lab work item as its basis (own, referred while open, stat, closed, another facility's, malformed, a
--      quantity other than 1, already billed, billed again after its line was cancelled), which puts the test where
--      the hook would: the patient's visit bill here, open or finished today (merged when it was there, so a triage
--      deferral covers the test and the visit's payer stays), else a bill of its own.
--   D. The file as written: back to the state before 0184 with the header's undo, word for word
--      (dry-run-attempts.test.mjs compares them), which gives back the seven bodies as 0159, 0162 and 0183 made them
--      and drops the two functions (a referred test is then not billed, as before); the preconditions refuse, nothing
--      applied (a body replaced or relied on changed, a replaced function's grant, the own work list's row security,
--      0162's lab trigger, 0183 missing, the applier, two half states); a row written, or another commercial function
--      changed, while it runs (event triggers stand in for them) is refused by its post-checks; with every
--      precondition met it applies and nothing else in schema commercial changed; a second run answers "0184: already
--      applied", and a run after a change to what it made answers "not in the reviewed state".
-- After an ownership transfer (the rehearsal's non-superuser definer check), the Billing tables' facility_owner_rows
-- policies name the old owner; inside this transaction only, each such policy is re-pointed to its table's current
-- owner first (as the 0181 and 0183 suites do), so the definer functions read and write as on any build the runner
-- made. Each case records its outcome; the suite fails at the end listing every case whose outcome differs.

select exists (select 1 from pg_available_extensions where name = 'dblink') as b189_dblink_available,
       not exists (select 1 from pg_extension where extname = 'dblink') as b189_dblink_create \gset
\if :b189_dblink_available
\if :b189_dblink_create
create extension dblink with schema public;
\endif
\endif

-- Runs 0184 as written, as the runner runs it inside its transaction, and keeps what it answered (SQLSTATE and
-- message, or 'applied'). psql reads ON_ERROR_STOP for a line before the line runs: the line before each run turns it
-- off (this suite goes on), and this macro turns it on for 0184's own lines (0184 stops at its first error, as the
-- runner's one transaction does). Each run is followed by "\set ON_ERROR_STOP on" and "\set QUIET off".
\set run0184 '\\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\set ON_ERROR_STOP on \\ir ../migrations/0184_billing_referred_tests.sql'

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
  select case when sqlstate = '55P03' and message ~ '^0184: '
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              else sqlstate || ' ' || message end;
$f$;
-- What 0184 makes or replaces: the two new functions and the seven bodies, by md5 (or none).
create function pg_temp.made() returns text language sql stable as $f$
  select string_agg(made.label || ' ' || coalesce((select md5(proc.prosrc) from pg_proc proc
                                                    where proc.oid = to_regprocedure(made.signature)), 'none'),
                    ' | ' order by made.n)
    from (values (1, 'referral', 'commercial.bill_referral(uuid)'),
                 (2, 'basis', 'commercial.work_item_bill_new(uuid,text,jsonb,jsonb,uuid,text,text)'),
                 (3, 'json', 'commercial.bill_json(uuid)'), (4, 'create', 'commercial.bill_create(jsonb,text,text)'),
                 (5, 'list', 'commercial.bill_list(text,text,text,date,integer)'),
                 (6, 'outstanding', 'commercial.outstanding(integer,integer)'),
                 (7, 'receivables', 'commercial.hmo_receivables(uuid,integer)'),
                 (8, 'hook', 'commercial.hook_lab_work_item()'),
                 (9, 'gate', 'commercial.pay_before_refusal(uuid,text,uuid)')) made(n, label, signature);
$f$;
select 'referral none | basis none | json 6928d6d97b4ab265adc493077226ec53 | create 3182ca30ad2b806073d02d360222f3c6 | '
         || 'list b552b51876dad0b20a039e711aed66e7 | outstanding ef8cc7adf8f88bcecef4f4119885896f | '
         || 'receivables c9f81bf8b21dd0ac3e4ab3d5f0732ae3 | hook 903edbb2d3a10fc4a91610cec007349a | '
         || 'gate 221e77c9fa06bab796189469f4e38c99' as b189_before,
       'referral 8f63b5f82ef8e2e056f95a9057256645 | basis 5db2a6d1e4633aa550fdf7a1d24e4b7a | '
         || 'json a14e17164d3ff180391d7acc49d6b406 | create 88e9aff1791047436481d5e14e30f149 | '
         || 'list 4728f72f486ccf24e4816991dfdf181e | outstanding 94ffb610638b58665876edc738264003 | '
         || 'receivables 248fd35993391c41787cba6e6aaafb66 | hook 1ef7fc74a525b9283f670bda5496f42e | '
         || 'gate d8aeaf1c5dab40f4d55f734bb2773865' as b189_after \gset
select pg_get_userbyid(namespace.nspowner) as b189_owner,
       (select role_row.rolsuper from pg_roles role_row where role_row.oid = namespace.nspowner) as b189_owner_super,
       pg_get_userbyid(namespace.nspowner) = session_user as b189_owner_is_session
  from pg_namespace namespace where namespace.nspname = 'commercial' \gset

-- A. Busy refusals, before this transaction takes any strong lock. After a refused run the transaction is rolled back
-- to the savepoint before anything else runs, as the runner rolls back.
\if :b189_dblink_available
select public.dblink_connect('b189_holder',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
-- A1. Another session holds ACCESS EXCLUSIVE on the payment settings (DDL in flight): 0184 tries for about 5 seconds.
select public.dblink_exec('b189_holder', 'begin') as began \gset
select public.dblink_exec('b189_holder', 'lock table commercial.payment_settings in access exclusive mode') as holding \gset
savepoint busy_five;
select clock_timestamp() as b189_t0 \gset
set local role :"b189_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint busy_five;
select pg_temp.busy_refusal(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as b189_busy_five,
       extract(epoch from clock_timestamp() - :'b189_t0'::timestamptz) between 4.5 and 8 as b189_busy_five_timed,
       round(extract(epoch from clock_timestamp() - :'b189_t0'::timestamptz)::numeric, 2) as b189_busy_five_seconds,
       pg_temp.made() as b189_made_busy_five \gset
select public.dblink_exec('b189_holder', 'rollback') as ended \gset
-- A2. This transaction holds an earlier file's strong lock (as the runner's dry run of several files does), and the
-- other session holds ACCESS EXCLUSIVE on the order routes: 0184 refuses at once.
select public.dblink_exec('b189_holder', 'begin') as began \gset
select public.dblink_exec('b189_holder', 'lock table ehr.order_routes in access exclusive mode') as holding \gset
savepoint busy_once;
lock table identity.organizations in share mode;
select clock_timestamp() as b189_t0 \gset
set local role :"b189_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint busy_once;
select pg_temp.busy_refusal(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as b189_busy_once,
       extract(epoch from clock_timestamp() - :'b189_t0'::timestamptz) < 1 as b189_busy_once_timed,
       round(extract(epoch from clock_timestamp() - :'b189_t0'::timestamptz)::numeric * 1000) as b189_busy_once_ms,
       pg_temp.made() as b189_made_busy_once \gset
select public.dblink_exec('b189_holder', 'rollback') as ended \gset
-- A3. The other session writes the ten tables 0184 only reads (ROW EXCLUSIVE, every write): 0184 takes its ACCESS
-- SHARE and goes on to its preconditions.
select public.dblink_exec('b189_holder', 'begin') as began \gset
select public.dblink_exec('b189_holder', 'lock table commercial.bills, commercial.bill_lines, commercial.payments, '
  || 'commercial.hmo_covers, commercial.facility_hmos, commercial.payment_settings, identity.patients, '
  || 'identity.facilities, ehr.visit_queue, ehr.order_routes in row exclusive mode') as holding \gset
savepoint busy_writers;
set local role :"b189_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint busy_writers;
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' as b189_busy_writers \gset
select public.dblink_exec('b189_holder', 'rollback') as ended \gset
select public.dblink_disconnect('b189_holder') as disconnected \gset
\echo '0184 suite: the busy refusals took' :b189_busy_five_seconds 's and' :b189_busy_once_ms 'ms'
\else
\echo '0184 suite: dblink is not available on this server, so A1-A3 (the busy refusals) are skipped'
\endif

-- The outcomes, kept from here (creating a temporary table takes ACCESS EXCLUSIVE on it, which 0184's lock step
-- would read as an earlier file's strong lock, so section A records into psql variables first).
create temporary table b189_outcomes (seq serial, name text primary key, expected text not null, actual text)
  on commit drop;
create function pg_temp.check_case(case_name text, expected text, actual text) returns void language sql as $f$
  insert into pg_temp.b189_outcomes (name, expected, actual) values (case_name, expected, coalesce(actual, '(null)'))
$f$;
\if :b189_dblink_available
select pg_temp.check_case('A1 another session holds a table a replaced body opens: the 5-second busy refusal',
  'busy refusal: stayed busy for 5 seconds | t', :'b189_busy_five' || ' | ' || :'b189_busy_five_timed');
select pg_temp.check_case('A1 nothing applied', :'b189_after', :'b189_made_busy_five');
select pg_temp.check_case('A2 holding an earlier file''s strong lock, the order routes locked: refused at once',
  'busy refusal: so it does not wait | t', :'b189_busy_once' || ' | ' || :'b189_busy_once_timed');
select pg_temp.check_case('A2 nothing applied', :'b189_after', :'b189_made_busy_once');
select pg_temp.check_case('A3 another session writing the ten tables it only reads does not stop it',
  '55000 0184: already applied', :'b189_busy_writers');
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
select pg_temp.check_case('B1 the two new functions as made: body, language, STABLE or VOLATILE, not SECURITY DEFINER, '
  || 'search_path, the commercial owner''s, signature (the basis answers the bill and whether it joined a visit''s)',
  'commercial.bill_referral(uuid) 8f63b5f82ef8e2e056f95a9057256645 sql s f {"search_path=pg_catalog, pg_temp"} t jsonb {requested_bill} all in; '
  || 'commercial.work_item_bill_new(uuid,text,jsonb,jsonb,uuid,text,text) 5db2a6d1e4633aa550fdf7a1d24e4b7a plpgsql v f {"search_path=pg_catalog, pg_temp"} t record {requested_facility,source_value,patient_input,first_line,member_value,key_value,sha_value,bill_id,merged} {i,i,i,i,i,i,i,o,o}',
  (select string_agg(format('%s %s %s %s %s %s %s %s %s %s', replace(proc.oid::regprocedure::text, ' ', ''),
            md5(proc.prosrc), language_row.lanname, proc.provolatile, proc.prosecdef, proc.proconfig,
            proc.proowner = (select nspowner from pg_namespace where nspname = 'commercial'), proc.prorettype::regtype,
            proc.proargnames, coalesce(proc.proargmodes::text, 'all in')), '; ' order by proc.oid::regprocedure::text)
     from pg_proc proc join pg_language language_row on language_row.oid = proc.prolang
    where proc.oid in (to_regprocedure('commercial.bill_referral(uuid)'),
                       to_regprocedure('commercial.work_item_bill_new(uuid,text,jsonb,jsonb,uuid,text,text)'))));
-- The roles a function is granted to directly (EXECUTE), but its owner.
create function pg_temp.grantees(signature text) returns text language sql stable as $f$
  select coalesce((select string_agg(case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end
                                     || case when acl.is_grantable then '*' else '' end, ',' order by 1)
                     from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                    where proc.oid = to_regprocedure(signature) and acl.grantee <> proc.proowner), 'none');
$f$;
select pg_temp.check_case('B2 the grants: the two new functions to no one; the seven replaced as before (the four bill '
  || 'routes to the EHR and schema test runtimes, bill_json, the hook and the gate to no one)',
  'referral none | basis none | json none | create hid_ehr_runtime,hid_schema_test_runtime | '
  || 'list hid_ehr_runtime,hid_schema_test_runtime | outstanding hid_ehr_runtime,hid_schema_test_runtime | '
  || 'receivables hid_ehr_runtime,hid_schema_test_runtime | hook none | gate none | no runtime may run the new two',
  'referral ' || pg_temp.grantees('commercial.bill_referral(uuid)')
  || ' | basis ' || pg_temp.grantees('commercial.work_item_bill_new(uuid,text,jsonb,jsonb,uuid,text,text)')
  || ' | json ' || pg_temp.grantees('commercial.bill_json(uuid)')
  || ' | create ' || pg_temp.grantees('commercial.bill_create(jsonb,text,text)')
  || ' | list ' || pg_temp.grantees('commercial.bill_list(text,text,text,date,integer)')
  || ' | outstanding ' || pg_temp.grantees('commercial.outstanding(integer,integer)')
  || ' | receivables ' || pg_temp.grantees('commercial.hmo_receivables(uuid,integer)')
  || ' | hook ' || pg_temp.grantees('commercial.hook_lab_work_item()')
  || ' | gate ' || pg_temp.grantees('commercial.pay_before_refusal(uuid,text,uuid)')
  || ' | ' || case when exists (select 1 from pg_roles role_row
                                 where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                                   and not pg_has_role(role_row.oid, (select nspowner from pg_namespace
                                                                       where nspname = 'commercial'), 'MEMBER')
                                   and (has_function_privilege(role_row.oid, 'commercial.bill_referral(uuid)', 'EXECUTE')
                                     or has_function_privilege(role_row.oid,
                                          'commercial.work_item_bill_new(uuid,text,jsonb,jsonb,uuid,text,text)', 'EXECUTE')))
                   then 'a runtime may run one' else 'no runtime may run the new two' end);
select pg_temp.check_case('B3 the seven replaced bodies at their new md5s, owner, language, volatility, SECURITY DEFINER '
  || 'and search_path kept', :'b189_after' || ' | 7',
  pg_temp.made() || ' | ' || (select count(*) from pg_proc proc
    join (values ('commercial.bill_json(uuid)', 'sql', 's', false),
                 ('commercial.bill_create(jsonb,text,text)', 'plpgsql', 'v', true),
                 ('commercial.bill_list(text,text,text,date,integer)', 'plpgsql', 'v', true),
                 ('commercial.outstanding(integer,integer)', 'plpgsql', 'v', true),
                 ('commercial.hmo_receivables(uuid,integer)', 'plpgsql', 'v', true),
                 ('commercial.hook_lab_work_item()', 'plpgsql', 'v', true),
                 ('commercial.pay_before_refusal(uuid,text,uuid)', 'plpgsql', 'v', false))
         made(signature, language_name, volatility, definer) on proc.oid = to_regprocedure(made.signature)
   where proc.proowner = (select nspowner from pg_namespace where nspname = 'commercial')
     and proc.provolatile = made.volatility and proc.prosecdef = made.definer
     and proc.prolang = (select oid from pg_language where lanname = made.language_name)
     and proc.proconfig = array['search_path=pg_catalog, pg_temp'])::text);

-- C. Fictional facilities: a laboratory (L, the billing facility), a hospital that refers tests to it (R) and another
-- laboratory (X, no payment settings). Written as the owner, with triggers off for the fixtures (as the 0181 and 0183
-- suites write their own); the lab work items are written with triggers on (the hook among them), and only 0086's
-- validator off for this transaction (as the patient-billing suite does).
set local session_replication_role = replica;
insert into identity.purpose_of_use_codes (code, display, source_system) values
  ('direct-care', 'Direct patient care', 'billing-referred-suite'),
  ('healthcare-operations', 'Healthcare operations', 'billing-referred-suite')
  on conflict (code) do update set active = true;
create temporary table b189_place (key text primary key, n integer not null unique, name text not null,
  organization_id uuid, facility_id uuid) on commit drop;
insert into b189_place (key, n, name) values ('lab', 1, 'Referred Lab'), ('referrer', 2, 'Referring Hospital'),
  ('other', 3, 'Referred Other Lab');
update b189_place set organization_id = ('b1890001-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
                      facility_id = ('b1890002-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid;
insert into identity.organizations (id, name, slug, source_system)
select organization_id, name, 'billing-referred-' || key, 'hid' from b189_place;
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
select facility_id, organization_id, name, 'REFERRED-' || upper(key), 'Africa/Lagos', true, 'verified' from b189_place;
-- Staff: at L an administrator, the front desk, a cashier and a lab scientist; at R a doctor; at X an administrator
-- and a lab scientist.
create temporary table b189_member (n integer primary key, place text not null, role_code text not null,
  name text not null) on commit drop;
insert into b189_member values
  (11, 'lab', 'admin', 'Referred Lab Admin'), (12, 'lab', 'receptionist', 'Referred Lab Desk'),
  (13, 'lab', 'cashier', 'Referred Lab Cashier'), (14, 'lab', 'lab', 'Referred Lab Scientist'),
  (21, 'referrer', 'doctor', 'Referring Doctor'), (31, 'other', 'admin', 'Referred Other Admin'),
  (34, 'other', 'lab', 'Referred Other Scientist');
insert into auth.accounts (id, subject, email, display_name, status)
select ('b1890003-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'synthetic:billing-referred-' || n,
       'billing-referred-' || n || '@example.invalid', name, 'active'
  from b189_member;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select ('b1890004-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       ('b1890003-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, name, 'billing-referred-' || n || '@example.invalid',
       'verified', role_code
  from b189_member;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active)
select ('b1890005-0000-4000-8000-' || lpad(member.n::text, 12, '0'))::uuid,
       ('b1890004-0000-4000-8000-' || lpad(member.n::text, 12, '0'))::uuid,
       ('b1890003-0000-4000-8000-' || lpad(member.n::text, 12, '0'))::uuid, place.organization_id, place.facility_id,
       member.role_code, member.role_code, true, true
  from b189_member member join b189_place place on place.key = member.place;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select gen_random_uuid(), ('b1890003-0000-4000-8000-' || lpad(member.n::text, 12, '0'))::uuid, member.role_code,
       'facility', ('b1890005-0000-4000-8000-' || lpad(member.n::text, 12, '0'))::uuid, place.facility_id,
       'Synthetic billing referred-tests suite role'
  from b189_member member join b189_place place on place.key = member.place;
-- Patients: P1 and P4 referred to L; P2 L's own (and X's); P3 and P5 referred, each with a visit open at L; P6 an
-- emergency at L (triage level 1, so the visit's bill is deferred by triage); P7 with a visit at L finished today and no
-- bill yet.
insert into identity.patients (id, hid_code, first_name, last_name, full_name, gender, dob, status, source_system)
values ('b1890006-0000-4000-8000-000000000001', 'HID-RFAA22', 'Amaka', 'Refone', 'Amaka Refone', 'female',
        date '1990-01-02', 'active', 'hid'),
       ('b1890006-0000-4000-8000-000000000002', 'HID-RFBB33', 'Bayo', 'Owntwo', 'Bayo Owntwo', 'male',
        date '1985-05-06', 'active', 'hid'),
       ('b1890006-0000-4000-8000-000000000003', 'HID-RFCC44', 'Chidi', 'Visitthree', 'Chidi Visitthree', 'male',
        date '1978-07-08', 'active', 'hid'),
       ('b1890006-0000-4000-8000-000000000004', 'HID-RFDD55', 'Dupe', 'Reffour', 'Dupe Reffour', 'female',
        date '2001-09-10', 'active', 'hid'),
       ('b1890006-0000-4000-8000-000000000005', 'HID-RFEE66', 'Ebere', 'Visitfive', 'Ebere Visitfive', 'male',
        date '1993-11-12', 'active', 'hid'),
       ('b1890006-0000-4000-8000-000000000006', 'HID-RFFF77', 'Funmi', 'Triagesix', 'Funmi Triagesix', 'female',
        date '1969-03-04', 'active', 'hid'),
       ('b1890006-0000-4000-8000-000000000007', 'HID-RFGG88', 'Gbenga', 'Closedseven', 'Gbenga Closedseven', 'male',
        date '1980-02-03', 'active', 'hid');
insert into ehr.visit_queue (id, facility_id, patient_id, queue_day, stage, triage_level, check_in_basis,
  checked_in_by_account_id, checked_in_by_membership_id, checked_in_at, stage_changed_at, updated_by_membership_id)
values ('b1890007-0000-4000-8000-000000000003', 'b1890002-0000-4000-8000-000000000001',
        'b1890006-0000-4000-8000-000000000003', commercial.lagos_day(clock_timestamp()), 'waiting', null, 'search',
        'b1890003-0000-4000-8000-000000000012', 'b1890005-0000-4000-8000-000000000012', clock_timestamp(),
        clock_timestamp(), 'b1890005-0000-4000-8000-000000000012'),
       ('b1890007-0000-4000-8000-000000000005', 'b1890002-0000-4000-8000-000000000001',
        'b1890006-0000-4000-8000-000000000005', commercial.lagos_day(clock_timestamp()), 'waiting', null, 'search',
        'b1890003-0000-4000-8000-000000000012', 'b1890005-0000-4000-8000-000000000012', clock_timestamp(),
        clock_timestamp(), 'b1890005-0000-4000-8000-000000000012'),
       ('b1890007-0000-4000-8000-000000000006', 'b1890002-0000-4000-8000-000000000001',
        'b1890006-0000-4000-8000-000000000006', commercial.lagos_day(clock_timestamp()), 'waiting', 1, 'search',
        'b1890003-0000-4000-8000-000000000012', 'b1890005-0000-4000-8000-000000000012', clock_timestamp(),
        clock_timestamp(), 'b1890005-0000-4000-8000-000000000012');
insert into ehr.visit_queue (id, facility_id, patient_id, queue_day, stage, triage_level, check_in_basis,
  checked_in_by_account_id, checked_in_by_membership_id, checked_in_at, stage_changed_at, updated_by_membership_id,
  closed_at)
values ('b1890007-0000-4000-8000-000000000007', 'b1890002-0000-4000-8000-000000000001',
        'b1890006-0000-4000-8000-000000000007', commercial.lagos_day(clock_timestamp()), 'finished', null, 'search',
        'b1890003-0000-4000-8000-000000000012', 'b1890005-0000-4000-8000-000000000012', clock_timestamp(),
        clock_timestamp(), 'b1890005-0000-4000-8000-000000000012', clock_timestamp());
-- A lab test list (ORD-7's 0149, one active version; fictional codes): two tests L prices, one it does not.
insert into ehr.catalog_versions (id, kind, version, file_sha256, approval_reference, approvals_sha256, approved_at,
  loaded_at, active, sealed, attribution)
values ('b189000c-0000-4000-8000-000000000001', 'lab_test', 'billing-referred-suite-1', repeat('c', 64),
        'billing-referred-suite', repeat('c', 64), clock_timestamp(), clock_timestamp(), true, true, array['fictional']);
insert into ehr.catalog_lab_tests (version_id, list_id, code_system, code, display, other_names, category, source,
  withdrawn)
values ('b189000c-0000-4000-8000-000000000001', 'LAB-8901', 'HID-LAB', 'LAB-RFA', 'Referred haemoglobin', '',
        'haematology', 'fictional', false),
       ('b189000c-0000-4000-8000-000000000001', 'LAB-8902', 'HID-LAB', 'LAB-RFB', 'Referred malaria smear', '',
        'parasitology', 'fictional', false),
       ('b189000c-0000-4000-8000-000000000001', 'LAB-8903', 'HID-LAB', 'LAB-RFC', 'Referred unpriced panel', '',
        'chemistry', 'fictional', false);
set local session_replication_role = origin;
-- 0086's validator of lab work items is off for this transaction only (rolled back at the end): the work items below
-- are written as route acceptance writes them, without the EHR rows it reads.
alter table lab.work_items disable trigger lab_work_item_validate;

create temporary table b189_saved (label text primary key, value jsonb) on commit drop;
-- A member's session, as ehr-api and lab-api set it.
create function pg_temp.as_member(n integer, purpose text default 'healthcare-operations') returns void language sql as $f$
  select set_config('app.actor_subject', 'synthetic:billing-referred-' || n, true),
    set_config('app.membership_id', ('b1890005-0000-4000-8000-' || lpad(n::text, 12, '0')), true),
    set_config('app.facility_id', (select place.facility_id::text from pg_temp.b189_member member
                                     join pg_temp.b189_place place on place.key = member.place
                                    where member.n = as_member.n), true),
    set_config('app.correlation_id', 'billing-referred-suite-' || n || '-' || (random() * 1e9)::bigint, true),
    set_config('app.purpose_of_use', purpose, true);
$f$;
-- Runs one command as member n under the EHR runtime. Success keeps the answer under label and answers 'ok'; a
-- refusal answers its SQLSTATE and code, and its JSON detail where it has one (VALIDATION_FAILED's field).
create function pg_temp.ehr(saved_as text, n integer, statement text) returns text language plpgsql as $f$
declare
  answer jsonb;
  detail_text text;
begin
  perform pg_temp.as_member(n);
  set local role hid_ehr_runtime;
  execute statement into answer;
  reset role;
  insert into pg_temp.b189_saved as saved (label, value) values (saved_as, answer)
    on conflict on constraint b189_saved_pkey do update set value = excluded.value;
  return 'ok';
exception when others then
  get stacked diagnostics detail_text = pg_exception_detail;
  return sqlstate || ' ' || sqlerrm || coalesce(' ' || nullif(detail_text, ''), '');
end
$f$;
-- A saved answer (VOLATILE: each call sees what the calls before it in the same statement wrote).
create function pg_temp.v(wanted text) returns jsonb language sql volatile as $f$
  select saved.value from pg_temp.b189_saved saved where saved.label = wanted
$f$;
create function pg_temp.k(label text) returns text language sql immutable as $f$ select 'k' || md5(label) $f$;
create function pg_temp.h(label text) returns text language sql immutable as $f$
  select md5(label) || md5(label || '/')
$f$;
create function pg_temp.work_id(n integer) returns uuid language sql immutable as $f$
  select ('b189000b-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$f$;
create function pg_temp.route_id(n integer) returns uuid language sql immutable as $f$
  select ('b189000a-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$f$;
-- A lab work item n for patient p at the receiving place, ordered at the ordering place (another facility's order
-- comes by an accepted route, as 0086's acceptance makes it: the route first, then the work item, in the receiving
-- lab scientist's session), with the encounter and lab request it names. The hook acts on the insert.
create function pg_temp.work(n integer, p integer, ordering text, receiving text, code text, test_name text,
  priority text, group_id uuid default null) returns text language plpgsql as $f$
declare
  ordering_place record;
  receiving_place record;
  scientist integer := case receiving when 'lab' then 14 else 34 end;
  orderer integer := case ordering when 'referrer' then 21 when 'lab' then 11 else 31 end;
  patient uuid := ('b1890006-0000-4000-8000-' || lpad(p::text, 12, '0'))::uuid;
  routed boolean := ordering <> receiving;
begin
  select * into ordering_place from pg_temp.b189_place where key = ordering;
  select * into receiving_place from pg_temp.b189_place where key = receiving;
  perform set_config('session_replication_role', 'replica', true);
  insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type, status,
    started_at)
  values (('b1890008-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, patient, ordering_place.facility_id,
    ('b1890003-0000-4000-8000-' || lpad(orderer::text, 12, '0'))::uuid,
    ('b1890005-0000-4000-8000-' || lpad(orderer::text, 12, '0'))::uuid, 'ambulatory', 'in_progress', clock_timestamp());
  insert into ehr.lab_requests (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
    test_code_system, test_code, test_display, status, priority, request_group_id)
  values (('b1890009-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
    ('b1890008-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, patient, ordering_place.facility_id,
    ('b1890003-0000-4000-8000-' || lpad(orderer::text, 12, '0'))::uuid,
    ('b1890005-0000-4000-8000-' || lpad(orderer::text, 12, '0'))::uuid, 'HID-LAB', code, test_name, 'active', priority,
    group_id);
  if routed then
    insert into ehr.order_routes (id, kind, patient_id, ordering_organization_id, ordering_facility_id,
      source_lab_request_id, source_encounter_id, source_order_version, receiving_organization_id,
      receiving_facility_id, state, sent_by_account_id, sent_by_membership_id, created_at, respond_by,
      patient_agreement, attestation_text_version, attested_by_name, attested_receiving_facility_name,
      orderer_account_id, orderer_membership_id, orderer_name, test_code_system, test_code, test_display, priority,
      requested_at, accepted_at, accepted_by_account_id, accepted_by_membership_id, accept_idempotency_key,
      accept_request_sha256, lab_work_item_id, writes_end_at, access_ends_at, idempotency_key, request_sha256,
      correlation_id)
    values (pg_temp.route_id(n), 'lab_request', patient, ordering_place.organization_id, ordering_place.facility_id,
      ('b1890009-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
      ('b1890008-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 1, receiving_place.organization_id,
      receiving_place.facility_id, 'accepted', ('b1890003-0000-4000-8000-' || lpad(orderer::text, 12, '0'))::uuid,
      ('b1890005-0000-4000-8000-' || lpad(orderer::text, 12, '0'))::uuid, now(), now() + interval '168 hours',
      'clinician_attested', 'billing-referred-suite', 'Referring Doctor', receiving_place.name,
      ('b1890003-0000-4000-8000-' || lpad(orderer::text, 12, '0'))::uuid,
      ('b1890005-0000-4000-8000-' || lpad(orderer::text, 12, '0'))::uuid, 'Referring Doctor', 'HID-LAB', code,
      test_name, priority, now(), now(), ('b1890003-0000-4000-8000-' || lpad(scientist::text, 12, '0'))::uuid,
      ('b1890005-0000-4000-8000-' || lpad(scientist::text, 12, '0'))::uuid,
      'billing-referred-accept-' || lpad(n::text, 6, '0'), repeat('a', 64), pg_temp.work_id(n),
      now() + interval '10 days', now() + interval '20 days', 'billing-referred-route-' || lpad(n::text, 6, '0'),
      repeat('b', 64), 'billing-referred-route-' || n);
  end if;
  perform set_config('session_replication_role', 'origin', true);
  perform pg_temp.as_member(scientist, 'direct-care');
  insert into lab.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_order_id,
    source_ehr_order_version, source_encounter_id, status, priority, test_code_system, test_code, test_name,
    requested_by, requested_at, accepted_by, accepted_by_membership_id, accepted_at, idempotency_key, request_sha256,
    correlation_id, order_route_id)
  values (pg_temp.work_id(n), patient, receiving_place.facility_id, ordering_place.facility_id,
    ('b1890009-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 1,
    ('b1890008-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'accepted', priority, 'HID-LAB', code, test_name,
    ('b1890003-0000-4000-8000-' || lpad(orderer::text, 12, '0'))::uuid, clock_timestamp(),
    ('b1890003-0000-4000-8000-' || lpad(scientist::text, 12, '0'))::uuid,
    ('b1890005-0000-4000-8000-' || lpad(scientist::text, 12, '0'))::uuid, clock_timestamp(),
    'billing-referred-work-' || lpad(n::text, 6, '0'), repeat('c', 64), 'billing-referred-work-' || n,
    case when routed then pg_temp.route_id(n) end);
  return 'ok';
exception when others then
  perform set_config('session_replication_role', 'origin', true);
  return sqlstate || ' ' || sqlerrm;
end
$f$;
-- The bill of a work item's live line (as the owner, at L), or none: source, visit or not, patient, origin, deferral.
create function pg_temp.billed(n integer) returns text language sql volatile as $f$
  select coalesce((select format('%s %s %s line %s', bill.source,
                            case when bill.visit_queue_entry_id is null then 'own-bill' else 'visit-bill' end,
                            right(bill.patient_id::text, 1), line.origin)
                            || coalesce(' deferred ' || bill.deferred_reason || ' by ' || bill.deferred_by || ' ('
                                        || bill.deferred_note || ')', '')
                     from commercial.bill_lines line join commercial.bills bill on bill.id = line.bill_id
                    where line.work_item_kind = 'lab' and line.work_item_id = pg_temp.work_id(n) and not line.cancelled),
                  'not billed')
$f$;
create function pg_temp.bill_of(n integer) returns uuid language sql volatile as $f$
  select line.bill_id from commercial.bill_lines line
   where line.work_item_kind = 'lab' and line.work_item_id = pg_temp.work_id(n) and not line.cancelled
$f$;
-- A bill read by the front desk at L (bill_get), saved under label.
create function pg_temp.read_bill(label text, bill_id uuid) returns text language sql as $f$
  select pg_temp.ehr(label, 12, format('select commercial.bill_get(%L)', bill_id))
$f$;
-- What a bill answer shows of its patient: displayName, the patient card and the referral.
create function pg_temp.shown(answer jsonb) returns text language sql immutable as $f$
  select format('%s | %s | %s', answer->>'displayName', answer->'patient', coalesce(answer->>'referral', 'no referral'))
$f$;
-- The bill badges of work items, as lab-api reads them (the Lab runtime, member n's session).
create function pg_temp.badge(n integer, works integer[]) returns text language plpgsql as $f$
declare
  answer text;
begin
  perform pg_temp.as_member(n, 'direct-care');
  set local role hid_lab_runtime;
  select coalesce(string_agg(format('%s %s %s', right(badge.work_item_id::text, 2), badge.bill->>'status',
                                    coalesce(badge.bill->>'deferred', 'not deferred')), ', '
                             order by badge.work_item_id), 'none')
    into answer
    from commercial.work_item_bills('lab', (select array_agg(pg_temp.work_id(w)) from unnest(works) w)) badge;
  reset role;
  return answer;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;

-- The settings at L (cash, POS, transfer and HMO cover; one HMO), and its price list: two coded lab tests, one
-- uncoded, and a fee.
select pg_temp.check_case('C0 fixtures: L''s settings and price list', 'ok ok ok ok ok',
  pg_temp.ehr('settings', 11, format($s$select commercial.settings_put('{"wherePaid":"cashier","methods":["cash","pos","transfer","hmo"],"payBefore":{"pharmacy":false,"lab":false},"allowDeferredFor":["emergency"],"transferAccount":null,"hmos":[{"name":"Fictional Referral HMO"}],"tills":[],"dayCloseBy":"facility","receiptFooter":null,"checkInChargeItemId":null}', 0, false, false, %L, %L)$s$,
    pg_temp.k('settings'), pg_temp.h('settings')))
  || ' ' || pg_temp.ehr('item:rfa', 11, format($s$select commercial.catalogue_create('{"kind":"lab_test","name":"Referred haemoglobin","nationalCodeSystem":"HID-LAB","nationalCode":"LAB-RFA","prices":{"cashKobo":300000,"hmo":[]}}', %L, %L)$s$,
    pg_temp.k('item:rfa'), pg_temp.h('item:rfa')))
  || ' ' || pg_temp.ehr('item:rfb', 11, format($s$select commercial.catalogue_create('{"kind":"lab_test","name":"Referred malaria smear","nationalCodeSystem":"HID-LAB","nationalCode":"LAB-RFB","prices":{"cashKobo":150000,"hmo":[]}}', %L, %L)$s$,
    pg_temp.k('item:rfb'), pg_temp.h('item:rfb')))
  || ' ' || pg_temp.ehr('item:manual', 11, format($s$select commercial.catalogue_create('{"kind":"lab_test","name":"Manual blood test","prices":{"cashKobo":200000,"hmo":[]}}', %L, %L)$s$,
    pg_temp.k('item:manual'), pg_temp.h('item:manual')))
  || ' ' || pg_temp.ehr('item:fee', 11, format($s$select commercial.catalogue_create('{"kind":"other","name":"Sample collection fee","prices":{"cashKobo":50000,"hmo":[]}}', %L, %L)$s$,
    pg_temp.k('item:fee'), pg_temp.h('item:fee'))));
select (select value->>'id' from jsonb_array_elements(pg_temp.v('settings')->'hmos') value) as b189_hmo,
       pg_temp.v('item:manual')->>'id' as b189_manual, pg_temp.v('item:fee')->>'id' as b189_fee,
       (pg_temp.v('settings')->>'version') as b189_settings_version,
       (select count(*) from ehr.order_notices) as b189_notices_before,
       (select count(*) from commercial.unpriced_code_hits where code = 'LAB-RFC') as b189_unpriced_before \gset

-- C1. A routine test the hospital referred to L: on a bill of its own, the patient's to pay, not deferred; the Lab
-- runtime reads its badge.
-- Each work item is written in a statement of its own, before the statement that reads what the hook did (a scalar
-- subquery of the same statement may run first).
select pg_temp.work(1, 1, 'referrer', 'lab', 'LAB-RFA', 'Referred haemoglobin', 'routine') as b189_w1 \gset
select pg_temp.check_case('C1 a routine referred test: its own lab bill, the patient''s, not deferred',
  'ok | lab own-bill 1 line lab | patient | 1 line',
  :'b189_w1' || ' | ' || pg_temp.billed(1)
  || ' | ' || (select payer_kind from commercial.bills where id = pg_temp.bill_of(1))
  || ' | ' || (select count(*) from commercial.bill_lines where bill_id = pg_temp.bill_of(1)) || ' line');
select pg_temp.check_case('C1 its badge, as lab-api reads it (#403)', '01 unpaid not deferred',
  pg_temp.badge(14, array[1]));
-- C2. Two tests of one request group at R, each sent by its own route (0169: a routed work item carries no group):
-- two bills, one per test.
select pg_temp.work(2, 4, 'referrer', 'lab', 'LAB-RFA', 'Referred haemoglobin', 'routine',
         'b189000d-0000-4000-8000-000000000001') || ' '
       || pg_temp.work(3, 4, 'referrer', 'lab', 'LAB-RFB', 'Referred malaria smear', 'routine',
            'b189000d-0000-4000-8000-000000000001') as b189_w23 \gset
select pg_temp.check_case('C2 a group of two referred tests: two bills, one per test',
  'ok ok | lab own-bill 4 line lab | lab own-bill 4 line lab | 2 bills',
  :'b189_w23'
  || ' | ' || pg_temp.billed(2) || ' | ' || pg_temp.billed(3)
  || ' | ' || (select count(distinct bill_id) from commercial.bill_lines
                where work_item_id in (pg_temp.work_id(2), pg_temp.work_id(3))) || ' bills');
-- C3. Stat, urgent and asap referred tests never wait for payment: each bill is deferred as triage defers.
select pg_temp.check_case('C3 a stat referred test: its bill deferred emergency by the system',
  'ok | lab own-bill 1 line lab deferred emergency by system (Referred test marked stat) | 04 deferred emergency',
  pg_temp.work(4, 1, 'referrer', 'lab', 'LAB-RFB', 'Referred malaria smear', 'stat') || ' | ' || pg_temp.billed(4)
  || ' | ' || pg_temp.badge(14, array[4]));
select pg_temp.check_case('C3 urgent and asap referred tests: deferred too',
  'ok ok | lab own-bill 4 line lab deferred emergency by system (Referred test marked urgent) | '
  || 'lab own-bill 4 line lab deferred emergency by system (Referred test marked asap)',
  pg_temp.work(5, 4, 'referrer', 'lab', 'LAB-RFA', 'Referred haemoglobin', 'urgent') || ' '
  || pg_temp.work(6, 4, 'referrer', 'lab', 'LAB-RFB', 'Referred malaria smear', 'asap')
  || ' | ' || pg_temp.billed(5) || ' | ' || pg_temp.billed(6));
-- L's own stat test, priced, through the hook: its own bill, not deferred (only a referred test's priority defers).
select pg_temp.work(24, 2, 'lab', 'lab', 'LAB-RFA', 'Referred haemoglobin', 'stat') as b189_w24 \gset
select pg_temp.check_case('C3 an own stat test the hook bills: its own bill, not deferred (only a referred one is)',
  'ok | lab own-bill 2 line lab | not deferred',
  :'b189_w24' || ' | ' || pg_temp.billed(24)
  || ' | ' || coalesce((select 'deferred ' || deferred_reason from commercial.bills where id = pg_temp.bill_of(24)),
                       'not deferred'));
-- C4. A referred test L does not price: not billed, and its code counted for "Not on the price list"; at X (no payment
-- settings) a referred test bills nothing.
select pg_temp.work(7, 1, 'referrer', 'lab', 'LAB-RFC', 'Referred unpriced panel', 'routine') as b189_w7 \gset
select pg_temp.check_case('C4 an unpriced referred test: not billed, its code counted',
  format('ok | not billed | %s', :b189_unpriced_before + 1),
  :'b189_w7' || ' | ' || pg_temp.billed(7)
  || ' | ' || (select count(*) from commercial.unpriced_code_hits where code = 'LAB-RFC'));
select pg_temp.work(8, 1, 'referrer', 'other', 'LAB-RFA', 'Referred haemoglobin', 'stat') as b189_w8 \gset
select pg_temp.check_case('C4 a referred test at a laboratory with no payment settings: nothing billed',
  'ok | 0 bills at X',
  :'b189_w8' || ' | '
  || (select count(*) from commercial.bills where facility_id = 'b1890002-0000-4000-8000-000000000003') || ' bills at X');
-- C5. A referred test of a patient with a visit open at L joins the visit's bill, as an own test does.
select pg_temp.work(9, 3, 'referrer', 'lab', 'LAB-RFA', 'Referred haemoglobin', 'routine') as b189_w9 \gset
select pg_temp.check_case('C5 a referred test of a patient with a visit open here: on the visit''s bill',
  'ok | visit visit visit-bill 3 line lab', :'b189_w9' || ' | ' || (select source from commercial.bills where id = pg_temp.bill_of(9)) || ' ' || pg_temp.billed(9));
-- A stat test referred for P5, whose visit's bill already carries the front desk's fee: the test joins the visit's
-- bill, and the visit's bill is not deferred with it (the fee stays due; the gate lets the test go ahead, C7).
select pg_temp.ehr('c5:fee', 12, format('select commercial.bill_create(%L, %L, %L)',
    jsonb_build_object('source', 'visit', 'patient',
      jsonb_build_object('visitQueueEntryId', 'b1890007-0000-4000-8000-000000000005'),
      'lines', jsonb_build_array(jsonb_build_object('catalogueItemId', :'b189_fee', 'quantity', 1))),
    pg_temp.k('c5:fee'), pg_temp.h('c5:fee'))) as b189_c5_fee \gset
select pg_temp.work(18, 5, 'referrer', 'lab', 'LAB-RFA', 'Referred haemoglobin', 'stat') as b189_w18 \gset
select pg_temp.check_case('C5 a stat referred test of a patient with a visit open here: on the visit''s bill, which is '
  || 'not deferred with it (the visit''s fee stays due)',
  'ok ok | visit visit-bill 5 line lab | unpaid not deferred | Sample collection fee,Referred haemoglobin',
  :'b189_c5_fee' || ' ' || :'b189_w18' || ' | ' || pg_temp.billed(18)
  || ' | ' || (select bill.status || ' ' || coalesce('deferred ' || bill.deferred_reason, 'not deferred')
                 from commercial.bills bill where bill.id = pg_temp.bill_of(18))
  || ' | ' || (select string_agg(line.name, ',' order by line.created_at, line.id) from commercial.bill_lines line
                where line.bill_id = pg_temp.bill_of(18)));
-- C6. The payer (0183's command): the referring facility on a referred test's bill, and an HMO on another.
select pg_temp.check_case('C6 the referred test''s bill: paid by the referring facility, named from the route',
  'ok referring_facility Referring Hospital',
  pg_temp.ehr('c6', 12, format('select commercial.bill_payer_set(%L, %L, null, %L, %L)', pg_temp.bill_of(1),
    '{"kind": "referring_facility"}', pg_temp.k('c6'), pg_temp.h('c6')))
  || ' ' || (pg_temp.v('c6')->'payer'->>'kind') || ' ' || (pg_temp.v('c6')->'payer'->'facility'->>'name'));
select pg_temp.check_case('C6 another referred test''s bill: paid by an HMO, with the member''s reference',
  'ok hmo NHIA-REF-77',
  pg_temp.ehr('c6b', 12, format('select commercial.bill_payer_set(%L, %L, null, %L, %L)', pg_temp.bill_of(2),
    format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA-REF-77"}', :'b189_hmo'), pg_temp.k('c6b'), pg_temp.h('c6b')))
  || ' ' || (pg_temp.v('c6b')->'payer'->>'kind') || ' ' || (pg_temp.v('c6b')->'payer'->'hmo'->>'reference'));
-- C7. Pay-before for lab and pharmacy, switched on at L, with a second HMO on its list: it holds a routine referred
-- test (and an own test, and a medicine) the patient pays; who pays is read (Ola's call 2 on 0183's open item 1, and
-- her call 4 on medicines): not when the facility that referred the test pays it (named from the route; tests only),
-- and when an HMO pays a test or a medicine, only until that HMO's cover stands on its own line. Never a stat
-- referred test (deferred, or not, whoever pays: the route's priority alone).
-- The gate is the one the specimen trigger (0162's zz_billing_collect_gate) and the dispensing hook ask, called here as
-- they call it: as the owner of schema commercial (both are SECURITY DEFINER), in the member's session, so the bills,
-- their lines and the HMO covers are read under their forced row security (the owner's rows at the session's
-- facility), as in production, where that owner is not a superuser (on a build whose owner is a superuser, nothing
-- changes).
select pg_temp.check_case('C7 pay-before for lab and pharmacy switched on, a second HMO listed', 'ok 2',
  pg_temp.ehr('settings:pay-before', 11, format($s$select commercial.settings_put('{"wherePaid":"cashier","methods":["cash","pos","transfer","hmo"],"payBefore":{"pharmacy":true,"lab":true},"allowDeferredFor":["emergency"],"transferAccount":null,"hmos":[{"id":"%s","name":"Fictional Referral HMO"},{"name":"Fictional Second HMO"}],"tills":[],"dayCloseBy":"facility","receiptFooter":null,"checkInChargeItemId":null}', %s, true, false, %L, %L)$s$,
    :'b189_hmo', :'b189_settings_version', pg_temp.k('settings:pay-before'), pg_temp.h('settings:pay-before')))
  || ' ' || jsonb_array_length(pg_temp.v('settings:pay-before')->'hmos'));
select (select value->>'id' from jsonb_array_elements(pg_temp.v('settings:pay-before')->'hmos') value
         where value->>'name' = 'Fictional Second HMO') as b189_hmo2 \gset
create function pg_temp.as_owner() returns void language plpgsql as $f$
begin
  execute format('set local role %I', (select pg_get_userbyid(namespace.nspowner) from pg_namespace namespace
                                        where namespace.nspname = 'commercial'));
end
$f$;
create function pg_temp.gate(n integer) returns text language plpgsql as $f$
declare
  answer text;
begin
  perform pg_temp.as_member(14, 'direct-care');
  perform pg_temp.as_owner();
  answer := coalesce(commercial.pay_before_refusal('b1890002-0000-4000-8000-000000000001', 'lab', pg_temp.work_id(n)),
                     'goes ahead');
  reset role;
  return answer;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
-- The gate for a medicine (a pharmacy work item), as 0162's dispensing hook asks it.
create function pg_temp.medicine_gate(work uuid) returns text language plpgsql as $f$
declare
  answer text;
begin
  perform pg_temp.as_member(13);
  perform pg_temp.as_owner();
  answer := coalesce(commercial.pay_before_refusal('b1890002-0000-4000-8000-000000000001', 'pharmacy', work),
                     'goes ahead');
  reset role;
  return answer;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
-- An HMO cover of amount_kobo on the work item's line, recorded by the cashier (POST .../payments, method hmo).
create function pg_temp.cover(label text, n integer, hmo text, amount_kobo integer, approval text) returns text
language sql as $f$
  select pg_temp.ehr(label, 13, format($s$select commercial.payment_record(%L, '{"method":"hmo","amountKobo":%s,"hmoId":"%s","reference":"%s","billLineId":"%s"}', null, %L, %L)$s$,
    pg_temp.bill_of(n), amount_kobo, hmo, approval,
    (select line.id from commercial.bill_lines line where line.work_item_kind = 'lab'
        and line.work_item_id = pg_temp.work_id(n) and not line.cancelled),
    pg_temp.k(label), pg_temp.h(label)))
$f$;
select pg_temp.check_case('C7 who pays a routine referred test: the patient, held; the facility that referred it '
  || '(named from its route), goes ahead; an HMO named with the member''s reference and no cover, held',
  'PAYMENT_REQUIRED | goes ahead | PAYMENT_REQUIRED',
  pg_temp.gate(3) || ' | ' || pg_temp.gate(1) || ' | ' || pg_temp.gate(2));
-- The lab scientist holds billing.bill.create (0182) but not billing.bill.defer: naming an HMO payer with any reference
-- on an own routine test's bill does not do what only a deferral may (the reviewer's probe: it did before).
select pg_temp.work(23, 2, 'lab', 'lab', 'LAB-RFA', 'Referred haemoglobin', 'routine') as b189_w23 \gset
select pg_temp.check_case('C7 a role without billing.bill.defer names an HMO payer: the bill still due, its specimen '
  || 'still held',
  'ok | PAYMENT_REQUIRED | HB403 BILLING_NOT_ALLOWED | ok hmo 300000 | PAYMENT_REQUIRED',
  :'b189_w23' || ' | ' || pg_temp.gate(23)
  || ' | ' || pg_temp.ehr('c7:defer', 14, format('select commercial.bill_defer(%L, ''emergency'', null, %L, %L)',
                pg_temp.bill_of(23), pg_temp.k('c7:defer'), pg_temp.h('c7:defer')))
  || ' | ' || pg_temp.ehr('c7:payer', 14, format('select commercial.bill_payer_set(%L, %L, null, %L, %L)',
                pg_temp.bill_of(23), format('{"kind": "hmo", "hmoId": "%s", "reference": "ANY"}', :'b189_hmo'),
                pg_temp.k('c7:payer'), pg_temp.h('c7:payer')))
  || ' ' || (pg_temp.v('c7:payer')->'payer'->>'kind') || ' ' || (pg_temp.v('c7:payer')->>'dueKobo')
  || ' | ' || pg_temp.gate(23));
select pg_temp.check_case('C7 a stat referred test, deferred: goes ahead', 'goes ahead', pg_temp.gate(4));
savepoint undeferred;
-- The stat test's bill as if it were not deferred (written as the owner): the route's priority alone lets it go ahead.
-- The urgent and asap tests' bills likewise (C3): every priority but routine goes ahead. Whoever pays: the stat and
-- urgent tests' bills are paid by an HMO with no cover (which holds a routine test), the asap one's by the patient.
update commercial.bills set deferred_reason = null, deferred_by = null, deferred_at = null, deferred_note = null,
       status = 'unpaid'
 where id in (pg_temp.bill_of(4), pg_temp.bill_of(5), pg_temp.bill_of(6));
update commercial.bills
   set payer_kind = 'hmo', payer_hmo_reference = 'NHIA-STAT-4',
       payer_hmo_id = case when id = pg_temp.bill_of(4) then :'b189_hmo'::uuid else :'b189_hmo2'::uuid end
 where id in (pg_temp.bill_of(4), pg_temp.bill_of(5));
select pg_temp.gate(4) as b189_c7_undeferred,
       pg_temp.gate(5) || ' | ' || pg_temp.gate(6) as b189_c7_undeferred_others \gset
rollback to savepoint undeferred;
select pg_temp.check_case('C7 a stat referred test on a bill that is not deferred, an HMO with no cover its payer: goes '
  || 'ahead (the route''s priority, whoever pays)', 'goes ahead', :'b189_c7_undeferred');
select pg_temp.check_case('C7 urgent and asap referred tests on bills that are not deferred, an HMO with no cover or the '
  || 'patient paying: go ahead too', 'goes ahead | goes ahead', :'b189_c7_undeferred_others');
select pg_temp.check_case('C7 on a visit''s bill that is not deferred: the stat referred test goes ahead, a routine one '
  || 'is held', 'goes ahead | PAYMENT_REQUIRED', pg_temp.gate(18) || ' | ' || pg_temp.gate(9));
-- A cover's status, read when asked (a scalar subquery of the same statement may run first).
create function pg_temp.cover_status(cover_id uuid) returns text language sql volatile as $f$
  select coalesce((select cover.status from commercial.hmo_covers cover where cover.id = cover_id), 'none')
$f$;
-- An HMO payer (Ola's call 2: lifted only once an HMO cover is recorded on the bill, read as a cover on the test's own
-- line; a typed member reference alone never lifts it). R's routine test for P1, on a bill of its own: the lab
-- scientist, who holds billing.bill.create but not billing.bill.defer, names an HMO with any reference, and it is still
-- held; a cover of another HMO than the payer does not lift it; the payer's cover, recorded by the cashier
-- (billing.payment.record), does.
select pg_temp.work(30, 1, 'referrer', 'lab', 'LAB-RFA', 'Referred haemoglobin', 'routine') as b189_w30 \gset
select pg_temp.check_case('C7 a role without billing.bill.defer names an HMO payer with any reference on a referred '
  || 'test''s bill: still held; another HMO''s cover does not lift it; that HMO''s cover recorded (pending claim) does',
  'ok | ok hmo ANY | PAYMENT_REQUIRED | HB403 BILLING_NOT_ALLOWED | ok | PAYMENT_REQUIRED | ok | goes ahead',
  :'b189_w30'
  || ' | ' || pg_temp.ehr('c7:w30:payer', 14, format('select commercial.bill_payer_set(%L, %L, null, %L, %L)',
                pg_temp.bill_of(30), format('{"kind": "hmo", "hmoId": "%s", "reference": "ANY"}', :'b189_hmo'),
                pg_temp.k('c7:w30:payer'), pg_temp.h('c7:w30:payer')))
  || ' ' || (pg_temp.v('c7:w30:payer')->'payer'->>'kind')
  || ' ' || (pg_temp.v('c7:w30:payer')->'payer'->'hmo'->>'reference')
  || ' | ' || pg_temp.gate(30)
  || ' | ' || pg_temp.ehr('c7:w30:defer', 14, format('select commercial.bill_defer(%L, ''emergency'', null, %L, %L)',
                pg_temp.bill_of(30), pg_temp.k('c7:w30:defer'), pg_temp.h('c7:w30:defer')))
  || ' | ' || pg_temp.cover('c7:w30:other', 30, :'b189_hmo2', 50000, 'OTHER-HMO-30')
  || ' | ' || pg_temp.gate(30)
  || ' | ' || pg_temp.cover('c7:w30:cover', 30, :'b189_hmo', 50000, 'APPROVE-RF-30')
  || ' | ' || pg_temp.gate(30));
-- That cover cancelled by another member (the administrator, billing.payment.void), as a facility records an HMO's
-- refusal today: held again; the HMO's cover recorded again: goes ahead.
select (select cover.id from commercial.hmo_covers cover where cover.bill_id = pg_temp.bill_of(30)
          and cover.hmo_id = :'b189_hmo'::uuid and cover.status = 'pending_claim') as b189_w30_cover \gset
select pg_temp.check_case('C7 that HMO''s cover cancelled (the HMO declined it): held again; its cover recorded again: '
  || 'goes ahead',
  'ok cancelled | PAYMENT_REQUIRED | ok | goes ahead',
  pg_temp.ehr('c7:w30:cancel', 11, format('select commercial.hmo_cover_cancel(%L, %L, %L, null, %L, %L)',
     pg_temp.bill_of(30), :'b189_w30_cover', 'The HMO declined this cover', pg_temp.k('c7:w30:cancel'),
     pg_temp.h('c7:w30:cancel')))
  || ' ' || pg_temp.cover_status(:'b189_w30_cover')
  || ' | ' || pg_temp.gate(30)
  || ' | ' || pg_temp.cover('c7:w30:again', 30, :'b189_hmo', 50000, 'APPROVE-RF-30B')
  || ' | ' || pg_temp.gate(30));
-- The statuses claims will add (0159's T4: claimed, accepted, rejected), simulated as that change would allow them (the
-- CHECK widened and the cover's status set as the owner, in a savepoint rolled back at once): a claimed or accepted
-- cover still stands, so the test goes ahead; a rejected one (the HMO declined it) does not.
savepoint claims;
alter table commercial.hmo_covers drop constraint hmo_covers_status_check,
  add constraint hmo_covers_status_check
    check (status in ('pending_claim', 'claimed', 'accepted', 'rejected', 'cancelled'));
update commercial.hmo_covers set status = 'claimed' where bill_id = pg_temp.bill_of(30) and status = 'pending_claim';
select pg_temp.gate(30) as b189_c7_claimed \gset
update commercial.hmo_covers set status = 'accepted' where bill_id = pg_temp.bill_of(30) and status = 'claimed';
select pg_temp.gate(30) as b189_c7_accepted \gset
update commercial.hmo_covers set status = 'rejected' where bill_id = pg_temp.bill_of(30) and status = 'accepted';
select pg_temp.gate(30) as b189_c7_rejected \gset
rollback to savepoint claims;
select pg_temp.check_case('C7 the statuses claims will add (simulated): a claimed or accepted cover stands, so the test '
  || 'goes ahead; a rejected one (the HMO declined it) does not, held; back to pending claim: goes ahead',
  'goes ahead | goes ahead | PAYMENT_REQUIRED | goes ahead',
  :'b189_c7_claimed' || ' | ' || :'b189_c7_accepted' || ' | ' || :'b189_c7_rejected' || ' | ' || pg_temp.gate(30));
-- The referring facility (Ola's call 2: that payer is read from the route, never typed). P5's visit bill (the front
-- desk's fee and R's stat test, C5) named R's to pay: it lifts the tests R referred (a routine one goes ahead, as the
-- stat one does), never the visit's own tests or another facility's referral on that bill, which are held as before
-- (the payer is the whole bill's, so it may not lift a test its route did not send); X's stat referral goes ahead by
-- its priority.
select pg_temp.ehr('c7:visit5:payer', 12, format('select commercial.bill_payer_set(%L, %L, null, %L, %L)',
         pg_temp.bill_of(18), '{"kind": "referring_facility"}', pg_temp.k('c7:visit5:payer'),
         pg_temp.h('c7:visit5:payer')))
       || ' ' || (pg_temp.v('c7:visit5:payer')->'payer'->>'kind') as b189_c7_visit5_payer \gset
select pg_temp.work(31, 5, 'referrer', 'lab', 'LAB-RFB', 'Referred malaria smear', 'routine') || ' '
       || pg_temp.work(32, 5, 'lab', 'lab', 'LAB-RFB', 'Referred malaria smear', 'routine') || ' '
       || pg_temp.work(33, 5, 'other', 'lab', 'LAB-RFB', 'Referred malaria smear', 'routine') || ' '
       || pg_temp.work(34, 5, 'other', 'lab', 'LAB-RFB', 'Referred malaria smear', 'stat') as b189_c7_visit5_works \gset
select pg_temp.check_case('C7 the referring facility pays a visit''s bill: the tests it referred go ahead (stat and '
  || 'routine); an own routine test and another facility''s routine referral on that bill are held; that facility''s stat '
  || 'one goes ahead',
  'ok referring_facility | ok ok ok ok | 5 tests on the visit''s bill | goes ahead | goes ahead | PAYMENT_REQUIRED | '
  || 'PAYMENT_REQUIRED | goes ahead',
  :'b189_c7_visit5_payer' || ' | ' || :'b189_c7_visit5_works'
  || ' | ' || (select count(*) from commercial.bill_lines line
                where line.bill_id = pg_temp.bill_of(18) and line.work_item_kind = 'lab' and not line.cancelled
                  and line.work_item_id in (pg_temp.work_id(18), pg_temp.work_id(31), pg_temp.work_id(32),
                                            pg_temp.work_id(33), pg_temp.work_id(34))) || ' tests on the visit''s bill'
  || ' | ' || pg_temp.gate(18) || ' | ' || pg_temp.gate(31) || ' | ' || pg_temp.gate(32) || ' | ' || pg_temp.gate(33)
  || ' | ' || pg_temp.gate(34));
-- A medicine on these bills (a pharmacy work item's line, written as the owner as 0162's pharmacy hook writes one), on
-- P3's visit bill (R's routine test, C5) named an HMO's to pay, and on P5's, which the referring facility pays: once
-- the HMO's cover is recorded on the test's line the test goes ahead, while the medicine there is still held (Ola's
-- call 4 reads the same line rule for a medicine: a cover of another line, here the test's, is not its own); the
-- medicine on P5's bill is held (the referring-facility rule is for tests, because a referral is for a test).
select pg_temp.ehr('c7:visit3:payer', 12, format('select commercial.bill_payer_set(%L, %L, null, %L, %L)',
         pg_temp.bill_of(9), format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA-VISIT-3"}', :'b189_hmo'),
         pg_temp.k('c7:visit3:payer'), pg_temp.h('c7:visit3:payer')))
       || ' ' || (pg_temp.v('c7:visit3:payer')->'payer'->>'kind') as b189_c7_visit3_payer,
       pg_temp.outcome(format('select commercial.bill_line_put(%L, %L, 1, ''pharmacy'', ''pharmacy'', %L, false, null, %L, %L, %L)',
         pg_temp.bill_of(9), :'b189_fee', 'b189000c-0000-4000-8000-000000000003', 'b1890005-0000-4000-8000-000000000013',
         pg_temp.k('c7:medicine3'), pg_temp.h('c7:medicine3')))
       || ' ' || pg_temp.outcome(format('select commercial.bill_line_put(%L, %L, 1, ''pharmacy'', ''pharmacy'', %L, false, null, %L, %L, %L)',
         pg_temp.bill_of(18), :'b189_fee', 'b189000c-0000-4000-8000-000000000005', 'b1890005-0000-4000-8000-000000000013',
         pg_temp.k('c7:medicine5'), pg_temp.h('c7:medicine5'))) as b189_c7_medicines \gset
select pg_temp.check_case('C7 an HMO pays a visit''s bill: before its cover the routine lab test and a medicine are held; '
  || 'once its cover is recorded on the test''s line the test goes ahead, while the medicine is still held (a cover of '
  || 'another line, the test''s), and so is one on the bill the referring facility pays (a referral is for a test)',
  'ok hmo | ok ok | PAYMENT_REQUIRED PAYMENT_REQUIRED | ok | goes ahead | PAYMENT_REQUIRED | PAYMENT_REQUIRED',
  :'b189_c7_visit3_payer' || ' | ' || :'b189_c7_medicines'
  || ' | ' || pg_temp.gate(9) || ' ' || pg_temp.medicine_gate('b189000c-0000-4000-8000-000000000003')
  || ' | ' || pg_temp.cover('c7:visit3:cover', 9, :'b189_hmo', 50000, 'APPROVE-VISIT-3')
  || ' | ' || pg_temp.gate(9)
  || ' | ' || pg_temp.medicine_gate('b189000c-0000-4000-8000-000000000003')
  || ' | ' || pg_temp.medicine_gate('b189000c-0000-4000-8000-000000000005'));
-- The cover that lifts a test is one on that test's own line. Ola's call 2 lifts pay-before "once an HMO cover is
-- recorded on the bill", and BILL-1 records each HMO cover against its bill line (0159's T4, the owner's call of 26
-- November), so a cover of the payer HMO counts for the test whose live line it covers, never for the bill's other
-- lines. P3's visit bill (an HMO pays it, and its cover is on w9's line only, above): L's own routine test and X's
-- routine referral then join that bill with no cover of their own, and are held. Then w9's cover is cancelled (held
-- again), a 1-kobo cover of the payer HMO is recorded on the medicine's line (w9 still held), and that medicine's
-- dispensing is reversed, its line cancelled as 0162's reversal hook cancels it (written as the owner), which leaves
-- the cover over the bill (w9 still held). In a savepoint rolled back at once: the later cases read these bills.
savepoint cover_lines;
select pg_temp.work(35, 3, 'lab', 'lab', 'LAB-RFB', 'Referred malaria smear', 'routine') || ' '
       || pg_temp.work(36, 3, 'other', 'lab', 'LAB-RFB', 'Referred malaria smear', 'routine') as b189_c7_lines_works \gset
select :'b189_c7_lines_works'
       || ' | ' || (select count(*) from commercial.bill_lines line
                     where line.bill_id = pg_temp.bill_of(9) and line.work_item_kind = 'lab' and not line.cancelled
                       and line.work_item_id in (pg_temp.work_id(35), pg_temp.work_id(36))) || ' on the visit''s bill, '
       || (select count(*) from commercial.hmo_covers cover where cover.bill_id = pg_temp.bill_of(9)
             and cover.status = 'pending_claim') || ' cover on it'
       || ' | ' || pg_temp.gate(35) || ' | ' || pg_temp.gate(36) as b189_c7_other_lines \gset
select (select cover.id from commercial.hmo_covers cover where cover.bill_id = pg_temp.bill_of(9)
          and cover.status = 'pending_claim') as b189_w9_cover,
       (select line.id from commercial.bill_lines line where line.work_item_kind = 'pharmacy'
          and line.work_item_id = 'b189000c-0000-4000-8000-000000000003' and not line.cancelled) as b189_medicine3_line \gset
select pg_temp.ehr('c7:w9:cancel', 11, format('select commercial.hmo_cover_cancel(%L, %L, %L, null, %L, %L)',
         pg_temp.bill_of(9), :'b189_w9_cover', 'The HMO declined this cover', pg_temp.k('c7:w9:cancel'),
         pg_temp.h('c7:w9:cancel')))
       || ' ' || pg_temp.cover_status(:'b189_w9_cover')
       || ' | ' || pg_temp.gate(9)
       || ' | ' || pg_temp.ehr('c7:medicine3:cover', 13, format($s$select commercial.payment_record(%L, '{"method":"hmo","amountKobo":1,"hmoId":"%s","reference":"APPROVE-MED-3","billLineId":"%s"}', null, %L, %L)$s$,
         pg_temp.bill_of(9), :'b189_hmo', :'b189_medicine3_line', pg_temp.k('c7:medicine3:cover'),
         pg_temp.h('c7:medicine3:cover')))
       || ' | ' || pg_temp.gate(9) as b189_c7_medicine_cover \gset
update commercial.bill_lines
   set dispensing_reversed_at = clock_timestamp(), cancelled = true, cancel_reason = 'Dispensing reversed',
       cancelled_by_membership_id = 'b1890005-0000-4000-8000-000000000013', cancelled_at = clock_timestamp()
 where id = :'b189_medicine3_line';
select commercial.bill_recompute(pg_temp.bill_of(9)) \gset b189_ignored_
select (select bill.cover_over_kobo from commercial.bills bill where bill.id = pg_temp.bill_of(9)) || ' kobo cover over, '
       || (select count(*) from commercial.hmo_covers cover where cover.bill_id = pg_temp.bill_of(9)
             and cover.status = 'pending_claim') || ' cover pending'
       || ' | ' || pg_temp.gate(9) as b189_c7_cover_over \gset
rollback to savepoint cover_lines;
select pg_temp.check_case('C7 an HMO pays a visit''s bill and its cover is on one test''s line: an own routine test and '
  || 'another facility''s routine referral that join the bill, with no cover of their own, are held',
  'ok ok | 2 on the visit''s bill, 1 cover on it | PAYMENT_REQUIRED | PAYMENT_REQUIRED', :'b189_c7_other_lines');
select pg_temp.check_case('C7 that test''s cover cancelled: held; a 1-kobo cover of the payer HMO on the medicine''s line '
  || 'does not lift it; nor does that cover once the medicine''s dispensing is reversed (the cover left over the bill)',
  'ok cancelled | PAYMENT_REQUIRED | ok | PAYMENT_REQUIRED | 1 kobo cover over, 1 cover pending | PAYMENT_REQUIRED',
  :'b189_c7_medicine_cover' || ' | ' || :'b189_c7_cover_over');
-- Who a cover on a line counts for. An own (not referred) routine test on that HMO-paid visit bill goes ahead once the
-- payer HMO's cover is on its own line, as a referred one does, while X's referral there, with none, is held; and a
-- cover on a test's line does not lift a bill the patient pays (the payer is the patient on every bill a facility
-- recorded a cover on before 0183). In a savepoint rolled back at once: the later cases read these bills.
savepoint own_cover;
select pg_temp.work(35, 3, 'lab', 'lab', 'LAB-RFB', 'Referred malaria smear', 'routine') || ' '
       || pg_temp.work(36, 3, 'other', 'lab', 'LAB-RFB', 'Referred malaria smear', 'routine') as b189_c7_own_works \gset
select :'b189_c7_own_works'
       || ' | ' || pg_temp.cover('c7:w35:cover', 35, :'b189_hmo', 50000, 'APPROVE-OWN-35')
       || ' | ' || pg_temp.gate(35) || ' | ' || pg_temp.gate(36) as b189_c7_own_cover \gset
select (select bill.payer_kind from commercial.bills bill where bill.id = pg_temp.bill_of(3))
       || ' | ' || pg_temp.cover('c7:w3:cover', 3, :'b189_hmo', 50000, 'APPROVE-PATIENT-3') as b189_c7_patient_cover \gset
select :'b189_c7_patient_cover'
       || ' | ' || (select count(*) from commercial.hmo_covers cover where cover.bill_id = pg_temp.bill_of(3)
                      and cover.status = 'pending_claim') || ' cover on its line'
       || ' | ' || pg_temp.gate(3) as b189_c7_patient_cover \gset
rollback to savepoint own_cover;
select pg_temp.check_case('C7 an own routine test on the HMO-paid visit bill: goes ahead once the payer HMO''s cover is '
  || 'on its own line, as a referred one does; another facility''s referral there, with no cover, is held',
  'ok ok | ok | goes ahead | PAYMENT_REQUIRED', :'b189_c7_own_cover');
select pg_temp.check_case('C7 the patient pays and an HMO''s cover is on the test''s line: held (only an HMO payer''s own '
  || 'cover lifts it)',
  'patient | ok | 1 cover on its line | PAYMENT_REQUIRED', :'b189_c7_patient_cover');
-- Medicines (Ola's call 4, on the review's F5: "Medicines: yes. My call wasn't limited to tests. A medicine goes ahead
-- once a cover of the payer HMO stands on its own live line, by the same line rule. The referring-facility rule stays
-- for tests, because a referral is for a test."). 0162's dispensing hook asks the gate for a medicine with kind
-- pharmacy and the pharmacy work item, whose live line is a pharmacy line. On P3's HMO-paid visit bill (the payer HMO's
-- cover on w9's line, above), for the medicine there: another HMO's cover on its own line does not lift it, and the
-- payer HMO's does; with the bill named the patient's to pay, that cover does not, and named the HMO's again, it does;
-- the cover cancelled (as a facility records an HMO's refusal today), held; recorded again, it goes ahead. A second
-- medicine that joins the bill with no cover of its own is held (the first medicine's cover is not on its line). Then
-- the first medicine's dispensing is reversed, its line cancelled as 0162's reversal hook cancels it (written as the
-- owner), which leaves its covers over the bill (the payer HMO's and the other HMO's): the medicine's next line
-- (written as the owner, as refills will add one line per fill, ORD-12's follow-up; no path writes a second line of a
-- work item today) is held. On P5's visit bill, which the referring facility pays, the medicine is held, even with an
-- HMO's cover on its own line. In a savepoint rolled back at once: the later cases read these bills.
create function pg_temp.medicine_cover(label text, bill uuid, line uuid, hmo text, approval text) returns text
language sql as $f$
  select pg_temp.ehr(label, 13, format($s$select commercial.payment_record(%L, '{"method":"hmo","amountKobo":10000,"hmoId":"%s","reference":"%s","billLineId":"%s"}', null, %L, %L)$s$,
    bill, hmo, approval, line, pg_temp.k(label), pg_temp.h(label)))
$f$;
create function pg_temp.medicine_line(label text, bill uuid, work uuid) returns text language sql as $f$
  select pg_temp.outcome(format('select commercial.bill_line_put(%L, %L, 1, ''pharmacy'', ''pharmacy'', %L, false, null, %L, %L, %L)',
    bill, pg_temp.v('item:fee')->>'id', work,
    'b1890005-0000-4000-8000-000000000013', pg_temp.k(label), pg_temp.h(label)))
$f$;
savepoint medicine_cover;
select (select line.id from commercial.bill_lines line where line.work_item_kind = 'pharmacy'
          and line.work_item_id = 'b189000c-0000-4000-8000-000000000003' and not line.cancelled) as b189_medicine3_line,
       (select line.id from commercial.bill_lines line where line.work_item_kind = 'pharmacy'
          and line.work_item_id = 'b189000c-0000-4000-8000-000000000005' and not line.cancelled) as b189_medicine5_line \gset
select pg_temp.medicine_cover('c7:m3:other', pg_temp.bill_of(9), :'b189_medicine3_line', :'b189_hmo2', 'OTHER-HMO-M3')
       || ' | ' || pg_temp.medicine_gate('b189000c-0000-4000-8000-000000000003') as b189_c7_m3_other \gset
select pg_temp.medicine_cover('c7:m3:cover', pg_temp.bill_of(9), :'b189_medicine3_line', :'b189_hmo', 'APPROVE-MED-3')
       || ' | ' || pg_temp.medicine_gate('b189000c-0000-4000-8000-000000000003') as b189_c7_m3_own \gset
select pg_temp.ehr('c7:m3:patient', 12, format('select commercial.bill_payer_set(%L, %L, null, %L, %L)',
         pg_temp.bill_of(9), '{"kind": "patient"}', pg_temp.k('c7:m3:patient'), pg_temp.h('c7:m3:patient')))
       || ' ' || (pg_temp.v('c7:m3:patient')->'payer'->>'kind')
       || ' | ' || pg_temp.medicine_gate('b189000c-0000-4000-8000-000000000003')
       || ' | ' || pg_temp.ehr('c7:m3:hmo-again', 12, format('select commercial.bill_payer_set(%L, %L, null, %L, %L)',
         pg_temp.bill_of(9), format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA-VISIT-3"}', :'b189_hmo'),
         pg_temp.k('c7:m3:hmo-again'), pg_temp.h('c7:m3:hmo-again')))
       || ' ' || (pg_temp.v('c7:m3:hmo-again')->'payer'->>'kind')
       || ' | ' || pg_temp.medicine_gate('b189000c-0000-4000-8000-000000000003') as b189_c7_m3_patient \gset
select (select cover.id from commercial.hmo_covers cover where cover.bill_line_id = :'b189_medicine3_line'
          and cover.hmo_id = :'b189_hmo'::uuid and cover.status = 'pending_claim') as b189_m3_cover \gset
select pg_temp.ehr('c7:m3:cancel', 11, format('select commercial.hmo_cover_cancel(%L, %L, %L, null, %L, %L)',
         pg_temp.bill_of(9), :'b189_m3_cover', 'The HMO declined this cover', pg_temp.k('c7:m3:cancel'),
         pg_temp.h('c7:m3:cancel')))
       || ' ' || pg_temp.cover_status(:'b189_m3_cover')
       || ' | ' || pg_temp.medicine_gate('b189000c-0000-4000-8000-000000000003')
       || ' | ' || pg_temp.medicine_cover('c7:m3:again', pg_temp.bill_of(9), :'b189_medicine3_line', :'b189_hmo',
                     'APPROVE-MED-3B')
       || ' | ' || pg_temp.medicine_gate('b189000c-0000-4000-8000-000000000003') as b189_c7_m3_cancel \gset
select pg_temp.medicine_line('c7:medicine6', pg_temp.bill_of(9), 'b189000c-0000-4000-8000-000000000006')
       || ' | ' || pg_temp.medicine_gate('b189000c-0000-4000-8000-000000000006') as b189_c7_m6 \gset
update commercial.bill_lines
   set dispensing_reversed_at = clock_timestamp(), cancelled = true, cancel_reason = 'Dispensing reversed',
       cancelled_by_membership_id = 'b1890005-0000-4000-8000-000000000013', cancelled_at = clock_timestamp()
 where id = :'b189_medicine3_line';
select commercial.bill_recompute(pg_temp.bill_of(9)) \gset b189_ignored_
select (select count(*) from commercial.hmo_covers cover where cover.bill_line_id = :'b189_medicine3_line'
          and cover.hmo_id = :'b189_hmo'::uuid and cover.status = 'pending_claim') || ' cover of the payer HMO pending on '
       || 'the reversed line, ' || (select bill.cover_over_kobo from commercial.bills bill where bill.id = pg_temp.bill_of(9))
       || ' kobo cover over'
       || ' | ' || pg_temp.medicine_line('c7:medicine3:next', pg_temp.bill_of(9), 'b189000c-0000-4000-8000-000000000003')
       || ' | ' || pg_temp.medicine_gate('b189000c-0000-4000-8000-000000000003') as b189_c7_m3_reversed \gset
select pg_temp.medicine_gate('b189000c-0000-4000-8000-000000000005')
       || ' | ' || pg_temp.medicine_cover('c7:m5:cover', pg_temp.bill_of(18), :'b189_medicine5_line', :'b189_hmo',
                     'APPROVE-MED-5')
       || ' | ' || pg_temp.medicine_gate('b189000c-0000-4000-8000-000000000005') as b189_c7_m5 \gset
rollback to savepoint medicine_cover;
select pg_temp.check_case('C7 a medicine on the HMO-paid visit bill, with another HMO''s cover on its own line: held '
  || '(only the payer HMO''s cover counts)', 'ok | PAYMENT_REQUIRED', :'b189_c7_m3_other');
select pg_temp.check_case('C7 that medicine with the payer HMO''s cover on its own live line: goes ahead (Ola''s call 4: '
  || 'medicines too, by the same line rule)', 'ok | goes ahead', :'b189_c7_m3_own');
select pg_temp.check_case('C7 the bill named the patient''s to pay, the cover still on the medicine''s line: held; named '
  || 'the HMO''s again: goes ahead', 'ok patient | PAYMENT_REQUIRED | ok hmo | goes ahead', :'b189_c7_m3_patient');
select pg_temp.check_case('C7 the medicine''s cover cancelled (the HMO declined it): held; recorded again: goes ahead',
  'ok cancelled | PAYMENT_REQUIRED | ok | goes ahead', :'b189_c7_m3_cancel');
select pg_temp.check_case('C7 a second medicine that joins that bill with no cover of its own: held (the first '
  || 'medicine''s cover is on its own line)', 'ok | PAYMENT_REQUIRED', :'b189_c7_m6');
select pg_temp.check_case('C7 the medicine''s dispensing reversed, its cover left over the bill: the medicine''s next line '
  || '(as refills will add one, simulated) is held',
  '1 cover of the payer HMO pending on the reversed line, 20000 kobo cover over | ok | PAYMENT_REQUIRED',
  :'b189_c7_m3_reversed');
select pg_temp.check_case('C7 a medicine on the bill the referring facility pays: held, even with an HMO''s cover on its '
  || 'own line (the referring-facility rule is for tests)', 'PAYMENT_REQUIRED | ok | PAYMENT_REQUIRED', :'b189_c7_m5');
-- Who can record the cover that lifts it (billing.payment.record). Where payment is taken at the cashier (L's wherePaid),
-- the lab scientist, whose only role here is lab, is refused PAYMENT_AT_CASHIER_ONLY, so she cannot lift pay-before
-- alone: R's routine test for P1 stays held after she names the HMO payer with the reference "ANY". Where it is taken
-- at the counter (a standalone laboratory's default, 0181), she can record a cover herself, with any approval code and
-- 1 kobo, and the test goes ahead: the way round the review raised (F2), which Ola's call on it keeps as built (#425,
-- 7 December 2026: any member with billing.payment.record can record a cover, as with any cover; a narrower
-- replacement can follow if the owner wants one), pinned here so such a replacement shows as a changed case. In a
-- savepoint rolled back at once.
savepoint lab_cover;
select pg_temp.work(37, 1, 'referrer', 'lab', 'LAB-RFA', 'Referred haemoglobin', 'routine') as b189_w37 \gset
select pg_temp.ehr('c7:w37:payer', 14, format('select commercial.bill_payer_set(%L, %L, null, %L, %L)',
         pg_temp.bill_of(37), format('{"kind": "hmo", "hmoId": "%s", "reference": "ANY"}', :'b189_hmo'),
         pg_temp.k('c7:w37:payer'), pg_temp.h('c7:w37:payer')))
       || ' ' || (pg_temp.v('c7:w37:payer')->'payer'->>'kind') as b189_c7_w37 \gset
select :'b189_w37' || ' | ' || :'b189_c7_w37' || ' | ' || pg_temp.gate(37)
       || ' | ' || pg_temp.ehr('c7:w37:cover', 14, format($s$select commercial.payment_record(%L, '{"method":"hmo","amountKobo":1,"hmoId":"%s","reference":"ANY","billLineId":"%s"}', null, %L, %L)$s$,
         pg_temp.bill_of(37), :'b189_hmo',
         (select line.id from commercial.bill_lines line where line.work_item_kind = 'lab'
             and line.work_item_id = pg_temp.work_id(37) and not line.cancelled),
         pg_temp.k('c7:w37:cover'), pg_temp.h('c7:w37:cover')))
       || ' | ' || pg_temp.gate(37) as b189_c7_w37 \gset
select pg_temp.ehr('settings:counter', 11, format($s$select commercial.settings_put('{"wherePaid":"counter","methods":["cash","pos","transfer","hmo"],"payBefore":{"pharmacy":true,"lab":true},"allowDeferredFor":["emergency"],"transferAccount":null,"hmos":[{"id":"%s","name":"Fictional Referral HMO"},{"id":"%s","name":"Fictional Second HMO"}],"tills":[],"dayCloseBy":"facility","receiptFooter":null,"checkInChargeItemId":null}', %s, true, false, %L, %L)$s$,
    :'b189_hmo', :'b189_hmo2', pg_temp.v('settings:pay-before')->>'version', pg_temp.k('settings:counter'),
    pg_temp.h('settings:counter'))) as b189_c7_counter \gset
select :'b189_c7_w37' || ' | ' || :'b189_c7_counter'
       || ' | ' || pg_temp.ehr('c7:w37:cover2', 14, format($s$select commercial.payment_record(%L, '{"method":"hmo","amountKobo":1,"hmoId":"%s","reference":"ANY","billLineId":"%s"}', null, %L, %L)$s$,
         pg_temp.bill_of(37), :'b189_hmo',
         (select line.id from commercial.bill_lines line where line.work_item_kind = 'lab'
             and line.work_item_id = pg_temp.work_id(37) and not line.cancelled),
         pg_temp.k('c7:w37:cover2'), pg_temp.h('c7:w37:cover2')))
       || ' | ' || pg_temp.gate(37) as b189_c7_w37 \gset
rollback to savepoint lab_cover;
select pg_temp.check_case('C7 the lab scientist names an HMO payer and records its cover herself: refused where payment '
  || 'is taken at the cashier (still held); where it is taken at the counter her 1-kobo cover is recorded and the test '
  || 'goes ahead (as built: Ola''s call on the review''s F2)',
  'ok | ok hmo | PAYMENT_REQUIRED | HB403 PAYMENT_AT_CASHIER_ONLY | PAYMENT_REQUIRED | ok | ok | goes ahead',
  :'b189_c7_w37');
-- "Stat, urgent and asap never wait in any case" (Ola's call 2) is read with her earlier call (7416009646, about
-- referred tests): whoever pays, a referred test marked other than routine, as her call on the review's F4 keeps it
-- (#425, 7 December 2026: "as built for 0189 [now 0184], for referred tests whoever pays"). L's own stat test (C3: its own bill,
-- not deferred, since only a referred test's priority defers) is held as 0162 holds it, the patient paying or an HMO
-- with no cover: an own test goes ahead on a deferred bill (a visit's triage deferral). An own stat, urgent or asap test
-- not waiting is a follow-up of its own (her same call); pinned so that change shows as a changed case. In a savepoint
-- rolled back at once.
savepoint own_stat;
select pg_temp.gate(24) as b189_c7_own_stat \gset
update commercial.bills set payer_kind = 'hmo', payer_hmo_id = :'b189_hmo'::uuid, payer_hmo_reference = 'NHIA-OWN-24'
 where id = pg_temp.bill_of(24);
select :'b189_c7_own_stat' || ' | ' || pg_temp.gate(24) as b189_c7_own_stat \gset
rollback to savepoint own_stat;
select pg_temp.check_case('C7 L''s own stat test on a bill that is not deferred: held, the patient paying or an HMO with '
  || 'no cover (the priority rule reads a referred test''s route)', 'PAYMENT_REQUIRED | PAYMENT_REQUIRED',
  :'b189_c7_own_stat');
select pg_temp.check_case('C8 billing a referred test writes no order notice (0168)', :'b189_notices_before',
  (select count(*) from ehr.order_notices)::text);

-- C9. The referral-open rule. While the referral is open the bill names the patient; once it closes (the route's read
-- window ends) every read and list shows the bill number and the Health ID's last 4 only, and the HMO reference
-- is withheld too; a visit's bill keeps the name.
select pg_temp.check_case('C9 open: the bill read names the patient',
  'ok | Amaka Refone | {"patientId": "b1890006-0000-4000-8000-000000000001", "displayName": "Amaka Refone", "healthIdLast4": "AA22"} | {"open": true, "patientWithheld": false}',
  pg_temp.read_bill('c9:open', pg_temp.bill_of(1)) || ' | ' || pg_temp.shown(pg_temp.v('c9:open')));
select pg_temp.check_case('C9 a bill with no referred test has no referral', 'ok null',
  pg_temp.ehr('c9:walk', 12, format('select commercial.bill_create(%L, %L, %L)',
    jsonb_build_object('source', 'lab', 'patient', jsonb_build_object('anonymous', true, 'name', 'Walk-in referral suite'),
      'lines', jsonb_build_array(jsonb_build_object('catalogueItemId', :'b189_fee', 'quantity', 1))),
    pg_temp.k('c9:walk'), pg_temp.h('c9:walk'))) || ' ' || coalesce(pg_temp.v('c9:walk')->'bill'->>'referral', 'null'));
-- Money on the HMO-paid bill (w2) before its referral closes: the HMO's cover on its line, and the cashier's day.
select pg_temp.check_case('C9 fixtures: the cashier''s day and an HMO cover on the HMO-paid referred bill', 'ok ok',
  pg_temp.ehr('c9:day', 13, format('select commercial.day_open(null, 0, %L, %L)', pg_temp.k('c9:day'), pg_temp.h('c9:day')))
  || ' ' || pg_temp.ehr('c9:cover', 13, format($s$select commercial.payment_record(%L, '{"method":"hmo","amountKobo":100000,"hmoId":"%s","reference":"APPROVE-RF-1","billLineId":"%s"}', null, %L, %L)$s$,
    pg_temp.bill_of(2), :'b189_hmo', (select id from commercial.bill_lines where bill_id = pg_temp.bill_of(2)),
    pg_temp.k('c9:cover'), pg_temp.h('c9:cover'))));
-- The referrals of w1, w2 and w9 close (their read window ends), written as the owner.
set local session_replication_role = replica;
update ehr.order_routes set writes_end_at = now() - interval '2 hours', access_ends_at = now() - interval '1 hour'
 where id in (pg_temp.route_id(1), pg_temp.route_id(2), pg_temp.route_id(9));
set local session_replication_role = origin;
select pg_temp.check_case('C9 closed: the bill read shows the bill number and the Health ID''s last 4 only',
  'ok | Referred patient | {"patientId": null, "displayName": "Referred patient", "healthIdLast4": "AA22"} | {"open": false, "patientWithheld": true} | B-',
  pg_temp.read_bill('c9:closed', pg_temp.bill_of(1)) || ' | ' || pg_temp.shown(pg_temp.v('c9:closed'))
  || ' | ' || left(pg_temp.v('c9:closed')->>'number', 2));
select pg_temp.check_case('C9 closed: the HMO payer''s reference is withheld, the HMO named',
  'ok | Referred patient | null | Fictional Referral HMO',
  pg_temp.read_bill('c9:hmo', pg_temp.bill_of(2)) || ' | ' || (pg_temp.v('c9:hmo')->>'displayName')
  || ' | ' || coalesce(pg_temp.v('c9:hmo')->'payer'->'hmo'->>'reference', 'null')
  || ' | ' || (pg_temp.v('c9:hmo')->'payer'->'hmo'->>'name'));
select pg_temp.check_case('C9 the HMO cover''s approval code in the bill answer: answered while the referral is open '
  || '(the cover''s command), withheld once it closes (the read); HMO receivables keep it for the claim (below)',
  'APPROVE-RF-1 | null',
  (select string_agg(cover->>'approvalCode', ',') from jsonb_array_elements(pg_temp.v('c9:cover')->'hmoCovers') cover)
  || ' | ' || (select string_agg(coalesce(cover->>'approvalCode', 'null'), ',')
                 from jsonb_array_elements(pg_temp.v('c9:hmo')->'hmoCovers') cover));
select pg_temp.check_case('C9 closed: the list''s item shows no name; the other referral''s bills of the patient still do',
  'ok | Referred patient | Dupe Reffour,Dupe Reffour,Dupe Reffour',
  pg_temp.ehr('c9:list', 13, 'select commercial.bill_list(null, ''lab'', null, null, 1)')
  || ' | ' || (select string_agg(distinct item->>'displayName', ',') from jsonb_array_elements(pg_temp.v('c9:list')->'items') item
                where item->>'id' = pg_temp.bill_of(2)::text)
  || ' | ' || (select string_agg(item->>'displayName', ',' order by item->>'id') from jsonb_array_elements(pg_temp.v('c9:list')->'items') item
                where item->>'id' in (pg_temp.bill_of(3)::text, pg_temp.bill_of(5)::text, pg_temp.bill_of(6)::text)));
select pg_temp.check_case('C9 closed: a search by the patient''s name does not find the withheld bill, and finds the open ones',
  'ok | withheld bill found: false | open bills found: 3',
  pg_temp.ehr('c9:search', 13, 'select commercial.bill_list(null, null, ''dupe'', null, 1)')
  || ' | withheld bill found: ' || exists (select 1 from jsonb_array_elements(pg_temp.v('c9:search')->'items') item
                                           where item->>'id' = pg_temp.bill_of(2)::text)::text
  || ' | open bills found: ' || (select count(*) from jsonb_array_elements(pg_temp.v('c9:search')->'items') item
                                  where item->>'id' in (pg_temp.bill_of(3)::text, pg_temp.bill_of(5)::text,
                                                        pg_temp.bill_of(6)::text)));
select pg_temp.check_case('C9 closed: a command''s answer (a payment) and its receipt show no name',
  'ok | Referred patient | {"patientId": null, "displayName": "Referred patient", "healthIdLast4": "AA22"} | ok | Referred patient | AA22',
  pg_temp.ehr('c9:paid', 13, format($s$select commercial.payment_record(%L, '{"method":"cash","amountKobo":100000}', null, %L, %L)$s$,
    pg_temp.bill_of(1), pg_temp.k('c9:paid'), pg_temp.h('c9:paid')))
  || ' | ' || (pg_temp.v('c9:paid')->>'displayName') || ' | ' || (pg_temp.v('c9:paid')->>'patient')
  || ' | ' || pg_temp.ehr('c9:receipt', 13, format('select commercial.receipt(%L, null)', pg_temp.bill_of(1)))
  || ' | ' || (pg_temp.v('c9:receipt')->'bill'->>'displayName')
  || ' | ' || (pg_temp.v('c9:receipt')->'bill'->'patient'->>'healthIdLast4'));
select pg_temp.check_case('C9 closed: outstanding lists the withheld bill in the group with no patient, not under the '
  || 'patient''s name',
  'ok | in the group with no patient: true | under a patient: false | the patient''s own group still listed: true',
  pg_temp.ehr('c9:outstanding', 11, 'select commercial.outstanding(0, 1)')
  || ' | in the group with no patient: '
  || exists (select 1 from jsonb_array_elements(pg_temp.v('c9:outstanding')->'items') item,
                           jsonb_array_elements(item->'bills') listed
              where item->'patient' = 'null'::jsonb and listed->>'billId' = pg_temp.bill_of(2)::text)::text
  || ' | under a patient: '
  || exists (select 1 from jsonb_array_elements(pg_temp.v('c9:outstanding')->'items') item,
                           jsonb_array_elements(item->'bills') listed
              where item->'patient' <> 'null'::jsonb and listed->>'billId' in (pg_temp.bill_of(1)::text,
                                                                                pg_temp.bill_of(2)::text))::text
  || ' | the patient''s own group still listed: '
  || exists (select 1 from jsonb_array_elements(pg_temp.v('c9:outstanding')->'items') item
              where item->'patient'->>'displayName' = 'Dupe Reffour')::text);
-- Each bill in outstanding names its payer (never the HMO's member reference) and says whether it withholds its patient,
-- so a closed referral's bill is told from a counter sale. The fields it had stay as they were.
create function pg_temp.owed(bill_id text) returns text language sql volatile as $f$
  select string_agg(format('%s %s %s', case when item->'patient' = 'null'::jsonb then 'no patient' else 'patient' end,
                           listed->'payer', listed->'patientWithheld'), ', ')
    from jsonb_array_elements(pg_temp.v('c9:outstanding')->'items') item, jsonb_array_elements(item->'bills') listed
   where listed->>'billId' = bill_id
$f$;
select pg_temp.check_case('C9 closed: outstanding names each bill''s payer: the referring facility and an HMO, both withheld',
  format('no patient {"hmo": null, "kind": "referring_facility", "facility": {"id": "%s", "name": "Referring Hospital"}} true | '
    || 'no patient {"hmo": {"id": "%s", "name": "Fictional Referral HMO"}, "kind": "hmo", "facility": null} true',
    'b1890002-0000-4000-8000-000000000002', :'b189_hmo'),
  pg_temp.owed(pg_temp.bill_of(1)::text) || ' | ' || pg_temp.owed(pg_temp.bill_of(2)::text));
select pg_temp.check_case('C9 outstanding: a counter sale has no patient and withholds none; a named patient''s bill is the patient''s to pay',
  'no patient {"hmo": null, "kind": "patient", "facility": null} false | patient {"hmo": null, "kind": "patient", "facility": null} false',
  pg_temp.owed(pg_temp.v('c9:walk')->'bill'->>'id') || ' | ' || pg_temp.owed(pg_temp.bill_of(3)::text));
select pg_temp.check_case('C9 outstanding: the HMO''s member reference is nowhere in the answer, and the answer''s fields are '
  || 'the ones before 0184 with payer and patientWithheld added to each bill',
  'false | items,nextPage,totalDueKobo | bills,dueKobo,oldestDays,patient | billId,createdAt,deferred,dueKobo,number,patientWithheld,payer',
  (position('NHIA-REF-77' in pg_temp.v('c9:outstanding')::text) > 0)::text
  || ' | ' || (select string_agg(field, ',' order by field) from jsonb_object_keys(pg_temp.v('c9:outstanding')) field)
  || ' | ' || (select string_agg(distinct field, ',' order by field)
                 from jsonb_array_elements(pg_temp.v('c9:outstanding')->'items') item, jsonb_object_keys(item) field)
  || ' | ' || (select string_agg(distinct field, ',' order by field)
                 from jsonb_array_elements(pg_temp.v('c9:outstanding')->'items') item, jsonb_array_elements(item->'bills') listed,
                      jsonb_object_keys(listed) field));
-- From the sixth call on a connection PostgreSQL may keep one plan for every call (a generic plan). It must find the
-- withheld bills by a hash as the first calls do, not read the whole list for every bill. 4,000 more withheld bills (a
-- cancelled line of w1's closed referral each) and 25 more patients who owe, written as the owner; one call with each
-- kind of plan: the kept plan takes at most half as long again, and 0.3 s more on a busy machine. In a savepoint
-- rolled back at once.
savepoint many_withheld;
set local session_replication_role = replica;
insert into identity.patients (id, hid_code, first_name, last_name, full_name, gender, dob, status, source_system)
select ('b18900fe-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       'HID-RFKP' || translate(lpad(n::text, 3, '0'), '01', 'YZ'), 'Owing', 'Many', 'Owing Many', 'female',
       date '1990-01-02', 'active', 'hid'
  from generate_series(1, 25) n;
insert into commercial.bills (id, facility_id, number, source, patient_id, total_kobo, due_kobo, created_at)
select ('b18900ff-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'b1890002-0000-4000-8000-000000000001'::uuid,
       'B-' || (900000000 + n), 'lab', 'b1890006-0000-4000-8000-000000000001'::uuid, 1000, 1000, now() - interval '2 days'
  from generate_series(1, 4000) n
union all
select ('b18900fe-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'b1890002-0000-4000-8000-000000000001'::uuid,
       'B-' || (910000000 + n), 'lab', ('b18900fe-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 1000, 1000,
       now() - interval '1 day'
  from generate_series(1, 25) n;
insert into commercial.bill_lines (facility_id, bill_id, catalogue_item_id, name, kind, quantity, unit_kobo, total_kobo,
  origin, work_item_kind, work_item_id, cancelled, cancel_reason, cancelled_at, cancelled_by_membership_id)
select 'b1890002-0000-4000-8000-000000000001', ('b18900ff-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       :'b189_manual', 'Manual blood test', 'lab_test', 1, 1000, 1000, 'lab', 'lab', pg_temp.work_id(1), true,
       'Fictional: cancelled for the suite', now(), 'b1890005-0000-4000-8000-000000000011'
  from generate_series(1, 4000) n;
set local session_replication_role = origin;
set local plan_cache_mode = force_custom_plan;
select clock_timestamp() as b189_t0 \gset
select pg_temp.ehr('c9:first', 11, 'select commercial.outstanding(0, 1)') as b189_first \gset
select clock_timestamp() as b189_t1 \gset
set local plan_cache_mode = force_generic_plan;
select pg_temp.ehr('c9:kept', 11, 'select commercial.outstanding(0, 1)') as b189_kept \gset
select round(extract(epoch from :'b189_t1'::timestamptz - :'b189_t0'::timestamptz) * 1000) as b189_first_ms,
       round(extract(epoch from clock_timestamp() - :'b189_t1'::timestamptz) * 1000) as b189_kept_ms,
       (pg_temp.v('c9:first') = pg_temp.v('c9:kept'))::text || ' '
         || (select sum(jsonb_array_length(item->'bills')) >= 4000 from jsonb_array_elements(pg_temp.v('c9:kept')->'items') item
              where item->'patient' = 'null'::jsonb) as b189_same \gset
rollback to savepoint many_withheld;
\echo '0184 suite: outstanding with 4,000 withheld bills took' :b189_first_ms 'ms as the first call and' :b189_kept_ms 'ms with the kept plan'
select pg_temp.check_case('C9 outstanding with 4,000 withheld bills: the kept plan answers the same, as fast as the first '
  || 'calls', 'ok ok | true true | true', :'b189_first' || ' ' || :'b189_kept' || ' | ' || :'b189_same' || ' | '
  || (:b189_kept_ms <= 1.5 * :b189_first_ms + 300)::text);
select pg_temp.check_case('C9 closed: HMO receivables name the cover''s bill "Referred patient"',
  'ok | Referred patient | APPROVE-RF-1',
  pg_temp.ehr('c9:receivables', 11, format('select commercial.hmo_receivables(%L, 1)', :'b189_hmo'))
  || ' | ' || (select string_agg(item->>'displayName', ',') from jsonb_array_elements(pg_temp.v('c9:receivables')->'items') item
                where item->>'billId' = pg_temp.bill_of(2)::text)
  || ' | ' || (select string_agg(item->>'approvalCode', ',') from jsonb_array_elements(pg_temp.v('c9:receivables')->'items') item
                where item->>'billId' = pg_temp.bill_of(2)::text));
select pg_temp.check_case('C9 closed: a visit''s bill here with a referred test keeps the name',
  'ok | Chidi Visitthree | {"open": false, "patientWithheld": false}',
  pg_temp.read_bill('c9:visit', pg_temp.bill_of(9)) || ' | ' || (pg_temp.v('c9:visit')->>'displayName')
  || ' | ' || (pg_temp.v('c9:visit')->>'referral'));
-- w5's referral is cancelled (the order changed) but its read window has not ended: still open, as the lab's own cards
-- read it.
set local session_replication_role = replica;
update ehr.order_routes set state = 'cancelled', ended_at = now(), ended_kind = 'order_changed'
 where id = pg_temp.route_id(5);
set local session_replication_role = origin;
select pg_temp.check_case('C9 a cancelled referral inside its read window is still open: the name shows',
  'ok | Dupe Reffour | {"open": true, "patientWithheld": false}',
  pg_temp.read_bill('c9:cancelled', pg_temp.bill_of(5)) || ' | ' || (pg_temp.v('c9:cancelled')->>'displayName')
  || ' | ' || (pg_temp.v('c9:cancelled')->>'referral'));
select pg_temp.check_case('C9 closed: the badge still answers (it names no patient)', '01 part_paid not deferred',
  pg_temp.badge(14, array[1]));

-- C10. POST /commercial/bills with a lab work item as its basis.
create function pg_temp.basis(label text, n integer, work uuid, source text, lines jsonb, extra jsonb default '{}')
returns text language sql as $f$
  select pg_temp.ehr(label, n, format('select commercial.bill_create(%L, %L, %L)',
    jsonb_build_object('source', source, 'patient', jsonb_build_object('labWorkItemId', work) || extra, 'lines', lines),
    pg_temp.k(label), pg_temp.h(label)))
$f$;
select format('[{"catalogueItemId": "%s", "quantity": 1}, {"catalogueItemId": "%s", "quantity": 1}]', :'b189_manual',
              :'b189_fee') as b189_two_lines,
       format('[{"catalogueItemId": "%s", "quantity": 1}]', :'b189_manual') as b189_one_line \gset
select pg_temp.check_case('C10 own work item fixtures: L''s own unpriced test, X''s own test, and two referred ones',
  'ok ok ok ok',
  pg_temp.work(10, 2, 'lab', 'lab', 'LAB-RFC', 'Referred unpriced panel', 'routine') || ' '
  || pg_temp.work(13, 2, 'other', 'other', 'LAB-RFC', 'Referred unpriced panel', 'routine') || ' '
  || pg_temp.work(11, 4, 'referrer', 'lab', 'LAB-RFC', 'Referred unpriced panel', 'stat') || ' '
  || pg_temp.work(12, 1, 'referrer', 'lab', 'LAB-RFC', 'Referred unpriced panel', 'routine'));
select pg_temp.check_case('C10 this facility''s own test, by the lab scientist: its own lab bill, the test on the first '
  || 'line (origin lab), the fee after it',
  'ok | lab own-bill 2 line lab | lab,manual | false | 10 unpaid not deferred',
  pg_temp.basis('c10a', 14, pg_temp.work_id(10), 'lab', :'b189_two_lines'::jsonb) || ' | ' || pg_temp.billed(10)
  || ' | ' || (select string_agg(line.value->>'origin', ',' order by line.n)
                 from jsonb_array_elements(pg_temp.v('c10a')->'bill'->'lines') with ordinality line(value, n))
  || ' | ' || (pg_temp.v('c10a')->>'merged') || ' | ' || pg_temp.badge(14, array[10]));
select pg_temp.check_case('C10 the same test again: WORK_ITEM_ALREADY_BILLED, no bill made',
  'HB409 WORK_ITEM_ALREADY_BILLED | 1',
  pg_temp.basis('c10b', 14, pg_temp.work_id(10), 'lab', :'b189_one_line'::jsonb) || ' | '
  || (select count(*) from commercial.bills bill join commercial.bill_lines line on line.bill_id = bill.id
       where line.work_item_id = pg_temp.work_id(10)));
select pg_temp.check_case('C10 a test the hook billed: WORK_ITEM_ALREADY_BILLED', 'HB409 WORK_ITEM_ALREADY_BILLED',
  pg_temp.basis('c10c', 12, pg_temp.work_id(3), 'lab', :'b189_one_line'::jsonb));
select pg_temp.check_case('C10 a referred test while its referral is open, with the referring facility as payer: the '
  || 'patient''s own lab bill, paid by the referrer, so its specimen goes ahead with pay-before on',
  'ok | lab own-bill 1 line lab | ok referring_facility Referring Hospital | Amaka Refone | goes ahead',
  pg_temp.basis('c10d', 12, pg_temp.work_id(12), 'lab', :'b189_one_line'::jsonb) || ' | ' || pg_temp.billed(12)
  || ' | ' || pg_temp.ehr('c10d:payer', 12, format('select commercial.bill_payer_set(%L, %L, null, %L, %L)',
                pg_temp.bill_of(12), '{"kind": "referring_facility"}', pg_temp.k('c10d:payer'), pg_temp.h('c10d:payer')))
  || ' ' || (pg_temp.v('c10d:payer')->'payer'->>'kind') || ' ' || (pg_temp.v('c10d:payer')->'payer'->'facility'->>'name')
  || ' | ' || (pg_temp.v('c10d:payer')->>'displayName') || ' | ' || pg_temp.gate(12));
select pg_temp.check_case('C10 a stat referred test as the basis: its bill deferred',
  'ok | lab own-bill 4 line lab deferred emergency by system (Referred test marked stat)',
  pg_temp.basis('c10e', 12, pg_temp.work_id(11), 'lab', :'b189_one_line'::jsonb) || ' | ' || pg_temp.billed(11));
-- The basis puts the test where the hook would (0159's bill_for_work): an own test of a patient with a visit here joins
-- the visit's bill, so the visit's triage deferral covers it, as it covers the hook's own tests. P6 is an emergency
-- (triage level 1): the front desk's fee makes the visit's bill, deferred by triage; L's own stat test the hook could
-- not price is then billed by hand. With pay-before for lab on (C7), its specimen goes ahead.
select pg_temp.check_case('C10 own work item fixtures: an emergency patient''s visit bill (deferred by triage) and two '
  || 'own tests the hook could not price',
  'ok emergency ok ok | not billed | not billed',
  pg_temp.ehr('c10n:fee', 12, format('select commercial.bill_create(%L, %L, %L)',
    jsonb_build_object('source', 'visit', 'patient',
      jsonb_build_object('visitQueueEntryId', 'b1890007-0000-4000-8000-000000000006'),
      'lines', jsonb_build_array(jsonb_build_object('catalogueItemId', :'b189_fee', 'quantity', 1))),
    pg_temp.k('c10n:fee'), pg_temp.h('c10n:fee')))
  || ' ' || (pg_temp.v('c10n:fee')->'bill'->'deferred'->>'reason')
  || ' ' || pg_temp.work(16, 6, 'lab', 'lab', 'LAB-RFC', 'Referred unpriced panel', 'stat')
  || ' ' || pg_temp.work(17, 6, 'lab', 'lab', 'LAB-RFC', 'Referred unpriced panel', 'routine')
  || ' | ' || pg_temp.billed(16) || ' | ' || pg_temp.billed(17));
select pg_temp.check_case('C10 an emergency patient''s own test as the basis: on the visit''s bill (merged), deferred '
  || 'by triage, so its specimen goes ahead with pay-before on',
  'ok | visit visit-bill 6 line lab | true | Sample collection fee,Manual blood test | emergency | goes ahead',
  pg_temp.basis('c10o', 14, pg_temp.work_id(16), 'lab', :'b189_one_line'::jsonb) || ' | ' || pg_temp.billed(16)
  || ' | ' || (pg_temp.v('c10o')->>'merged')
  || ' | ' || (select string_agg(line.value->>'name', ',' order by line.n)
                 from jsonb_array_elements(pg_temp.v('c10o')->'bill'->'lines') with ordinality line(value, n))
  || ' | ' || coalesce((select deferred_reason from commercial.bills where id = pg_temp.bill_of(16)), 'not deferred')
  || ' | ' || pg_temp.gate(16));
select pg_temp.check_case('C10 a stat referred test of a patient with a visit here, as the basis: on the visit''s bill '
  || '(merged), not deferred with it; the test goes ahead by its priority',
  'ok | ok | visit visit-bill 5 line lab | true | unpaid not deferred | goes ahead',
  pg_temp.work(19, 5, 'referrer', 'lab', 'LAB-RFC', 'Referred unpriced panel', 'stat') || ' | '
  || pg_temp.basis('c10q', 12, pg_temp.work_id(19), 'lab', :'b189_one_line'::jsonb) || ' | ' || pg_temp.billed(19)
  || ' | ' || (pg_temp.v('c10q')->>'merged')
  || ' | ' || (select bill.status || ' ' || coalesce('deferred ' || bill.deferred_reason, 'not deferred')
                 from commercial.bills bill where bill.id = pg_temp.bill_of(19))
  || ' | ' || pg_temp.gate(19));
select pg_temp.check_case('C10 an own test of a patient whose visit here finished today, with no bill yet, as the basis: '
  || 'the visit''s bill, made now (not merged)',
  'ok | ok | visit visit-bill 7 line lab | false | visit',
  pg_temp.work(26, 7, 'lab', 'lab', 'LAB-RFC', 'Referred unpriced panel', 'routine') || ' | '
  || pg_temp.basis('c10w', 14, pg_temp.work_id(26), 'lab', :'b189_one_line'::jsonb) || ' | ' || pg_temp.billed(26)
  || ' | ' || (pg_temp.v('c10w')->>'merged') || ' | ' || (pg_temp.v('c10w')->'bill'->>'source'));
select pg_temp.check_case('C10 joining a visit''s bill keeps its payer: another payer is refused, nothing billed',
  'HB409 PAYER_DIFFERS | not billed',
  pg_temp.ehr('c10p', 14, format('select commercial.bill_create(%L, %L, %L)',
    jsonb_build_object('source', 'lab', 'patient', jsonb_build_object('labWorkItemId', pg_temp.work_id(17)),
      'lines', :'b189_one_line'::jsonb,
      'payer', jsonb_build_object('kind', 'hmo', 'hmoId', :'b189_hmo', 'reference', 'NHIA-OWN-6')),
    pg_temp.k('c10p'), pg_temp.h('c10p'))) || ' | ' || pg_temp.billed(17));
-- A referred test whose line on its own bill is cancelled (the administrator: billing.bill.adjust): the test can be billed
-- again by hand (the basis counts live lines only), and once its referral closes the old bill, whose only lab line is
-- cancelled, still withholds the patient (a cancelled line still names the referred test).
select pg_temp.work(15, 1, 'referrer', 'lab', 'LAB-RFA', 'Referred haemoglobin', 'routine') as b189_w15 \gset
select pg_temp.bill_of(15) as b189_w15_bill,
       (select line.id from commercial.bill_lines line where line.work_item_id = pg_temp.work_id(15)) as b189_w15_line \gset
select pg_temp.check_case('C10 a referred test''s line cancelled: billed again by hand, on a new bill of its own',
  'ok | ok | ok | lab own-bill 1 line lab | another bill',
  :'b189_w15' || ' | '
  || pg_temp.ehr('c10t', 11, format('select commercial.bill_line_cancel(%L, %L, %L, null, %L, %L)', :'b189_w15_bill',
       :'b189_w15_line', 'Test ordered in error', pg_temp.k('c10t'), pg_temp.h('c10t')))
  || ' | ' || pg_temp.basis('c10u', 12, pg_temp.work_id(15), 'lab', :'b189_one_line'::jsonb)
  || ' | ' || pg_temp.billed(15)
  || ' | ' || case when pg_temp.bill_of(15) = :'b189_w15_bill'::uuid then 'the same bill' else 'another bill' end);
-- A stat referred test whose bill was voided (the patient's payment voided first, say, because the hospital should have
-- paid): it is billed again, now with the referring facility as payer, on a new bill of its own, deferred again. The
-- void bill gives its line back and stays void at nothing, with a line-cancel in its history and one audit row; a second
-- try is refused; and every bill's sums agree.
select pg_temp.work(27, 1, 'referrer', 'lab', 'LAB-RFA', 'Referred haemoglobin', 'stat') as b189_w27 \gset
select pg_temp.bill_of(27) as b189_w27_bill \gset
select pg_temp.ehr('c10x:void', 11, format('select commercial.bill_void(%L, %L, null, %L, %L)', :'b189_w27_bill',
         'The hospital pays this test', pg_temp.k('c10x:void'), pg_temp.h('c10x:void'))) as b189_w27_void \gset
create function pg_temp.referrer_pays(label text, work uuid, lines jsonb) returns text language sql as $f$
  select pg_temp.ehr(label, 14, format('select commercial.bill_create(%L, %L, %L)',
    jsonb_build_object('source', 'lab', 'patient', jsonb_build_object('labWorkItemId', work), 'lines', lines,
      'payer', jsonb_build_object('kind', 'referring_facility')), pg_temp.k(label), pg_temp.h(label)))
$f$;
select pg_temp.check_case('C10 a stat referred test whose bill was voided: billed again with the referring facility as '
  || 'payer, on a new bill, deferred again; a second try is refused',
  'ok ok | ok | referring_facility Referring Hospital | lab own-bill 1 line lab deferred emergency by system '
  || '(Referred test marked stat) | another bill | HB409 WORK_ITEM_ALREADY_BILLED',
  :'b189_w27' || ' ' || :'b189_w27_void'
  || ' | ' || pg_temp.referrer_pays('c10x', pg_temp.work_id(27), :'b189_one_line'::jsonb)
  || ' | ' || coalesce((pg_temp.v('c10x')->'bill'->'payer'->>'kind') || ' '
                       || (pg_temp.v('c10x')->'bill'->'payer'->'facility'->>'name'), 'no bill')
  || ' | ' || pg_temp.billed(27)
  || ' | ' || case when pg_temp.bill_of(27) = :'b189_w27_bill'::uuid then 'the same bill' else 'another bill' end
  || ' | ' || pg_temp.referrer_pays('c10y', pg_temp.work_id(27), :'b189_one_line'::jsonb));
select pg_temp.check_case('C10 that void bill: void at nothing, its line taken off by the member who billed the test '
  || 'again, one line-cancel in its history and one audit row; and every bill''s sums agree',
  'void 0 0 | true Bill void; the test is billed again 14 | 1 | 1 | true',
  (select bill.status || ' ' || bill.total_kobo || ' ' || bill.due_kobo from commercial.bills bill
    where bill.id = :'b189_w27_bill'::uuid)
  || ' | ' || (select line.cancelled || ' ' || coalesce(line.cancel_reason, '-') || ' '
                      || coalesce(right(line.cancelled_by_membership_id::text, 2), '-')
                 from commercial.bill_lines line where line.bill_id = :'b189_w27_bill'::uuid)
  || ' | ' || (select count(*) from commercial.bill_events event_row
                where event_row.bill_id = :'b189_w27_bill'::uuid and event_row.kind = 'line-cancel')
  || ' | ' || (select count(*) from audit.events event_row
                where event_row.action = 'commercial.bill.line-cancel' and event_row.resource_id = :'b189_w27_bill')
  || ' | ' || (select bool_and(commercial.bill_totals_agree(bill.id))::text from commercial.bills bill
                where bill.facility_id = 'b1890002-0000-4000-8000-000000000001'));
-- w7's referral closes (its read window ends), written as the owner.
set local session_replication_role = replica;
update ehr.order_routes set writes_end_at = now() - interval '2 hours', access_ends_at = now() - interval '1 hour'
 where id in (pg_temp.route_id(7), pg_temp.route_id(15));
set local session_replication_role = origin;
select pg_temp.check_case('C10 closed: the bill whose only lab line was cancelled still withholds the patient',
  'ok | Referred patient | {"open": false, "patientWithheld": true}',
  pg_temp.read_bill('c10v', :'b189_w15_bill') || ' | ' || (pg_temp.v('c10v')->>'displayName')
  || ' | ' || (pg_temp.v('c10v')->>'referral'));
select pg_temp.check_case('C10 a referred test whose referral closed: REFERRAL_CLOSED, no bill made',
  'HB409 REFERRAL_CLOSED | not billed',
  pg_temp.basis('c10f', 12, pg_temp.work_id(7), 'lab', :'b189_one_line'::jsonb) || ' | ' || pg_temp.billed(7));
-- w27 again: its bill voided while the referral is open, which then closes. The void does not open it again.
select pg_temp.ehr('c10z:void', 11, format('select commercial.bill_void(%L, %L, null, %L, %L)', pg_temp.bill_of(27),
         'Voided before the referral closed', pg_temp.k('c10z:void'), pg_temp.h('c10z:void'))) as b189_w27_void \gset
set local session_replication_role = replica;
update ehr.order_routes set writes_end_at = now() - interval '2 hours', access_ends_at = now() - interval '1 hour'
 where id = pg_temp.route_id(27);
set local session_replication_role = origin;
select pg_temp.check_case('C10 a test whose bill was voided is not billed again once its referral closed: '
  || 'REFERRAL_CLOSED, its line stays on the void bill',
  'ok | HB409 REFERRAL_CLOSED | void',
  :'b189_w27_void' || ' | ' || pg_temp.basis('c10z', 12, pg_temp.work_id(27), 'lab', :'b189_one_line'::jsonb)
  || ' | ' || coalesce((select bill.status from commercial.bills bill where bill.id = pg_temp.bill_of(27)), 'no line'));
select pg_temp.check_case('C10 another facility''s work item, or none: PATIENT_NOT_FOUND',
  'HB404 PATIENT_NOT_FOUND | HB404 PATIENT_NOT_FOUND',
  pg_temp.basis('c10g', 12, pg_temp.work_id(13), 'lab', :'b189_one_line'::jsonb) || ' | '
  || pg_temp.basis('c10h', 12, 'b189000b-0000-4000-8000-0000000000ff', 'lab', :'b189_one_line'::jsonb));
select pg_temp.check_case('C10 malformed: another source, another key, a first line that is not a lab test',
  'HB400 VALIDATION_FAILED {"field": "source"} | HB400 VALIDATION_FAILED {"field": "patient"} | '
  || 'HB400 VALIDATION_FAILED {"field": "patient"} | HB400 VALIDATION_FAILED {"field": "lines"} | not billed',
  pg_temp.basis('c10i', 12, pg_temp.work_id(10), 'pharmacy', :'b189_one_line'::jsonb) || ' | '
  || pg_temp.basis('c10j', 12, pg_temp.work_id(10), 'lab', :'b189_one_line'::jsonb, '{"anonymous": true}') || ' | '
  || pg_temp.ehr('c10k', 12, format('select commercial.bill_create(%L, %L, %L)',
       jsonb_build_object('source', 'lab', 'patient', jsonb_build_object('labWorkItemId', 'not-a-uuid'),
         'lines', :'b189_one_line'::jsonb), pg_temp.k('c10k'), pg_temp.h('c10k'))) || ' | '
  || pg_temp.basis('c10l', 12, pg_temp.work_id(11), 'lab',
       format('[{"catalogueItemId": "%s", "quantity": 1}]', :'b189_fee')::jsonb) || ' | ' || pg_temp.billed(13));
-- The first line bills the test once (the hook bills 1): another quantity is refused, nothing billed.
select pg_temp.work(25, 2, 'lab', 'lab', 'LAB-RFC', 'Referred unpriced panel', 'routine')
       || ' | ' || pg_temp.basis('c10r', 14, pg_temp.work_id(25), 'lab',
                     format('[{"catalogueItemId": "%s", "quantity": 7}]', :'b189_manual')::jsonb)
       || ' | ' || pg_temp.billed(25) as b189_c10_seven \gset
select pg_temp.basis('c10s', 14, pg_temp.work_id(25), 'lab', :'b189_one_line'::jsonb) as b189_c10_one \gset
select pg_temp.check_case('C10 the first line bills the test once: quantity 7 refused, nothing billed; quantity 1 bills it',
  'ok | HB400 VALIDATION_FAILED {"field": "lines"} | not billed | ok | lab own-bill 2 line lab | 1 x 200000',
  :'b189_c10_seven' || ' | ' || :'b189_c10_one' || ' | ' || pg_temp.billed(25)
  || ' | ' || (select line.quantity || ' x ' || line.unit_kobo from commercial.bill_lines line
                where line.work_item_id = pg_temp.work_id(25) and not line.cancelled));
select pg_temp.check_case('C10 a member without billing.bill.create (the administrator): refused as BILL-1 refuses',
  'HB403 BILLING_NOT_ALLOWED', pg_temp.basis('c10m', 11, pg_temp.work_id(10), 'lab', :'b189_one_line'::jsonb));
select pg_temp.check_case('C10 a replay answers the same bill', 'ok true same bill',
  pg_temp.basis('c10a', 14, pg_temp.work_id(10), 'lab', :'b189_two_lines'::jsonb) || ' '
  || coalesce(pg_temp.v('c10a')->>'replayed', 'false') || ' '
  || case when pg_temp.v('c10a')->'bill'->>'id' = pg_temp.bill_of(10)::text then 'same bill' else 'another bill' end);
-- C11. The runtimes: no runtime may run the two new functions; the Lab runtime reads badges only.
select pg_temp.check_case('C11 the Lab and EHR runtimes cannot run the new functions directly', 'false false false false',
  has_function_privilege('hid_lab_runtime', 'commercial.bill_referral(uuid)', 'EXECUTE')::text || ' '
  || has_function_privilege('hid_ehr_runtime', 'commercial.bill_referral(uuid)', 'EXECUTE')::text || ' '
  || has_function_privilege('hid_lab_runtime', 'commercial.work_item_bill_new(uuid,text,jsonb,jsonb,uuid,text,text)', 'EXECUTE')::text
  || ' ' || has_function_privilege('hid_ehr_runtime', 'commercial.work_item_bill_new(uuid,text,jsonb,jsonb,uuid,text,text)', 'EXECUTE')::text);
alter table lab.work_items enable trigger lab_work_item_validate;

-- D. The file as written. Back to the state before 0184 for this transaction with the header's undo, as the owner of
-- schema commercial; then the preconditions, the apply and the re-runs. Rolled back. Every outcome of D1-D3 is noted
-- in the psql variable b189_d (a savepoint's rollback would take rows of a table with it) and recorded after the
-- rollback of file_runs.
create function pg_temp.note(notes text, case_name text, expected text, actual text) returns text language sql immutable
as $f$
  select (coalesce(nullif(notes, ''), '[]')::jsonb
          || jsonb_build_array(jsonb_build_array(case_name, expected, coalesce(actual, '(null)'))))::text
$f$;
-- The rest of schema commercial, independent of the file's own helper: each table's definition and rows, and every
-- function but the nine 0184 makes or replaces (body, settings, owner, ACL).
create function pg_temp.commercial_rest() returns text language plpgsql stable as $f$
declare
  relation record;
  digest text;
  answer text := '';
begin
  for relation in select relname from pg_class where relnamespace = 'commercial'::regnamespace and relkind = 'r'
                   order by relname loop
    execute format('select coalesce(md5(string_agg(to_jsonb(row_value)::text, E''\n'' order by to_jsonb(row_value)::text '
      || 'collate "C")), ''none'') from commercial.%I row_value', relation.relname) into digest;
    answer := answer || relation.relname || '=' || digest || ' ';
  end loop;
  return md5(answer || (select string_agg(format('%s %s %s %s %s %s', proc.oid::regprocedure, md5(proc.prosrc),
                                            proc.provolatile, proc.prosecdef, proc.proowner::regrole, proc.proacl),
                                     E'\n' order by proc.oid::regprocedure::text)
                          from pg_proc proc
                         where proc.pronamespace = 'commercial'::regnamespace
                           and proc.oid::regprocedure::text not in ('commercial.bill_referral(uuid)',
                             'commercial.work_item_bill_new(uuid,text,jsonb,jsonb,uuid,text,text)',
                             'commercial.bill_json(uuid)', 'commercial.bill_create(jsonb,text,text)',
                             'commercial.bill_list(text,text,text,date,integer)', 'commercial.outstanding(integer,integer)',
                             'commercial.hmo_receivables(uuid,integer)', 'commercial.hook_lab_work_item()',
                             'commercial.pay_before_refusal(uuid,text,uuid)')));
end
$f$;
\set b189_d '[]'
savepoint file_runs;
savepoint undo;
set local role :"b189_owner";
-- Where the undo fails (a database without 0184), the cases below say so; the suite goes on.
\set ON_ERROR_STOP off
-- The header's undo, word for word (dry-run-attempts.test.mjs compares them):
lock table commercial.bills, commercial.bill_lines, commercial.payments, commercial.hmo_covers, commercial.facility_hmos,
  commercial.payment_settings, identity.patients, identity.facilities, ehr.visit_queue, ehr.order_routes
  in access share mode nowait;
do $undo0184$
declare
  edits constant text[][] := array[
    -- R3 bill_json: the bill's referral, and the referral-open rule on the patient, the name, the HMO reference and the
    -- HMO cover's approval code.
    array['commercial.bill_json(uuid)',
      $was$    from commercial.bills bill where bill.id = requested_bill$was$,
      $now$    from commercial.bills bill
    cross join lateral (select commercial.bill_referral(bill.id) as referral) referred
   where bill.id = requested_bill$now$, '1'],
    array['commercial.bill_json(uuid)',
      $was$    'handedOverAt', bill.handed_over_at,$was$,
      $now$    'referral', referred.referral,
    'handedOverAt', bill.handed_over_at,$now$, '1'],
    array['commercial.bill_json(uuid)',
      $was$    'patient', case when bill.patient_id is null then null else commercial.patient_card(bill.patient_id) end,$was$,
      $now$    'patient', case when bill.patient_id is null then null
                    when referred.referral->>'patientWithheld' = 'true'
                    then jsonb_build_object('patientId', null, 'displayName', 'Referred patient',
                           'healthIdLast4', commercial.patient_card(bill.patient_id)->'healthIdLast4')
                    else commercial.patient_card(bill.patient_id) end,$now$, '1'],
    array['commercial.bill_json(uuid)',
      $was$                        else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end,$was$,
      $now$                        when referred.referral->>'patientWithheld' = 'true' then 'Referred patient'
                        else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end,$now$, '1'],
    array['commercial.bill_json(uuid)',
      $was$'reference', bill.payer_hmo_reference)$was$,
      $now$'reference',
                case when referred.referral->>'patientWithheld' = 'true' then null else bill.payer_hmo_reference end)$now$, '1'],
    array['commercial.bill_json(uuid)',
      $was$'amountKobo', cover.amount_kobo, 'approvalCode', cover.approval_code,$was$,
      $now$'amountKobo', cover.amount_kobo,
                'approvalCode', case when referred.referral->>'patientWithheld' = 'true' then null else cover.approval_code end,$now$, '1'],
    -- R4 bill_create: a lab work item as the basis.
    array['commercial.bill_create(jsonb,text,text)',
      $was$  if patient_input ? 'visitQueueEntryId' then$was$,
      $now$  -- A lab work item of this facility as the basis: the bill the billing hook would put the test on (the patient's
  -- visit bill here, merged when it was there; else the test's own lab bill, one per test), with its first line, which
  -- bills the test; the request's other lines follow.
  if patient_input ? 'labWorkItemId' then
    select made.bill_id, made.merged into bill_id, merged
      from commercial.work_item_bill_new(actor.facility_id, source_value, patient_input, requested->'lines'->0,
             actor.membership_id, requested_key, requested_sha256) made;
    requested := jsonb_set(requested, '{lines}', (requested->'lines') - 0);
  elsif patient_input ? 'visitQueueEntryId' then$now$, '1'],
    -- R5 bill_list: a bill that withholds its patient is not found by the patient's name.
    array['commercial.bill_list(text,text,text,date,integer)',
      $was$                 else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end, q))$was$,
      $now$                 else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end, q)
                 and coalesce(commercial.bill_referral(bill.id)->>'patientWithheld', 'false') <> 'true')$now$, '1'],
    -- R6 outstanding: a bill that withholds its patient is listed in the group with no patient; and each bill names its
    -- payer (never the HMO reference) and says whether it withholds its patient.
    array['commercial.outstanding(integer,integer)',
      $was$bill.patient_id$was$,
      $now$(case when bill.id in (select withheld.id from unnest(withheld_ids) withheld(id)) then null else bill.patient_id end)$now$, '6'],
    array['commercial.outstanding(integer,integer)',
      $was$select (case when bill.id in (select withheld.id from unnest(withheld_ids) withheld(id)) then null else bill.patient_id end), min(bill.created_at) as oldest$was$,
      $now$select (case when bill.id in (select withheld.id from unnest(withheld_ids) withheld(id)) then null else bill.patient_id end) as patient_id,
                   min(bill.created_at) as oldest$now$, '1'],
    array['commercial.outstanding(integer,integer)',
      $was$  more boolean;
$was$,
      $now$  more boolean;
  withheld_ids uuid[];
$now$, '1'],
    array['commercial.outstanding(integer,integer)',
      $was$    raise exception using errcode = 'HB400', message = 'VALIDATION_FAILED', detail = '{"field": "olderThanDays"}';
  end if;
$was$,
      $now$    raise exception using errcode = 'HB400', message = 'VALIDATION_FAILED', detail = '{"field": "olderThanDays"}';
  end if;
  -- The open bills of referred tests whose referral has closed withhold their patient (owner answer 6): they are
  -- listed by bill number in the group with no patient.
  select coalesce(array_agg(bill.id), '{}'::uuid[]) into withheld_ids
    from commercial.bills bill
   where bill.facility_id = actor.facility_id and bill.due_kobo > 0 and bill.status <> 'void' and bill.source = 'lab'
     and bill.patient_id is not null and bill.visit_queue_entry_id is null
     and commercial.bill_referral(bill.id)->>'patientWithheld' = 'true';
$now$, '1'],
    array['commercial.outstanding(integer,integer)',
      $was$'dueKobo', bill.due_kobo, 'deferred', bill.deferred_reason is not null) order by$was$,
      $now$'dueKobo', bill.due_kobo, 'deferred', bill.deferred_reason is not null,
                  'payer', jsonb_build_object('kind', bill.payer_kind,
                    'facility', (select jsonb_build_object('id', payer_facility.id, 'name', payer_facility.name)
                                   from identity.facilities payer_facility where payer_facility.id = bill.payer_facility_id),
                    'hmo', (select jsonb_build_object('id', payer_hmo.id, 'name', payer_hmo.name)
                              from commercial.facility_hmos payer_hmo where payer_hmo.id = bill.payer_hmo_id)),
                  'patientWithheld', bill.id in (select withheld.id from unnest(withheld_ids) withheld(id))) order by$now$, '1'],
    -- R7 hmo_receivables: a bill that withholds its patient is named "Referred patient".
    array['commercial.hmo_receivables(uuid,integer)',
      $was$                            else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end,$was$,
      $now$                            when commercial.bill_referral(bill.id)->>'patientWithheld' = 'true' then 'Referred patient'
                            else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end,$now$, '1'],
    -- R8 hook_lab_work_item: a referred test is billed, and one marked other than routine is deferred.
    array['commercial.hook_lab_work_item()',
      $was$
begin
  if not commercial.hook_facility(new.facility_id) or new.order_route_id is not null then
$was$,
      $now$
declare
  line_value uuid;
begin
  if not commercial.hook_facility(new.facility_id) then
$now$, '1'],
    array['commercial.hook_lab_work_item()',
      $was$  perform commercial.work_item_line(new.facility_id, new.patient_id, 'lab', new.id, new.test_code_system,
    new.test_code, new.test_name, 1, null);
$was$,
      $now$  -- A test another facility referred here is billed as this facility's own are, one bill per test where the
  -- patient has no visit here. One the referrer marked other than routine (urgent, asap or stat) never waits for
  -- payment: its own bill is deferred, as triage defers a visit's; on a visit's bill here the gate lets the test go
  -- ahead by its priority, and the visit's other charges are not deferred with it.
  line_value := commercial.work_item_line(new.facility_id, new.patient_id, 'lab', new.id, new.test_code_system,
    new.test_code, new.test_name, 1, null);
  if line_value is not null and new.order_route_id is not null and new.priority is distinct from 'routine' then
    perform commercial.bill_defer_put(line.bill_id, 'emergency', 'system', 'Referred test marked ' || new.priority, null)
       from commercial.bill_lines line join commercial.bills bill on bill.id = line.bill_id
      where line.id = line_value and bill.visit_queue_entry_id is null;
  end if;
$now$, '1'],
    -- R9 pay_before_refusal: never for a referred test marked other than routine.
    array['commercial.pay_before_refusal(uuid,text,uuid)',
      $was$    return null;
  end if;
  select bill_row.* into bill from commercial.bill_lines line
$was$,
      $now$    return null;
  end if;
  -- A test referred here that the referrer marked other than routine (urgent, asap or stat) never waits for payment:
  -- pay-before holds routine referred tests only.
  if requested_kind = 'lab'
     and exists (select 1 from ehr.order_routes route
                  where route.lab_work_item_id = requested_work and route.kind = 'lab_request'
                    and route.receiving_facility_id = requested_facility
                    and route.priority is distinct from 'routine') then
    return null;
  end if;
  select bill_row.* into bill from commercial.bill_lines line
$now$, '1'],
    -- R9 pay_before_refusal: who pays: the referring facility, for a test it referred; an HMO, for a test or a
    -- medicine, once its cover stands on that work item's own line.
    array['commercial.pay_before_refusal(uuid,text,uuid)',
      $was$  if bill.due_kobo > 0 then
    return 'PAYMENT_REQUIRED';
  end if;
$was$,
      $now$  -- Who pays (Ola's calls on pay-before and the payer): a test whose bill the facility that referred it
  -- pays is not held (that payer is read from the test's route, never typed; a referral is for a test, so lab work
  -- only); a test or a medicine whose bill an HMO pays is held until a cover of that HMO stands on the work item's
  -- own live line, of its kind (pending claim, or claimed or accepted once claims ship; never cancelled or
  -- rejected): a typed member reference alone never lifts it, nor a cover of another line (BILL-1 records each
  -- cover against its line). Any other payer as before.
  if (requested_kind = 'lab'
      and bill.payer_kind = 'referring_facility'
      and exists (select 1 from ehr.order_routes route
                   where route.lab_work_item_id = requested_work and route.kind = 'lab_request'
                     and route.receiving_facility_id = requested_facility
                     and route.ordering_facility_id = bill.payer_facility_id))
     or (bill.payer_kind = 'hmo'
         and exists (select 1 from commercial.hmo_covers cover
                       join commercial.bill_lines covered on covered.id = cover.bill_line_id
                      where cover.bill_id = bill.id and cover.hmo_id = bill.payer_hmo_id
                        and cover.status in ('pending_claim', 'claimed', 'accepted')
                        and covered.work_item_kind = requested_kind and covered.work_item_id = requested_work
                        and not covered.cancelled)) then
    return null;
  end if;
  if bill.due_kobo > 0 then
    return 'PAYMENT_REQUIRED';
  end if;
$now$, '1']];
  edit integer;
  signature text;
  source text;
begin
  for edit in reverse array_length(edits, 1)..1 loop
    if signature is distinct from edits[edit][1] then
      if signature is not null then
        execute source;
      end if;
      signature := edits[edit][1];
      source := pg_get_functiondef(to_regprocedure(signature));
    end if;
    source := replace(source, edits[edit][3], edits[edit][2]);
  end loop;
  execute source;
  if exists (select 1 from (values ('commercial.bill_json(uuid)', '6928d6d97b4ab265adc493077226ec53'),
                                   ('commercial.bill_create(jsonb,text,text)', '3182ca30ad2b806073d02d360222f3c6'),
                                   ('commercial.bill_list(text,text,text,date,integer)', 'b552b51876dad0b20a039e711aed66e7'),
                                   ('commercial.outstanding(integer,integer)', 'ef8cc7adf8f88bcecef4f4119885896f'),
                                   ('commercial.hmo_receivables(uuid,integer)', 'c9f81bf8b21dd0ac3e4ab3d5f0732ae3'),
                                   ('commercial.hook_lab_work_item()', '903edbb2d3a10fc4a91610cec007349a'),
                                   ('commercial.pay_before_refusal(uuid,text,uuid)', '221e77c9fa06bab796189469f4e38c99'))
                   made(signature, body_md5)
              where (select md5(proc.prosrc) from pg_proc proc where proc.oid = to_regprocedure(made.signature))
                    is distinct from made.body_md5) then
    raise exception using errcode = '55000', message = 'undo 0184: a body is not as 0159, 0162 and 0183 made it; nothing changed';
  end if;
  drop function commercial.work_item_bill_new(uuid, text, jsonb, jsonb, uuid, text, text);
  drop function commercial.bill_referral(uuid);
end
$undo0184$;
-- The end of the header's undo.
\set ON_ERROR_STOP on
\if :ERROR
rollback to savepoint undo;
\endif
reset role;
select pg_temp.made() as b189_made_undone \gset
select pg_temp.note(:'b189_d', 'D1 the undo gives back the seven bodies as 0159, 0162 and 0183 made them and drops the '
  || 'two functions', :'b189_before', :'b189_made_undone') as b189_d \gset
-- Before 0184 a referred test is not billed, and a bill answers no referral.
alter table lab.work_items disable trigger lab_work_item_validate;
select pg_temp.work(20, 1, 'referrer', 'lab', 'LAB-RFA', 'Referred haemoglobin', 'routine') || ' | ' || pg_temp.billed(20)
       || ' | ' || coalesce(pg_temp.read_bill('d:undone', pg_temp.bill_of(4))
                            || ' ' || (pg_temp.v('d:undone') ? 'referral')::text, '(no bill to read)') as b189_undone_hook \gset
select pg_temp.note(:'b189_d', 'D1 after the undo a referred test is not billed, and a bill answers no referral',
  'ok | not billed | ok false', :'b189_undone_hook') as b189_d \gset
select pg_temp.commercial_rest() as b189_rest_before \gset

-- D2. Each precondition changed in its own savepoint ("tamper"): 0184, run as the owner, refuses with its own words.
-- The run is rolled back with the change, so the state after each is the undone one.
\set tamper 'savepoint tamper;'
\set run_as_owner 'set local role :"b189_owner";'
\set refused 'rollback to savepoint tamper; select pg_temp.note(:''b189_d'', :''b189_name'', :''b189_expected'' || '' | '' || :''b189_before'', :''LAST_ERROR_SQLSTATE'' || '' '' || :''LAST_ERROR_MESSAGE'' || '' | '' || pg_temp.made()) as b189_d \\gset'
\set b189_name 'D2 bill_json not 0183''s'
\set b189_expected '55000 0184: these functions are not the ones this file replaces or relies on: commercial.bill_json(uuid); nothing applied'
:tamper
do $t$ begin execute replace(pg_get_functiondef('commercial.bill_json(uuid)'::regprocedure), '''handedOverAt'', bill.handed_over_at,', '''handedOverAt'',  bill.handed_over_at,'); end $t$;
:run_as_owner
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b189_name 'D2 the hook and the gate not 0162''s'
\set b189_expected '55000 0184: these functions are not the ones this file replaces or relies on: commercial.hook_lab_work_item(), commercial.pay_before_refusal(uuid,text,uuid); nothing applied'
:tamper
do $t$ begin
  execute replace(pg_get_functiondef('commercial.hook_lab_work_item()'::regprocedure), 'return null;', 'return null; ');
  execute replace(pg_get_functiondef('commercial.pay_before_refusal(uuid,text,uuid)'::regprocedure), 'return null;', 'return null; ');
end $t$;
:run_as_owner
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b189_name 'D2 the work item line, the badge and the payer helper not as made'
\set b189_expected '55000 0184: these functions are not the ones this file replaces or relies on: commercial.bill_payer_put(uuid,jsonb,uuid,boolean), commercial.work_item_bills(text,uuid[]), commercial.work_item_line(uuid,uuid,text,uuid,text,text,text,numeric,text); nothing applied'
:tamper
do $t$ begin
  execute replace(pg_get_functiondef('commercial.work_item_line(uuid,uuid,text,uuid,text,text,text,numeric,text)'::regprocedure), 'whole boolean;', 'whole boolean; ');
  execute replace(pg_get_functiondef('commercial.work_item_bills(text,uuid[])'::regprocedure), 'perform commercial.caller(null);', 'perform commercial.caller(null); ');
  execute replace(pg_get_functiondef('commercial.bill_payer_put(uuid,jsonb,uuid,boolean)'::regprocedure), 'referrers uuid[];', 'referrers uuid[]; ');
end $t$;
:run_as_owner
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b189_name 'D2 the list granted to PUBLIC'
\set b189_expected '55000 0184: a function this file replaces is granted to another role than 0159, 0162 and runtime-grants.sql grant it; nothing applied'
:tamper
grant execute on function commercial.bill_list(text, text, text, date, integer) to public;
:run_as_owner
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
:refused
select format('55000 0184: the order routes, the own work list, the lab work items, the bills or the HMO covers are not '
  || 'as 0086, 0133, 0159 and 0183 made them, 0162''s lab triggers do not call its hook and gate, or %s (the owner of '
  || 'schema commercial) may not read the order routes and the own work list; nothing applied', :'b189_owner')
  as b189_expected \gset
\set b189_name 'D2 the own work list''s row security forced'
:tamper
alter table identity.own_work_patients force row level security;
:run_as_owner
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b189_name 'D2 0162''s lab work item trigger disabled'
:tamper
alter table lab.work_items disable trigger zz_billing_lab_work_item;
:run_as_owner
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b189_name 'D2 the HMO covers'' line column renamed (the gate reads the line a cover is for)'
:tamper
alter table commercial.hmo_covers rename column bill_line_id to covered_line_id;
:run_as_owner
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b189_name 'D2 0183 not applied (its payer helper missing)'
\set b189_expected '55000 0184: 0086, 0133, 0157-0162 and 0183 must be applied first; nothing applied'
:tamper
drop function commercial.bill_payer_put(uuid, jsonb, uuid, boolean);
:run_as_owner
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
:refused
-- This session's own role, where it is not the owner (where it is, the run applies and is rolled back).
select case when :'b189_owner_is_session' then '00000 applied'
            else format('42501 0184: apply 0184 as %s, the owner of schema commercial (the role that applied 0157-0162 '
              || 'and 0183), not %s; nothing applied', :'b189_owner', session_user) end as b189_expected \gset
\set b189_name 'D2 the applier is not the owner of schema commercial'
:tamper
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b189_name 'D2 half state: commercial.bill_referral alone (PUBLIC may execute it, as CREATE leaves it)'
\set b189_expected '55000 0184: a function 0184 makes, or a body as 0184 leaves it, is there, but not all of 0184 (the functions (commercial.bill_create(jsonb,text,text), commercial.bill_json(uuid), commercial.bill_list(text,text,text,date,integer), commercial.bill_referral(uuid), commercial.hmo_receivables(uuid,integer), commercial.hook_lab_work_item(), commercial.outstanding(integer,integer), commercial.pay_before_refusal(uuid,text,uuid), commercial.work_item_bill_new(uuid,text,jsonb,jsonb,uuid,text,text)); the new functions'' signatures; the grants (commercial.bill_referral(uuid))); not in the reviewed state; nothing applied'
:tamper
:run_as_owner
create or replace function commercial.bill_referral(requested_bill uuid) returns jsonb
  language sql set search_path = pg_catalog, pg_temp as $$ select null::jsonb $$;
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b189_name 'D2 half state: 0184 applied, then the lab hook changed alone'
\set b189_expected '55000 0184: a function 0184 makes, or a body as 0184 leaves it, is there, but not all of 0184 (the functions (commercial.hook_lab_work_item())); not in the reviewed state; nothing applied'
:tamper
:run_as_owner
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP off
\set QUIET off
do $t$ begin execute replace(pg_get_functiondef('commercial.hook_lab_work_item()'::regprocedure), 'line_value uuid;',
  'line_value uuid; '); end $t$;
:run0184
\set ON_ERROR_STOP on
\set QUIET off
:refused
reset role;
-- What the file must never do while it runs, each made to happen by an event trigger (which needs a superuser, as the
-- rehearsal's session is; elsewhere the cases say they did not run): a row of schema commercial written, another
-- commercial function changed. Every precondition holds and steps 2-3 run; step 4's post-checks refuse, nothing
-- applied.
select rolsuper as b189_session_super from pg_roles where rolname = session_user \gset
\if :b189_session_super
create function public.b189_while_it_runs() returns event_trigger language plpgsql security definer
  set search_path = pg_catalog, pg_temp as $f$
begin
  -- Only once 0184 makes a function of schema commercial (step 2 on, after the preconditions kept what they compare).
  if current_setting('b189.inside', true) = 'yes'
     or not exists (select 1 from pg_event_trigger_ddl_commands() command where command.schema_name = 'commercial') then
    return;
  end if;
  perform set_config('b189.inside', 'yes', true);
  if current_setting('b189.what', true) = 'write' then
    update commercial.bills set updated_at = updated_at where id = pg_temp.bill_of(4);
  elsif current_setting('b189.what', true) = 'other' then
    alter function commercial.member_name(uuid) set search_path = pg_catalog, public, pg_temp;
  end if;
  perform set_config('b189.inside', '', true);
end
$f$;
create event trigger b189_while_it_runs on ddl_command_end when tag in ('CREATE FUNCTION')
  execute function public.b189_while_it_runs();
\set b189_name 'D2 a bill written while it runs'
\set b189_expected '55000 0184: a row of schema commercial was written; none may be'
:tamper
select set_config('b189.what', 'write', true) as what \gset
:run_as_owner
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
:refused
reset role;
\set b189_name 'D2 another commercial function changed while it runs'
\set b189_expected '55000 0184: something else in schema commercial changed'
:tamper
select set_config('b189.what', 'other', true) as what \gset
:run_as_owner
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
:refused
reset role;
drop event trigger b189_while_it_runs;
drop function public.b189_while_it_runs();
\else
\echo '0184 suite: this session is not a superuser, so the event triggers of the two "while it runs" cases are not made'
select pg_temp.note(:'b189_d', 'D2 ' || what, 'not run: no superuser', 'not run: no superuser') as b189_d
  from (values ('a bill written while it runs'), ('another commercial function changed while it runs')) cases(what) \gset
\endif

-- D3. With every precondition met it applies: nothing else in schema commercial changed (its tables' definitions and
-- rows, every other function), and a referred test is billed again.
savepoint apply;
set local role :"b189_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
\if :ERROR
rollback to savepoint apply;
\endif
reset role;
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' || ' | ' || pg_temp.made() as b189_applied,
       pg_temp.commercial_rest() as b189_rest_after \gset
select pg_temp.note(:'b189_d', 'D3 0184 as written applies on the bodies of 0159, 0162 and 0183',
  '00000 applied | ' || :'b189_after', :'b189_applied') as b189_d \gset
select pg_temp.note(:'b189_d', 'D3 nothing else in schema commercial changed (its tables'' rows, every other function)',
  :'b189_rest_before', :'b189_rest_after') as b189_d \gset
select pg_temp.work(21, 4, 'referrer', 'lab', 'LAB-RFA', 'Referred haemoglobin', 'routine') || ' | ' || pg_temp.billed(21)
  as b189_applied_hook \gset
select pg_temp.note(:'b189_d', 'D3 after it a referred test is billed', 'ok | lab own-bill 4 line lab',
  :'b189_applied_hook') as b189_d \gset
-- D4. A second run, and a run after a change to what it made.
savepoint second;
set local role :"b189_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint second;
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' as b189_second \gset
savepoint changed;
select pg_temp.outcome('grant execute on function commercial.bill_referral(uuid) to hid_ehr_runtime') as granted \gset
set local role :"b189_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint changed;
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' as b189_changed \gset
rollback to savepoint file_runs;
insert into pg_temp.b189_outcomes (name, expected, actual)
select noted->>0, noted->>1, noted->>2 from jsonb_array_elements(:'b189_d'::jsonb) with ordinality listed(noted, n) order by n;
select pg_temp.check_case('D4 a second run answers already applied', '55000 0184: already applied', :'b189_second');
select pg_temp.check_case('D4 a run after the referral helper is granted to a runtime: not in the reviewed state',
  '55000 0184: a function 0184 makes, or a body as 0184 leaves it, is there, but not all of 0184 (the grants '
  || '(commercial.bill_referral(uuid))); not in the reviewed state; nothing applied', :'b189_changed');
select pg_temp.check_case('D the state after the rolled-back runs is the migrated one', :'b189_after', pg_temp.made());

-- The report.
do $report$
declare
  failed text;
  total integer;
begin
  select count(*) into total from pg_temp.b189_outcomes;
  select string_agg(format(E'  %s\n    expected [%s]\n    got      [%s]', name, expected, actual), E'\n' order by seq)
    into failed from pg_temp.b189_outcomes where expected is distinct from actual;
  if failed is not null then
    raise exception E'0184 billing referred tests suite: % of % cases failed:\n%',
      (select count(*) from pg_temp.b189_outcomes where expected is distinct from actual), total, failed;
  end if;
  raise notice '0184 billing referred tests suite: all % cases passed', total;
end
$report$;

rollback;

-- Rolled back, the fixtures and commands still leave dead rows in small tables, past autovacuum's threshold; autovacuum
-- would then take SHARE UPDATE EXCLUSIVE on them while a later suite runs a migration file as written, whose NOWAIT
-- lock step refuses at once when its transaction already holds strong locks (as the 0181 suite says). So they are
-- vacuumed here, in this session (a role that may not vacuum a table gets a warning and goes on).
vacuum auth.accounts, auth.account_roles, identity.staff, identity.staff_facility_memberships, identity.organizations,
  identity.facilities, identity.purpose_of_use_codes, identity.patients, identity.own_work_patients, ehr.visit_queue,
  ehr.encounters, ehr.lab_requests, ehr.order_routes, ehr.catalog_versions, ehr.catalog_lab_tests, lab.work_items,
  audit.events, commercial.payment_settings, commercial.facility_hmos, commercial.tills, commercial.catalogue_items,
  commercial.catalogue_item_prices, commercial.catalogue_events, commercial.commands, commercial.number_counters,
  commercial.unpriced_code_hits, commercial.till_days, commercial.bills, commercial.bill_lines, commercial.bill_events,
  commercial.payments, commercial.hmo_covers;

\if :b189_dblink_create
\if :b189_dblink_available
drop extension dblink;
\endif
\endif
