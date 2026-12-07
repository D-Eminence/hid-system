-- 0186 Payment at the counter by default at a standalone pharmacy or
-- laboratory (billing gap 2A of Lekan's #375; lane D, Ola). Built on the
-- owner's answers of 4 December 2026 (#258 7425928204, answer 3:
-- "Standalone laboratories: Yes", so they default to taking payment at the
-- counter, like pharmacies), Ola's sizing (#258 7416009646, item 1) and
-- re-sizing (7426134847, item 2), and the coordinator's go of 7 December 2026
-- (7480712086: "Billing 0186-0192: go, in your order"). Written on
-- staging-novu-ci-20261005 at 9cff1f1a (0001-0165 live; release J's
-- 0166-0169 and then 0170-0174 follow; lane D's 0178 and 0179 and other
-- files are booked). The number is provisional, a booking in the free run
-- after 0185 (#258); the file takes the next free number when it ships. No
-- body this file makes, replaces or pins names a migration number, so
-- renumbering leaves every md5. The number is written in the "0186: " prefix
-- of every message (both busy refusals: the dry run retries only a file's own
-- number), the transaction marks (hid.m0186_*), the comparison helper's name and
-- the comment on the new function; outside this file in the ledger,
-- components.json, the suite billing-counter-default (its \ir path and the
-- messages it expects), dry-run-attempts.test.mjs and
-- billing-counter-default-one-transaction.test.mjs (both find the file by its
-- name's ending and read the number from it) and the docs. It uses 0126's
-- identity.organization_staff_kinds and Billing's 0158 and 0160 (BILL-1,
-- 0157-0162); nothing 0161-0165 make. The declaration is signed separately.
--
-- THE GAP. The column default of commercial.payment_settings.where_paid
-- ('cashier', 0158) is never reached, because the settings save
-- (commercial.settings_put) writes the wherePaid it is sent. The 'cashier'
-- default bites where a facility has no settings row: in
-- commercial.settings_json (0158), which settings_get and settings_put answer
-- with, so Payment setup preloads "cashier"; and in commercial.payment_record
-- (0160), which refuses HB403 PAYMENT_AT_CASHIER_ONLY to a member whose roles
-- here are only pharmacist or lab (commercial.counter_staff_only). So a
-- standalone pharmacy or laboratory with no cashier and no saved settings row
-- cannot take money, and its counter sale cannot be handed over (a counter
-- sale is paid first). Billing is on at every real facility since the server
-- flag went on (2 December 2026), with or without a settings row.
--
-- WHAT IT DOES (nothing else)
-- D1 commercial.default_where_paid(requested_facility uuid) returns text:
--    'counter' when the facility's organisation is a pharmacy or a
--    laboratory and not a hospital or clinic, else 'cashier'. The kinds are
--    identity.organization_staff_kinds(organization)'s organization_kinds
--    (0126), the one SQL source of the kinds identity-api's sign-in gate reads
--    (src/auth/product-gate.ts, organisationIsHospital: an organisation with no
--    recorded kind, or with hospital or clinic among them, is a hospital), so
--    'other' counts as the kind its product makes it and an organisation
--    promoted from the legacy system is a hospital. Its organisation is
--    identity.facilities.organization_id. A facility that is not found, or
--    whose organisation records no kind, answers 'cashier'. QA and demo
--    facilities are not special: QA Pharmacy and QA Laboratory (0123: an
--    approved pharmacy and laboratory application each) answer 'counter' and
--    QA Hospital (no kind) 'cashier', as a real facility of the same kinds
--    (the demo's laboratory and pharmacy, 0098, likewise).
--    plpgsql (no %ROWTYPE or %TYPE, so making it opens no table), STABLE,
--    not SECURITY DEFINER (it runs as the caller: the two bodies below, which
--    run as the owner of schema commercial), search_path pg_catalog, pg_temp,
--    owned by the owner of schema commercial, EXECUTE for no role but its
--    owner (revoked from PUBLIC, as 0158's other owner-only helpers).
-- D2 commercial.settings_json(uuid) (0158) answers wherePaid
--    coalesce(settings.where_paid, commercial.default_where_paid(facility.id))
--    where it answered coalesce(settings.where_paid, 'cashier'). A saved row
--    always wins (where_paid is NOT NULL); only a facility with no row
--    answers the default. The rest of the answer is unchanged (version 0 with
--    no row, every other default as before).
-- D3 commercial.payment_record(uuid, jsonb, bigint, text, text) (0160)
--    refuses PAYMENT_AT_CASHIER_ONLY when
--    coalesce(settings.where_paid, commercial.default_where_paid(actor.facility_id))
--    is 'cashier' (and the member is counter staff only), where it read
--    coalesce(settings.where_paid, 'cashier'). Nothing else in it changes.
-- D2 and D3 are made as 0157 makes its role functions: each body is
-- recreated from its current definition (pg_get_functiondef) with one
-- textual replacement and nothing else, each md5 pinned before and after.
-- CREATE OR REPLACE keeps each function's owner and ACL (payment_record's
-- EXECUTE for hid_ehr_runtime and hid_schema_test_runtime), and the
-- definition restates its language, STABLE or VOLATILE, SECURITY DEFINER
-- (payment_record only) and search_path, so no grant changes and
-- runtime-grants.sql has no block for this file.
-- No table, column, row, policy, trigger, role, code or role row changes.
-- In particular no settings row is written: a settings row switches 0162's
-- hooks on for its facility (automatic lines and gates), so the default is
-- answered, never saved. With no role or code change there is no audit row
-- (0136's form writes them for role and permission changes) and no 0136-style
-- count in the file (it would have to read the identity tables, which this
-- file does not lock); the runbook's "Before 0186" has the pre-sign count.
--
-- Locks, taken first (step 0), NOWAIT, in one attempt: ACCESS SHARE on
-- commercial.payment_settings, commercial.facility_hmos, commercial.tills
-- and commercial.bills, the tables the two replaced bodies open when they
-- are made, and no other. settings_json is language sql, so making it
-- parses its body and opens the three tables it reads; payment_record is
-- plpgsql and declares commercial.bills%ROWTYPE and
-- commercial.payment_settings%ROWTYPE, which open their tables when it is
-- compiled. D1 is plpgsql with neither, and opens nothing. Without the step,
-- an open ACCESS EXCLUSIVE lock (DDL, VACUUM FULL) on one of the four would
-- make the replacement wait for the runner's 5 s lock_timeout and fail with
-- a lock error the dry run does not retry. A busy table fails the attempt
-- at once and its subtransaction gives back what it took. The attempt is
-- made 50 times, 100 ms apart (about 5 seconds), then 55P03 "0186: ...
-- stayed busy for 5 seconds; nothing applied; run the release again at a
-- quieter time". When this transaction already holds an earlier migration's
-- locks that stop other sessions (the runner's dry run of every pending
-- file), one attempt and no sleep: 55P03 "0186: ... so it does not wait;
-- nothing applied; ...". Both are the runner's busy refusal, so a dry run
-- rolls back and tries again (dry-run-attempts.mjs). ACCESS SHARE conflicts
-- only with ACCESS EXCLUSIVE, so the four are busy only while another
-- session holds or waits for ACCESS EXCLUSIVE on one of them. Replacing a
-- function takes no table lock of its own: a payment or settings call in
-- flight finishes with the body it started with, and the next call uses the
-- new one.
-- What waits while 0186 holds its locks: only ACCESS EXCLUSIVE on the four
-- tables (DDL, VACUUM FULL, LOCK TABLE). Every read and write of them, every
-- billing command and every other table go on.
-- Measured on throwaway PostgreSQL 16 with 0001-0165 applied (fictional
-- data), ten runs with a superuser applier and ten with a NOSUPERUSER
-- NOBYPASSRLS applier, each on a fresh copy: the hold, from the lock attempt
-- to commit, was 11.9-41.5 ms and 13.8-36.8 ms. Behind another session's
-- ACCESS EXCLUSIVE on commercial.tills the file stopped with the 5-second
-- refusal after 4.98 s (both kinds), and with an earlier lock held in its own
-- transaction at once (9 ms), nothing applied. With 0186's transaction open,
-- reads of the four tables, ROW EXCLUSIVE (every write) and EXCLUSIVE on all
-- four, and ACCESS EXCLUSIVE on identity.facilities, identity.organizations,
-- identity.organization_applications and auth.account_roles were granted at
-- once; ACCESS EXCLUSIVE on commercial.tills waited (55P03 under a 200 ms
-- lock_timeout). pg_locks before commit, on tables: ACCESS SHARE on
-- commercial.bills, commercial.facility_hmos, commercial.payment_settings and
-- commercial.tills, and nothing else (no identity, auth or other commercial
-- table). On other objects: ACCESS SHARE on schema commercial and on
-- plpgsql (a function is made there), SHARE UPDATE EXCLUSIVE on the new
-- function (its comment), ACCESS EXCLUSIVE on the comparison helper (dropped
-- at the end) and a lock on this session's own temporary schema, and with the
-- NOSUPERUSER applier ACCESS SHARE on that role; none on the two replaced
-- functions, so their calls go on.
--
-- Old services on this schema: ehr-api calls settings_get, settings_put and
-- payment_record as before (same signatures and answer shapes). At a
-- standalone pharmacy or laboratory with no settings row, GET
-- payment-settings answers wherePaid "counter" (Payment setup preloads it,
-- and saving writes it), and a pharmacist's or lab scientist's payment is
-- taken instead of answering 403 PAYMENT_AT_CASHIER_ONLY. Everywhere else
-- (a saved row, a hospital or clinic, an organisation with no recorded kind,
-- one that is a pharmacy or laboratory and a hospital or clinic) every
-- answer is as before. pharmacy-api, lab-api and identity-api do not call the
-- changed functions. No service changes with this file.
--
-- Undo (owner-signed, one transaction, as the owner of schema commercial;
-- no row to undo). Every lock first, NOWAIT, as step 0 takes them:
--   begin;
--   lock table commercial.payment_settings, commercial.facility_hmos, commercial.tills, commercial.bills
--     in access share mode nowait;
--   do $undo0186$
--   declare
--     done constant text := 'coalesce(settings.where_paid, ''cashier'')';
--   begin
--     execute replace(pg_get_functiondef('commercial.settings_json(uuid)'::regprocedure),
--       'coalesce(settings.where_paid, commercial.default_where_paid(facility.id))', done);
--     execute replace(pg_get_functiondef('commercial.payment_record(uuid,jsonb,bigint,text,text)'::regprocedure),
--       'coalesce(settings.where_paid, commercial.default_where_paid(actor.facility_id))', done);
--     if (select md5(prosrc) from pg_proc where oid = 'commercial.settings_json(uuid)'::regprocedure)
--          is distinct from '49d373b14f8c3a4c851e06690b43cdf1'
--        or (select md5(prosrc) from pg_proc where oid = 'commercial.payment_record(uuid,jsonb,bigint,text,text)'::regprocedure)
--          is distinct from '60a18efffc086786dd9910808049b6a0' then
--       raise exception using errcode = '55000', message = 'undo 0186: a body is not as 0158 and 0160 made it; nothing changed';
--     end if;
--     drop function commercial.default_where_paid(uuid);
--   end
--   $undo0186$;
--   commit;
-- Both bodies are then 0158's and 0160's byte for byte (owner and grants
-- kept), and facilities with no settings row answer 'cashier' again. A
-- standalone pharmacy or laboratory that saved its settings since keeps them
-- (the undo writes no row). The ledger row stays, as 0165's undo leaves its
-- own; to apply 0186 again, remove the ledger row in the same transaction
-- (delete from migration.schema_migrations where version =
-- '0186_billing_counter_default.sql'), and the runner lists it pending. If a
-- later file replaced either body after 0186, its undo runs first: this undo
-- then refuses, nothing changed. No image needs rolling back.
--
-- Release: 0186 on its own or with 0187 (the lab role's billing.bill.create;
-- Ola's order), after release J and lane D's booked files. No service image
-- or website change rides with it (Lekan's Payment setup already sends what it
-- preloads).
-- One other booked file also replaces commercial.payment_record: ADT-1's
-- admission charges (the inpatient sprint's
-- 0172_inpatient_admission_charges.sql, numbered at integration), which
-- restates the whole body, with coalesce(settings.where_paid, 'cashier'),
-- pinned at an earlier BILL-1 body (6f90a43b...). Whichever of the two ships
-- second re-reads the other and re-pins. If ADT-1 ships first, 0186 stops at
-- precondition d, nothing applied, and its replacement text and pins are
-- checked against ADT-1's body before it ships. If 0186 ships first, ADT-1's
-- body keeps 0186's default_where_paid line, or it brings back 'cashier' for
-- every facility with no settings row.
--
-- 0. The locks (above), and two marks for this transaction only: that it
--    holds them (hid.m0186_locked) and the payment settings writes it has
--    made so far (hid.m0186_settings_writes, pg_stat_xact_user_tables).
-- 1. Preconditions (55000, or 42501 for the applier; nothing applied):
--    a. inside one transaction (the mark; under plain psql -f each statement
--       commits on its own and the mark is gone: "0186: runs only inside one
--       transaction ..."; with ON_ERROR_STOP psql stops there; without it
--       psql goes on, steps 2 and 3 check the mark again and refuse with the
--       same words, and step 4 finds the new function missing, so either way
--       nothing outside the session's pg_temp is made or changed);
--       b. 0126, 0158 and 0160 applied; c. not applied
--       yet: "0186: already applied" only when every comparison of the
--       helper below holds (the new function and both bodies as this file
--       leaves them, with their owner, language, volatility, SECURITY
--       DEFINER, search_path and grants); any other state with the new
--       function or a body as this file leaves it: "not in the reviewed
--       state"; d. by md5
--       of pg_proc.prosrc: the two bodies replaced (0158's settings_json
--       49d373b14f8c3a4c851e06690b43cdf1, 0160's payment_record
--       60a18efffc086786dd9910808049b6a0), and the two the new answers rely
--       on, 0126's identity.organization_staff_kinds(uuid)
--       2efbf3a5beb8577a60987c378d98f691 and 0160's
--       commercial.counter_staff_only(uuid) 9352cab0a5c41b0c964aa989bc7cc117;
--       e. the two replaced bodies owned by the owner of schema commercial and
--       set as 0158 and 0160 made them (language, volatility, SECURITY
--       DEFINER, search_path), settings_json executable by its owner alone
--       and payment_record by its owner, hid_ehr_runtime and
--       hid_schema_test_runtime alone (EXECUTE only, no grant option, no
--       PUBLIC); f. identity.facilities.organization_id a uuid column, and
--       the owner of schema commercial may read identity.facilities and
--       execute identity.organization_staff_kinds(uuid) (the new function runs
--       as that owner inside the two bodies); g. the applier is the owner of
--       schema commercial (42501), so the new function has the same owner and
--       the two bodies can be replaced.
-- Step 4's comparisons are one helper, made after step 0 for this
-- transaction (pg_temp, dropped at the end, as 0165 makes its own):
-- pg_temp.billing_counter_default_0186_differs() names what differs from
-- what 0186 leaves, or answers null; 1c asks it too. It reads the system
-- catalogue only.
-- 2. D1, its grants (none) and comment, in one block that checks the mark
--    first (the three statements run by EXECUTE as written, so the function
--    is what a plain CREATE makes). 3. D2 and D3, in one block that checks
--    the mark first. No row and no grant.
-- 4. Post-checks (55000): every comparison of the helper; both replaced
--    functions' ACLs exactly as before the file; and no payment settings row
--    inserted, updated or deleted while it ran.

-- 0. The locks, NOWAIT, at most 5 s; one attempt when this transaction already holds an earlier migration's locks.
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
      lock table commercial.payment_settings, commercial.facility_hmos, commercial.tills, commercial.bills
        in access share mode nowait;
      exit;
    exception when lock_not_available then
      -- Both endings are the runner's busy refusal (dry-run-attempts.mjs), so a dry run tries again.
      if holding then
        raise exception using errcode = '55P03',
          message = '0186: commercial.payment_settings, commercial.facility_hmos, commercial.tills or commercial.bills '
            || '(the tables the two replaced bodies open when they are made) is busy, and this transaction already '
            || 'holds an earlier migration''s locks, so it does not wait; nothing applied; run the release again at a '
            || 'quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0186: commercial.payment_settings, commercial.facility_hmos, commercial.tills or commercial.bills '
            || '(the tables the two replaced bodies open when they are made) stayed busy for 5 seconds; nothing '
            || 'applied; run the release again at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
  -- For this transaction only: the locks are held, and the payment settings writes made so far (step 4 compares).
  perform set_config('hid.m0186_locked', 'held', true);
  perform set_config('hid.m0186_settings_writes',
    coalesce((select (stats.n_tup_ins + stats.n_tup_upd + stats.n_tup_del)::text from pg_stat_xact_user_tables stats
               where stats.relid = 'commercial.payment_settings'::regclass), '0'), true);
end
$locks$;

-- Step 4's comparisons, as one helper for this file (as 0165 makes its own in pg_temp), dropped at its end: it names
-- what differs from what 0186 leaves, or answers null. Precondition c answers "already applied" only when it answers
-- null, and step 4 asks it again after the file. It finds the functions by to_regprocedure, so it answers for a state
-- with a part missing, and reads the system catalogue only.
create or replace function pg_temp.billing_counter_default_0186_differs()
returns text
language plpgsql
set search_path = pg_catalog, pg_temp
as $differs$
declare
  owner_oid constant oid := (select namespace.nspowner from pg_namespace namespace
                              where namespace.nspname = 'commercial');
  differs text[] := '{}';
  mismatch text;
begin
  if to_regprocedure('commercial.default_where_paid(uuid)') is null then
    return 'commercial.default_where_paid(uuid) is missing';
  end if;
  -- The three bodies exactly, with their owner, language, volatility, SECURITY DEFINER and search_path.
  select string_agg(expected.signature, ', ' order by expected.signature) into mismatch
    from (values
      ('commercial.default_where_paid(uuid)', '32b498cb02a64b83f1dd5cefff549927', 'plpgsql', 's', false),
      ('commercial.settings_json(uuid)', 'db4a68e4975486d418818d030d8066e4', 'sql', 's', false),
      ('commercial.payment_record(uuid,jsonb,bigint,text,text)', '5d2475a456a85edd9a04bf29e38cd900', 'plpgsql', 'v',
       true)
    ) expected(signature, body_md5, language_name, volatility, definer)
   where not exists (select 1 from pg_proc proc
                      where proc.oid = to_regprocedure(expected.signature)
                        and md5(proc.prosrc) = expected.body_md5 and proc.proowner = owner_oid
                        and proc.prolang = (select language_row.oid from pg_language language_row
                                             where language_row.lanname = expected.language_name)
                        and proc.provolatile = expected.volatility and proc.prosecdef = expected.definer
                        and proc.proconfig = array['search_path=pg_catalog, pg_temp']);
  if mismatch is not null then
    differs := differs || ('the functions (' || mismatch || ')');
  end if;
  -- D1 as made: one uuid argument named requested_facility, returning text, not a set.
  if not exists (select 1 from pg_proc proc
                  where proc.oid = 'commercial.default_where_paid(uuid)'::regprocedure
                    and proc.prorettype = 'text'::regtype and not proc.proretset and proc.prokind = 'f'
                    and proc.proargnames = array['requested_facility']) then
    differs := differs || 'commercial.default_where_paid''s signature'::text;
  end if;
  -- The grants: the new function and settings_json executed by their owner alone; payment_record by its owner,
  -- hid_ehr_runtime and hid_schema_test_runtime alone (EXECUTE, no grant option); never PUBLIC.
  select string_agg(distinct proc.oid::regprocedure::text, ', ') into mismatch
    from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
   where proc.oid in (to_regprocedure('commercial.default_where_paid(uuid)'),
                      to_regprocedure('commercial.settings_json(uuid)'),
                      to_regprocedure('commercial.payment_record(uuid,jsonb,bigint,text,text)'))
     and acl.grantee <> proc.proowner
     and (acl.grantee = 0 or acl.is_grantable or acl.privilege_type <> 'EXECUTE'
          or proc.oid <> to_regprocedure('commercial.payment_record(uuid,jsonb,bigint,text,text)')
          or pg_get_userbyid(acl.grantee) not in ('hid_ehr_runtime', 'hid_schema_test_runtime'));
  if mismatch is not null then
    differs := differs || ('the grants (' || mismatch || ')');
  end if;
  return case when cardinality(differs) = 0 then null else array_to_string(differs, '; ') end;
end
$differs$;

-- 1. Preconditions (under the locks).
do $$
declare
  owner_oid oid;
  mismatch text;
begin
  -- a. One transaction: step 0's mark is set for its transaction alone.
  if coalesce(current_setting('hid.m0186_locked', true), '') <> 'held' then
    raise exception using errcode = '55000',
      message = '0186: runs only inside one transaction (the runner, or psql --single-transaction with ON_ERROR_STOP); '
        || 'nothing applied';
  end if;
  -- b. 0126's kinds, 0158's settings and 0160's payment command.
  if to_regprocedure('identity.organization_staff_kinds(uuid)') is null
     or to_regclass('commercial.payment_settings') is null
     or to_regprocedure('commercial.settings_json(uuid)') is null
     or to_regprocedure('commercial.payment_record(uuid,jsonb,bigint,text,text)') is null
     or to_regprocedure('commercial.counter_staff_only(uuid)') is null then
    raise exception using errcode = '55000',
      message = '0186: 0126, 0158 and 0160 must be applied first; nothing applied';
  end if;
  -- c. Not applied yet.
  if to_regprocedure('commercial.default_where_paid(uuid)') is not null
     or (select md5(proc.prosrc) from pg_proc proc where proc.oid = 'commercial.settings_json(uuid)'::regprocedure)
        = 'db4a68e4975486d418818d030d8066e4'
     or (select md5(proc.prosrc) from pg_proc proc
          where proc.oid = 'commercial.payment_record(uuid,jsonb,bigint,text,text)'::regprocedure)
        = '5d2475a456a85edd9a04bf29e38cd900' then
    mismatch := pg_temp.billing_counter_default_0186_differs();
    if mismatch is null then
      raise exception using errcode = '55000', message = '0186: already applied';
    end if;
    raise exception using errcode = '55000',
      message = '0186: commercial.default_where_paid or a body as 0186 leaves it is there, but not all of 0186 ('
        || mismatch || '); not in the reviewed state; nothing applied';
  end if;
  -- d. What the file replaces, and what the new answers rely on, by md5.
  select string_agg(expected.signature, ', ' order by expected.signature) into mismatch
    from (values
      ('commercial.settings_json(uuid)', '49d373b14f8c3a4c851e06690b43cdf1'),
      ('commercial.payment_record(uuid,jsonb,bigint,text,text)', '60a18efffc086786dd9910808049b6a0'),
      ('commercial.counter_staff_only(uuid)', '9352cab0a5c41b0c964aa989bc7cc117'),
      ('identity.organization_staff_kinds(uuid)', '2efbf3a5beb8577a60987c378d98f691')
    ) expected(signature, body_md5)
   where (select md5(proc.prosrc) from pg_proc proc where proc.oid = to_regprocedure(expected.signature))
         is distinct from expected.body_md5;
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = '0186: these functions are not the ones this file replaces or relies on: ' || mismatch
        || '; nothing applied';
  end if;
  -- e. The two replaced bodies' owner, settings and grants as 0158 and 0160 (and runtime-grants.sql) leave them.
  owner_oid := (select namespace.nspowner from pg_namespace namespace where namespace.nspname = 'commercial');
  if (select count(*) from pg_proc proc
       where (proc.oid = 'commercial.settings_json(uuid)'::regprocedure
              and proc.prolang = (select oid from pg_language where lanname = 'sql')
              and proc.provolatile = 's' and not proc.prosecdef)
          or (proc.oid = 'commercial.payment_record(uuid,jsonb,bigint,text,text)'::regprocedure
              and proc.prolang = (select oid from pg_language where lanname = 'plpgsql')
              and proc.provolatile = 'v' and proc.prosecdef)) <> 2
     or exists (select 1 from pg_proc proc
                 where proc.oid in ('commercial.settings_json(uuid)'::regprocedure,
                                    'commercial.payment_record(uuid,jsonb,bigint,text,text)'::regprocedure)
                   and (proc.proowner <> owner_oid
                        or proc.proconfig is distinct from array['search_path=pg_catalog, pg_temp'])) then
    raise exception using errcode = '55000',
      message = '0186: commercial.settings_json or commercial.payment_record is not owned or set as 0158 and 0160 '
        || 'made them; nothing applied';
  end if;
  if exists (select 1 from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
              where proc.oid in ('commercial.settings_json(uuid)'::regprocedure,
                                 'commercial.payment_record(uuid,jsonb,bigint,text,text)'::regprocedure)
                and acl.grantee <> proc.proowner
                and (acl.grantee = 0 or acl.is_grantable or acl.privilege_type <> 'EXECUTE'
                     or proc.oid = 'commercial.settings_json(uuid)'::regprocedure
                     or pg_get_userbyid(acl.grantee) not in ('hid_ehr_runtime', 'hid_schema_test_runtime'))) then
    raise exception using errcode = '55000',
      message = '0186: commercial.settings_json or commercial.payment_record is granted to another role than 0158, '
        || '0160 and runtime-grants.sql grant it; nothing applied';
  end if;
  -- f. What the new function reads, as the owner it runs as inside the two bodies.
  if not exists (select 1 from pg_attribute attribute
                  where attribute.attrelid = 'identity.facilities'::regclass and attribute.attname = 'organization_id'
                    and not attribute.attisdropped and attribute.atttypid = 'uuid'::regtype)
     or not has_table_privilege(owner_oid, 'identity.facilities', 'SELECT')
     or not has_function_privilege(owner_oid, 'identity.organization_staff_kinds(uuid)', 'EXECUTE') then
    raise exception using errcode = '55000',
      message = format('0186: identity.facilities has no uuid organization_id, or %s (the owner of schema commercial) '
        || 'may not read it or execute identity.organization_staff_kinds(uuid); nothing applied',
        pg_get_userbyid(owner_oid));
  end if;
  -- g. The applier owns schema commercial (and so both bodies), so the new function has the same owner.
  if owner_oid is distinct from (select role_row.oid from pg_roles role_row where role_row.rolname = current_user) then
    raise exception using errcode = '42501',
      message = format('0186: apply 0186 as %s, the owner of schema commercial (the role that applied 0157-0162), '
        || 'not %s; nothing applied', pg_get_userbyid(owner_oid), current_user);
  end if;
  -- For step 4: both replaced functions' ACLs as they are now (CREATE OR REPLACE keeps them).
  perform set_config('hid.m0186_acls',
    (select string_agg(proc.oid::regprocedure::text || '=' || coalesce(proc.proacl::text, '-'), ' '
                       order by proc.oid::regprocedure::text)
       from pg_proc proc
      where proc.oid in ('commercial.settings_json(uuid)'::regprocedure,
                         'commercial.payment_record(uuid,jsonb,bigint,text,text)'::regprocedure)), true);
end
$$;

-- 2. D1: the default for a facility with no settings row, its grants (none) and comment. One block that checks step 0's
-- mark first, as step 3 does, so a run outside one transaction makes nothing here; the three statements are the plain
-- ones, run by EXECUTE, so the function's text (body md5 32b498cb...) is what a plain CREATE gives.
do $d1$
begin
  if coalesce(current_setting('hid.m0186_locked', true), '') <> 'held' then
    raise exception using errcode = '55000',
      message = '0186: runs only inside one transaction (the runner, or psql --single-transaction with ON_ERROR_STOP); '
        || 'nothing applied';
  end if;
  execute $create$
create function commercial.default_where_paid(requested_facility uuid)
returns text
language plpgsql
stable
set search_path = pg_catalog, pg_temp
as $$
declare
  kinds text[];
begin
  -- The kinds of the facility's organisation, as identity-api's sign-in gate reads them: none recorded, or hospital or
  -- clinic among them, is a hospital.
  select staff_kinds.organization_kinds into kinds
    from identity.facilities facility
   cross join lateral identity.organization_staff_kinds(facility.organization_id) staff_kinds
   where facility.id = requested_facility;
  if ('pharmacy' = any (kinds) or 'laboratory' = any (kinds))
     and not ('hospital' = any (kinds) or 'clinic' = any (kinds)) then
    return 'counter';
  end if;
  return 'cashier';
end
$$
$create$;
  execute 'revoke all on function commercial.default_where_paid(uuid) from public';
  execute $comment$comment on function commercial.default_where_paid(uuid) is
  '0186 (billing gap 2A; owner answer 3 of 4 December 2026): where a facility with no payment settings row takes money. counter when its organisation''s kinds (identity.organization_staff_kinds, as the sign-in gate reads them) include pharmacy or laboratory and neither hospital nor clinic; otherwise cashier (also with no recorded kind). commercial.settings_json and commercial.payment_record use it only where no row is saved; a saved row always wins. Owner only.'$comment$;
end
$d1$;

-- 3. D2 and D3: each body from its current definition with one replacement and nothing else (as 0157 makes its role
-- functions), so the owner, ACL, language, volatility, SECURITY DEFINER and search_path stay as they are.
do $$
declare
  old_text constant text := 'coalesce(settings.where_paid, ''cashier'')';
  replacements constant jsonb := '[
    {"f": "commercial.settings_json(uuid)",
     "to": "coalesce(settings.where_paid, commercial.default_where_paid(facility.id))"},
    {"f": "commercial.payment_record(uuid,jsonb,bigint,text,text)",
     "to": "coalesce(settings.where_paid, commercial.default_where_paid(actor.facility_id))"}]';
  entry jsonb;
  source text;
begin
  if coalesce(current_setting('hid.m0186_locked', true), '') <> 'held' then
    raise exception using errcode = '55000',
      message = '0186: runs only inside one transaction (the runner, or psql --single-transaction with ON_ERROR_STOP); '
        || 'nothing applied';
  end if;
  for entry in select value from jsonb_array_elements(replacements) loop
    source := pg_get_functiondef(to_regprocedure(entry->>'f'));
    if (length(source) - length(replace(source, old_text, ''))) / length(old_text) <> 1 then
      raise exception using errcode = '55000',
        message = '0186: ' || (entry->>'f') || ' does not read the default once as 0158 and 0160 made it; '
          || 'nothing applied';
    end if;
    execute replace(source, old_text, entry->>'to');
  end loop;
end
$$;

-- 4. Post-checks: every comparison of the helper, the two ACLs as before, and no settings row written.
do $$
declare
  mismatch text := pg_temp.billing_counter_default_0186_differs();
begin
  if mismatch is not null then
    raise exception using errcode = '55000', message = '0186: not as this file makes them: ' || mismatch;
  end if;
  if (select string_agg(proc.oid::regprocedure::text || '=' || coalesce(proc.proacl::text, '-'), ' '
                        order by proc.oid::regprocedure::text)
        from pg_proc proc
       where proc.oid in ('commercial.settings_json(uuid)'::regprocedure,
                          'commercial.payment_record(uuid,jsonb,bigint,text,text)'::regprocedure))
     is distinct from current_setting('hid.m0186_acls', true) then
    raise exception using errcode = '55000', message = '0186: the grants of a replaced function changed';
  end if;
  if coalesce((select (stats.n_tup_ins + stats.n_tup_upd + stats.n_tup_del)::text from pg_stat_xact_user_tables stats
                where stats.relid = 'commercial.payment_settings'::regclass), '0')
     is distinct from current_setting('hid.m0186_settings_writes', true) then
    raise exception using errcode = '55000', message = '0186: a payment settings row was written; it must write none';
  end if;
  raise notice using message = '0186: a standalone pharmacy or laboratory with no payment settings row takes money at '
    || 'the counter; every saved row, and every other facility, answers as before.';
end
$$;
drop function pg_temp.billing_counter_default_0186_differs();
