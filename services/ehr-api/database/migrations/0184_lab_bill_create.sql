-- 0184 Billing 2b: lab staff create bills (the lab role gets
-- billing.bill.create). Lane D, the clinical owner's billing gaps from
-- Lekan's #375 (Ola's sizing on hid-system#258, 4 December 2026, comment
-- 7416009646, item 2b; re-sized with the owner's answers in 7426134847, item
-- 3, booked as 0187). Written on staging-novu-ci-20261005 at 9cff1f1a
-- (0001-0165 live; release J's 0166-0169 and 0170-0174 follow, and lane D's
-- 0178-0179 and other lanes' files are booked). The number was provisional
-- (coordinator, 7 December 2026, 7480712086: "Use provisional numbers. Each
-- file takes the next free number when it ships"); in the one billing
-- release 0186-0189 became 0183-0186. It ships after 0183 (2A, the
-- counter default), in the same release. It reads nothing
-- 0166-0183 create. It needs BILL-1's role, code and bill functions
-- (0157-0159) and the bodies precondition c pins (from 0001, 0008, 0010,
-- 0098, 0123, 0158 and 0159), each as it is at 0165. The declaration in
-- config/production-schema-compatibility.json stays unsigned until the owner
-- signs this file.
--
-- Owner decision (answer 5 of 4 December 2026, verbatim in the coordinator's
-- chat, recorded on #258 in 7425928204): "Yes." The lab role gets
-- billing.bill.create.
-- The clinical owner's call (Ola, 7416009646): the lab role is the same
-- everywhere, so hospital lab scientists get the code too. That is
-- acceptable clinically. It lets them add any priced item of their
-- facility's price list to a bill, as receptionists can; whether that is
-- acceptable financially was the owner's call, and the answer is yes.
--
-- WHAT IT DOES (nothing else):
-- L1 auth.role_permissions  one row, lab / billing.bill.create, in 0150's
--                           form. The code is 0157's; lab holds 0157's four
--                           other billing codes (billing.catalogue.read,
--                           billing.bill.read, billing.payment.record,
--                           billing.shift.own) already.
-- L2 audit.events           one row, as the system actor (no account,
--                           membership, facility or patient):
--                           auth.role-permission.add, resource role-permission
--                           "lab/billing.bill.create", correlation
--                           0184-lab-bill-create, source hid-0184, reason and
--                           details as written below (the role, the code, the
--                           migration and the decision; never a name).
-- L3 The 0136-style count (numbers only, no stop): a NOTICE with the
--    memberships that gain the code, and the staff logins behind them. It
--    uses 0136's "active" rule, which is identity.has_active_membership's
--    and auth.membership_has_permission's, so it counts exactly the
--    memberships whose permission check for the code turns from no to yes
--    at commit: the membership active and not held by the cutover, its login
--    active and not disabled, its staff record active and verified, its
--    facility and organisation active; an unrevoked facility lab role; and
--    no other unrevoked facility role, active, that grants the code already
--    (a lab scientist who is also the front desk gains nothing). A login
--    that cannot sign in today (locked, disabled, or the sealed QA tenant's
--    before its first password reset) is not counted; it holds the code
--    once it is active, as every lab member does. (0157's B6 counted
--    membership.active only.) Real facilities are counted, and the sealed QA
--    tenant counts as real (the owner's rule of 2 December 2026, #258
--    7348046670: acceptance happens there); the sealed demo tenant is
--    counted on its own. The same numbers are kept in the transaction-local
--    setting hid.m0184_gains for the suite. There is no stop: the owner
--    answered yes for every lab member, so the numbers are recorded, not
--    held against a maximum. The runbook's "Before 0184" gives the same
--    query, read-only, for the pre-sign count.
-- No function, policy, grant or table changes, so runtime-grants.sql is
-- unchanged. Permissions are read from the role table on every request
-- (auth.membership_has_permission and the Identity staff context), so lab
-- members hold the code from their next request; nobody is signed out.
--
-- What the row opens. Three functions read billing.bill.create, all 0159's,
-- and nothing else does (precondition d: no other function body or policy
-- names the code):
-- - commercial.bill_create (POST /commercial/bills): a lab member makes a
--   bill at the session facility, from a waiting-list entry of that facility
--   or for an anonymous walk-in (source lab or pharmacy; an anonymous lab
--   bill keeps the name only and is not a counter sale), with lines of the
--   facility's price list;
-- - commercial.bill_line_add (POST .../bills/:billId/lines): adds a line of
--   any active priced item to any bill of the session facility that is not
--   void, whatever its source, exactly as a receptionist, cashier or
--   pharmacist can (a prescription-only medicine still only on a counter
--   sale with its outside prescriber, and never after the hand-over);
-- - commercial.bill_attach_patient (POST .../bills/:billId/patient) asks for
--   the code and also for pharmacy.walk-in.create or
--   identity.registration.write; the lab role holds neither (precondition
--   e), so a lab member is still refused there (403 BILLING_NOT_ALLOWED,
--   by ehr-api and again by the function).
-- Every one of them first asks commercial.caller for an active membership of
-- the session's account at the session facility, so a lab member makes and
-- changes bills at their own facility only; another facility's bill is not
-- found. Nothing else a lab member may do changes: no adjust, void, waiver,
-- deferral or till code is added.
-- ehr-api checks the code before it calls (commercial.controller.ts), from
-- the permissions identity-api's staff context reads, so no service changes.
-- identity-api's product gate reads billing.bill.read and
-- billing.payment.record for billing memberships, never billing.bill.create,
-- and a lab membership holds lab.work-item.read (a job's code), so every
-- membership is admitted on exactly the sites it was before: a lab member
-- stays a lab job on lab., never a billing-only member (product-gate.spec.ts,
-- "0184"). The SX-1 areas do not read the code either (billing shows with
-- billing.bill.read and acts with billing.payment.record), so no area level
-- changes; the role-matrix fixture lists the lab's new code.
--
-- Locks, taken first (step 0), NOWAIT, in one attempt, as 0150 and 0165 take
-- theirs: SHARE ROW EXCLUSIVE on auth.role_permissions (other writers wait;
-- every reader, each request's permission check included, goes on), so the
-- role table cannot change between the preconditions and the post-checks;
-- ROW EXCLUSIVE on audit.events (the audit row); ROW SHARE on auth.roles and
-- auth.permissions (the new row's foreign keys; the preconditions read them)
-- and on auth.accounts, identity.staff_facility_memberships,
-- identity.organizations, identity.facilities and identity.patients (the
-- audit row's foreign keys open every table it references, even for a null
-- key, as 0150 says; the count reads the memberships, logins, facilities and
-- organisations); ACCESS SHARE on auth.account_roles,
-- identity.sealed_demo_members, identity.sealed_qa_members and
-- identity.staff (the count reads them, the sealed members through 0098's
-- and 0123's facility tests). That is every existing table this file
-- locks, at the strongest mode it takes (pg_locks before commit; the
-- suite compares them, B3). A busy table fails the attempt at once and its
-- subtransaction gives back what it took. The attempt is made 50 times, 100
-- ms apart (about 5 seconds), then 55P03 "0184: ... stayed busy for 5
-- seconds; nothing applied; run the release again at a quieter time". When
-- this transaction already holds an earlier migration's locks that stop
-- other sessions (the runner's dry run of every pending file), one attempt
-- and no sleep: 55P03 "0184: ... so it does not wait; nothing applied; ...".
-- Both are the runner's busy refusal, so a dry run rolls back and tries again
-- (dry-run-attempts.mjs). The file makes one plpgsql helper in pg_temp, with
-- no %ROWTYPE or %TYPE, so making it opens no table. Other waits are not
-- NOWAIT, and the runner's lock_timeout ends each after 5 seconds (not a busy
-- refusal; nothing applied): a row of auth.roles or auth.permissions that
-- another session holds FOR UPDATE (the new row's keys), or DDL in flight on
-- audit.events' identity sequence.
-- What waits while 0184 holds its locks: writes to role rows (only
-- migrations write them) and DDL on the tables above. Reads do not wait, and
-- neither do audit writes, permission checks, sign-ups, staff changes or
-- role assignments. Measured on throwaway PostgreSQL 16 with 0001-0165
-- applied (fictional data), five runs each with a superuser applier and a
-- NOSUPERUSER NOBYPASSRLS applier: the hold, from the lock attempt to
-- commit, was 27.3-32.1 ms and 25.8-29.6 ms (this file as reviewed, with
-- the count's identity.staff and the fourteen pins).
--
-- Services: no image changes. Every ehr-api image since release I (0157-0162)
-- checks billing.bill.create at these three routes and reads the role table
-- on each request, so lab members create bills from their next request on
-- whatever image runs. Without this file a lab member is refused 403
-- BILLING_NOT_ALLOWED there, as today.
--
-- Undo (owner-signed, one transaction; not in the ledger): under 0150's
-- locks (step 0 above), take the one row (role lab, code billing.bill.create)
-- out of auth.role_permissions again, with one audit row as the system actor
-- (auth.role-permission.remove, resource "lab/billing.bill.create",
-- correlation undo-0184-lab-bill-create, source hid-0184-undo). Lab members
-- lose the code from their next request; the bills and lines they made stay,
-- and their audit rows still name them. The ledger row and 0184's audit row
-- stay, so a later run of this file answers its half-state refusal.
--
-- RENUMBERING (one pass, every place the number appears; no number is in any
-- body this file pins, so every md5 stays; the file's sha256 changes):
-- - the file name's number;
-- - in this file: "0184: " at the start of every message (both busy
--   refusals included), the count's NOTICE, the helper
--   pg_temp.lab_bill_create_0184_differs, the setting hid.m0184_gains, the
--   audit row's correlation id 0184-lab-bill-create, source system hid-0184
--   and details 'migration', '0184', and the undo's names above;
-- - release/config/components.json, scripts/verify-migration-ledger.mjs and
--   release/test/staging-migration-ledger.test.mjs;
-- - scripts/tuf-staging-migration-rehearsal.mjs: its audit row count and its
--   query by correlation id 0184-lab-bill-create;
-- - services/ehr-api/scripts/dry-run-attempts.test.mjs (the file name and the
--   "0184: " refusals);
-- - the suite services/ehr-api/database/tests/lab-bill-create.integration.sql
--   (its \ir path, the q182 variables and every expected text naming 0184);
-- - identity-api's product-gate.spec.ts and role-matrix.json (comments);
-- - docs/INTERFACE_CONTRACT.md (BILL-1), docs/EHR_PLANNED_CONTRACT.md (the
--   role table) and docs/MIGRATION_RUNBOOK.md ("Before 0184").
--
-- 0. The locks (above).
-- 1. Preconditions (55000; nothing applied):
--    a. 0157's role and code: the role lab and the code billing.bill.create
--       exist and are active;
--    b. not applied yet: "0184: already applied" only when every comparison
--       of the helper below holds (the row, the code and the role active, and
--       exactly one audit row of this file as written); the row or an audit
--       row of this file in any other state: "0184: ... not in the reviewed
--       state; nothing applied" (a half state: the row without its audit row,
--       the audit row without the row, or an audit row written otherwise);
--    c. by md5 of pg_proc.prosrc, the fourteen bodies this file relies on,
--       each as it is at 0165: auth.membership_has_permission (0010: every
--       permission check) and identity.has_active_membership (0008: the
--       live membership it asks for, and the count's rule);
--       commercial.caller and commercial.holds (0158: the member at the
--       session facility, the second check) and what they read the session
--       with, auth.account_id_for_subject (0008) and
--       platform.current_actor_subject, current_membership_id,
--       current_facility_id and current_correlation_id (0001), so "at their
--       own facility only" above holds (caller also returns
--       platform.current_purpose_of_use(), which decides nothing here);
--       commercial.bill_create, commercial.bill_line_add and
--       commercial.bill_attach_patient (0159: what the code opens, above);
--       identity.sealed_demo_facility (0098) and identity.sealed_qa_facility
--       (0123) (the count);
--    d. the code is named by those three functions only (no other function
--       body, outside pg_temp, and no policy), so "what the row opens" above
--       is complete. A policy's stored expression is searched for the code's
--       bytes, not printed: printing it would open the policy's table, about
--       30 tables at ACCESS SHARE outside step 0;
--    e. the lab role holds neither pharmacy.walk-in.create nor
--       identity.registration.write, so commercial.bill_attach_patient still
--       refuses a lab member.
-- 2. The count (L3), the row (L1) and its audit row (L2).
-- 3. Post-checks (55000): the helper again; every other row of the role
--    table unchanged (compared row by row, with its time, with the table
--    before step 2); the holders of billing.bill.create are those before plus
--    lab; auth.roles and auth.permissions unchanged.
-- The helper, pg_temp.lab_bill_create_0184_differs(), is made after step 0
-- for this transaction (as 0090, 0098, 0100 and 0165 make theirs) and dropped
-- at the end. It reads auth.roles, auth.permissions, auth.role_permissions and
-- audit.events, which step 0 already holds, so its reads wait for nothing.

-- 0. The locks, NOWAIT, at most 5 s; one attempt when this transaction
-- already holds an earlier migration's locks.
do $locks$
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
begin
  loop
    attempt := attempt + 1;
    begin
      lock table auth.role_permissions
        in share row exclusive mode nowait;
      lock table audit.events
        in row exclusive mode nowait;
      lock table auth.roles, auth.permissions, auth.accounts, identity.staff_facility_memberships,
                 identity.organizations, identity.facilities, identity.patients
        in row share mode nowait;
      lock table auth.account_roles, identity.sealed_demo_members, identity.sealed_qa_members, identity.staff
        in access share mode nowait;
      exit;
    exception when lock_not_available then
      -- Both endings are the runner's busy refusal (dry-run-attempts.mjs), so a dry run tries again.
      if holding then
        raise exception using errcode = '55P03',
          message = '0184: auth.role_permissions, audit.events or a table 0184 reads or its rows check (the roles, '
            || 'permissions, accounts, staff memberships, organizations, facilities, patients, account roles, staff '
            || 'records and the sealed demo and QA members) is busy, and this transaction already holds an earlier '
            || 'migration''s locks, so it does not wait; nothing applied; run the release again at a quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0184: auth.role_permissions, audit.events or a table 0184 reads or its rows check (the roles, '
            || 'permissions, accounts, staff memberships, organizations, facilities, patients, account roles, staff '
            || 'records and the sealed demo and QA members) stayed busy for 5 seconds; nothing applied; run the '
            || 'release again at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
end
$locks$;

-- What differs from the state 0184 leaves, or null: the row, the code and the role active, and exactly one audit row of
-- this file, as written in step 2. Precondition b answers "already applied" only when it answers null, and step 3 asks
-- it again after the file. It reads only tables step 0 holds.
create or replace function pg_temp.lab_bill_create_0184_differs()
returns text
language plpgsql
set search_path = pg_catalog, pg_temp
as $differs$
declare
  differs text[] := '{}';
begin
  if not exists (select 1 from auth.role_permissions grant_row
                  where grant_row.role_code = 'lab' and grant_row.permission_code = 'billing.bill.create') then
    differs := differs || 'the row lab / billing.bill.create'::text;
  end if;
  if not exists (select 1 from auth.roles role_row where role_row.code = 'lab' and role_row.active)
     or not exists (select 1 from auth.permissions permission_row
                     where permission_row.code = 'billing.bill.create' and permission_row.active) then
    differs := differs || 'the role lab or the code (active)'::text;
  end if;
  if (select count(*) from audit.events event_row where event_row.correlation_id = '0184-lab-bill-create') <> 1
     or not exists (
       select 1 from audit.events event_row
        where event_row.correlation_id = '0184-lab-bill-create' and event_row.actor_type = 'system'
          and event_row.actor_account_id is null and event_row.actor_subject is null
          and event_row.actor_membership_id is null and event_row.organization_id is null
          and event_row.facility_id is null and event_row.patient_id is null and event_row.resource_uuid is null
          and event_row.source_ip is null and event_row.user_agent is null and event_row.source_event_id is null
          and event_row.action = 'auth.role-permission.add' and event_row.outcome = 'success'
          and event_row.resource_type = 'role-permission' and event_row.resource_id = 'lab/billing.bill.create'
          and event_row.purpose_of_use = 'healthcare-operations' and event_row.provenance = 'migration'
          and event_row.source_system = 'hid-0184'
          and event_row.reason = 'Owner answer 5 (4 December 2026): lab staff create bills and add lines to them, '
                                 || 'as the front desk does'
          and event_row.details = jsonb_build_object('roleCode', 'lab', 'permissionCode', 'billing.bill.create',
                                    'migration', '0184', 'decision',
                                    'Billing 2b, owner answer 5 (hid-system#258, 4 December 2026)')) then
    differs := differs || 'its audit row'::text;
  end if;
  return case when cardinality(differs) = 0 then null else array_to_string(differs, '; ') end;
end
$differs$;

-- 1. Preconditions (under the locks).
do $$
declare
  mismatch text;
begin
  -- a. 0157's role and code.
  if not exists (select 1 from auth.roles role_row where role_row.code = 'lab' and role_row.active) then
    raise exception using errcode = '55000', message = '0184: the role lab is missing or inactive; nothing applied';
  end if;
  if not exists (select 1 from auth.permissions permission_row
                  where permission_row.code = 'billing.bill.create' and permission_row.active) then
    raise exception using errcode = '55000',
      message = '0184: the code billing.bill.create is missing or inactive (0157 must be applied first); nothing applied';
  end if;
  -- b. Not applied yet.
  if exists (select 1 from auth.role_permissions grant_row
              where grant_row.role_code = 'lab' and grant_row.permission_code = 'billing.bill.create')
     or exists (select 1 from audit.events event_row where event_row.correlation_id = '0184-lab-bill-create') then
    if pg_temp.lab_bill_create_0184_differs() is null then
      raise exception using errcode = '55000', message = '0184: already applied';
    end if;
    raise exception using errcode = '55000',
      message = '0184: the row lab / billing.bill.create or an audit row of 0184 exists, with other content than 0184 '
        || 'leaves (' || pg_temp.lab_bill_create_0184_differs() || '); not in the reviewed state; nothing applied';
  end if;
  -- c. The bodies this file relies on, by md5 (as at 0165): the permission check and the live membership it asks for;
  -- the billing caller and holds, and what they read the session with; what the code opens; the count's sealed tests.
  select string_agg(expected.signature, ', ' order by expected.signature) into mismatch
    from (values
      ('auth.membership_has_permission(text,uuid,uuid,text)', '65e3eaff93fe729fd5c5b986b80c9dd6'),
      ('identity.has_active_membership(text,uuid,uuid)', 'bb52953ef1cd08527db61230a671859e'),
      ('commercial.caller(text)', '16752b295365f4e33ed9119f55c2175f'),
      ('commercial.holds(text)', '4ee831ae9d72455e1cdeb1d4661aac69'),
      ('auth.account_id_for_subject(text)', '4678770cf6a210034740f09422fdfbaa'),
      ('platform.current_actor_subject()', 'cf14c2d4a16d44a79ea9dbef9dc79c2b'),
      ('platform.current_membership_id()', '641989704fea95f885fbc38c6feb5aa5'),
      ('platform.current_facility_id()', 'c4a7c2989e83d9cedbf1f7b785a5aaed'),
      ('platform.current_correlation_id()', '48d3bf187101d33bfda51dac829aa223'),
      ('commercial.bill_create(jsonb,text,text)', '665dc20070909425d73c65a2825e46b2'),
      ('commercial.bill_line_add(uuid,jsonb,bigint,text,text)', '8187254afca47cbd8a6801d1a11a1791'),
      ('commercial.bill_attach_patient(uuid,text,text,text)', '11be03009ad76ebc225c763dc480e5cf'),
      ('identity.sealed_demo_facility(uuid)', 'd91d91c1d3e1a455e49c5960f313a6e7'),
      ('identity.sealed_qa_facility(uuid)', 'fe9846d94cd744bf37c3f72053d9931f')
    ) expected(signature, body_md5)
   where to_regprocedure(expected.signature) is null
      or (select md5(proc.prosrc) from pg_proc proc where proc.oid = to_regprocedure(expected.signature))
         is distinct from expected.body_md5;
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = '0184: these functions are not the ones this file relies on: ' || mismatch || '; nothing applied';
  end if;
  -- d. The code is read by those three functions only.
  select string_agg(found.what, ', ' order by found.what) into mismatch
    from (select proc.oid::regprocedure::text as what
            from pg_proc proc
            join pg_namespace namespace on namespace.oid = proc.pronamespace
           where proc.prosrc like '%billing.bill.create%'
             and namespace.nspname not like 'pg\_temp\_%' and namespace.nspname not like 'pg\_toast\_temp\_%'
             and proc.oid not in ('commercial.bill_create(jsonb,text,text)'::regprocedure,
                                  'commercial.bill_line_add(uuid,jsonb,bigint,text,text)'::regprocedure,
                                  'commercial.bill_attach_patient(uuid,text,text,text)'::regprocedure)
          union all
          -- A policy's stored expression holds a text constant as its bytes, in decimal ("98 105 108 ..."), so the
          -- code's bytes are searched there. Printing the expression (pg_get_expr) would open every table that has a
          -- policy, ACCESS SHARE and not NOWAIT; this opens none.
          select 'policy ' || policy_row.polname || ' on ' || policy_row.polrelid::regclass::text
            from pg_policy policy_row
           where coalesce(policy_row.polqual::text, '') || ' ' || coalesce(policy_row.polwithcheck::text, '')
                 like '% ' || (select string_agg(get_byte(convert_to('billing.bill.create', 'UTF8'), position)::text, ' '
                                                 order by position)
                                 from generate_series(0, octet_length('billing.bill.create') - 1) position) || ' %')
         found;
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = '0184: billing.bill.create is read by more than the three functions this file names: ' || mismatch
        || '; nothing applied';
  end if;
  -- e. The attach step's second code stays out of the lab role's reach.
  if exists (select 1 from auth.role_permissions grant_row
              where grant_row.role_code = 'lab'
                and grant_row.permission_code in ('pharmacy.walk-in.create', 'identity.registration.write')) then
    raise exception using errcode = '55000',
      message = '0184: the role lab holds pharmacy.walk-in.create or identity.registration.write, so the code would '
        || 'also open putting a counter sale on a Health ID; nothing applied';
  end if;
end
$$;

-- 2. The count (numbers only), the row and its audit row; 3. the post-checks.
do $$
declare
  rows_before text;
  holders_before text;
  roles_before text;
  codes_before text;
  real_members bigint;
  real_logins bigint;
  qa_members bigint;
  demo_members bigint;
  mismatch text;
begin
  select string_agg(grant_row.role_code || ' ' || grant_row.permission_code || ' ' || grant_row.granted_at::text, ','
                    order by grant_row.role_code collate "C", grant_row.permission_code collate "C")
    into rows_before from auth.role_permissions grant_row;
  select string_agg(grant_row.role_code, ',' order by grant_row.role_code collate "C")
    into holders_before from auth.role_permissions grant_row where grant_row.permission_code = 'billing.bill.create';
  select md5(string_agg(to_jsonb(role_row)::text, ',' order by role_row.code collate "C")) into roles_before
    from auth.roles role_row;
  select md5(string_agg(to_jsonb(permission_row)::text, ',' order by permission_row.code collate "C"))
    into codes_before from auth.permissions permission_row;

  -- L3. The memberships that gain the code, by 0136's "active" rule (identity.has_active_membership's and
  -- auth.membership_has_permission's): live, with an unrevoked facility lab role, and no other unrevoked facility role,
  -- active, that grants the code already. The same query is the runbook's pre-sign count ("Before 0184").
  with live_membership as (
    select membership.id, membership.account_id, membership.facility_id
      from identity.staff_facility_memberships membership
      join auth.accounts account_row on account_row.id = membership.account_id
      join identity.staff staff_row on staff_row.id = membership.staff_id
      join identity.facilities facility on facility.id = membership.facility_id
      join identity.organizations organization_row on organization_row.id = membership.organization_id
     where membership.active and membership.migration_hold_reason is null
       and account_row.status = 'active'
       and (account_row.disabled_until is null or account_row.disabled_until <= current_timestamp)
       and staff_row.active and lower(staff_row.verification_status) in ('verified', 'approved', 'active')
       and facility.active and facility.organization_id = membership.organization_id and organization_row.active
  ),
  live_role as (
    select live.id as membership_id, role_row.code as role_code
      from live_membership live
      join auth.account_roles assignment
        on assignment.membership_id = live.id and assignment.account_id = live.account_id
       and assignment.facility_id = live.facility_id and assignment.scope_type = 'facility'
       and assignment.revoked_at is null
      join auth.roles role_row on role_row.code = assignment.role_code and role_row.active
  ),
  gaining as (
    select live.id, live.account_id, live.facility_id
      from live_membership live
     where exists (select 1 from live_role where live_role.membership_id = live.id and live_role.role_code = 'lab')
       and not exists (select 1 from live_role
                         join auth.role_permissions grant_row on grant_row.role_code = live_role.role_code
                          and grant_row.permission_code = 'billing.bill.create'
                        where live_role.membership_id = live.id))
  select count(*) filter (where not identity.sealed_demo_facility(gaining.facility_id)),
         count(distinct gaining.account_id) filter (where not identity.sealed_demo_facility(gaining.facility_id)),
         count(*) filter (where identity.sealed_qa_facility(gaining.facility_id)),
         count(*) filter (where identity.sealed_demo_facility(gaining.facility_id))
    into real_members, real_logins, qa_members, demo_members
    from gaining;
  perform set_config('hid.m0184_gains', format('real %s (%s staff logins), of them at the sealed QA tenant %s; '
    || 'sealed demo %s', real_members, real_logins, qa_members, demo_members), true);
  raise notice '0184 count: live lab memberships that gain billing.bill.create (0136''s rule: their permission check turns from no to yes): % at real facilities (% staff logins; % of them at the sealed QA tenant, which counts as real), % at the sealed demo tenant. Numbers only: the owner answered yes for every lab member (4 December 2026).',
    real_members, real_logins, qa_members, demo_members;

  -- L1 and L2.
  insert into auth.role_permissions (role_code, permission_code) values ('lab', 'billing.bill.create');
  insert into audit.events (
    correlation_id, actor_type, action, outcome, resource_type, resource_id, purpose_of_use, reason,
    provenance, source_system, details
  ) values (
    '0184-lab-bill-create', 'system', 'auth.role-permission.add', 'success', 'role-permission',
    'lab/billing.bill.create', 'healthcare-operations',
    'Owner answer 5 (4 December 2026): lab staff create bills and add lines to them, as the front desk does',
    'migration', 'hid-0184',
    jsonb_build_object('roleCode', 'lab', 'permissionCode', 'billing.bill.create', 'migration', '0184',
                       'decision', 'Billing 2b, owner answer 5 (hid-system#258, 4 December 2026)')
  );

  -- 3. Post-checks.
  mismatch := pg_temp.lab_bill_create_0184_differs();
  if mismatch is not null then
    raise exception using errcode = '55000', message = '0184: post-check failed: ' || mismatch;
  end if;
  if (select string_agg(grant_row.role_code || ' ' || grant_row.permission_code || ' ' || grant_row.granted_at::text,
                        ',' order by grant_row.role_code collate "C", grant_row.permission_code collate "C")
        from auth.role_permissions grant_row
       where (grant_row.role_code, grant_row.permission_code) <> ('lab', 'billing.bill.create'))
     is distinct from rows_before
     or (select string_agg(grant_row.role_code, ',' order by grant_row.role_code collate "C")
           from auth.role_permissions grant_row where grant_row.permission_code = 'billing.bill.create')
        is distinct from (select string_agg(holder, ',' order by holder collate "C")
                            from unnest(string_to_array(holders_before, ',') || 'lab'::text) holder)
     or (select md5(string_agg(to_jsonb(role_row)::text, ',' order by role_row.code collate "C")) from auth.roles role_row)
        is distinct from roles_before
     or (select md5(string_agg(to_jsonb(permission_row)::text, ',' order by permission_row.code collate "C"))
           from auth.permissions permission_row) is distinct from codes_before then
    raise exception using errcode = '55000', message = '0184: post-check failed: the role table';
  end if;

  raise notice '0184: the lab role holds billing.bill.create: lab members create bills and add lines from their next request; one audit row.';
end
$$;
drop function pg_temp.lab_bill_create_0184_differs();
