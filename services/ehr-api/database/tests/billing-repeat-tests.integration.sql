\set ON_ERROR_STOP on
-- 0187 (a test done again because it gave no result is not charged a second time). Rollback-only. Fictional data only:
-- uuid prefix b187, .invalid addresses, Health IDs HID-RP..., fictional lab codes LAB-RP*.
--   A. As migrated: the six functions are executable by no runtime, and the new triggers run before 0162's.
--   B. What counts as "gave no result": each state of a request's samples and results.
--   C. Where the charge goes over, and what stays with it: money, an HMO's cover, a waiver, a note, the payer, a
--      visit's other charges; what the bill's history and the audit say; and pay-before.
--   F. Where payment comes first: an emergency's repeat never waits for the bill its charge stands on, through the
--      laboratory's own "sample taken"; every other one waits as the first one did.
--   G. Billed once: the first test can't be billed by hand after its charge went over.
--   D. Where it doesn't: another test, patient, laboratory or referring facility, an old charge, one that staff took
--      off, a cancelled bill, a second repeat.
--   E. The file as written: run again, on a changed hook, and while a table is busy.
-- The work items are written as the acceptance writes them, in the session of a member with access, so that row
-- security decides what the hook may read, as in production; only 0086's validator is off for this transaction.
select exists (select 1 from pg_available_extensions where name = 'dblink') as b187_dblink_available,
       not exists (select 1 from pg_extension where extname = 'dblink') as b187_dblink_create \gset
\if :b187_dblink_available
\if :b187_dblink_create
create extension dblink with schema public;
\endif
\endif
-- Runs the file as written, as the runner runs it inside its transaction, and keeps what it answered. The line before
-- each run turns ON_ERROR_STOP off (this suite goes on), this macro turns it on for the file's own lines.
\set run0187 '\\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\set ON_ERROR_STOP on \\ir ../migrations/0187_billing_repeat_tests.sql'

begin;
set local timezone = 'UTC';
select pg_get_userbyid(relowner) as b187_owner from pg_class where oid = 'commercial.bills'::regclass \gset
-- Everything of the file taken away, so that it can run again (its own undo is one trigger, see E2).
create function pg_temp.take_back() returns void language plpgsql as $f$
begin
  drop trigger if exists zy_billing_repeat_test on lab.work_items;
  drop trigger zy_billing_repeat_goes_first on lab.specimens;
  drop trigger zy_billing_repeat_billed_once on commercial.bill_lines;
  drop function commercial.hook_lab_repeat_test();
  drop function commercial.hook_lab_repeat_goes_first();
  drop function commercial.hook_lab_repeat_billed_once();
  drop function commercial.lab_repeat_never_waits(uuid, uuid);
  drop function commercial.lab_repeat_line(uuid, uuid, uuid, text, text, uuid);
  drop function commercial.lab_work_without_result(uuid);
end
$f$;
-- E (first, while this transaction holds no strong lock): another session reads the bills' history for a long time.
\if :b187_dblink_available
select public.dblink_connect('b187_holder',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_exec('b187_holder', 'begin') as began \gset
select public.dblink_exec('b187_holder', 'lock table commercial.bill_events in access share mode') as holding \gset
savepoint busy;
select pg_temp.take_back() \g /dev/null
set local role :"b187_owner";
\set ON_ERROR_STOP off
:run0187
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint busy;
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' as b187_busy \gset
select public.dblink_exec('b187_holder', 'rollback') as ended \gset
select public.dblink_disconnect('b187_holder') as disconnected \gset
\endif
create temporary table b187_outcomes (seq serial, name text primary key, expected text not null, actual text)
  on commit drop;
create function pg_temp.check_case(case_name text, expected text, actual text) returns void language sql as $f$
  insert into pg_temp.b187_outcomes (name, expected, actual) values (case_name, expected, coalesce(actual, '(null)'))
$f$;
-- After an ownership transfer, the owner policies name the old owner: re-pointed here, as the referred tests' suite does.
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
-- And the definer functions read the platform's switches as on any build the runner made (as other suites do).
alter table platform.control_settings no force row level security;

-- A. As migrated.
select pg_temp.check_case('A1 the six functions: the billing owner''s, executable by no one else, only the hooks SECURITY DEFINER',
  'commercial.hook_lab_repeat_billed_once() t t 0, commercial.hook_lab_repeat_goes_first() t t 0, '
  || 'commercial.hook_lab_repeat_test() t t 0, commercial.lab_repeat_line(uuid,uuid,uuid,text,text,uuid) f t 0, '
  || 'commercial.lab_repeat_never_waits(uuid,uuid) f t 0, commercial.lab_work_without_result(uuid) f t 0',
  (select string_agg(format('%s %s %s %s', proc.oid::regprocedure, proc.prosecdef,
            proc.proowner = (select relowner from pg_class where oid = 'commercial.bills'::regclass),
            (select count(*) from aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
              where acl.grantee <> proc.proowner)), ', ' order by proc.oid::regprocedure::text)
     from pg_proc proc where proc.pronamespace = 'commercial'::regnamespace
      and (proc.proname ~ 'repeat' or proc.proname = 'lab_work_without_result')));
select pg_temp.check_case('A2 the new hooks run before the ones that make a charge and ask for payment',
  'commercial.bill_lines zy_billing_repeat_billed_once 7, lab.specimens zy_billing_repeat_goes_first 19, '
  || 'lab.specimens zz_billing_collect_gate 19, lab.work_items zy_billing_repeat_test 5, lab.work_items zz_billing_lab_work_item 5',
  (select string_agg(format('%s %s %s', tgrelid::regclass, tgname, tgtype), ', ' order by tgrelid::regclass::text, tgname) from pg_trigger
    where tgrelid in ('lab.work_items'::regclass, 'lab.specimens'::regclass, 'commercial.bill_lines'::regclass)
      and tgname ~ '^z[yz]_billing' and tgenabled = 'O'));

-- Fictional places: a laboratory that uses billing (L), a second one (M), two hospitals that refer tests (R, S).
set local session_replication_role = replica;
insert into identity.purpose_of_use_codes (code, display, source_system) values
  ('direct-care', 'Direct patient care', 'billing-repeat-suite'),
  ('healthcare-operations', 'Healthcare operations', 'billing-repeat-suite')
  on conflict (code) do update set active = true;
create function pg_temp.u(kind integer, n integer) returns uuid language sql immutable as $f$
  select format('b187%s-0000-4000-8000-%s', lpad(kind::text, 4, '0'), lpad(n::text, 12, '0'))::uuid
$f$;
create temporary table b187_place (key text primary key, n integer not null, name text not null) on commit drop;
insert into b187_place values ('L', 1, 'Repeat Lab'), ('M', 2, 'Repeat Second Lab'), ('R', 3, 'Repeat Hospital'),
  ('S', 4, 'Repeat Second Hospital');
insert into identity.organizations (id, name, slug, source_system)
select pg_temp.u(1, n), name, 'billing-repeat-' || n, 'hid' from b187_place;
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
select pg_temp.u(2, n), pg_temp.u(1, n), name, 'REPEAT-' || n, 'Africa/Lagos', true, 'verified' from b187_place;
create temporary table b187_member (n integer primary key, place integer not null, role_code text not null) on commit drop;
insert into b187_member values (11, 1, 'admin'), (12, 1, 'billing_officer'), (13, 1, 'doctor'), (14, 1, 'lab'), (21, 2, 'admin'),
  (23, 2, 'doctor'), (33, 3, 'doctor'), (43, 4, 'doctor');
insert into auth.accounts (id, subject, email, display_name, status)
select pg_temp.u(3, n), 'synthetic:billing-repeat-' || n, 'billing-repeat-' || n || '@example.invalid', 'Repeat Staff ' || n, 'active'
  from b187_member;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select pg_temp.u(4, n), pg_temp.u(3, n), 'Repeat Staff ' || n, 'billing-repeat-' || n || '@example.invalid', 'verified', role_code
  from b187_member;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id, membership_role,
  app_role, is_primary, active)
select pg_temp.u(5, n), pg_temp.u(4, n), pg_temp.u(3, n), pg_temp.u(1, place), pg_temp.u(2, place), role_code, role_code, true, true
  from b187_member;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select gen_random_uuid(), pg_temp.u(3, n), role_code, 'facility', pg_temp.u(5, n), pg_temp.u(2, place), 'Synthetic billing repeat suite'
  from b187_member;
-- A hundred and twenty patients, so that no case meets another one's charges; the doctors at L and M have access to them all.
insert into identity.patients (id, hid_code, first_name, last_name, full_name, gender, dob, status, source_system)
select pg_temp.u(6, n), 'HID-RP' || translate(lpad(n::text, 4, '0'), '0123456789', 'ABCDEFGHJK'), 'Repeat', 'Person', 'Repeat Person',
       'female', date '1990-01-02', 'active', 'hid' from generate_series(1, 120) n;
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope,
  purpose_of_use, status, reason, starts_at, expires_at)
select gen_random_uuid(), pg_temp.u(6, patient.n), pg_temp.u(4, member.n), pg_temp.u(3, member.n), pg_temp.u(5, member.n), pg_temp.u(2, member.place),
       'write_records', 'direct-care', 'active', 'Fictional access for the suite', clock_timestamp() - interval '1 hour',
       clock_timestamp() + interval '1 day'
  from generate_series(1, 120) patient(n) cross join b187_member member where member.n in (13, 23);
insert into ehr.visit_queue (id, facility_id, patient_id, queue_day, stage, check_in_basis, checked_in_by_account_id,
  checked_in_by_membership_id, checked_in_at, stage_changed_at, updated_by_membership_id)
select pg_temp.u(7, n), pg_temp.u(2, 1), pg_temp.u(6, n), commercial.lagos_day(clock_timestamp()), 'waiting', 'search',
       pg_temp.u(3, 12), pg_temp.u(5, 12), clock_timestamp(), clock_timestamp(), pg_temp.u(5, 12) from unnest(array[20, 62]) n;
insert into ehr.catalog_versions (id, kind, version, file_sha256, approval_reference, approvals_sha256, approved_at,
  loaded_at, active, sealed, attribution)
values (pg_temp.u(12, 1), 'lab_test', 'billing-repeat-suite-1', repeat('c', 64), 'billing-repeat-suite', repeat('c', 64),
        clock_timestamp(), clock_timestamp(), true, true, array['fictional']);
insert into ehr.catalog_lab_tests (version_id, list_id, code_system, code, display, other_names, category, source, withdrawn)
values (pg_temp.u(12, 1), 'LAB-8701', 'HID-LAB', 'LAB-RPA', 'Repeat blood count', '', 'haematology', 'fictional', false),
       (pg_temp.u(12, 1), 'LAB-8702', 'HID-LAB', 'LAB-RPB', 'Repeat malaria smear', '', 'parasitology', 'fictional', false);
set local session_replication_role = origin;
alter table lab.work_items disable trigger lab_work_item_validate;

create temporary table b187_saved (label text primary key, value jsonb) on commit drop;
create function pg_temp.as_member(wanted integer, purpose text) returns void language sql as $f$
  select set_config('app.actor_subject', 'synthetic:billing-repeat-' || wanted, true),
    set_config('app.membership_id', pg_temp.u(5, wanted)::text, true),
    set_config('app.facility_id', (select pg_temp.u(2, place)::text from pg_temp.b187_member where n = wanted), true),
    set_config('app.correlation_id', 'billing-repeat-suite-' || wanted || '-' || (random() * 1e9)::bigint, true),
    set_config('app.purpose_of_use', purpose, true);
$f$;
-- One command as the EHR runtime in member n's session; the answer is kept under a label.
create function pg_temp.ehr(saved_as text, n integer, statement text) returns text language plpgsql as $f$
declare
  answer jsonb;
begin
  perform pg_temp.as_member(n, 'healthcare-operations');
  set local role hid_ehr_runtime;
  execute statement into answer;
  reset role;
  insert into pg_temp.b187_saved as saved (label, value) values (saved_as, answer)
    on conflict on constraint b187_saved_pkey do update set value = excluded.value;
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
create function pg_temp.v(wanted text) returns jsonb language sql volatile as $f$
  select saved.value from pg_temp.b187_saved saved where saved.label = wanted
$f$;
create function pg_temp.k(label text) returns text language sql volatile as $f$
  select quote_literal('k' || md5(label || clock_timestamp()::text || random()::text)) || ', ' || quote_literal(repeat(md5(label), 2))
$f$;
-- Lab work item n of a test of patient p: ordered at the laboratory itself, or at another place and sent by a route.
create function pg_temp.work(n integer, p integer, code text default 'LAB-RPA', priority text default 'routine',
  ordering text default 'L', receiving text default 'L') returns text language plpgsql as $f$
declare
  sends integer := (select place.n from pg_temp.b187_place place where place.key = ordering);
  takes integer := (select place.n from pg_temp.b187_place place where place.key = receiving);
  routed boolean := ordering <> receiving;
  orderer integer := sends * 10 + 3;
  taker integer := case when routed then 14 else orderer end;
  list text := case when code ~ ':' then split_part(code, ':', 1) when code is not null then 'HID-LAB' end;
begin
  code := regexp_replace(code, '^.*:', '');
  perform set_config('session_replication_role', 'replica', true);
  insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type, status, started_at)
  values (pg_temp.u(8, n), pg_temp.u(6, p), pg_temp.u(2, sends), pg_temp.u(3, orderer), pg_temp.u(5, orderer), 'ambulatory',
    'in_progress', clock_timestamp());
  insert into ehr.lab_requests (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
    test_code_system, test_code, test_display, status, priority)
  values (pg_temp.u(9, n), pg_temp.u(8, n), pg_temp.u(6, p), pg_temp.u(2, sends), pg_temp.u(3, orderer), pg_temp.u(5, orderer),
    list, code, 'Repeat test', 'active', priority);
  if routed then
    insert into ehr.order_routes (id, kind, patient_id, ordering_organization_id, ordering_facility_id,
      source_lab_request_id, source_encounter_id, source_order_version, receiving_organization_id,
      receiving_facility_id, state, sent_by_account_id, sent_by_membership_id, created_at, respond_by,
      patient_agreement, attestation_text_version, attested_by_name, attested_receiving_facility_name,
      orderer_account_id, orderer_membership_id, orderer_name, test_code_system, test_code, test_display, priority,
      requested_at, accepted_at, accepted_by_account_id, accepted_by_membership_id, accept_idempotency_key,
      accept_request_sha256, lab_work_item_id, writes_end_at, access_ends_at, idempotency_key, request_sha256, correlation_id)
    values (pg_temp.u(10, n), 'lab_request', pg_temp.u(6, p), pg_temp.u(1, sends), pg_temp.u(2, sends), pg_temp.u(9, n),
      pg_temp.u(8, n), 1, pg_temp.u(1, takes), pg_temp.u(2, takes), 'accepted', pg_temp.u(3, orderer), pg_temp.u(5, orderer),
      now(), now() + interval '168 hours', 'clinician_attested', 'billing-repeat-suite', 'Referring Doctor', 'Repeat Lab',
      pg_temp.u(3, orderer), pg_temp.u(5, orderer), 'Referring Doctor', 'HID-LAB', code, 'Repeat test', priority, now(), now(),
      pg_temp.u(3, taker), pg_temp.u(5, taker), 'billing-repeat-accept-' || lpad(n::text, 6, '0'), repeat('a', 64),
      pg_temp.u(11, n), now() + interval '10 days', now() + interval '20 days', 'billing-repeat-route-' || lpad(n::text, 6, '0'),
      repeat('b', 64), 'billing-repeat-route-' || n);
  end if;
  perform set_config('session_replication_role', 'origin', true);
  perform pg_temp.as_member(taker, 'direct-care');
  insert into lab.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_order_id,
    source_ehr_order_version, source_encounter_id, status, priority, test_code_system, test_code, test_name,
    requested_by, requested_at, accepted_by, accepted_by_membership_id, accepted_at, idempotency_key, request_sha256,
    correlation_id, order_route_id)
  values (pg_temp.u(11, n), pg_temp.u(6, p), pg_temp.u(2, takes), pg_temp.u(2, sends), pg_temp.u(9, n), 1, pg_temp.u(8, n), 'accepted',
    priority, list, code, 'Repeat test', pg_temp.u(3, orderer), clock_timestamp(),
    pg_temp.u(3, taker), pg_temp.u(5, taker), clock_timestamp(), 'billing-repeat-work-' || lpad(n::text, 6, '0'),
    repeat('c', 64), 'billing-repeat-work-' || n, case when routed then pg_temp.u(10, n) end);
  return 'ok';
exception when others then
  perform set_config('session_replication_role', 'origin', true);
  return sqlstate || ' ' || sqlerrm;
end
$f$;
-- The samples of work item n, one letter each in order: w waited for, t taken, r received, x rejected, c cancelled,
-- e entered in error; and the tests' results: "2:released" is the result of the second sample, "1:withdrawn",
-- "1:entered", "1:started", "1:failed", "1:cancelled" (a run with no result), "1:corrected" (a newer version than the released one waits), "1:withdrawn-later" (released in version 2,
-- withdrawn in version 1).
create function pg_temp.lab(n integer, samples text, variadic results text[] default array[]::text[]) returns void
language plpgsql as $f$
declare
  item lab.work_items%rowtype;
  i integer;
  letter text;
  wanted text;
  base integer;
  versions integer;
begin
  select * into item from lab.work_items where id = pg_temp.u(11, n);
  perform set_config('session_replication_role', 'replica', true);
  insert into lab.accessions (id, work_item_id, patient_id, facility_id, priority, created_by, created_by_membership_id,
    idempotency_key, request_sha256, correlation_id)
  values (pg_temp.u(13, n), item.id, item.patient_id, item.facility_id, item.priority, item.accepted_by, item.accepted_by_membership_id,
    'billing-repeat-accession-' || n, repeat('d', 64), 'billing-repeat-accession-' || n);
  for i in 1 .. length(samples) loop
    letter := substr(samples, i, 1);
    insert into lab.specimen_requirements (id, accession_id, patient_id, facility_id, ordinal, specimen_type)
    values (pg_temp.u(18, n * 10 + i), pg_temp.u(13, n), item.patient_id, item.facility_id, i, 'blood');
    insert into lab.specimens (id, requirement_id, accession_id, patient_id, facility_id, collection_ordinal, specimen_type, status,
      collected_at, collected_by, collected_by_membership_id, received_at, received_by, received_by_membership_id,
      rejected_at, rejected_by, rejected_by_membership_id, rejection_reason)
    values (pg_temp.u(14, n * 10 + i), pg_temp.u(18, n * 10 + i), pg_temp.u(13, n), item.patient_id, item.facility_id, 1, 'blood',
      case letter when 'w' then 'required' when 't' then 'collected' when 'r' then 'received' when 'x' then 'rejected'
                  when 'c' then 'cancelled' else 'entered_in_error' end,
      case when letter in ('t', 'r', 'x') then now() end, case when letter in ('t', 'r', 'x') then item.accepted_by end,
      case when letter in ('t', 'r', 'x') then item.accepted_by_membership_id end,
      case when letter = 'r' then now() end, case when letter = 'r' then item.accepted_by end,
      case when letter = 'r' then item.accepted_by_membership_id end,
      case when letter = 'x' then now() end, case when letter = 'x' then item.accepted_by end,
      case when letter = 'x' then item.accepted_by_membership_id end, case when letter = 'x' then 'Haemolysed' end);
  end loop;
  foreach wanted in array results loop
    i := split_part(wanted, ':', 1)::integer;
    base := n * 100 + i * 10 + array_position(results, wanted);
    versions := case when wanted ~ 'corrected|later' then 2 else 1 end;
    insert into lab.work_item_requested_tests (id, work_item_id, facility_id, patient_id, ordinal, name)
    values (pg_temp.u(15, base), item.id, item.facility_id, item.patient_id, array_position(results, wanted), 'Part');
    insert into lab.test_executions (id, accession_id, specimen_id, requested_test_id, patient_id, facility_id, started_by,
      started_by_membership_id, started_at, idempotency_key, request_sha256, correlation_id)
    values (pg_temp.u(16, base), pg_temp.u(13, n), pg_temp.u(14, n * 10 + i), pg_temp.u(15, base), item.patient_id, item.facility_id,
      item.accepted_by, item.accepted_by_membership_id, now(), 'billing-repeat-execution-' || base, repeat('e', 64),
      'billing-repeat-execution-' || base);
    if wanted ~ ':(failed|cancelled)$' then
      update lab.test_executions set status = split_part(wanted, ':', 2) where id = pg_temp.u(16, base);
    end if;
    continue when wanted ~ ':(started|failed|cancelled)$';
    insert into lab.results (id, execution_id, patient_id, facility_id, current_version, created_by, created_by_membership_id)
    values (pg_temp.u(17, base), pg_temp.u(16, base), item.patient_id, item.facility_id, versions, item.accepted_by,
      item.accepted_by_membership_id);
    if wanted !~ ':entered$' then
      insert into lab.result_releases (id, verification_id, result_id, execution_id, patient_id, facility_id, result_version,
        released_by, released_by_membership_id, released_at, reason, idempotency_key, request_sha256, correlation_id)
      select gen_random_uuid(), gen_random_uuid(), pg_temp.u(17, base), pg_temp.u(16, base), item.patient_id, item.facility_id, version,
        item.accepted_by, item.accepted_by_membership_id, now(), 'Checked', format('billing-repeat-release-%s-%s', base, version),
        repeat('f', 64), 'billing-repeat-release-' || base
        from generate_series(1, case when wanted ~ 'corrected' then 1 else versions end) version;
    end if;
    if wanted ~ 'withdrawn' then
      insert into lab.result_invalidations (id, result_id, execution_id, patient_id, facility_id, result_version, disposition,
        actor_id, actor_membership_id, reason, idempotency_key, request_sha256, correlation_id)
      values (gen_random_uuid(), pg_temp.u(17, base), pg_temp.u(16, base), item.patient_id, item.facility_id, 1, 'entered_in_error',
        item.accepted_by, item.accepted_by_membership_id, 'Wrong sample tested', 'billing-repeat-withdrawal-' || base,
        repeat('a', 64), 'billing-repeat-withdrawal-' || base);
    end if;
  end loop;
  perform set_config('session_replication_role', 'origin', true);
end
$f$;
-- A patient's charges at L, oldest first: "1>7 unpaid 1500" is a live line on the patient's first bill, for work item 7.
create function pg_temp.charges(p integer) returns text language sql volatile as $f$
  select coalesce(string_agg(format('%s>%s %s %s', charge.bill_no, charge.work_no, charge.status, charge.due), ' | '
           order by charge.bill_no, charge.work_no), 'none')
    from (select dense_rank() over (order by bill.created_at, bill.id) as bill_no, right(line.work_item_id::text, 4)::integer as work_no,
                 bill.status, bill.due_kobo / 100 as due
            from commercial.bill_lines line join commercial.bills bill on bill.id = line.bill_id
           where bill.patient_id = pg_temp.u(6, p) and line.work_item_kind = 'lab' and not line.cancelled) charge
$f$;
create function pg_temp.bill_of(n integer) returns uuid language sql volatile as $f$
  select line.bill_id from commercial.bill_lines line
   where line.work_item_kind = 'lab' and line.work_item_id = pg_temp.u(11, n) and not line.cancelled
$f$;
create function pg_temp.line_of(n integer) returns uuid language sql volatile as $f$
  select line.id from commercial.bill_lines line
   where line.work_item_kind = 'lab' and line.work_item_id = pg_temp.u(11, n) and not line.cancelled
$f$;
create function pg_temp.version_of(n integer) returns bigint language sql volatile as $f$
  select row_version from commercial.bills where id = pg_temp.bill_of(n)
$f$;
create function pg_temp.pay(n integer, payment text) returns text language sql as $f$
  select pg_temp.ehr('pay:' || n, 12, format('select commercial.payment_record(%L, %L, %s, %s)', pg_temp.bill_of(n), payment,
    pg_temp.version_of(n), pg_temp.k('pay')))
$f$;
-- Pay-before, as the collection gate asks it.
create function pg_temp.gate(n integer) returns text language plpgsql as $f$
declare
  answer text;
begin
  perform pg_temp.as_member(13, 'direct-care');
  execute format('set local role %I', (select pg_get_userbyid(relowner) from pg_class where oid = 'commercial.bills'::regclass));
  answer := coalesce(commercial.pay_before_refusal(pg_temp.u(2, 1), 'lab', pg_temp.u(11, n)), 'may be taken');
  reset role;
  return answer;
end
$f$;
-- A visit of patient p at L, number n of theirs: open, or closed today or n days ago; and its triage.
create function pg_temp.visit(p integer, n integer, triage integer, closed_days integer default null) returns void language plpgsql as $f$
declare
  at_time timestamptz := clock_timestamp() - make_interval(days => coalesce(closed_days, 0));
begin
  perform set_config('session_replication_role', 'replica', true);
  insert into ehr.visit_queue (id, facility_id, patient_id, queue_day, stage, triage_level, check_in_basis, checked_in_by_account_id,
    checked_in_by_membership_id, checked_in_at, stage_changed_at, updated_by_membership_id, closed_at)
  values (pg_temp.u(7, p * 10 + n), pg_temp.u(2, 1), pg_temp.u(6, p), commercial.lagos_day(at_time),
    case when closed_days is null then 'waiting' else 'finished' end, triage, 'search', pg_temp.u(3, 12), pg_temp.u(5, 12), at_time,
    at_time, pg_temp.u(5, 12), case when closed_days is not null then at_time end);
  perform set_config('session_replication_role', 'origin', true);
end
$f$;
create function pg_temp.close_visit(p integer, n integer) returns void language plpgsql as $f$
begin
  perform set_config('session_replication_role', 'replica', true);
  update ehr.visit_queue set stage = 'finished', closed_at = clock_timestamp() where id = pg_temp.u(7, p * 10 + n);
  perform set_config('session_replication_role', 'origin', true);
end
$f$;
-- "Sample taken" for work item n, as the laboratory writes it, with its gate; and what its bill is after it.
create function pg_temp.take(n integer) returns text language plpgsql as $f$
declare
  answer text := 'taken';
begin
  if not exists (select 1 from lab.accessions where id = pg_temp.u(13, n)) then perform pg_temp.lab(n, 'w'); end if;
  perform pg_temp.as_member(13, 'direct-care');
  begin
    update lab.specimens set status = 'collected', collected_at = now(), collected_by = pg_temp.u(3, 13),
      collected_by_membership_id = pg_temp.u(5, 13), row_version = row_version + 1
     where id = pg_temp.u(14, n * 10 + 1);
  exception when others then answer := sqlerrm;
  end;
  return answer || (select format(', %s %s%s', bill.status, bill.due_kobo / 100, coalesce(', ' || bill.deferred_note, ''))
                      from commercial.bills bill where bill.id = pg_temp.bill_of(n));
end
$f$;
-- A first test of patient p with these samples and results, and the same test ordered again: what is charged then.
create function pg_temp.again(p integer, samples text, variadic results text[] default array[]::text[]) returns text
language plpgsql volatile as $f$
declare
  first text := pg_temp.work(p * 10 + 1, p);
begin
  if samples is not null then perform pg_temp.lab(p * 10 + 1, samples, variadic results); end if;
  return first || ' ' || pg_temp.work(p * 10 + 2, p) || ': ' || pg_temp.charges(p);
end
$f$;

select pg_temp.check_case('0 the laboratory''s settings, price list and till day', 'ok ok ok ok ok ok',
  pg_temp.ehr('settings', 11, format('select commercial.settings_put(%L, 0, true, false, %s)',
    '{"wherePaid":"cashier","methods":["cash","pos","transfer","hmo","waiver"],"payBefore":{"pharmacy":false,"lab":true},"allowDeferredFor":["emergency"],"transferAccount":null,"hmos":[{"name":"Fictional HMO"}],"tills":[],"dayCloseBy":"facility","receiptFooter":null,"checkInChargeItemId":null}',
    pg_temp.k('settings')))
  || ' ' || pg_temp.ehr('a', 11, format('select commercial.catalogue_create(%L, %s)',
    '{"kind":"lab_test","name":"Repeat blood count","nationalCodeSystem":"HID-LAB","nationalCode":"LAB-RPA","prices":{"cashKobo":150000,"hmo":[]}}', pg_temp.k('a')))
  || ' ' || pg_temp.ehr('b', 11, format('select commercial.catalogue_create(%L, %s)',
    '{"kind":"lab_test","name":"Repeat malaria smear","nationalCodeSystem":"HID-LAB","nationalCode":"LAB-RPB","prices":{"cashKobo":90000,"hmo":[]}}', pg_temp.k('b')))
  || ' ' || pg_temp.ehr('settings-m', 21, format('select commercial.settings_put(%L, 0, true, false, %s)',
    '{"wherePaid":"cashier","methods":["cash"],"payBefore":{"pharmacy":false,"lab":true},"allowDeferredFor":["emergency"],"transferAccount":null,"hmos":[],"tills":[],"dayCloseBy":"facility","receiptFooter":null,"checkInChargeItemId":null}', pg_temp.k('m')))
  || ' ' || pg_temp.ehr('a-m', 21, format('select commercial.catalogue_create(%L, %s)',
    '{"kind":"lab_test","name":"Repeat blood count","nationalCodeSystem":"HID-LAB","nationalCode":"LAB-RPA","prices":{"cashKobo":150000,"hmo":[]}}', pg_temp.k('am')))
  || ' ' || pg_temp.ehr('day', 12, format('select commercial.day_open(null, 0, %s)', pg_temp.k('day'))));

-- B. What counts as "gave no result". Charged once: "1>12"; twice: "1>11 … | 2>12 …".
select pg_temp.check_case('B1 the sample was rejected: one charge, for the new request', 'ok ok: 1>12 unpaid 1500', pg_temp.again(1, 'x'));
select pg_temp.check_case('B2 nothing happened yet (no sample asked for): two charges', 'ok ok: 1>21 unpaid 1500 | 2>22 unpaid 1500', pg_temp.again(2, null));
select pg_temp.check_case('B3 a sample is waited for: two', 'ok ok: 1>31 unpaid 1500 | 2>32 unpaid 1500', pg_temp.again(3, 'w'));
select pg_temp.check_case('B4 taken: two', 'ok ok: 1>41 unpaid 1500 | 2>42 unpaid 1500', pg_temp.again(4, 't'));
select pg_temp.check_case('B5 received: two', 'ok ok: 1>51 unpaid 1500 | 2>52 unpaid 1500', pg_temp.again(5, 'r'));
select pg_temp.check_case('B6 one rejected and another waited for: two', 'ok ok: 1>61 unpaid 1500 | 2>62 unpaid 1500', pg_temp.again(6, 'xw'));
select pg_temp.check_case('B7 one rejected and another received: two', 'ok ok: 1>71 unpaid 1500 | 2>72 unpaid 1500', pg_temp.again(7, 'xr'));
select pg_temp.check_case('B8 one rejected, one cancelled, one entered in error: one', 'ok ok: 1>82 unpaid 1500', pg_temp.again(8, 'xce'));
select pg_temp.check_case('B9 only cancelled or entered in error, nobody rejected one: two', 'ok ok: 1>91 unpaid 1500 | 2>92 unpaid 1500', pg_temp.again(9, 'ce'));
select pg_temp.check_case('B10 a result is released: two', 'ok ok: 1>101 unpaid 1500 | 2>102 unpaid 1500', pg_temp.again(10, 'r', '1:released'));
select pg_temp.check_case('B11 a result is typed in, not released: two', 'ok ok: 1>111 unpaid 1500 | 2>112 unpaid 1500', pg_temp.again(11, 'r', '1:entered'));
select pg_temp.check_case('B12 the result was withdrawn: one', 'ok ok: 1>122 unpaid 1500', pg_temp.again(12, 'r', '1:withdrawn'));
select pg_temp.check_case('B13 withdrawn, and a newer version of it released: withdrawn for good, one', 'ok ok: 1>132 unpaid 1500', pg_temp.again(13, 'r', '1:withdrawn-later'));
select pg_temp.check_case('B14 withdrawn, and another sample still has work: two', 'ok ok: 1>141 unpaid 1500 | 2>142 unpaid 1500', pg_temp.again(14, 'rr', '1:withdrawn'));
select pg_temp.check_case('B15 withdrawn, and another sample was rejected: one', 'ok ok: 1>152 unpaid 1500', pg_temp.again(15, 'rx', '1:withdrawn'));
select pg_temp.check_case('B16 one part withdrawn, another part of the same request released: two', 'ok ok: 1>161 unpaid 1500 | 2>162 unpaid 1500', pg_temp.again(16, 'rr', '1:withdrawn', '2:released'));
select pg_temp.check_case('B17 a part released, the other part''s sample rejected: two', 'ok ok: 1>171 unpaid 1500 | 2>172 unpaid 1500', pg_temp.again(17, 'rx', '1:released'));
select pg_temp.check_case('B18 a released result is being corrected: two', 'ok ok: 1>181 unpaid 1500 | 2>182 unpaid 1500', pg_temp.again(18, 'r', '1:corrected'));
select pg_temp.check_case('B19 two tests on one sample, one withdrawn and one released: two', 'ok ok: 1>511 unpaid 1500 | 2>512 unpaid 1500', pg_temp.again(51, 'r', '1:withdrawn', '1:released'));
select pg_temp.check_case('B20 the other one typed in: two', 'ok ok: 1>521 unpaid 1500 | 2>522 unpaid 1500', pg_temp.again(52, 'r', '1:withdrawn', '1:entered'));
select pg_temp.check_case('B21 the other one started: two', 'ok ok: 1>531 unpaid 1500 | 2>532 unpaid 1500', pg_temp.again(53, 'r', '1:withdrawn', '1:started'));
select pg_temp.check_case('B22 the other one being corrected: two', 'ok ok: 1>541 unpaid 1500 | 2>542 unpaid 1500', pg_temp.again(54, 'r', '1:withdrawn', '1:corrected'));
select pg_temp.check_case('B23 both withdrawn: one', 'ok ok: 1>552 unpaid 1500', pg_temp.again(55, 'r', '1:withdrawn', '1:withdrawn-later'));
select pg_temp.check_case('B24 withdrawn, and another sample is waited for: two', 'ok ok: 1>561 unpaid 1500 | 2>562 unpaid 1500', pg_temp.again(56, 'rw', '1:withdrawn'));
select pg_temp.check_case('B25 withdrawn, and another sample is taken: two', 'ok ok: 1>571 unpaid 1500 | 2>572 unpaid 1500', pg_temp.again(57, 'rt', '1:withdrawn'));
select pg_temp.check_case('B26 withdrawn, and a result of another sample is typed in: two', 'ok ok: 1>581 unpaid 1500 | 2>582 unpaid 1500', pg_temp.again(58, 'rr', '1:withdrawn', '2:entered'));
select pg_temp.check_case('B27 one rejected and another taken: two', 'ok ok: 1>591 unpaid 1500 | 2>592 unpaid 1500', pg_temp.again(59, 'xt'));
select pg_temp.check_case('B28 a released result whose sample was entered in error later: two', 'ok ok: 1>601 unpaid 1500 | 2>602 unpaid 1500', pg_temp.again(60, 'xe', '2:released'));
select pg_temp.check_case('B29 a test started on a sample that was rejected after all: one', 'ok ok: 1>612 unpaid 1500', pg_temp.again(61, 'x', '1:started'));
select pg_temp.check_case('B30 withdrawn, and a test was started on another sample before that one was rejected: one', 'ok ok: 1>652 unpaid 1500', pg_temp.again(65, 'rx', '1:withdrawn', '2:started'));
select pg_temp.check_case('B31 withdrawn, and a run of the other test on that sample failed: one', 'ok ok: 1>662 unpaid 1500', pg_temp.again(66, 'r', '1:withdrawn', '1:failed'));
select pg_temp.check_case('B32 or was cancelled: one', 'ok ok: 1>672 unpaid 1500', pg_temp.again(67, 'r', '1:withdrawn', '1:cancelled'));
select pg_temp.check_case('B33 a failed run is not a result, and its sample is still there: two', 'ok ok: 1>681 unpaid 1500 | 2>682 unpaid 1500', pg_temp.again(68, 'r', '1:failed'));

-- C. What stays with the charge.
select pg_temp.work(211, 21), pg_temp.lab(211, 'x') \g /dev/null
select pg_temp.pay(211, '{"method":"cash","amountKobo":150000}') as paid \gset
select pg_temp.version_of(211) as before_version, pg_temp.line_of(211) as first_line \gset
select pg_temp.work(212, 21) \g /dev/null
select pg_temp.check_case('C1 a paid test: no second charge, still paid, the same line, a new version of the bill',
  'ok 1>212 paid 0 | true true', :'paid' || ' ' || pg_temp.charges(21) || ' | ' || (pg_temp.line_of(212) = :'first_line') || ' '
  || (pg_temp.version_of(212) > :before_version));
select pg_temp.check_case('C2 and its new sample may be taken where payment comes first', 'may be taken', pg_temp.gate(212));
select pg_temp.check_case('C3 the bill''s history says it, by the system, with why',
  format('test-repeated by nobody {"why": "sample-rejected", "lineId": "%s", "visitId": null, "emergency": false, "workItemId": "%s", "fromWorkItemId": "%s"}',
    :'first_line', pg_temp.u(11, 212), pg_temp.u(11, 211)),
  (select format('%s by %s %s', kind, coalesce(membership_id::text, 'nobody'), details) from commercial.bill_events
    where bill_id = pg_temp.bill_of(212) order by created_at desc, id desc limit 1));
select pg_temp.check_case('C4 one audit row, the system''s, with the patient and ids alone',
  'system success bill t sample-rejected by system in hid-billing: by, fromWorkItemId, lineId, why, workItemId',
  (select string_agg(format('%s %s %s %s %s by %s in %s: %s', actor_type, outcome, resource_type, patient_id = pg_temp.u(6, 21), details->>'why',
            details->>'by', source_system, (select string_agg(key, ', ' order by key) from jsonb_object_keys(details) key)), ' + ')
     from audit.events where action = 'commercial.bill.test-repeated' and resource_id = pg_temp.bill_of(212)::text));
select pg_temp.check_case('C5 the line says so', 'Test done again, not charged again',
  (select note from commercial.bill_lines where id = :'first_line'));
select pg_temp.check_case('C6 the billing officer reads the bill as before, one line', 'ok 1 paid',
  pg_temp.ehr('read', 12, format('select commercial.bill_get(%L)', pg_temp.bill_of(212))) || ' '
  || jsonb_array_length(pg_temp.v('read')->'lines') || ' ' || (pg_temp.v('read')->>'status'));

select pg_temp.work(221, 22), pg_temp.lab(221, 'x'), pg_temp.work(222, 22) \g /dev/null
select pg_temp.check_case('C7 an unpaid test: still owed, once, and the new sample waits for that payment', '1>222 unpaid 1500 PAYMENT_REQUIRED',
  pg_temp.charges(22) || ' ' || pg_temp.gate(222));

select pg_temp.work(231, 23), pg_temp.lab(231, 'x') \g /dev/null
select pg_temp.ehr('hmo', 12, format('select commercial.bill_payer_set(%L, %L, %s, %s)', pg_temp.bill_of(231),
  jsonb_build_object('kind', 'hmo', 'hmoId', pg_temp.v('settings')->'hmos'->0->>'id', 'reference', 'REF-1'),
  pg_temp.version_of(231), pg_temp.k('payer'))) as payer \gset
select pg_temp.pay(231, jsonb_build_object('method', 'hmo', 'amountKobo', 100000, 'billLineId', pg_temp.line_of(231),
  'hmoId', pg_temp.v('settings')->'hmos'->0->>'id', 'reference', 'AP-1')::text) as cover \gset
select pg_temp.work(232, 23) \g /dev/null
select pg_temp.check_case('C8 an HMO''s cover stays with the charge, so the new sample may be taken', 'ok ok 1>232 part_paid 500 | 100000 | may be taken',
  :'payer' || ' ' || :'cover' || ' ' || pg_temp.charges(23) || ' | '
  || (select string_agg(cover.amount_kobo::text, ',') from commercial.hmo_covers cover where cover.bill_line_id = pg_temp.line_of(232)
       and cover.status = 'pending_claim') || ' | ' || pg_temp.gate(232));

select pg_temp.work(241, 24), pg_temp.lab(241, 'x') \g /dev/null
select pg_temp.pay(241, jsonb_build_object('method', 'waiver', 'amountKobo', 150000, 'billLineId', pg_temp.line_of(241),
  'reason', 'Free for this person')::text) as waived \gset
select pg_temp.work(242, 24) \g /dev/null
select pg_temp.check_case('C9 a waiver stays too', 'ok 1>242 paid 0 may be taken', :'waived' || ' ' || pg_temp.charges(24) || ' ' || pg_temp.gate(242));

-- A visit's bill with a fee on it: the other charge is not touched.
select pg_temp.work(201, 20), pg_temp.lab(201, 'x') \g /dev/null
select pg_temp.work(202, 20, 'LAB-RPB') \g /dev/null
select pg_temp.work(203, 20) \g /dev/null
select pg_temp.check_case('C10 on a visit''s bill: the other test keeps its charge, the total is the same', '1>202 unpaid 2400 | 1>203 unpaid 2400',
  pg_temp.charges(20));

select pg_temp.work(251, 25), pg_temp.lab(251, 'x') \g /dev/null
update commercial.bill_lines set note = 'Said at the desk' where id = pg_temp.line_of(251);
select pg_temp.work(252, 25) \g /dev/null
select pg_temp.check_case('C11 a note the line has already is kept', 'Said at the desk', (select note from commercial.bill_lines where id = pg_temp.line_of(252)));

-- A refund of the first one: it is owed again, once.
select pg_temp.work(261, 26), pg_temp.lab(261, 'x') \g /dev/null
select pg_temp.pay(261, '{"method":"cash","amountKobo":150000}') \g /dev/null
update commercial.payments set voided_at = clock_timestamp(), voided_by_membership_id = pg_temp.u(5, 11), void_reason = 'Given back again'
 where bill_id = pg_temp.bill_of(261);
select commercial.bill_recompute(pg_temp.bill_of(261)) \g /dev/null
select pg_temp.work(262, 26) \g /dev/null
select pg_temp.check_case('C12 what was given back is owed again, once', '1>262 unpaid 1500', pg_temp.charges(26));

-- Again and again.
select pg_temp.work(271, 27), pg_temp.lab(271, 'x'), pg_temp.work(272, 27), pg_temp.work(273, 27) \g /dev/null
select pg_temp.check_case('C13 one charge, one repeat: a second repeat at the same time is charged', '1>272 unpaid 1500 | 2>273 unpaid 1500', pg_temp.charges(27));
select pg_temp.work(281, 28), pg_temp.lab(281, 'x'), pg_temp.work(282, 28), pg_temp.lab(282, 'r', '1:withdrawn'), pg_temp.work(283, 28) \g /dev/null
select pg_temp.check_case('C14 the repeat gave no result either: the charge goes on', '1>283 unpaid 1500 | sample-rejected, result-withdrawn',
  pg_temp.charges(28) || ' | ' || (select string_agg(details->>'why', ', ' order by created_at, id) from commercial.bill_events
    where bill_id = pg_temp.bill_of(283) and kind = 'test-repeated'));
select pg_temp.work(291, 29), pg_temp.lab(291, 'x') \g /dev/null
set local session_replication_role = replica;
select set_config('app.facility_id', pg_temp.u(2, 1)::text, true) \g /dev/null
update commercial.bill_lines set created_at = clock_timestamp() - interval '20 days' where id = pg_temp.line_of(291);
update commercial.bills set created_at = clock_timestamp() - interval '20 days' where id = pg_temp.bill_of(291);
set local session_replication_role = origin;
select pg_temp.work(292, 29), pg_temp.lab(292, 'r', '1:released'), pg_temp.work(293, 29), pg_temp.lab(293, 'x'), pg_temp.work(294, 29) \g /dev/null
select pg_temp.check_case('C15 of the charges without a result the oldest goes first, and one with a result stays where it is',
  '1>292 unpaid 1500 | 2>294 unpaid 1500', pg_temp.charges(29));

-- Two charges without a result at the same time: the repeats take them one by one, the oldest first.
select pg_temp.work(501, 50), pg_temp.work(502, 50), pg_temp.lab(501, 'x'), pg_temp.lab(502, 'x') \g /dev/null
select pg_temp.line_of(501) as oldest, pg_temp.line_of(502) as newest \gset
select pg_temp.work(503, 50) \g /dev/null
select pg_temp.check_case('C16 two rejected requests, each with its charge: the repeat takes the oldest one', '1>503 unpaid 1500 | 2>502 unpaid 1500 | true',
  pg_temp.charges(50) || ' | ' || (pg_temp.line_of(503) = :'oldest'));
select pg_temp.work(504, 50), pg_temp.work(505, 50) \g /dev/null
select pg_temp.check_case('C17 the next one the other, and a third is charged', '1>503 unpaid 1500 | 2>504 unpaid 1500 | 3>505 unpaid 1500 | true',
  pg_temp.charges(50) || ' | ' || (pg_temp.line_of(504) = :'newest'));

-- Referred tests.
select pg_temp.work(301, 30, 'LAB-RPA', 'routine', 'R'), pg_temp.lab(301, 'x') \g /dev/null
select pg_temp.ehr('referrer', 12, format('select commercial.bill_payer_set(%L, %L, %s, %s)', pg_temp.bill_of(301),
  '{"kind":"referring_facility"}', pg_temp.version_of(301), pg_temp.k('referrer'))) as referrer \gset
select pg_temp.work(302, 30, 'LAB-RPA', 'routine', 'R') \g /dev/null
select pg_temp.check_case('C18 a referred test, referred again by the same hospital: one charge, the hospital still pays, may be taken',
  'ok 1>302 unpaid 1500 referring_facility may be taken',
  :'referrer' || ' ' || pg_temp.charges(30) || ' ' || (select payer_kind from commercial.bills where id = pg_temp.bill_of(302)) || ' ' || pg_temp.gate(302));
select pg_temp.work(311, 31, 'LAB-RPA', 'routine', 'R'), pg_temp.lab(311, 'x'), pg_temp.work(312, 31, 'LAB-RPA', 'urgent', 'R') \g /dev/null
select pg_temp.check_case('C19 sent again as urgent: the charge that is owed is deferred, as any urgent referred test''s', '1>312 deferred 1500 Referred test marked urgent',
  pg_temp.charges(31) || ' ' || (select deferred_note from commercial.bills where id = pg_temp.bill_of(312)));
select pg_temp.work(321, 32, 'LAB-RPA', 'routine', 'R'), pg_temp.lab(321, 'x') \g /dev/null
select pg_temp.pay(321, '{"method":"cash","amountKobo":150000}'), pg_temp.work(322, 32, 'LAB-RPA', 'stat', 'R') \g /dev/null
select pg_temp.check_case('C20 a paid one sent again as stat: paid, nothing to defer', '1>322 paid 0 not deferred',
  pg_temp.charges(32) || ' ' || coalesce((select deferred_reason from commercial.bills where id = pg_temp.bill_of(322)), 'not deferred'));
select pg_temp.work(621, 62, 'LAB-RPA', 'routine', 'R'), pg_temp.lab(621, 'x'), pg_temp.work(622, 62, 'LAB-RPA', 'urgent', 'R') \g /dev/null
select pg_temp.check_case('C21 on a visit''s bill here: not deferred, as 0186 leaves a visit''s bill', 'visit 1>622 unpaid 1500 not deferred',
  (select source from commercial.bills where id = pg_temp.bill_of(622)) || ' ' || pg_temp.charges(62) || ' '
  || coalesce((select deferred_reason from commercial.bills where id = pg_temp.bill_of(622)), 'not deferred'));
select pg_temp.work(631, 63), pg_temp.lab(631, 'x'), pg_temp.work(632, 63, 'LAB-RPA', 'stat') \g /dev/null
select pg_temp.check_case('C22 the laboratory''s own test, again as stat: not deferred, only a referred one is', '1>632 unpaid 1500 not deferred',
  pg_temp.charges(63) || ' ' || coalesce((select deferred_reason from commercial.bills where id = pg_temp.bill_of(632)), 'not deferred'));

-- F. Where payment comes first, and the patient is an emergency now. The charge stands on an earlier bill.
select pg_temp.visit(70, 1, null), pg_temp.work(701, 70), pg_temp.work(702, 70, 'LAB-RPB'), pg_temp.lab(701, 'x') \g /dev/null
select pg_temp.pay(701, '{"method":"cash","amountKobo":150000}'), pg_temp.close_visit(70, 1), pg_temp.visit(70, 2, 1) \g /dev/null
select pg_temp.work(703, 70) \g /dev/null
select pg_temp.check_case('F1 triage 1, and another test of the earlier visit is still owed: the sample is taken, what is owed stays owed',
  '1>702 part_paid 900 | 1>703 part_paid 900 | taken, deferred 900, Test done again in an emergency',
  pg_temp.charges(70) || ' | ' || pg_temp.take(703));
select pg_temp.check_case('F2 the bill''s history says so, once, by the system', 'line-add, line-add, payment, test-repeated, defer by system: emergency',
  (select string_agg(kind || case when kind = 'defer' then format(' by %s: %s', coalesce(membership_id::text, 'system'), (select deferred_reason from commercial.bills
      where id = pg_temp.bill_of(703))) else '' end, ', ' order by created_at, id) from commercial.bill_events
    where bill_id = pg_temp.bill_of(703) and kind <> 'create'));
select pg_temp.work(711, 71), pg_temp.lab(711, 'x'), pg_temp.visit(71, 1, null), pg_temp.work(712, 71) \g /dev/null
select pg_temp.take(712) as b187_before \gset
select pg_temp.as_member(12, 'healthcare-operations') \g /dev/null
update ehr.visit_queue set triage_level = 2 where id = pg_temp.u(7, 711);
select pg_temp.check_case('F3 triage 2 given after the order: until then it waits, then the sample is taken',
  'PAYMENT_REQUIRED, unpaid 1500 | taken, deferred 1500, Test done again in an emergency', :'b187_before' || ' | ' || pg_temp.take(712));
select pg_temp.work(721, 72), pg_temp.lab(721, 'x') \g /dev/null
select pg_temp.pay(721, '{"method":"cash","amountKobo":150000}') \g /dev/null
update commercial.payments set voided_at = clock_timestamp(), voided_by_membership_id = pg_temp.u(5, 11), void_reason = 'Given back'
 where bill_id = pg_temp.bill_of(721);
select commercial.bill_recompute(pg_temp.bill_of(721)), pg_temp.visit(72, 1, 1), pg_temp.work(722, 72) \g /dev/null
select pg_temp.check_case('F4 the money was given back before: taken', 'taken, deferred 1500, Test done again in an emergency', pg_temp.take(722));
select pg_temp.work(731, 73), pg_temp.lab(731, 'x'), pg_temp.visit(73, 1, 3), pg_temp.work(733, 73, 'LAB-RPB'), pg_temp.work(732, 73) \g /dev/null
select pg_temp.check_case('F5 triage 3 is no emergency, and the visit''s own bill is an ordinary one: it waits as the first one did', 'PAYMENT_REQUIRED, unpaid 1500', pg_temp.take(732));
select pg_temp.work(741, 74), pg_temp.lab(741, 'x'), pg_temp.visit(74, 1, null), pg_temp.work(742, 74, 'LAB-RPB'), pg_temp.work(743, 74) \g /dev/null
select pg_temp.ehr('defer', 12, format('select commercial.bill_defer(%L, %L, null, %s)', pg_temp.bill_of(742), 'emergency', pg_temp.k('defer'))) as b187_defer \gset
select pg_temp.check_case('F6 no triage, but staff deferred the visit''s own bill as an emergency: taken',
  'ok taken, deferred 1500, Test done again in an emergency', :'b187_defer' || ' ' || pg_temp.take(743));
select pg_temp.work(751, 75), pg_temp.lab(751, 'x'), pg_temp.visit(75, 1, 1, 0), pg_temp.work(752, 75) \g /dev/null
select pg_temp.check_case('F7 the emergency visit was closed today, as 0162 counts it: taken', 'taken, deferred 1500, Test done again in an emergency', pg_temp.take(752));
select pg_temp.work(761, 76), pg_temp.lab(761, 'x'), pg_temp.visit(76, 1, 1, 2), pg_temp.work(762, 76) \g /dev/null
select pg_temp.check_case('F8 closed two days ago: it waits', 'PAYMENT_REQUIRED, unpaid 1500', pg_temp.take(762));
select pg_temp.work(771, 77), pg_temp.lab(771, 'x') \g /dev/null
select pg_temp.pay(771, '{"method":"cash","amountKobo":150000}'), pg_temp.visit(77, 1, 1), pg_temp.work(772, 77) \g /dev/null
select pg_temp.check_case('F9 an emergency whose charge was paid: taken, and nothing is deferred', 'taken, paid 0', pg_temp.take(772));
select pg_temp.visit(78, 1, 1), pg_temp.work(781, 78) \g /dev/null
select pg_temp.close_visit(78, 1), pg_temp.visit(78, 2, null) \g /dev/null
select pg_temp.lab(781, 'x'), pg_temp.work(782, 78) \g /dev/null
select pg_temp.check_case('F10 the other way round, a bill that triage deferred then: the repeat on it goes ahead as its bill does',
  'taken, deferred 1500', pg_temp.take(782));
select pg_temp.work(791, 79), pg_temp.visit(79, 1, 1) \g /dev/null
select pg_temp.check_case('F11 an emergency''s first test on an earlier bill, not a repeat: as before this file', 'PAYMENT_REQUIRED, unpaid 1500', pg_temp.take(791));
select pg_temp.visit(80, 1, null), pg_temp.work(801, 80), pg_temp.lab(801, 'x'), pg_temp.work(802, 80) \g /dev/null
select pg_temp.as_member(12, 'healthcare-operations') \g /dev/null
update ehr.visit_queue set triage_level = 1 where id = pg_temp.u(7, 801);
select pg_temp.check_case('F12 the same visit: triage deferred its bill already, no second reason', 'taken, deferred 1500', pg_temp.take(802));
select pg_temp.work(811, 81), pg_temp.lab(811, 'x'), pg_temp.visit(81, 1, 1), pg_temp.work(812, 81), pg_temp.lab(812, 'x'),
  pg_temp.close_visit(81, 1), pg_temp.visit(81, 2, null), pg_temp.work(813, 81) \g /dev/null
select pg_temp.check_case('F13 again, in a later visit that is no emergency: that visit counts, so it waits', 'PAYMENT_REQUIRED, unpaid 1500', pg_temp.take(813));

select pg_temp.work(861, 86), pg_temp.lab(861, 'x'), pg_temp.visit(86, 1, null), pg_temp.work(862, 86, 'LAB-RPB'), pg_temp.work(863, 86) \g /dev/null
select pg_temp.bill_of(862) as b187_visit_bill \gset
select pg_temp.ehr('defer86', 12, format('select commercial.bill_defer(%L, %L, null, %s)', :'b187_visit_bill', 'emergency', pg_temp.k('defer86'))) || ' '
  || pg_temp.ehr('void86', 12, format('select commercial.bill_void(%L, %L, %s, %s)', :'b187_visit_bill', 'Opened by mistake',
       (select row_version + 1 from commercial.bills where id = :'b187_visit_bill'), pg_temp.k('void86'))) as b187_void86 \gset
select pg_temp.check_case('F14 the visit''s bill was deferred and then cancelled: that says nothing any more, it waits',
  'ok ok PAYMENT_REQUIRED, unpaid 1500', :'b187_void86' || ' ' || pg_temp.take(863));
select pg_temp.work(871, 87), pg_temp.lab(871, 'x'), pg_temp.visit(87, 1, 1), pg_temp.work(872, 87) \g /dev/null
select pg_temp.as_member(12, 'healthcare-operations') \g /dev/null
update ehr.visit_queue set triage_level = 3 where id = pg_temp.u(7, 871);
select pg_temp.check_case('F15 triage 1 at the order, 3 before the sample: it goes ahead, as a first test that triage deferred does',
  'taken, deferred 1500, Test done again in an emergency | true', pg_temp.take(872) || ' | ' || (select details->>'emergency'
    from commercial.bill_events where bill_id = pg_temp.bill_of(872) and kind = 'test-repeated'));
select pg_temp.work(931, 93), pg_temp.lab(931, 'x'), pg_temp.visit(93, 1, 2), pg_temp.work(932, 93) \g /dev/null
select pg_temp.as_member(12, 'healthcare-operations') \g /dev/null
update ehr.visit_queue set triage_level = 4 where id = pg_temp.u(7, 931);
select pg_temp.check_case('F16 triage 2 at the order, 4 before the sample: the same', 'taken, deferred 1500, Test done again in an emergency', pg_temp.take(932));

-- G. Billed once.
create function pg_temp.by_hand(label text, work_no integer, item text) returns text language sql as $f$
  select pg_temp.ehr(label, 12, format('select commercial.bill_create(%L, %s)',
    jsonb_build_object('source', 'lab', 'patient', jsonb_build_object('labWorkItemId', pg_temp.u(11, work_no)),
      'lines', jsonb_build_array(jsonb_build_object('catalogueItemId', pg_temp.v(item)->>'id', 'quantity', 1))), pg_temp.k(label)))
$f$;
select pg_temp.work(821, 82), pg_temp.lab(821, 'x'), pg_temp.work(822, 82) \g /dev/null
select pg_temp.check_case('G1 the charge went over: the first test can''t be billed by hand, nor the repeat; nothing was written',
  'HB409 WORK_ITEM_ALREADY_BILLED, HB409 WORK_ITEM_ALREADY_BILLED, HB409 WORK_ITEM_ALREADY_BILLED | 1>822 unpaid 1500 | 1',
  pg_temp.by_hand('g1', 821, 'a') || ', ' || pg_temp.by_hand('g2', 821, 'b') || ', ' || pg_temp.by_hand('g3', 822, 'a')
  || ' | ' || pg_temp.charges(82) || ' | ' || (select count(*) from commercial.bills where patient_id = pg_temp.u(6, 82)));
select pg_temp.ehr('c', 11, format('select commercial.catalogue_create(%L, %s)',
  '{"kind":"lab_test","name":"Repeat panel without a code","prices":{"cashKobo":200000,"hmo":[]}}', pg_temp.k('c'))) as b187_item \gset
select pg_temp.work(831, 83, 'LAB-RPC') as b187_unpriced \gset
select pg_temp.check_case('G2 a test the price list doesn''t know, billed by hand with another line: its repeat isn''t charged twice either',
  'ok ok none ok 1>832 unpaid 2000', :'b187_item' || ' ' || :'b187_unpriced' || ' ' || pg_temp.charges(83) || ' '
  || pg_temp.by_hand('g4', 831, 'c') || ' ' || (select coalesce(nullif(pg_temp.work(832, 83, 'LAB-RPC'), 'ok'), '') from pg_temp.lab(831, 'x'))
  || pg_temp.charges(83));
select pg_temp.check_case('G3 and that first one can''t be billed again', 'HB409 WORK_ITEM_ALREADY_BILLED', pg_temp.by_hand('g5', 831, 'c'));
select pg_temp.work(841, 84), pg_temp.lab(841, 'x') \g /dev/null
select pg_temp.ehr('off84', 12, format('select commercial.bill_line_cancel(%L, %L, %L, %s, %s)', pg_temp.bill_of(841), pg_temp.line_of(841),
  'Sample was rejected', pg_temp.version_of(841), pg_temp.k('off84'))) as b187_off84 \gset
select pg_temp.check_case('G4 a charge that staff took off, with no repeat: may be billed by hand again, as before', 'ok ok',
  :'b187_off84' || ' ' || pg_temp.by_hand('g6', 841, 'a'));

-- H. Referred again after the first referral has ended: its work item can't be read any more, its charge still goes over.
-- Ended as the laboratory's or the referrer's command writes it, its access over since yesterday.
create function pg_temp.end_route(n integer, ending text) returns void language plpgsql as $f$
begin
  perform set_config('session_replication_role', 'replica', true);
  update ehr.order_routes set state = case when ending is null then state else 'cancelled' end, ended_kind = ending,
    ended_at = case when ending is not null then now() - interval '8 days' end, created_at = now() - interval '33 days',
    respond_by = now() - interval '26 days', accepted_at = now() - interval '32 days',
    writes_end_at = now() - interval '12 days', access_ends_at = now() - interval '1 day' where id = pg_temp.u(10, n);
  perform set_config('session_replication_role', 'origin', true);
end
$f$;
create function pg_temp.sees(n integer) returns text language plpgsql as $f$
declare
  answer text;
begin
  perform pg_temp.as_member(14, 'direct-care');
  set local role hid_lab_runtime;
  answer := (select count(*) from lab.work_items where id = pg_temp.u(11, n))::text;
  reset role;
  return answer;
end
$f$;
select pg_temp.work(881, 88, 'LAB-RPA', 'routine', 'R'), pg_temp.lab(881, 'x') \g /dev/null
select pg_temp.pay(881, '{"method":"cash","amountKobo":150000}'), pg_temp.end_route(881, 'receiving_unable') \g /dev/null
select pg_temp.check_case('H1 the laboratory could not do it (sample rejected), a week ago: one charge, still paid', '0 ok 1>882 paid 0',
  pg_temp.sees(881) || ' ' || pg_temp.work(882, 88, 'LAB-RPA', 'routine', 'R') || ' ' || pg_temp.charges(88));
select pg_temp.work(891, 89, 'LAB-RPA', 'routine', 'R'), pg_temp.lab(891, 'x'), pg_temp.end_route(891, null) \g /dev/null
select pg_temp.check_case('H2 accepted a month ago and never closed: one', '0 ok 1>892 unpaid 1500',
  pg_temp.sees(891) || ' ' || pg_temp.work(892, 89, 'LAB-RPA', 'routine', 'R') || ' ' || pg_temp.charges(89));
select pg_temp.work(901, 90, 'LAB-RPA', 'routine', 'R'), pg_temp.lab(901, 'r', '1:withdrawn'), pg_temp.end_route(901, 'wrong_patient') \g /dev/null
select pg_temp.check_case('H3 its result was withdrawn and it was closed as another patient''s: one', '0 ok 1>902 unpaid 1500',
  pg_temp.sees(901) || ' ' || pg_temp.work(902, 90, 'LAB-RPA', 'routine', 'R') || ' ' || pg_temp.charges(90));
select pg_temp.work(911, 91, 'LAB-RPA', 'routine', 'R'), pg_temp.lab(911, 'x'), pg_temp.end_route(911, 'receiving_unable') \g /dev/null
select pg_temp.check_case('H4 another test, or another hospital, or the laboratory''s own: each is charged', 'ok ok ok 1>911 unpaid 1500 | 2>912 unpaid 900 | 3>913 unpaid 1500 | 4>914 unpaid 1500',
  pg_temp.work(912, 91, 'LAB-RPB', 'routine', 'R') || ' ' || pg_temp.work(913, 91, 'LAB-RPA', 'routine', 'S') || ' ' || pg_temp.work(914, 91)
  || ' ' || pg_temp.charges(91));

-- D. Where the charge stays.
select pg_temp.work(331, 33), pg_temp.lab(331, 'x'), pg_temp.work(332, 33, 'LAB-RPB') \g /dev/null
select pg_temp.check_case('D1 another test: charged', '1>331 unpaid 1500 | 2>332 unpaid 900', pg_temp.charges(33));
select pg_temp.work(341, 34), pg_temp.lab(341, 'x'), pg_temp.work(342, 35) \g /dev/null
select pg_temp.work(641, 64), pg_temp.lab(641, 'x'), pg_temp.work(642, 64, 'OTHER-LIST:LAB-RPA') \g /dev/null
select pg_temp.check_case('D1 the same code of another list: another test, and not on the price list', '1>641 unpaid 1500', pg_temp.charges(64));
select pg_temp.check_case('D2 another patient: charged', '1>341 unpaid 1500 and 1>342 unpaid 1500', pg_temp.charges(34) || ' and ' || pg_temp.charges(35));
select pg_temp.work(361, 36, 'LAB-RPA', 'routine', 'R'), pg_temp.lab(361, 'x'), pg_temp.work(362, 36, 'LAB-RPA', 'routine', 'S') \g /dev/null
select pg_temp.check_case('D3 referred by another hospital: charged, each has its own payer', '1>361 unpaid 1500 | 2>362 unpaid 1500', pg_temp.charges(36));
select pg_temp.work(371, 37, 'LAB-RPA', 'routine', 'R'), pg_temp.lab(371, 'x'), pg_temp.work(372, 37) \g /dev/null
select pg_temp.check_case('D4 a referred one, then the laboratory''s own: charged', '1>371 unpaid 1500 | 2>372 unpaid 1500', pg_temp.charges(37));
select pg_temp.work(381, 38), pg_temp.lab(381, 'x'), pg_temp.work(382, 38, 'LAB-RPA', 'routine', 'R') \g /dev/null
select pg_temp.check_case('D5 its own, then a referred one: charged', '1>381 unpaid 1500 | 2>382 unpaid 1500', pg_temp.charges(38));
select pg_temp.work(391, 39), pg_temp.lab(391, 'x'), pg_temp.work(392, 39, 'LAB-RPA', 'routine', 'M', 'M') \g /dev/null
select pg_temp.as_member(11, 'healthcare-operations') \g /dev/null
select pg_temp.check_case('D6 at another laboratory: the first one''s charge stays', '1>391 unpaid 1500 | 2>392 unpaid 1500', pg_temp.charges(39));

select pg_temp.work(401, 40), pg_temp.lab(401, 'x') \g /dev/null
select pg_temp.ehr('off', 12, format('select commercial.bill_line_cancel(%L, %L, %L, %s, %s)', pg_temp.bill_of(401), pg_temp.line_of(401),
  'Sample was rejected', pg_temp.version_of(401), pg_temp.k('off'))) as off \gset
select pg_temp.work(402, 40) \g /dev/null
select pg_temp.check_case('D7 staff took the charge off: the repeat is charged, once', 'ok 2>402 unpaid 1500',
  :'off' || ' ' || replace(pg_temp.charges(40), '1>402', '2>402'));
select pg_temp.work(411, 41), pg_temp.lab(411, 'x') \g /dev/null
select pg_temp.ehr('void', 12, format('select commercial.bill_void(%L, %L, %s, %s)', pg_temp.bill_of(411), 'Opened by mistake',
  pg_temp.version_of(411), pg_temp.k('void'))) as void \gset
select pg_temp.work(412, 41) \g /dev/null
select pg_temp.check_case('D8 the bill was cancelled: the repeat is charged on a new one', 'ok 1>411 void 1500 | 2>412 unpaid 1500', :'void' || ' ' || pg_temp.charges(41));

select pg_temp.work(421, 42), pg_temp.lab(421, 'x'), pg_temp.work(431, 43), pg_temp.lab(431, 'x') \g /dev/null
set local session_replication_role = replica;
update commercial.bill_lines set created_at = clock_timestamp() - interval '91 days' where id = pg_temp.line_of(421);
update commercial.bill_lines set created_at = clock_timestamp() - interval '89 days' where id = pg_temp.line_of(431);
set local session_replication_role = origin;
select pg_temp.work(422, 42), pg_temp.work(432, 43) \g /dev/null
select pg_temp.check_case('D9 a charge of 91 days ago: charged; of 89 days ago: goes over', '1>421 unpaid 1500 | 2>422 unpaid 1500 and 1>432 unpaid 1500',
  pg_temp.charges(42) || ' and ' || pg_temp.charges(43));
select pg_temp.work(441, 44), pg_temp.lab(441, 'x') \g /dev/null
select pg_temp.check_case('D10 a test typed without a code is taken as before and never charged by itself', 'ok 1>441 unpaid 1500',
  pg_temp.work(442, 44, null) || ' ' || pg_temp.charges(44));
-- The national code is what counts: the price list's line may have changed meanwhile.
select pg_temp.work(451, 45), pg_temp.lab(451, 'x') \g /dev/null
update commercial.catalogue_items set active = false where id = (pg_temp.v('a')->>'id')::uuid;
select pg_temp.work(452, 45) \g /dev/null
select pg_temp.check_case('D11 the test left the price list meanwhile: the charge that stands goes over', '1>452 unpaid 1500', pg_temp.charges(45));
update commercial.catalogue_items set active = true where id = (pg_temp.v('a')->>'id')::uuid;
-- The code of the price list's line was corrected meanwhile: the work items say which test it is.
select pg_temp.work(851, 85), pg_temp.lab(851, 'x') \g /dev/null
update commercial.catalogue_items set national_code = 'LAB-RPX' where id = (pg_temp.v('a')->>'id')::uuid;
update commercial.catalogue_items set national_code = 'LAB-RPA' where id = (pg_temp.v('b')->>'id')::uuid;
select pg_temp.work(852, 85, 'LAB-RPB'), pg_temp.work(853, 85, 'LAB-RPX') \g /dev/null
select pg_temp.charges(85) as b187_others \gset
select pg_temp.work(854, 85) \g /dev/null
select pg_temp.check_case('D11 the price list''s codes were changed: no other test takes the charge, its own repeat does',
  '1>851 unpaid 1500 | 2>853 unpaid 1500 then 1>854 unpaid 1500 | 2>853 unpaid 1500', :'b187_others' || ' then ' || pg_temp.charges(85));
update commercial.catalogue_items set national_code = 'LAB-RPB' where id = (pg_temp.v('b')->>'id')::uuid;
update commercial.catalogue_items set national_code = 'LAB-RPA' where id = (pg_temp.v('a')->>'id')::uuid;
-- A session of another facility than the work item's (an older path): the hook leaves everything alone.
select pg_temp.work(461, 46), pg_temp.lab(461, 'x') \g /dev/null
insert into ehr.lab_requests (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  test_code_system, test_code, test_display, status, priority)
select pg_temp.u(9, 462), encounter_id, patient_id, facility_id, created_by, created_by_membership_id, test_code_system, test_code,
  test_display, status, priority from ehr.lab_requests where id = pg_temp.u(9, 461);
select pg_temp.as_member(21, 'direct-care') \g /dev/null
insert into lab.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_order_id, source_ehr_order_version,
  source_encounter_id, status, priority, test_code_system, test_code, test_name, requested_by, requested_at, accepted_by,
  accepted_by_membership_id, accepted_at, idempotency_key, request_sha256, correlation_id)
select pg_temp.u(11, 462), patient_id, facility_id, ordering_facility_id, pg_temp.u(9, 462), 1, source_encounter_id, status, priority,
  test_code_system, test_code, test_name, requested_by, requested_at, accepted_by, accepted_by_membership_id, accepted_at,
  'billing-repeat-elsewhere-1', request_sha256, correlation_id from lab.work_items where id = pg_temp.u(11, 461);
select pg_temp.check_case('D12 a work item written in another facility''s session: nothing moves', '1>461 unpaid 1500', pg_temp.charges(46));
select pg_temp.check_case('D13 the runtimes can''t ask for it themselves', 'false',
  (select string_agg(distinct has_function_privilege(runtime, signature, 'EXECUTE')::text, ' ') from unnest(array['hid_ehr_runtime', 'hid_lab_runtime']) runtime,
    unnest(array['commercial.hook_lab_repeat_test()', 'commercial.lab_repeat_line(uuid,uuid,uuid,text,text,uuid)',
      'commercial.lab_work_without_result(uuid)', 'commercial.lab_repeat_never_waits(uuid,uuid)',
      'commercial.hook_lab_repeat_goes_first()', 'commercial.hook_lab_repeat_billed_once()']) signature));
-- Each rule of the state, asked by itself: what the history and the audit say comes from here.
select pg_temp.check_case('D14 why, for each state above', 'sample-rejected, null, sample-rejected, result-withdrawn, result-withdrawn, result-withdrawn, null',
  (select string_agg(coalesce(commercial.lab_work_without_result(pg_temp.u(11, n)), 'null'), ', ' order by place)
     from unnest(array[11, 61, 81, 121, 131, 151, 161]) with ordinality asked(n, place)));

-- E. The file as written.
savepoint b187_file;
set local role :"b187_owner";
\set ON_ERROR_STOP off
:run0187
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint b187_file;
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' as b187_again \gset
-- A changed hook, a hook that is switched off, and another applier than the owner.
savepoint b187_file;
select pg_temp.take_back() \g /dev/null
create or replace function commercial.hook_lab_work_item() returns trigger language plpgsql as $f$ begin return null; end $f$;
set local role :"b187_owner";
\set ON_ERROR_STOP off
:run0187
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint b187_file;
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' as b187_changed \gset
savepoint b187_file;
select pg_temp.take_back() \g /dev/null
alter table lab.work_items disable trigger zz_billing_lab_work_item;
set local role :"b187_owner";
\set ON_ERROR_STOP off
:run0187
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint b187_file;
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' as b187_off \gset
savepoint b187_file;
select pg_temp.take_back() \g /dev/null
alter table lab.specimens disable trigger zz_billing_collect_gate;
set local role :"b187_owner";
\set ON_ERROR_STOP off
:run0187
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint b187_file;
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' as b187_gate_off \gset
-- A kind of event with another spelling than today's is kept.
savepoint b187_file;
select pg_temp.take_back() \g /dev/null
do $f$ declare listed text := (select pg_get_constraintdef(oid) from pg_constraint where conrelid = 'commercial.bill_events'::regclass
  and conname = 'bill_events_kind_check'); begin
  alter table commercial.bill_events drop constraint bill_events_kind_check;
  execute 'alter table commercial.bill_events add constraint bill_events_kind_check '
    || replace(listed, '''create''::text', '''create''::text, ''Later_kind 2''::text');
end $f$;
set local role :"b187_owner";
\set ON_ERROR_STOP off
:run0187
\set ON_ERROR_STOP on
\set QUIET off
select :'LAST_ERROR_SQLSTATE' || ' ' || (select pg_get_constraintdef(oid) ~ 'Later_kind 2' from pg_constraint
  where conrelid = 'commercial.bill_events'::regclass and conname = 'bill_events_kind_check')::text as b187_kind \gset
rollback to savepoint b187_file;
savepoint b187_file;
select pg_temp.take_back() \g /dev/null
set local role hid_ehr_runtime;
\set ON_ERROR_STOP off
:run0187
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint b187_file;
select split_part(:'LAST_ERROR_SQLSTATE', ' ', 1) as b187_applier \gset
-- Taken back as its header says: every repeat is charged, and what went over before stays as it is. Then applied again,
-- and its kind of event is there once.
select pg_temp.work(921, 92), pg_temp.lab(921, 'x'), pg_temp.visit(92, 1, 1), pg_temp.work(922, 92) \g /dev/null
set constraints all immediate;
savepoint b187_undo;
set local role :"b187_owner";
set local lock_timeout = '5s';
drop trigger zy_billing_repeat_test on lab.work_items;
reset role;
select pg_temp.work(471, 47), pg_temp.lab(471, 'x'), pg_temp.work(472, 47) \g /dev/null
select pg_temp.charges(47) || ', ' || pg_temp.take(922) || ', ' || pg_temp.by_hand('e2', 921, 'a') as b187_without \gset
rollback to savepoint b187_undo;
select pg_temp.take_back() \g /dev/null
savepoint b187_file;
set local role :"b187_owner";
\set ON_ERROR_STOP off
:run0187
\set ON_ERROR_STOP on
\set QUIET off
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' as b187_anew \gset
reset role;
select pg_temp.work(481, 48), pg_temp.lab(481, 'x'), pg_temp.work(482, 48) \g /dev/null
select pg_temp.check_case('E1 run again: refused', '55000 0187: already applied', :'b187_again');
select pg_temp.check_case('E2 taken back as its header says: two charges, as before; an emergency''s repeat of before goes ahead, and its first test isn''t billed again',
  '1>471 unpaid 1500 | 2>472 unpaid 1500, taken, deferred 1500, Test done again in an emergency, HB409 WORK_ITEM_ALREADY_BILLED', :'b187_without');
select pg_temp.check_case('E3 and applied again: one', '00000 applied | 1>482 unpaid 1500 | 1',
  :'b187_anew' || ' | ' || pg_temp.charges(48) || ' | ' || (select (length(definition) - length(replace(definition, 'test-repeated', ''))) / 13
    from (select pg_get_constraintdef(oid) as definition from pg_constraint
           where conrelid = 'commercial.bill_events'::regclass and contype = 'c' and pg_get_constraintdef(oid) ~ 'test-repeated') kinds));
select pg_temp.check_case('E4 another hook than the reviewed one: refused',
  '55000 0187: the billing of referred tests (0186) must be applied first, as it was reviewed; nothing applied', :'b187_changed');
select pg_temp.check_case('E5 that hook switched off: refused',
  '55000 0187: the billing of referred tests (0186) must be applied first, as it was reviewed; nothing applied', :'b187_off');
select pg_temp.check_case('E5 the gate of "sample taken" switched off: refused',
  '55000 0187: the billing of referred tests (0186) must be applied first, as it was reviewed; nothing applied', :'b187_gate_off');
select pg_temp.check_case('E5 a kind of event with a capital, a digit and a blank stays allowed', '00000 true', :'b187_kind');
select pg_temp.check_case('E6 by a service''s role: refused', '42501', :'b187_applier');
\if :b187_dblink_available
select pg_temp.check_case('E7 the bills'' history is busy, and the trigger of this transaction holds a lock: refused at once, nothing applied',
  '55P03 0187: the bills'' history, or the laboratory''s work list or samples, is busy, and this transaction already holds an earlier migration''s locks, '
  || 'so it does not wait; nothing applied; run the release again at a quieter time', :'b187_busy');
\endif

select format('%s: expected %s, got %s', name, expected, actual) as "0187 suite: differs"
  from pg_temp.b187_outcomes where actual is distinct from expected order by seq;
select count(*) as b187_cases, count(*) filter (where actual is distinct from expected) as b187_differ from pg_temp.b187_outcomes \gset
\echo '0187 suite:' :b187_cases 'cases,' :b187_differ 'differ'
select case when :b187_differ = 0 then 'true' else 'false' end as b187_ok \gset
\if :b187_ok
\else
  do $fail$ begin raise exception '0187 suite: cases differ (listed above)'; end $fail$;
\endif
rollback;
