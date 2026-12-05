-- EARN-1 E5 (Partner Hub, provisional 0214): the payments of the partner
-- network: the payments Health ID records, their allocations to commissions
-- and their reversals; the partner's overview, earnings, payments and reports;
-- the admin console's overview, adjustments, payments, reversals, reports and
-- the one-time import; and the two sealed QA partner logins. Written on
-- feature/earn1-e5-payments on E4 (53b5eba1; 0001-0164, E1, E2, E3 and E4
-- applied). The number is provisional: EARN-1 holds the block 0210-0214 for
-- E1-E5 on #258 and is renumbered at integration, in release order
-- (docs/PARTNER_HUB_CONTRACT.md, section 16, Q-R3). No number appears in this
-- file's DO tag, refusals, pins, preconditions, audit rows or correlation ids;
-- E1, E2, E3 and E4 are found by their objects. Renumbering renames the file
-- and changes only the comments that name its number (these first lines and
-- the undo note's file name), and so the sha256; no statement changes. The
-- declaration in config/production-schema-compatibility.json stays as it is
-- until the owner signs this file.
--
-- Decisions this file builds, verbatim from the contract: the owner's Q-O2 A
-- (Health ID staff record the payments and their reversals in the admin
-- console), Q-O5 A (a reversal is a row of its own, with a reason of at least
-- 10 characters, never undone), Q-O8 B (the one-time import of contract 15.2)
-- and Q-O10 (the two sealed QA partner logins); Rahman's Q-R2 A (one
-- owner-relative policy per table, scope inside the functions), Q-R5 A
-- (grants at the end of runtime-grants.sql, unguarded), Q-R6 (the QA members
-- and their accounts stay on one side) and Q-R7 A (no foreign key to a shared
-- table, and none on a *_by_account_id column). PENDING, built at the
-- recommended option: Q-D2 (a payment is a method and a reference; no bank or
-- card data), Q-D3 (the ledger is kept; nothing here deletes a payment,
-- allocation or reversal), Q-D5 (a master never sees another member's
-- payments, allocations or commission rows) and Q-D6 (the payment email names
-- no amount: the notify of admin_record_payment carries the payment id and the
-- recipient only).
--
-- WHAT IT DOES (nothing else)
-- T1-T3 the three tables of contract 5.5 in schema partner, owned by the
--    applier: payments, payment_allocations and payment_reversals. Each has
--    row level security enabled and forced, exactly one policy,
--    partner_owner_rows (contract 5.1: owner-relative, the same text
--    everywhere, pinned by md5), nothing for PUBLIC and no privilege for any
--    runtime role; a no_truncate trigger and an append_only trigger through
--    platform.reject_mutation. Every foreign key stays inside schema partner,
--    ON DELETE RESTRICT, declared in the CREATE TABLE. Money is bigint kobo;
--    every sum is computed in numeric.
-- F1 three internal helpers, no grant: payment_json (PaymentRow and
--    AdminPaymentRow), registrations_json (the six months of registrations of
--    a set of members) and report_rows (the seven report kinds of contract
--    9.1, for the partner and for the admin).
-- F2 entry points, EXECUTE for hid_identity_runtime and
--    hid_schema_test_runtime only, each where the role exists
--    (runtime-grants.sql gives the same at its end): 6.3 #11, #23, #25, #26
--    and #29; 6.4 #30, #53-#57, #65 and #66 (13).
-- Replaced (CREATE OR REPLACE, the same signature, result and argument
--    names, owner and ACL; each body pinned first):
--    partner.commission_balance (E4's stand-in): allocated is the sum of the
--      commission's allocations whose payment is not reversed;
--    partner.member_totals (E4's): paid is the sum of the member's payments
--      not reversed, outstanding is earned less the allocations of its
--      commissions whose payment is not reversed.
--    Both stay language sql, as E4 made them. No other function of E2, E3 or
--    E4 is replaced: every figure their answers show of payments comes through
--    these two.
-- Q  the sealed QA step (contract 14), last, only where 0123 installed the
--    sealed QA tenant (QA Hospital is a QA facility). It copies 0151's steps,
--    their order, checks and refusals, but for the ownership check: two
--    identity.sealed_qa_members account rows first, two auth.accounts rows
--    (pending_reset, no password, the email verified, source hid-sealed-qa),
--    two partner members (is_qa, source qa_seed, linked to their accounts,
--    active, no creator; the field member's parent the master), one parent
--    history row each and one audit row each as the system actor. Everywhere
--    else it writes nothing and a NOTICE says so.
-- No seed. Without the QA tenant no audit row and no existing row changes.
--
-- Which file creates each function of contract section 6. Signatures never
-- change between files; a function that gains a dependency is replaced by
-- CREATE OR REPLACE with the same signature, pinning the body before it.
--   E2 (52): lagos_day, normalize_email, caller, admin_caller,
--       visible_members, finance_member, gate_open, audit, record_event,
--       command_replay, command_record, invitation_issue,
--       override_beneficiary, member_totals, validate_rates, the five guards,
--       body_sha256, member_json, event_json; #1-#10, #12-#16, #27, #28,
--       #31-#35, #58-#64.
--   E3 (23): normalize_name_key, normalize_phone_digits, duplicate_matches,
--       identity_name_match, lead_json, lead_commissions,
--       lead_services_guard; #17-#22, #36-#39, #43-#48. Replaces
--       member_totals (facilities, onboarded).
--   E4 (15): resolve_rate, compute_commissions, commission_balance,
--       commission_rules_guard, rule_json, transaction_json, earning_json;
--       #24, #40-#42, #49-#52. Replaces validate_rates, member_totals
--       (earned), lead_commissions, admin_member_create and member_invite.
--   created here (16): payment_json, registrations_json, report_rows; #11,
--       #23, #25, #26, #29, #30, #53-#57, #65, #66. Replaces
--       commission_balance (allocated, outstanding, payment status) and
--       member_totals (paid, outstanding).
-- Every function of contract section 6 now exists: 6.2 #1-#7, 6.3 #8-#29,
-- 6.4 #30-#66 and every helper of 6.1. Team performance (#27) and the
-- activity (#28, #64) are E2's; their paid figures and the finance events
-- come through member_totals and the event scopes, unchanged.
--
-- The sealed QA logins, fixed ids in 0123's id space (c0a0 then the kind;
-- accounts are kind 3, and partner members take a new kind, e). No other lane
-- holds them (every branch and remote ref was read for c0a0 ids):
--   account c0a00003-0000-4000-8000-0000000000e1
--     earn@healthidentitydirectory.com "QA Partner Master"
--     subject sealed-qa:c0a00003-0000-4000-8000-0000000000e1
--   account c0a00003-0000-4000-8000-0000000000e2
--     earn2@healthidentitydirectory.com "QA Partner Field"
--     subject sealed-qa:c0a00003-0000-4000-8000-0000000000e2
--   member c0a0000e-0000-4000-8000-0000000000e1, the master, the first
--     account's
--   member c0a0000e-0000-4000-8000-0000000000e2, the field member, the second
--     account's, its parent the master
-- The history rows take generated ids. Audit: correlation
-- earn1-sealed-qa-partner-logins, action identity.sealed-qa.partner-login-add,
-- resource partner-member (the member id), details the member id, the account
-- id, the member type and the decision Q-O10; no name, address or number.
-- Before signing, the owner may run, read-only, on production (each of the
-- five counts must be 0 for both addresses):
--   with addresses(email) as (values ('earn@healthidentitydirectory.com'),
--                                    ('earn2@healthidentitydirectory.com'))
--   select x.email,
--          (select count(*) from auth.accounts a where lower(a.email) = x.email
--            and a.status <> 'deleted') as accounts,
--          (select count(*) from identity.staff s where lower(s.email) = x.email) as staff,
--          (select count(*) from identity.organization_applications o
--            where lower(o.administrator_email) = x.email
--              and o.status in ('pending_verification', 'ready_for_review')) as open_applications,
--          (select count(*) from identity.staff_invitations i where lower(i.invitee_email) = x.email
--            and i.status = 'pending' and i.expires_at > clock_timestamp()) as pending_invitations,
--          (select count(*) from partner.members m where m.email = x.email) as partner_members
--     from addresses x order by x.email;
-- After this file the owner activates both logins with Forgot password on the
-- partner site (the partner-reset action, audience staff). With the flag off
-- they are served through the QA bypass once an agreement version is active
-- and accepted. Agents a QA master invites are QA and need an address of the
-- owner's domain (earn+agent1@healthidentitydirectory.com and the like).
--
-- Refusals of the QA step (55000, nothing written, the release stops):
--   earn1e: SEALED_QA_ID_TAKEN, on every database: an account at either
--     account id or with either subject, either account id a sealed QA
--     member, or a partner member at either member id, unless the accounts
--     (id, subject) and the members (id, account, type, is_qa, source
--     qa_seed) are exactly this step's and both accounts are sealed QA
--     members: that is a redo after the undo, which cannot remove them, and
--     then the step writes nothing.
--   earn1e: SEALED_QA_ADDRESS_TAKEN, where the tenant is installed: either
--     address is held, in any case, by an account that is not deleted, a staff
--     record, the first administrator of an open organization application, the
--     invitee of a pending staff invitation not yet expired (0123's rule, as
--     0151 writes it), or a partner member that is not this step's.
--
-- Pins (measured on a copy of the live schema at 0164 with E1, E2, E3 and E4;
-- confirm on live e822557e before signing). md5 of pg_proc.prosrc, with
-- SECURITY DEFINER, volatility and the function's settings (auth.*:
-- search_path=auth, pg_temp; identity.*: search_path=pg_catalog, pg_temp;
-- platform.*: none); the bodies this file's functions and its QA step reach:
--   platform.reject_mutation()                398738f39f6eebed2c54da5009495def  invoker, volatile
--   platform.current_account_id()             b715ffe72856836d13ab16656fa6e94a  invoker, stable
--   platform.current_actor_subject()          cf14c2d4a16d44a79ea9dbef9dc79c2b  invoker, stable
--   platform.current_correlation_id()         48d3bf187101d33bfda51dac829aa223  invoker, stable
--   auth.account_id_for_subject(text)         4678770cf6a210034740f09422fdfbaa  definer, stable
--   auth.account_has_platform_permission(uuid,text)
--                                             2145c72b864abf1b69d23d96265e5ba7  definer, stable
--   identity.sealed_qa_recipient(text)        7bb9434e607271d72c1e02f0961bce13  invoker, immutable
--   identity.sealed_qa_account(uuid)          2c19c76bff02b394097724f99e09fc9d  definer, stable
--   identity.sealed_qa_ids(text)              9c981f879f71bd5c21768a49d5eeb8c0  definer, stable
--   identity.sealed_qa_members_not_demo()     b306df4f70f9d207467cedbf75a5c7aa  definer, volatile
--     (and its trigger sealed_qa_members_not_demo on
--     identity.sealed_qa_members, before insert, for each row, enabled)
--   identity.demo_members_never_qa()          36d7fcc27e5c496a6b5dba46b4901386  definer, volatile
--   identity.sealed_demo_account(uuid)        16eae1d6c33b3bef793796cf66f1cdf6  definer, stable (0098)
--   identity.sealed_qa_facility(uuid)         fe9846d94cd744bf37c3f72053d9931f  definer, stable
--     (0151's install check, which this file copies)
-- Both addresses must be of the owner's domain (identity.sealed_qa_recipient).
-- The audit pins of contract 12.1 (the writes audit through E2's
-- partner.audit, and the QA step writes audit.events itself), md5 of
-- pg_get_constraintdef on audit.events, each a validated CHECK:
--   audit_actor_type_ck      d630642d19ec60d7d0cfab2d90533dba
--   audit_actor_facility_ck  d74856f4b11b9e7e378d1a586f3a284b
--   audit_platform_scope_ck  bc5f610696515dc7475eadde912e0a30
--   the system/subject check, found by its definition, exactly one:
--                            00e01007dbbeaae3cbdabec2d9602933
--   audit.authorize_platform_event() 41e4102669ab23df53ac4d73badc8a8c (definer,
--   search_path=audit, auth, pg_temp), and its trigger
--   audit_platform_authority (before insert, for each row, enabled).
-- The columns the functions and the QA step read or write, by name and type:
-- auth.accounts (id, subject, email, display_name, status, email_verified_at,
-- source_system, password_hash), identity.sealed_qa_members (member_kind,
-- member_id), identity.facilities (id, organization_id), identity.staff (id,
-- email), identity.organization_applications (administrator_email, status),
-- identity.staff_invitations (invitee_email, status, expires_at) and the
-- audit.events columns written. No key or check of a shared table is pinned:
-- no foreign key here leaves schema partner.
-- E2, E3 and E4 as reviewed (read only while this file is absent, so no later
-- file can have replaced anything): their 90 functions at their md5s (as E4's
-- post-checks left them: commission_balance 61f988adddbee5ef3afa6afba8e53b9b
-- and member_totals da0e81d8f2221f271e6da5817ac03427 among them), the
-- constraints of their tables (E2's dfd684d99fa8e0aa7456fdb18307b0e6, E3's
-- 4249a053ec553412586ec24027aae462, E4's 2506c5462b1bd0597e5316e06ad7f6f8),
-- their indexes (c8d55e4d3348a3e1cd80a30f0d12f75e,
-- c7bd04ba9cd3dc1b068257d036f07d82, 376e2f899dc169a114c20aba573b0947), the
-- four foreign keys that leave the schema, their 46 triggers, their twenty
-- policies, the columns of E3 and E4 that may be null and the generated
-- columns.
--
-- Locks, taken first, NOWAIT, in one attempt made up to 50 times 100 ms apart
-- (about 5 seconds), then 55P03 "earn1e: ... stayed busy for 5 seconds;
-- nothing applied; run the release again at a quieter time"; one attempt, no
-- sleep, when this transaction already holds an earlier migration's locks
-- (the dry run applies every pending file in one transaction: "... so it does
-- not wait; nothing applied; ..."). Each table is locked where the applier
-- may lock it (schema partner's tables where it owns the schema and the
-- table); otherwise step 1 refuses, saying what differs. The same locks on
-- every database, the QA tenant installed or not:
--   SHARE ROW EXCLUSIVE on partner.members and partner.commissions (the
--   foreign keys of the payment tables to them: each CREATE TABLE takes this
--   lock, and without it first the file would queue behind a member or
--   commission write);
--   ROW EXCLUSIVE on the four tables the QA step writes:
--   partner.member_parent_history, identity.sealed_qa_members, auth.accounts
--   and audit.events (as 0151 takes its write locks);
--   SHARE on identity.staff_invitations, identity.organization_applications
--   and identity.staff (0151's two, so no invitation or application can name
--   either address between the check and commit; and staff records, which
--   0151's own staff insert kept from the addresses and this file does not
--   write);
--   ACCESS SHARE on partner.leads and partner.commission_adjustments (the
--   bodies of member_totals and commission_balance name them, and a language
--   sql CREATE OR REPLACE takes this lock on what its body names), on
--   identity.sealed_demo_members (0123's seal trigger reads it) and on
--   identity.facilities (the install check reads it);
--   0123's sealed QA install lock (the transaction advisory lock
--   hid-sealed-qa-install) and the ledger lock (hid-partner-ledger), each
--   tried and not waited for, so no 0123 install and no ledger write (a rate,
--   member, transaction or payment) runs beside the QA step's member rows.
-- Every function that names a shared table is plpgsql, whose body takes no
-- lock when it is created. What waits while this runs: not readers, not
-- sign-in, refresh or logout, not a row lock or a foreign key check into
-- these tables, and not ordinary account, audit or sealed member writes (ROW
-- EXCLUSIVE does not conflict with ROW EXCLUSIVE). The writers of these rows
-- wait until this file commits (milliseconds; in the dry run, until the end of
-- the run's transaction):
--   partner.members: a member created or updated (an admin, a master inviting
--     or editing an agent, a partner editing itself) and an invitation
--     accepted (it sets account_id);
--   partner.commissions: a transaction recorded (its commissions);
--   identity.staff_invitations, identity.organization_applications and
--     identity.staff: a staff invitation sent, accepted or cancelled, an
--     organization application submitted or reviewed, a staff record created
--     or edited;
--   the ledger and install advisory locks: a ledger write or a 0123 install
--     running makes this file's attempt fail and try again (it never waits).
-- Run it outside partner onboarding sessions and staff onboarding, with no
-- vacuum or analyze on partner.members and partner.commissions and no index
-- build on any table above (each gives the busy refusal). Waits that are not
-- NOWAIT (an index or catalog maintenance) end at the runner's lock_timeout
-- (nothing applied).
--
-- Old services on this schema: nothing they read changes shape. Release K's
-- identity-api calls nothing here. Once identity-api serves the partner
-- routes, every route of contract sections 8-10 answers (the admin ones and
-- the QA bypass with the flag off, contract 3); POST /imports answers 503
-- while the flag is off (identity-api's rule); the paid and outstanding
-- figures of E2's and E4's answers count the payments.
--
-- Undo (not in the ledger; docs/rollback/0214_partner_payments_and_reports.md;
-- by hand, only if the owner signs it, and only after the three tables are
-- exported: they are payment records, kept 6 years under Q-D3): drop the
-- three tables and the 16 functions and put E4's commission_balance and
-- member_totals back, in one transaction. Dropping the tables takes ACCESS
-- EXCLUSIVE on partner.members and partner.commissions and on nothing outside
-- schema partner. The QA rows cannot be removed (identity.sealed_qa_members
-- and the history are append-only, members and accounts are never deleted):
-- the undo sets inactive the members under them (the agents the QA master
-- invited), then the two members, and disables the two accounts; a redo
-- then meets its own rows (SEALED_QA_ID_TAKEN above).
--
-- The whole file is one statement (do $earn1e$), so whatever raises in it,
-- however the file is run, applies nothing:
-- 0. The locks (above).
-- 1. Preconditions (55000, or 42501 for ownership and privileges; nothing
--    applied), read under a fixed search_path (pg_catalog, pg_temp; the
--    session's is put back at the end):
--    a. E1, by its schema; the applier owns schema partner (contract 5.1:
--       equality, not membership); E2, E3 and E4, by their objects (their
--       twenty tables and 90 functions);
--    b. not applied yet: "earn1e: already applied" when every table and
--       function of this file is there (the QA rows are data, not counted);
--       "earn1e: schema partner is not in the reviewed state" when only part
--       of it is, or when none of it is and schema partner holds anything
--       beyond E2's, E3's and E4's objects;
--    c. E2, E3 and E4 as reviewed (above);
--    d. the shared pins above, by family, each refusal naming what differs;
--       the seal trigger; both addresses of the owner's domain; the columns;
--    e. the applier owns identity.sealed_qa_members itself (contract 14:
--       equality, on every database; 0151 also accepted a role that may SET
--       ROLE to the owner, which this file cannot: invitation_accept, owned by
--       the applier, writes that table at run time under 0123's policy, which
--       admits its owner by name), and may lock, read and write what the QA
--       step does;
--    f. the QA step's fixed ids (SEALED_QA_ID_TAKEN above).
-- 2. T1-T3, the triggers, row level security, F1, the two replacements, F2,
--    the grants and the QA step.
-- 3. Post-checks: schema partner holds exactly the 23 tables of E2, E3, E4 and
--    this file (their row and array types and their indexes) and the 106
--    functions; each table is a plain table of the applier, row level
--    security enabled and forced, every ACL entry the owner's, no column
--    grant, exactly the one policy (permissive, for all, to PUBLIC, USING
--    equal to WITH CHECK, its md5); the constraints and the indexes of the
--    three tables as made (one md5 each), every foreign key inside the schema,
--    E2's, E3's and E4's unchanged; the columns that may be null; the
--    generated columns; exactly the 6 triggers here and E2's, E3's and E4's
--    46; each function the applier's, SECURITY DEFINER, the fixed search_path,
--    its volatility and body md5, the two replaced ones with their results
--    and argument names; EXECUTE on the 13 entry points for exactly the two
--    runtimes that exist, on the three helpers for nobody, the two replaced
--    functions' grants as they were, never PUBLIC or with grant option; the
--    three tables empty; this transaction's own counters of audit.events,
--    auth.accounts, identity.sealed_qa_members and eleven partner tables:
--    where the QA step wrote, exactly two inserts in each of the five tables
--    it writes and nothing else, elsewhere nothing; the QA rows as written
--    (or no fixed id held and no audit row of the step); schema partner's
--    owner and ACL and the current user as they were.

do $earn1e$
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
  saved_path text := current_setting('search_path');
  e2_tables constant text[] := array['partner.settings', 'partner.members', 'partner.member_parent_history',
    'partner.invitations', 'partner.role_grants', 'partner.agreement_versions', 'partner.agreement_acceptances',
    'partner.events', 'partner.commands'];
  -- E2's 52 functions as regprocedure prints them under the fixed search_path, in E2's order (its 23 helpers, then
  -- its 29 entry points), each with its volatility and the md5 of its body as E2 and E3 left them (member_totals at
  -- E3's body; E4 replaced it and four others, below).
  e2_pins constant text[] := array[
    'partner.lagos_day(timestamp with time zone)=i=3e0bdd4e1e1ff5574f11292f3c79d91b',
    'partner.normalize_email(text)=i=c3ccb6e31143fba0db04c695576824b8',
    'partner.body_sha256(text)=i=4b096d5d002ab8eecf1f112f3e2034f4',
    'partner.caller(text,boolean)=s=bf32e01680b2491773ff67dd7d419652',
    'partner.admin_caller(text)=s=dac4e3e5d8d8b2db69fb367753fbb0fb',
    'partner.visible_members(uuid)=s=72bd6d9061e0cfa68d6d54205887fff9',
    'partner.finance_member(uuid)=s=3b03bdee56718de2159bd9eea43a65f7',
    'partner.gate_open(uuid)=s=cf7960bb11d90fdcde6038c3fe7fc723',
    'partner.audit(text,text,text,uuid,jsonb)=v=35b0d86063ec83427be95fb7598d6e46',
    'partner.record_event(text,uuid,uuid,uuid,text,text,text,uuid,jsonb)=v=9407a03d161fbd30a9fe4a09af65024e',
    'partner.command_replay(text,text,text)=v=db1969574d6c05a81347e2cab0fda25a',
    'partner.command_record(text,text,text,uuid)=v=30bcdd4ff9c7b87aed402e682926e01d',
    'partner.invitation_issue(uuid,uuid,uuid,uuid,text,text,text)=v=9a2fd15fb757b172b51934548fe4d594',
    'partner.override_beneficiary(uuid,date)=s=c07231aa86dbfec2b4d84928231a6090',
    'partner.member_totals(uuid)=s=a92ad8ab86bc55eb0bb25ca96b2370ad',
    'partner.validate_rates()=s=b100756ba6861f6cccbb57d0b4f3ffa9',
    'partner.member_json(uuid,boolean)=s=43714a648ed4eafa2ca31cee9d732e04',
    'partner.event_json(partner.events,boolean)=s=67e136a12fa40c098981d6093a1b5b70',
    'partner.members_guard()=v=c5fbe2da2efeaefda3e715dafd7f357c',
    'partner.members_hierarchy()=v=f35f4c6d2601d433f424d8a84db645be',
    'partner.invitations_guard()=v=6446782c564ad6f75c6a65af7866bf1d',
    'partner.agreement_versions_guard()=v=19bc4b8aacb5d92a5440739d943b5553',
    'partner.acceptances_guard()=v=5cdce7dab224de510bd6f68c9a393f45',
    'partner.session_member(uuid)=s=78053a9842337d0b3f541c0fb4355268',
    'partner.account_is_partner(uuid)=s=93e315fe0cf219700f57d0316407aa19',
    'partner.invitation_email(uuid)=s=6ea8723adc1bb29e45461ddd531b193e',
    'partner.invitation_open(uuid,text,text,text,text,boolean)=v=d5876bc473926f238ab6a8ea9ce076fd',
    'partner.invitation_accept(uuid,uuid,text,boolean)=v=bb2ae87cd98d9e4a5d8e088d3ea2ee2a',
    'partner.invitation_send_result(uuid,boolean)=v=81c61ab76c2edfff1b8484eb5f7991db',
    'partner.audit_refusal(text,text,uuid)=v=13866b6abdeda85032919400ec10b00c',
    'partner.me()=s=1f4eea92a9ac6fc141b32cc72d5a9881',
    'partner.agreement_current()=s=23820ff08e105ca1555a0cdb7b61d4aa',
    'partner.agreement_accept(text,text,text,text)=v=f749251ead0004126a50e914a0f1c5e0',
    'partner.members_list(jsonb,integer,integer)=s=890f7a791514e48cb879a06031332458',
    'partner.member_get(uuid)=s=e7d5cb93674f1422b9710079b7139fc4',
    'partner.member_invite(jsonb,uuid,text,text,text,text,text)=v=c2e42096c62fb5b3509e30c5634cd7c5',
    'partner.member_update(uuid,jsonb,bigint,text,text)=v=13591e7184ff325ef7b74f15229188b9',
    'partner.invitation_resend(uuid,text,uuid,text,text,text,text,text)=v=8cb6c9aea5273b667b2f83e1d03f7887',
    'partner.team_performance()=s=ccde6f7b8dc25ba0ba4c21c209f219fc',
    'partner.activity_list(integer,integer)=s=c87632a798863cb5ceebcf725437622f',
    'partner.admin_members_list(jsonb,integer,integer)=s=ee88355ce9c9ae6eab900e8da66b68af',
    'partner.admin_member_get(uuid)=s=c01c6c0ea3f5b73fb556df24a1640889',
    'partner.admin_member_create(jsonb,uuid,text,text,text,boolean,text,text)=v=01f33f75ca79b5a088ef6a87bd45ce56',
    'partner.admin_member_update(uuid,jsonb,bigint,text,text)=v=d5f409fd6609017153b0d63cbbf8c88a',
    'partner.admin_invitation_resend(uuid,text,uuid,text,text,text,boolean,text,text)=v=d6cb2c548d35855fb0ce9dfa101b02df',
    'partner.admin_agreements_list()=s=6844a6c358e3f559c8182369d77941a5',
    'partner.admin_agreement_publish(text,text,date,text,boolean,text,text)=v=244ffe1d56f76191f9308023b795e2b7',
    'partner.admin_agreement_activate(text,text,text)=v=8f843c03aa10a8f348a7cab4c81393b2',
    'partner.admin_acceptances_list(jsonb,integer,integer)=s=7a44adcb2580a48c368f52f3980bf259',
    'partner.admin_settings_get()=s=ed447518c19d87cc31138ec30b005c8a',
    'partner.admin_settings_put(jsonb,bigint,text,text)=v=4cdf0a7572a23e209b006d78883c05fb',
    'partner.admin_events_list(jsonb,integer,integer)=s=9f04e1a9239e48faeb6fc8bb6621a914'];
  e2_functions constant text[] := array(select split_part(pin.item, '=', 1)
                                          from unnest(e2_pins) with ordinality pin(item, position)
                                         order by pin.position);
  e3_tables constant text[] := array['partner.categories', 'partner.services', 'partner.leads', 'partner.lead_services',
    'partner.lead_status_history', 'partner.duplicate_reviews'];
  -- E3's 23 functions (its seven helpers, then its 16 entry points), each with its volatility and its body's md5.
  e3_pins constant text[] := array[
    'partner.normalize_name_key(text)=i=4a2e8d8aa7dd32da858b25a77cec2c97',
    'partner.normalize_phone_digits(text)=i=47f1f7c971dda240747f8f6144e7afdf',
    'partner.duplicate_matches(text,text,text,uuid,boolean)=s=a51b50b59aa125c9cbcb1908cff0ddb2',
    'partner.identity_name_match(text)=s=2adc01f3a0543f5e680b86cad7e9d686',
    'partner.lead_json(uuid,boolean)=s=037b65259e92f3aba9a1bda2b8fe5a99',
    'partner.lead_commissions(uuid,uuid)=s=61d155eee61fcf1f80d379f61116f616',
    'partner.lead_services_guard()=v=6e80c31b8bf45cb08c59764e1b4f4013',
    'partner.leads_list(jsonb,integer,integer)=s=56ed246b5229de5e1941608670fd5e47',
    'partner.lead_get(uuid)=s=c7c03c6db80aa216f782b6daa79e67c3',
    'partner.lead_create(jsonb,uuid[],text,text)=v=66aa8ed3baabfe80dd2dcba77af1c878',
    'partner.lead_update(uuid,jsonb,uuid[],bigint,text,text)=v=2e13e3d817271007a59803cfa63d9385',
    'partner.services_list()=s=7c10947bde08166bc729a3aa07a664bc',
    'partner.categories_list()=s=1a9734b939ba1ee16da293586b3342e6',
    'partner.admin_services_list()=s=6fb80cc2c84a8e2e4c330a3b09300b8a',
    'partner.admin_services_save(uuid,jsonb,bigint,text,text)=v=270b245883774afe17459d986e74378c',
    'partner.admin_categories_list()=s=b526f6e4fa0a303e51c5f58a00ebb3e6',
    'partner.admin_categories_save(uuid,jsonb,bigint,text,text)=v=cfab4e39632d3f057213d551ba45565d',
    'partner.admin_leads_list(jsonb,integer,integer)=s=b005cec3784584153b4ea50475bec68e',
    'partner.admin_lead_get(uuid)=s=72e39f10b80fd7f363908b3cd3898baa',
    'partner.admin_lead_create(jsonb,uuid[],text,text,text)=v=01ffd23674dfda9b16ce42b09c8ceeae',
    'partner.admin_lead_update(uuid,jsonb,uuid[],text,bigint,text,text)=v=7fab1e22245ff65c216a5bacf3dfd3c4',
    'partner.admin_lead_link(uuid,uuid,uuid,uuid,bigint,text,text)=v=c3324d0c8df55db8cd769e2d4bbf110b',
    'partner.admin_lead_unlink(uuid,bigint,text,text)=v=5a70a5d655c25552a265b71d8a4d2591'];
  e3_functions constant text[] := array(select split_part(pin.item, '=', 1)
                                          from unnest(e3_pins) with ordinality pin(item, position)
                                         order by pin.position);
  e4_tables constant text[] := array['partner.commission_rules', 'partner.commission_rule_revisions',
    'partner.transactions', 'partner.commissions', 'partner.commission_adjustments'];
  -- E4's 15 functions (its seven helpers, then its eight entry points), each with its volatility and its body's md5
  -- (commission_balance at E4's stand-in).
  e4_pins constant text[] := array[
    'partner.resolve_rate(uuid,uuid,date,text)=s=031137eabc7b9fe3aaacb37e91b7dc20',
    'partner.commission_balance(uuid)=s=61f988adddbee5ef3afa6afba8e53b9b',
    'partner.rule_json(uuid)=s=0958f8291ed1dd03c0b3e67efd14a24a',
    'partner.transaction_json(uuid,boolean)=s=38a980f5b0a35752f3e6b4f4a10edab8',
    'partner.earning_json(uuid,boolean)=s=673935938d683cd3ae6d0413f018d0e4',
    'partner.compute_commissions(uuid,uuid,bigint,date)=s=f3c8e0c0c76251bda110bdb9f493aab2',
    'partner.commission_rules_guard()=v=14113ccb734396c6ac4e634337e80c47',
    'partner.transactions_list(jsonb,integer,integer)=s=8207d76e768059ade316833c65c345e2',
    'partner.admin_rules_list(jsonb,integer,integer)=s=74550f718f9bcaea81c40057c8a979b8',
    'partner.admin_rules_save(uuid,jsonb,bigint,text,text)=v=577bda301a8efab6a91a970ce53fd4d0',
    'partner.admin_rule_revisions(uuid)=s=9818bdaa68d6ce705d9a174387670a7a',
    'partner.admin_preview(uuid,uuid,bigint,date)=s=72520ea46b55149b067c2f6775f89f99',
    'partner.admin_transactions_list(jsonb,integer,integer)=s=a5919773fff68a2622f44f66cfaec43a',
    'partner.admin_record_transaction(jsonb,text,text,text)=v=47b89d16d9f71ae6bb1ddf27e07960f3',
    'partner.admin_commissions_list(jsonb,integer,integer)=s=e49278ac18cfff7a962c9f1a13b59f72'];
  e4_functions constant text[] := array(select split_part(pin.item, '=', 1)
                                          from unnest(e4_pins) with ordinality pin(item, position)
                                         order by pin.position);
  -- The five functions of E2 and E3 that E4 replaced, as E4 replaced them.
  e4_replaced_pins constant text[] := array[
    'partner.validate_rates()=s=f2de1b7699846bd102672435be44aa00',
    'partner.member_totals(uuid)=s=da0e81d8f2221f271e6da5817ac03427',
    'partner.lead_commissions(uuid,uuid)=s=f2e56b5a2feb219e2a8e79ca0ecdb786',
    'partner.admin_member_create(jsonb,uuid,text,text,text,boolean,text,text)=v=c37a29aa66ae644ac0e89a635379963e',
    'partner.member_invite(jsonb,uuid,text,text,text,text,text)=v=4dcd1dded701a75ffcad659dacd4ad68'];
  -- The 90 functions of E2, E3 and E4 as E4's post-checks left them.
  e234_pins constant text[] := array(select pin.item from unnest(e2_pins || e3_pins) with ordinality pin(item, position)
                                      where split_part(pin.item, '=', 1)
                                            <> all (array(select split_part(replaced.item, '=', 1)
                                                            from unnest(e4_replaced_pins) replaced(item)))
                                      order by pin.position)
                                 || e4_replaced_pins || e4_pins;
  e234_tables constant text[] := e2_tables || e3_tables || e4_tables;
  e234_functions constant text[] := e2_functions || e3_functions || e4_functions;
  e5_tables constant text[] := array['partner.payments', 'partner.payment_allocations', 'partner.payment_reversals'];
  -- Every function this file makes (its three helpers, then its 13 entry points), with its volatility and the md5
  -- of its body.
  e5_pins constant text[] := array[
    'partner.payment_json(uuid,boolean)=s=6c7d305c9e46da6b8ba025228297290c',
    'partner.registrations_json(uuid[])=s=ce8aa38acd9c4ca43a8c55c7364eab61',
    'partner.report_rows(text,jsonb,uuid,boolean)=s=1e14d386e5375a2166d809bc795c43b2',
    'partner.overview()=s=009711f6af34e32071bf64585b0984a1',
    'partner.earnings_list(jsonb,integer,integer)=s=50ba8baef51eab99566ee4f1e4981f71',
    'partner.payments_list(jsonb,integer,integer)=s=79ab14a43413c80b16fcd5117d8dc829',
    'partner.payment_get(uuid)=s=cff1cfd4a49f8fd91182c35234f25480',
    'partner.report(text,jsonb)=s=9ee208837302dd3cb859d708b0315f76',
    'partner.admin_overview(jsonb)=s=855ce20d1046d2a2360b9d4cf13657b8',
    'partner.admin_adjust(uuid,bigint,text,text,text)=v=b404c0dc757f84a5f10de8feb9707b24',
    'partner.admin_payments_list(jsonb,integer,integer)=s=de648a213d2f0e6847e3a13d43cf3fb4',
    'partner.admin_payment_get(uuid)=s=e75b60c458a724d2626df1b51db02d49',
    'partner.admin_record_payment(jsonb,uuid[],text,text)=v=997cd6a1f8f3ff5875d7865e3e949031',
    'partner.admin_reverse_payment(uuid,text,text,text)=v=ed8e19a688eead0f947a04a0aba5f7c5',
    'partner.admin_report(text,jsonb)=s=7ab26e271e215f164e96b3ee062d2ffd',
    'partner.admin_import(jsonb,text,text,text)=v=de09d275eb43f63cff489885797cff6f'];
  e5_functions constant text[] := array(select split_part(pin.item, '=', 1)
                                          from unnest(e5_pins) with ordinality pin(item, position)
                                         order by pin.position);
  -- The 13 of them identity-api calls (the last 13 above).
  entry_points constant text[] := e5_functions[4:16];
  -- The two functions this file replaces, as replaced here.
  replaced_pins constant text[] := array[
    'partner.commission_balance(uuid)=s=a736b64b5fc6cd99391492eaad851103',
    'partner.member_totals(uuid)=s=52fa178e418117583de2aa49f0c78d08'];
  replaced_functions constant text[] := array(select split_part(pin.item, '=', 1)
                                                from unnest(replaced_pins) with ordinality pin(item, position)
                                               order by pin.position);
  usage_roles constant text[] := array['hid_identity_runtime', 'hid_schema_test_runtime'];
  -- The sealed QA step (contract 14): QA Hospital, and the two logins.
  qa_hospital_organization constant uuid := 'c0a00001-0000-4000-8000-000000000001';
  qa_hospital constant uuid := 'c0a00002-0000-4000-8000-000000000001';
  qa_correlation constant text := 'earn1-sealed-qa-partner-logins';
  qa_reason constant text := 'Owner decision Q-O10: the sealed QA partner logins';
  qa_logins constant jsonb := '[
    {"account": "c0a00003-0000-4000-8000-0000000000e1", "member": "c0a0000e-0000-4000-8000-0000000000e1",
     "subject": "sealed-qa:c0a00003-0000-4000-8000-0000000000e1", "email": "earn@healthidentitydirectory.com",
     "name": "QA Partner Master", "memberType": "master", "parent": null},
    {"account": "c0a00003-0000-4000-8000-0000000000e2", "member": "c0a0000e-0000-4000-8000-0000000000e2",
     "subject": "sealed-qa:c0a00003-0000-4000-8000-0000000000e2", "email": "earn2@healthidentitydirectory.com",
     "name": "QA Partner Field", "memberType": "field", "parent": "c0a0000e-0000-4000-8000-0000000000e1"}]';
  qa_installed boolean;
  qa_kept boolean := false;
  qa_written integer := 0;
  qa_step bigint;
  qa_kind text;
  granted_to text[] := array[]::text[];
  runtime_role text;
  table_name text;
  signature text;
  mismatch text;
  present_tables integer;
  present_functions integer;
  schema_before text;
  replaced_acl_before text;
  shared_writes bigint[];
  -- The tables whose rows this transaction must not write (the QA step's five excepted, where it writes them).
  watched_tables constant text[] := array['audit.events', 'auth.accounts', 'identity.sealed_qa_members',
    'partner.members', 'partner.member_parent_history', 'partner.invitations', 'partner.services', 'partner.leads',
    'partner.events', 'partner.commands', 'partner.commission_rules', 'partner.transactions', 'partner.commissions',
    'partner.commission_adjustments'];
begin
  -- 0. The locks, NOWAIT. The partner tables are locked only where the applier owns schema partner and the table, and
  -- the shared ones only where it may take the lock (otherwise step 1 refuses, with what differs: a table of another
  -- owner could not be locked, nor a name in schema partner looked up without USAGE on it). The two advisory locks
  -- are tried, never waited for. (The attempt's block is not indented, so step 0 reads as its own step.)
  loop
  attempt := attempt + 1;
  begin
  if exists (select 1 from pg_catalog.pg_namespace namespace
              where namespace.nspname = 'partner' and namespace.nspowner = applier) then
    if (select count(*) from pg_catalog.pg_class class_row
         where class_row.oid in (pg_catalog.to_regclass('partner.members'), pg_catalog.to_regclass('partner.commissions'))
           and class_row.relowner = applier) = 2 then
      lock table partner.members, partner.commissions in share row exclusive mode nowait;
    end if;
    if exists (select 1 from pg_catalog.pg_class class_row
                where class_row.oid = pg_catalog.to_regclass('partner.member_parent_history')
                  and class_row.relowner = applier) then
      lock table partner.member_parent_history in row exclusive mode nowait;
    end if;
    if (select count(*) from pg_catalog.pg_class class_row
         where class_row.oid in (pg_catalog.to_regclass('partner.leads'),
                                 pg_catalog.to_regclass('partner.commission_adjustments'))
           and class_row.relowner = applier) = 2 then
      lock table partner.leads, partner.commission_adjustments in access share mode nowait;
    end if;
  end if;
  if pg_catalog.has_table_privilege(applier, 'identity.sealed_qa_members', 'INSERT, UPDATE, DELETE, TRUNCATE')
     and pg_catalog.has_table_privilege(applier, 'auth.accounts', 'INSERT, UPDATE, DELETE, TRUNCATE')
     and pg_catalog.has_table_privilege(applier, 'audit.events', 'INSERT, UPDATE, DELETE, TRUNCATE') then
    lock table identity.sealed_qa_members, auth.accounts, audit.events in row exclusive mode nowait;
  end if;
  if pg_catalog.has_table_privilege(applier, 'identity.staff_invitations', 'UPDATE, DELETE, TRUNCATE')
     and pg_catalog.has_table_privilege(applier, 'identity.organization_applications', 'UPDATE, DELETE, TRUNCATE')
     and pg_catalog.has_table_privilege(applier, 'identity.staff', 'UPDATE, DELETE, TRUNCATE') then
    lock table identity.staff_invitations, identity.organization_applications, identity.staff in share mode nowait;
  end if;
  if pg_catalog.has_table_privilege(applier, 'identity.sealed_demo_members', 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE')
     and pg_catalog.has_table_privilege(applier, 'identity.facilities', 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE') then
    lock table identity.sealed_demo_members, identity.facilities in access share mode nowait;
  end if;
  if not pg_catalog.pg_try_advisory_xact_lock(pg_catalog.hashtextextended('hid-sealed-qa-install', 0)) then
    raise exception using errcode = '55P03', message = 'earn1e: the sealed QA install lock is held';
  end if;
  if not pg_catalog.pg_try_advisory_xact_lock(pg_catalog.hashtextextended('hid-partner-ledger', 0)) then
    raise exception using errcode = '55P03', message = 'earn1e: the ledger lock is held';
  end if;
  exit;
  exception when lock_not_available then
    -- Only these NOWAIT locks and the two tried advisory locks are in the attempt, so only they are retried.
    if holding then
      raise exception using errcode = '55P03',
        message = 'earn1e: a table E5 writes or checks (partner.members, partner.commissions, the QA step''s partner, '
          || 'account, audit and sealed QA member tables, staff invitations, organization applications, staff '
          || 'records, and the tables its bodies and checks read) or the sealed QA install lock or the ledger lock is '
          || 'busy, and this transaction already holds an earlier migration''s locks, so it does not wait; nothing '
          || 'applied; run the release again at a quieter time';
    end if;
    if attempt >= 50 then
      raise exception using errcode = '55P03',
        message = 'earn1e: a table E5 writes or checks (partner.members, partner.commissions, the QA step''s partner, '
          || 'account, audit and sealed QA member tables, staff invitations, organization applications, staff '
          || 'records, and the tables its bodies and checks read) or the sealed QA install lock or the ledger lock '
          || 'stayed busy for 5 seconds; nothing applied; run the release again at a quieter time';
    end if;
    perform pg_sleep(0.1);
  end;
  end loop;

  -- 1. Preconditions, under the fixed search_path (so every definition and name below reads the same in any
  -- session); the session's own is put back at the end.
  perform set_config('search_path', 'pg_catalog, pg_temp', true);
  -- a. E1, the applier owns its schema (before any name in it is looked up), then E2, E3 and E4, by their objects.
  if to_regnamespace('partner') is null then
    raise exception using errcode = '55000', message = 'earn1e: E1 is not applied (schema partner); nothing applied';
  end if;
  if (select namespace.nspowner from pg_namespace namespace where namespace.nspname = 'partner') <> applier then
    raise exception using errcode = '42501',
      message = format('earn1e: %s must own schema partner, which %s owns; nothing applied', current_user,
        pg_get_userbyid((select namespace.nspowner from pg_namespace namespace where namespace.nspname = 'partner')));
  end if;
  if exists (select 1 from unnest(e2_tables) wanted(name) where to_regclass(wanted.name) is null)
     or exists (select 1 from unnest(e2_functions) wanted(signature) where to_regprocedure(wanted.signature) is null) then
    raise exception using errcode = '55000',
      message = 'earn1e: E2 is not applied (the partner members, invitations and agreements tables and functions); '
        || 'nothing applied';
  end if;
  if exists (select 1 from unnest(e3_tables) wanted(name) where to_regclass(wanted.name) is null)
     or exists (select 1 from unnest(e3_functions) wanted(signature) where to_regprocedure(wanted.signature) is null) then
    raise exception using errcode = '55000',
      message = 'earn1e: E3 is not applied (the partner leads and catalogue tables and functions); nothing applied';
  end if;
  if exists (select 1 from unnest(e4_tables) wanted(name) where to_regclass(wanted.name) is null)
     or exists (select 1 from unnest(e4_functions) wanted(signature) where to_regprocedure(wanted.signature) is null) then
    raise exception using errcode = '55000',
      message = 'earn1e: E4 is not applied (the partner commission ledger tables and functions); nothing applied';
  end if;

  -- b. Not applied yet. (The QA rows are data: they are not counted here, and step f reads them.)
  select count(*) into present_tables from unnest(e5_tables) wanted(name) where to_regclass(wanted.name) is not null;
  select count(*) into present_functions
    from unnest(e5_functions) wanted(signature) where to_regprocedure(wanted.signature) is not null;
  if present_tables + present_functions > 0 then
    if present_tables = cardinality(e5_tables) and present_functions = cardinality(e5_functions) then
      raise exception using errcode = '55000', message = 'earn1e: already applied';
    end if;
    raise exception using errcode = '55000',
      message = 'earn1e: schema partner is not in the reviewed state (part of this file, or another object, is '
        || 'there); nothing applied';
  end if;
  if exists (select 1 from pg_class class_row
              where class_row.relnamespace = 'partner'::regnamespace
                and not (class_row.relkind = 'r' and class_row.oid::regclass::text = any (e234_tables))
                and not (class_row.relkind = 'i'
                         and exists (select 1 from pg_index index_row
                                      where index_row.indexrelid = class_row.oid
                                        and index_row.indrelid::regclass::text = any (e234_tables))))
     or exists (select 1 from pg_proc proc
                 where proc.pronamespace = 'partner'::regnamespace
                   and proc.oid::regprocedure::text <> all (e234_functions))
     or exists (select 1 from pg_type type_row
                 where type_row.typnamespace = 'partner'::regnamespace
                   and not (type_row.typrelid <> 0 and type_row.typrelid::regclass::text = any (e234_tables))
                   and not exists (select 1 from pg_type element_row
                                    where element_row.oid = type_row.typelem and element_row.typrelid <> 0
                                      and element_row.typrelid::regclass::text = any (e234_tables))) then
    raise exception using errcode = '55000',
      message = 'earn1e: schema partner is not in the reviewed state (part of this file, or another object, is '
        || 'there); nothing applied';
  end if;

  -- c. E2, E3 and E4 as reviewed: their functions, constraints, indexes, the foreign keys that leave the schema, the
  -- triggers, policies, the columns that may be null and the generated columns, as E4's post-checks left them.
  select string_agg(coalesce(expected.signature, made.signature), ', '
                    order by coalesce(expected.signature, made.signature))
    into mismatch
    from (select split_part(pin, '=', 1) as signature, split_part(pin, '=', 2) as volatility,
                 split_part(pin, '=', 3) as body_md5
            from unnest(e234_pins) pin) expected
    full join (select proc.oid::regprocedure::text as signature, proc.provolatile::text as volatility,
                      md5(proc.prosrc) as body_md5, proc.proowner, proc.prosecdef, proc.proconfig, proc.prokind
                 from pg_proc proc where proc.pronamespace = 'partner'::regnamespace) made
      on made.signature = expected.signature
   where made.signature is null or expected.signature is null
      or made.volatility is distinct from expected.volatility
      or made.body_md5 is distinct from expected.body_md5
      or made.proowner <> applier or not made.prosecdef or made.prokind <> 'f'
      or made.proconfig is distinct from array['search_path=pg_catalog, pg_temp'];
  if mismatch is not null or cardinality(e234_pins) <> 90 then
    raise exception using errcode = '55000',
      message = 'earn1e: E2, E3 or E4 is not as reviewed: these functions are not as E2, E3 and E4 left them: '
        || coalesce(mismatch, 'the list') || '; nothing applied';
  end if;
  select string_agg(expected.part, ', ' order by expected.part) into mismatch
    from (values ('E2', e2_tables, 'dfd684d99fa8e0aa7456fdb18307b0e6'),
                 ('E3', e3_tables, '4249a053ec553412586ec24027aae462'),
                 ('E4', e4_tables, '2506c5462b1bd0597e5316e06ad7f6f8')) expected(part, tables, definitions_md5)
   where (select md5(string_agg(constraint_row.conrelid::regclass::text || ' ' || constraint_row.conname || ' '
                                || pg_get_constraintdef(constraint_row.oid), chr(10)
                                order by constraint_row.conrelid::regclass::text collate "C",
                                         constraint_row.conname collate "C"))
            from pg_constraint constraint_row
           where constraint_row.conrelid::regclass::text = any (expected.tables))
         is distinct from expected.definitions_md5
      or exists (select 1 from pg_constraint constraint_row
                  where constraint_row.conrelid::regclass::text = any (expected.tables)
                    and not constraint_row.convalidated);
  if mismatch is not null
     or (select string_agg(constraint_row.conname || ' ' || constraint_row.confrelid::regclass::text || ' '
                           || constraint_row.confdeltype::text, ',' order by constraint_row.conname collate "C")
           from pg_constraint constraint_row
          where constraint_row.connamespace = 'partner'::regnamespace and constraint_row.contype = 'f'
            and constraint_row.confrelid::regclass::text <> all (e234_tables))
        is distinct from 'leads_facility_id_organization_id_fkey identity.facilities r,'
                         || 'leads_organization_application_id_fkey identity.organization_applications r,'
                         || 'leads_organization_id_fkey identity.organizations r,members_account_id_fkey auth.accounts r'
  then
    raise exception using errcode = '55000',
      message = 'earn1e: E2, E3 or E4 is not as reviewed: the constraints of their tables ('
        || coalesce(mismatch, 'the foreign keys that leave schema partner') || '); nothing applied';
  end if;
  select string_agg(expected.part, ', ' order by expected.part) into mismatch
    from (values ('E2', e2_tables, 'c8d55e4d3348a3e1cd80a30f0d12f75e'),
                 ('E3', e3_tables, 'c7bd04ba9cd3dc1b068257d036f07d82'),
                 ('E4', e4_tables, '376e2f899dc169a114c20aba573b0947')) expected(part, tables, definitions_md5)
   where (select md5(string_agg(index_row.indexrelid::regclass::text || ' ' || pg_get_indexdef(index_row.indexrelid),
                                chr(10) order by index_row.indexrelid::regclass::text collate "C"))
            from pg_index index_row
           where index_row.indrelid::regclass::text = any (expected.tables)) is distinct from expected.definitions_md5
      or exists (select 1 from pg_index index_row
                  where index_row.indrelid::regclass::text = any (expected.tables)
                    and not (index_row.indisvalid and index_row.indisready));
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = 'earn1e: E2, E3 or E4 is not as reviewed: the indexes of their tables (' || mismatch
        || '); nothing applied';
  end if;
  select string_agg(coalesce(expected.relation || ' ' || expected.name, made.relation || ' ' || made.name), ', '
                    order by coalesce(expected.relation || ' ' || expected.name, made.relation || ' ' || made.name))
    into mismatch
    from (values
      ('partner.settings', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.settings', 'no_delete', 11, 'platform.reject_mutation()', ''),
      ('partner.members', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.members', 'no_delete', 11, 'platform.reject_mutation()', ''),
      ('partner.members', 'members_guard', 19, 'partner.members_guard()', ''),
      ('partner.members', 'members_hierarchy', 23, 'partner.members_hierarchy()', 'member_type parent_member_id status'),
      ('partner.member_parent_history', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.member_parent_history', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.invitations', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.invitations', 'no_delete', 11, 'platform.reject_mutation()', ''),
      ('partner.invitations', 'invitations_guard', 19, 'partner.invitations_guard()', ''),
      ('partner.role_grants', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.role_grants', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.agreement_versions', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.agreement_versions', 'no_delete', 11, 'platform.reject_mutation()', ''),
      ('partner.agreement_versions', 'agreement_versions_guard', 23, 'partner.agreement_versions_guard()', ''),
      ('partner.agreement_acceptances', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.agreement_acceptances', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.agreement_acceptances', 'acceptances_guard', 7, 'partner.acceptances_guard()', ''),
      ('partner.events', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.events', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.commands', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.commands', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.categories', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.categories', 'no_delete', 11, 'platform.reject_mutation()', ''),
      ('partner.services', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.services', 'no_delete', 11, 'platform.reject_mutation()', ''),
      ('partner.leads', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.leads', 'no_delete', 11, 'platform.reject_mutation()', ''),
      ('partner.lead_services', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.lead_services', 'lead_services_guard', 27, 'partner.lead_services_guard()', ''),
      ('partner.lead_status_history', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.lead_status_history', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.duplicate_reviews', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.duplicate_reviews', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.commission_rules', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.commission_rules', 'no_delete', 11, 'platform.reject_mutation()', ''),
      ('partner.commission_rules', 'commission_rules_guard', 23, 'partner.commission_rules_guard()', ''),
      ('partner.commission_rule_revisions', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.commission_rule_revisions', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.transactions', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.transactions', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.commissions', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.commissions', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.commission_adjustments', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.commission_adjustments', 'append_only', 27, 'platform.reject_mutation()', '')
    ) expected(relation, name, trigger_type, function_signature, columns)
    full join (select trigger_row.tgrelid::regclass::text as relation, trigger_row.tgname as name,
                      trigger_row.tgtype::integer as trigger_type,
                      trigger_row.tgfoid::regprocedure::text as function_signature,
                      coalesce((select string_agg(attribute_row.attname, ' ' order by attribute_row.attname collate "C")
                                  from unnest(trigger_row.tgattr::int2[]) column_number
                                  join pg_attribute attribute_row on attribute_row.attrelid = trigger_row.tgrelid
                                                                  and attribute_row.attnum = column_number), '')
                        as columns,
                      trigger_row.tgenabled, trigger_row.tgnargs, trigger_row.tgqual, trigger_row.tgconstraint
                 from pg_trigger trigger_row
                where trigger_row.tgrelid::regclass::text = any (e234_tables)
                  and not trigger_row.tgisinternal) made
      on made.relation = expected.relation and made.name = expected.name
   where made.name is null or expected.name is null
      or made.trigger_type is distinct from expected.trigger_type
      or made.function_signature is distinct from expected.function_signature
      or made.columns is distinct from expected.columns
      or made.tgenabled is distinct from 'O' or made.tgnargs <> 0 or made.tgqual is not null
      or made.tgconstraint <> 0;
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = 'earn1e: E2, E3 or E4 is not as reviewed: the triggers (' || mismatch || '); nothing applied';
  end if;
  select string_agg(expected.name, ', ' order by expected.name) into mismatch
    from (values
      ('partner.agreement_acceptances', '0f8b0558effe7baaef7e381de949901b'),
      ('partner.agreement_versions', '6501d370a597aba5f62b09647b8e4e20'),
      ('partner.categories', '34b331850ffdc5064f3a5ec56a1b90b4'),
      ('partner.commands', 'faa584e72f39a851b17b34a98fc076cb'),
      ('partner.commission_adjustments', '8adc3ca02fefbd23b9da278d75184e16'),
      ('partner.commission_rule_revisions', '5d17351f04d82f8fd6527c7bc3372080'),
      ('partner.commission_rules', '8cf58e6ad0a52e38eaa946109a1a3e1d'),
      ('partner.commissions', 'b278f6822bce4d90350cd012ed5244cc'),
      ('partner.duplicate_reviews', '2a85f6df0783b262e0f4798a1f01d974'),
      ('partner.events', 'bf518bae2bf3ba29a5f8917859f48341'),
      ('partner.invitations', '5ac2b279c7ebe60b1637cd5a99f0c245'),
      ('partner.lead_services', 'e65d843788d16602b591393d232b10bb'),
      ('partner.lead_status_history', 'b9396535e2e8f29286c83002930dd727'),
      ('partner.leads', '8d5295012116b0936850d61d1bb869f4'),
      ('partner.member_parent_history', '295a84e04fc7e51e1cb2aec615452630'),
      ('partner.members', 'c3d7b318d19bcded51ce068cf143bdd6'),
      ('partner.role_grants', 'b5a2117d39917a0baa5ce69490db9ec2'),
      ('partner.services', 'b48d684ceaf6b9b75679b1a069793076'),
      ('partner.settings', '832cdc1f5fe5c5f271473093c16e0292'),
      ('partner.transactions', '7173fe7a708932f007fee87347c742d4')
    ) expected(name, policy_md5)
   where not exists (select 1 from pg_class class_row
                      where class_row.oid = to_regclass(expected.name) and class_row.relkind = 'r'
                        and class_row.relowner = applier and class_row.relrowsecurity
                        and class_row.relforcerowsecurity)
      or exists (select 1 from pg_class class_row,
                        lateral aclexplode(coalesce(class_row.relacl, acldefault('r', class_row.relowner))) acl
                  where class_row.oid = to_regclass(expected.name) and acl.grantee <> class_row.relowner)
      or exists (select 1 from pg_attribute attribute_row
                  where attribute_row.attrelid = to_regclass(expected.name) and attribute_row.attnum > 0
                    and attribute_row.attacl is not null)
      or (select count(*) from pg_policy policy_row where policy_row.polrelid = to_regclass(expected.name)) <> 1
      or not exists (select 1 from pg_policy policy_row
                      where policy_row.polrelid = to_regclass(expected.name)
                        and policy_row.polname = 'partner_owner_rows' and policy_row.polpermissive
                        and policy_row.polcmd = '*' and policy_row.polroles = array[0]::oid[]
                        and pg_get_expr(policy_row.polqual, policy_row.polrelid)
                            = pg_get_expr(policy_row.polwithcheck, policy_row.polrelid)
                        and md5(pg_get_expr(policy_row.polqual, policy_row.polrelid)) = expected.policy_md5);
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = 'earn1e: E2, E3 or E4 is not as reviewed: row level security, the policy or the privileges of '
        || mismatch || '; nothing applied';
  end if;
  if (select string_agg(class_row.relname || '.' || attribute_row.attname, ' '
                        order by class_row.relname collate "C", attribute_row.attname collate "C")
        from pg_attribute attribute_row
        join pg_class class_row on class_row.oid = attribute_row.attrelid
       where class_row.oid::regclass::text = any (e3_tables || e4_tables) and attribute_row.attnum > 0
         and not attribute_row.attisdropped and not attribute_row.attnotnull)
     is distinct from 'commission_adjustments.recorded_by_account_id commission_rule_revisions.before '
                      || 'commission_rule_revisions.changed_by_account_id commission_rules.created_by_account_id '
                      || 'lead_status_history.changed_by_account_id lead_status_history.from_status leads.contact_email '
                      || 'leads.created_by_account_id leads.facility_id leads.linked_at leads.linked_by_account_id '
                      || 'leads.name_key leads.organization_application_id leads.organization_id leads.phone_digits '
                      || 'services.commission_type services.default_commission_value services.product_code '
                      || 'transactions.preview_sha256 transactions.recorded_by_account_id transactions.reference'
     or (select string_agg(attribute_row.attrelid::regclass::text || '.' || attribute_row.attname || ' '
                           || attribute_row.attgenerated::text || ' '
                           || md5(pg_get_expr(default_row.adbin, default_row.adrelid)),
                           ', ' order by attribute_row.attrelid::regclass::text collate "C",
                                         attribute_row.attname collate "C")
           from pg_attribute attribute_row
           join pg_class class_row on class_row.oid = attribute_row.attrelid
           join pg_attrdef default_row on default_row.adrelid = attribute_row.attrelid
                                      and default_row.adnum = attribute_row.attnum
          where class_row.relnamespace = 'partner'::regnamespace and attribute_row.attgenerated <> '')
        is distinct from 'partner.agreement_versions.body_sha256 s fb47f42e13159a30f6eaab4d7446cc56, '
                         || 'partner.leads.name_key s 884708e061ea60c692a6b3be12f212fc, '
                         || 'partner.leads.phone_digits s 05ebae4bdf08a559dda08430853665e9' then
    raise exception using errcode = '55000',
      message = 'earn1e: E2, E3 or E4 is not as reviewed: the columns that may be null or the generated columns; '
        || 'nothing applied';
  end if;

  -- d. The shared pins: each function's body, SECURITY DEFINER, volatility and settings (its search_path, or none).
  select string_agg(expected.signature, ', ' order by expected.signature) into mismatch
    from (values
      ('platform.reject_mutation()', '398738f39f6eebed2c54da5009495def', false, 'v', ''),
      ('platform.current_account_id()', 'b715ffe72856836d13ab16656fa6e94a', false, 's', ''),
      ('platform.current_actor_subject()', 'cf14c2d4a16d44a79ea9dbef9dc79c2b', false, 's', ''),
      ('platform.current_correlation_id()', '48d3bf187101d33bfda51dac829aa223', false, 's', ''),
      ('auth.account_id_for_subject(text)', '4678770cf6a210034740f09422fdfbaa', true, 's', 'search_path=auth, pg_temp'),
      ('auth.account_has_platform_permission(uuid,text)', '2145c72b864abf1b69d23d96265e5ba7', true, 's',
       'search_path=auth, pg_temp'),
      ('identity.sealed_qa_recipient(text)', '7bb9434e607271d72c1e02f0961bce13', false, 'i',
       'search_path=pg_catalog, pg_temp'),
      ('identity.sealed_qa_account(uuid)', '2c19c76bff02b394097724f99e09fc9d', true, 's',
       'search_path=pg_catalog, pg_temp'),
      ('identity.sealed_qa_ids(text)', '9c981f879f71bd5c21768a49d5eeb8c0', true, 's', 'search_path=pg_catalog, pg_temp'),
      ('identity.sealed_qa_members_not_demo()', 'b306df4f70f9d207467cedbf75a5c7aa', true, 'v',
       'search_path=pg_catalog, pg_temp'),
      ('identity.demo_members_never_qa()', '36d7fcc27e5c496a6b5dba46b4901386', true, 'v',
       'search_path=pg_catalog, pg_temp'),
      ('identity.sealed_demo_account(uuid)', '16eae1d6c33b3bef793796cf66f1cdf6', true, 's',
       'search_path=pg_catalog, pg_temp'),
      ('identity.sealed_qa_facility(uuid)', 'fe9846d94cd744bf37c3f72053d9931f', true, 's',
       'search_path=pg_catalog, pg_temp')
    ) expected(signature, body_md5, security_definer, volatility, settings)
   where not exists (select 1 from pg_proc proc
                      where proc.oid = to_regprocedure(expected.signature) and md5(proc.prosrc) = expected.body_md5
                        and proc.prosecdef = expected.security_definer
                        and proc.provolatile::text = expected.volatility
                        and coalesce(array_to_string(proc.proconfig, chr(10)), '') = expected.settings);
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = 'earn1e: these functions are missing or not as 0001-0164 left them (body, SECURITY DEFINER, volatility '
        || 'or search_path): ' || mismatch || '; nothing applied';
  end if;
  -- 0123's seal sees the QA step's account rows through this trigger.
  if not exists (select 1 from pg_trigger trigger_row
                  where trigger_row.tgrelid = 'identity.sealed_qa_members'::regclass
                    and trigger_row.tgname = 'sealed_qa_members_not_demo' and trigger_row.tgtype = 7
                    and trigger_row.tgenabled = 'O' and not trigger_row.tgisinternal
                    and trigger_row.tgfoid = to_regprocedure('identity.sealed_qa_members_not_demo()')) then
    raise exception using errcode = '55000',
      message = 'earn1e: the seal trigger sealed_qa_members_not_demo is missing, disabled or calls another function; '
        || 'nothing applied';
  end if;
  if exists (select 1 from jsonb_to_recordset(qa_logins) login(email text)
              where not identity.sealed_qa_recipient(login.email)) then
    raise exception using errcode = '55000', message = 'earn1e: an address is not of the owner''s domain; nothing applied';
  end if;
  select string_agg(expected.name, ', ' order by expected.name) into mismatch
    from (values ('audit_actor_type_ck', 'd630642d19ec60d7d0cfab2d90533dba'),
                 ('audit_actor_facility_ck', 'd74856f4b11b9e7e378d1a586f3a284b'),
                 ('audit_platform_scope_ck', 'bc5f610696515dc7475eadde912e0a30')) expected(name, definition_md5)
   where not exists (select 1 from pg_constraint constraint_row
                      where constraint_row.conrelid = 'audit.events'::regclass
                        and constraint_row.conname = expected.name and constraint_row.contype = 'c'
                        and constraint_row.convalidated
                        and md5(pg_get_constraintdef(constraint_row.oid)) = expected.definition_md5);
  if (select count(*) from pg_constraint constraint_row
       where constraint_row.conrelid = 'audit.events'::regclass and constraint_row.contype = 'c'
         and constraint_row.convalidated
         and md5(pg_get_constraintdef(constraint_row.oid)) = '00e01007dbbeaae3cbdabec2d9602933') <> 1 then
    mismatch := concat_ws(', ', mismatch, 'the system/subject check');
  end if;
  if not exists (select 1 from pg_proc proc
                  where proc.oid = to_regprocedure('audit.authorize_platform_event()')
                    and md5(proc.prosrc) = '41e4102669ab23df53ac4d73badc8a8c' and proc.prosecdef
                    and proc.proconfig is not distinct from array['search_path=audit, auth, pg_temp'])
     or not exists (select 1 from pg_trigger trigger_row
                     where trigger_row.tgrelid = 'audit.events'::regclass
                       and trigger_row.tgname = 'audit_platform_authority' and trigger_row.tgtype = 7
                       and trigger_row.tgenabled = 'O' and not trigger_row.tgisinternal
                       and trigger_row.tgfoid = to_regprocedure('audit.authorize_platform_event()')) then
    mismatch := concat_ws(', ', mismatch, 'audit.authorize_platform_event() or its trigger audit_platform_authority');
  end if;
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = 'earn1e: the audit constraints or the platform audit trigger are not as reviewed: ' || mismatch
        || '; nothing applied';
  end if;
  select string_agg(wanted.relation || '.' || wanted.column_name, ', ' order by wanted.relation, wanted.column_name)
    into mismatch
    from (values
      ('auth.accounts', 'id', 'uuid'), ('auth.accounts', 'subject', 'text'), ('auth.accounts', 'email', 'text'),
      ('auth.accounts', 'display_name', 'text'), ('auth.accounts', 'status', 'text'),
      ('auth.accounts', 'email_verified_at', 'timestamp with time zone'), ('auth.accounts', 'source_system', 'text'),
      ('auth.accounts', 'password_hash', 'text'),
      ('identity.sealed_qa_members', 'member_kind', 'text'), ('identity.sealed_qa_members', 'member_id', 'uuid'),
      ('identity.facilities', 'id', 'uuid'), ('identity.facilities', 'organization_id', 'uuid'),
      ('identity.staff', 'id', 'uuid'), ('identity.staff', 'email', 'text'),
      ('identity.organization_applications', 'administrator_email', 'text'),
      ('identity.organization_applications', 'status', 'text'),
      ('identity.staff_invitations', 'invitee_email', 'text'), ('identity.staff_invitations', 'status', 'text'),
      ('identity.staff_invitations', 'expires_at', 'timestamp with time zone'),
      ('audit.events', 'correlation_id', 'text'), ('audit.events', 'actor_type', 'text'),
      ('audit.events', 'actor_subject', 'text'), ('audit.events', 'actor_account_id', 'uuid'),
      ('audit.events', 'actor_membership_id', 'uuid'), ('audit.events', 'organization_id', 'uuid'),
      ('audit.events', 'facility_id', 'uuid'), ('audit.events', 'patient_id', 'uuid'),
      ('audit.events', 'action', 'text'), ('audit.events', 'outcome', 'text'),
      ('audit.events', 'resource_type', 'text'), ('audit.events', 'resource_id', 'text'),
      ('audit.events', 'purpose_of_use', 'text'), ('audit.events', 'reason', 'text'),
      ('audit.events', 'provenance', 'text'), ('audit.events', 'source_system', 'text'),
      ('audit.events', 'details', 'jsonb')
    ) wanted(relation, column_name, type_name)
   where not exists (select 1 from pg_attribute attribute_row
                      where attribute_row.attrelid = to_regclass(wanted.relation)
                        and attribute_row.attname = wanted.column_name and attribute_row.attnum > 0
                        and not attribute_row.attisdropped
                        and format_type(attribute_row.atttypid, attribute_row.atttypmod) = wanted.type_name);
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = 'earn1e: these columns are missing or of another type: ' || mismatch || '; nothing applied';
  end if;

  -- e. Ownership and privileges (contract 14 and 6.2): the applier owns identity.sealed_qa_members itself, on every
  -- database (equality, not membership); and it may take step 0's locks, read the tables the functions and the QA
  -- step read and write the four the QA step writes outside schema partner (the functions audit as their owner).
  if (select class_row.relowner from pg_class class_row where class_row.oid = 'identity.sealed_qa_members'::regclass)
     <> applier then
    raise exception using errcode = '42501',
      message = format('earn1e: %s must own identity.sealed_qa_members, which %s owns; nothing applied', current_user,
        pg_get_userbyid((select class_row.relowner from pg_class class_row
                          where class_row.oid = 'identity.sealed_qa_members'::regclass)));
  end if;
  select string_agg(wanted.relation || ' ' || wanted.privilege, ', ' order by wanted.position) into mismatch
    from (values (1, 'auth.accounts', 'SELECT'), (2, 'auth.accounts', 'INSERT'), (3, 'audit.events', 'INSERT'),
                 (4, 'identity.sealed_qa_members', 'INSERT'), (5, 'identity.facilities', 'SELECT'),
                 (6, 'identity.staff', 'SELECT'), (7, 'identity.organization_applications', 'SELECT'),
                 (8, 'identity.staff_invitations', 'SELECT'), (9, 'identity.sealed_demo_members', 'SELECT'),
                 (10, 'identity.staff', 'UPDATE, DELETE, TRUNCATE'),
                 (11, 'identity.organization_applications', 'UPDATE, DELETE, TRUNCATE'),
                 (12, 'identity.staff_invitations', 'UPDATE, DELETE, TRUNCATE')) wanted(position, relation, privilege)
   where not has_table_privilege(applier, wanted.relation, wanted.privilege);
  if mismatch is not null then
    raise exception using errcode = '42501',
      message = format('earn1e: %s may not lock, read or write what the functions and the QA step need: %s; nothing '
        || 'applied', current_user, mismatch);
  end if;

  -- f. The QA step's fixed ids, on every database, the tenant installed or not. A holder that is exactly this step's
  -- own rows (a redo after the undo, which cannot remove them) is kept: the step then writes nothing.
  if exists (select 1 from jsonb_to_recordset(qa_logins) login(account uuid, member uuid, subject text)
              where exists (select 1 from auth.accounts account_row
                             where account_row.id = login.account or account_row.subject = login.subject)
                 or identity.sealed_qa_account(login.account)
                 or exists (select 1 from partner.members member_row where member_row.id = login.member)) then
    if (select count(*)
          from jsonb_to_recordset(qa_logins) login(account uuid, member uuid, subject text, "memberType" text,
                 parent uuid)
          join auth.accounts account_row on account_row.id = login.account and account_row.subject = login.subject
          join partner.members member_row on member_row.id = login.member and member_row.account_id = login.account
           and member_row.member_type = login."memberType" and member_row.is_qa and member_row.source = 'qa_seed'
         where identity.sealed_qa_account(login.account)) = 2 then
      qa_kept := true;
    else
      raise exception using errcode = '55000', message = 'earn1e: SEALED_QA_ID_TAKEN';
    end if;
  end if;

  -- What step 3 compares: schema partner as it was, the grants of the two functions replaced here, and this
  -- transaction's own row counters (inserted, updated, deleted; kept while track_counts is on, PostgreSQL's default)
  -- for the shared and partner tables this file must not write (the QA step's five excepted where it writes).
  select namespace.nspowner::text || ' ' || coalesce(namespace.nspacl::text, '') into schema_before
    from pg_namespace namespace where namespace.nspname = 'partner';
  select string_agg(proc.oid::regprocedure::text || ' ' || coalesce(proc.proacl::text, ''), ', '
                    order by proc.oid::regprocedure::text)
    into replaced_acl_before
    from pg_proc proc where proc.oid::regprocedure::text = any (replaced_functions);
  select array_agg(counter.value order by watched.position, counter.kind) into shared_writes
    from unnest(watched_tables) with ordinality watched(name, position)
   cross join lateral (values (1, pg_stat_get_xact_tuples_inserted(watched.name::regclass)),
                              (2, pg_stat_get_xact_tuples_updated(watched.name::regclass)),
                              (3, pg_stat_get_xact_tuples_deleted(watched.name::regclass))) counter(kind, value);

  -- 2. T1-T3, the triggers, row level security, F1, the replacements, F2, the grants and the QA step. Every statement
  -- runs under the fixed search_path set above and names its schema.
  -- T1 partner.payments (append-only): money Health ID paid a member outside HID, recorded by an admin or imported.
  -- A method and a reference, never bank or card data (Q-D2). A reference is btrimmed, blank stored as null, unique
  -- among payments as stored.
  create table partner.payments (
    id uuid not null default gen_random_uuid(),
    member_id uuid not null,
    amount_kobo bigint not null,
    payment_date date not null,
    payment_method text not null,
    reference text,
    notes text not null default '',
    source text not null,
    recorded_by_account_id uuid,
    created_at timestamptz not null default clock_timestamp(),
    constraint payments_pkey primary key (id),
    constraint payments_member_id_fkey foreign key (member_id) references partner.members (id) on delete restrict,
    constraint payments_amount_ck check (amount_kobo > 0),
    constraint payments_payment_method_ck check (payment_method = btrim(payment_method)
      and length(payment_method) between 1 and 60),
    constraint payments_reference_ck check (reference is null or (btrim(reference) <> ''
      and reference = btrim(reference) and length(reference) <= 200)),
    constraint payments_notes_ck check (notes = btrim(notes) and length(notes) <= 2000),
    constraint payments_source_value_ck check (source in ('manual', 'import')),
    constraint payments_source_ck check (source = 'import' or recorded_by_account_id is not null)
  );
  create unique index payments_reference_uq on partner.payments (reference) where reference is not null;
  create index payments_member_idx on partner.payments (member_id, payment_date);
  create index payments_date_idx on partner.payments (payment_date);
  comment on table partner.payments is
    'EARN-1 E5: the payments Health ID made to a member outside HID, recorded by an admin or imported (contract 5.5). '
    'A method and a reference only, no bank or card data (Q-D2). Append-only. Only the partner functions read and '
    'write it, as its owner.';

  -- T2 partner.payment_allocations (append-only): the share of a payment that settles a commission.
  create table partner.payment_allocations (
    id uuid not null default gen_random_uuid(),
    payment_id uuid not null,
    commission_id uuid not null,
    amount_kobo bigint not null,
    source text not null,
    created_at timestamptz not null default clock_timestamp(),
    constraint payment_allocations_pkey primary key (id),
    constraint payment_allocations_payment_id_fkey foreign key (payment_id) references partner.payments (id)
      on delete restrict,
    constraint payment_allocations_commission_id_fkey foreign key (commission_id) references partner.commissions (id)
      on delete restrict,
    constraint payment_allocations_payment_commission_key unique (payment_id, commission_id),
    constraint payment_allocations_amount_ck check (amount_kobo > 0),
    constraint payment_allocations_source_ck check (source in ('manual', 'import'))
  );
  create index payment_allocations_commission_idx on partner.payment_allocations (commission_id);
  comment on table partner.payment_allocations is
    'EARN-1 E5: how much of each payment settles each commission (contract 5.5). Append-only. Only the partner '
    'functions read and write it, as its owner.';

  -- T3 partner.payment_reversals (append-only; Q-O5 A): one per payment at most, never undone. A reversed payment
  -- and its allocations count as zero in every figure; their rows stay.
  create table partner.payment_reversals (
    id uuid not null default gen_random_uuid(),
    payment_id uuid not null,
    reason text not null,
    reversed_by_account_id uuid not null,
    created_at timestamptz not null default clock_timestamp(),
    constraint payment_reversals_pkey primary key (id),
    constraint payment_reversals_payment_id_fkey foreign key (payment_id) references partner.payments (id)
      on delete restrict,
    constraint payment_reversals_payment_id_key unique (payment_id),
    constraint payment_reversals_reason_ck check (reason = btrim(reason) and length(reason) between 10 and 1000)
  );
  comment on table partner.payment_reversals is
    'EARN-1 E5: the reversal of a payment recorded in error, with its reason (contract 5.5, Q-O5 A). One per payment, '
    'never undone. Append-only. Only the partner functions read and write it, as its owner.';

  -- Row level security on every table: enabled and forced, the owner-relative policy of contract 5.1 (the owner's
  -- name is never written, so a reassigned owner still reads its rows; exact equality, so a member of the owner
  -- reads none), nothing for PUBLIC and no privilege for any other role; TRUNCATE refused, even to the owner; and
  -- each table append-only.
  foreach table_name in array e5_tables loop
    execute format('alter table %s enable row level security', table_name);
    execute format('alter table %s force row level security', table_name);
    execute format('revoke all on %s from public', table_name);
    execute format('create policy partner_owner_rows on %s for all '
      || 'using ((select current_user) = (select pg_get_userbyid(c.relowner) from pg_class c where c.oid = %L::regclass)) '
      || 'with check ((select current_user) = (select pg_get_userbyid(c.relowner) from pg_class c '
      || 'where c.oid = %L::regclass))', table_name, table_name, table_name);
    execute format('create trigger no_truncate before truncate on %s for each statement '
      || 'execute function platform.reject_mutation()', table_name);
    execute format('create trigger append_only before update or delete on %s for each row '
      || 'execute function platform.reject_mutation()', table_name);
  end loop;

  -- F1. Three internal helpers (no grant on any), so each shape is built in one place.
  -- payment_json: a payment as PaymentRow (contract 9), or as AdminPaymentRow for the admin functions (its member,
  -- notes, source, recorder, creation and reversal). Never the notes, the recorder or the reversal without
  -- admin_view. reversed is whether a reversal row exists; the allocations are as recorded, oldest commission first.
  -- Null for an unknown id.
  create function partner.payment_json(payment uuid, admin_view boolean)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_payment jsonb;
  begin
    select jsonb_build_object(
             'id', payment_row.id, 'paymentDate', to_char(payment_row.payment_date, 'YYYY-MM-DD'),
             'amountKobo', payment_row.amount_kobo, 'paymentMethod', payment_row.payment_method,
             'reference', payment_row.reference,
             'reversed', exists (select 1 from partner.payment_reversals reversal_row
                                  where reversal_row.payment_id = payment_row.id),
             'allocations', coalesce((
               select jsonb_agg(jsonb_build_object('commissionId', commission_row.id,
                                                   'transactionDate', to_char(transaction_row.transaction_date,
                                                                              'YYYY-MM-DD'),
                                                   'leadName', lead_row.name, 'serviceName', service_row.name,
                                                   'earningKind', commission_row.earning_kind,
                                                   'amountKobo', allocation_row.amount_kobo)
                                order by commission_row.created_at, commission_row.id)
                 from partner.payment_allocations allocation_row
                 join partner.commissions commission_row on commission_row.id = allocation_row.commission_id
                 join partner.transactions transaction_row on transaction_row.id = commission_row.transaction_id
                 join partner.leads lead_row on lead_row.id = transaction_row.lead_id
                 join partner.services service_row on service_row.id = transaction_row.service_id
                where allocation_row.payment_id = payment_row.id), '[]'::jsonb))
           || case when $2 then jsonb_build_object(
                'memberId', payment_row.member_id, 'memberName', member_row.full_name, 'notes', payment_row.notes,
                'source', payment_row.source, 'recordedByAccountId', payment_row.recorded_by_account_id,
                'createdAt', to_char(payment_row.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
                'reversal', (select jsonb_build_object('reason', reversal_row.reason,
                                                       'reversedByAccountId', reversal_row.reversed_by_account_id,
                                                       'createdAt', to_char(reversal_row.created_at at time zone 'UTC',
                                                                            'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'))
                               from partner.payment_reversals reversal_row
                              where reversal_row.payment_id = payment_row.id))
              else '{}'::jsonb end
      into v_payment
      from partner.payments payment_row
      join partner.members member_row on member_row.id = payment_row.member_id
     where payment_row.id = $1;
    return v_payment;
  end
  $fn$;
  revoke all on function partner.payment_json(uuid, boolean) from public;

  -- registrations_json: the leads of the members given, registered in each of six Lagos months (this month and the
  -- five before it), oldest first, a month with none included.
  create function partner.registrations_json(members uuid[])
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_month date := date_trunc('month', partner.lagos_day(clock_timestamp())::timestamp)::date;
    v_registrations jsonb;
  begin
    select jsonb_agg(jsonb_build_object('month', to_char(month_row.first_day, 'YYYY-MM'),
                                        'count', (select count(*) from partner.leads lead_row
                                                   where lead_row.member_id = any ($1)
                                                     and lead_row.registered_on >= month_row.first_day
                                                     and lead_row.registered_on
                                                         < (month_row.first_day + interval '1 month')::date))
                     order by month_row.first_day)
      into v_registrations
      from (select (v_month - make_interval(months => back))::date as first_day
              from generate_series(0, 5) back) month_row;
    return v_registrations;
  end
  $fn$;
  revoke all on function partner.registrations_json(uuid[]) from public;

  -- report_rows (contract 9.1): one report kind's rows, for a partner (caller its member, admin_view false) or for an
  -- admin (caller null, admin_view true), so both have one shape. In this order: an unknown kind is 404
  -- REPORT_NOT_FOUND; the filters are null or an object; each key is one the kind takes (the admin also takes
  -- includeQa on every kind and memberId on the three finance kinds), else 400 with the key; each value of its form,
  -- else 400 with the key; then more than 10 000 rows is 422 REPORT_TOO_LARGE, counted before a row is built. The
  -- partner's scope: the visible kinds its visible members (contract 4.4), the finance kinds its own member only, so
  -- outstanding-balances is always its one row. The admin's: every member, QA members and their leads, commissions
  -- and payments left out unless includeQa. memberId names the attributed member only (an id outside the scope finds
  -- nothing). A reversed payment is listed, reversed, and counts as zero in every figure.
  create function partner.report_rows(kind text, filters jsonb, caller uuid, admin_view boolean)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_kind text := $1;
    v_filters jsonb := coalesce($2, '{}'::jsonb);
    v_admin boolean := coalesce($4, false);
    v_keys text[];
    v_field text;
    v_include_qa boolean := false;
    v_member uuid;
    v_category uuid;
    v_service uuid;
    v_onboarding text;
    v_payment_status text;
    v_from date;
    v_to date;
    v_ids uuid[];
    v_rows jsonb;
  begin
    v_keys := case v_kind
                when 'aggregator-list' then array['from', 'to', 'memberId']
                when 'aggregator-performance' then array['from', 'to', 'memberId']
                when 'facility-registrations' then array['from', 'to', 'memberId', 'categoryId', 'serviceId',
                                                         'onboardingStatus']
                when 'onboarding-conversions' then array['from', 'to', 'memberId', 'categoryId', 'serviceId',
                                                         'onboardingStatus']
                when 'commission-earnings' then array['from', 'to', 'serviceId', 'categoryId', 'onboardingStatus',
                                                      'paymentStatus']
                when 'recorded-payments' then array['from', 'to']
                when 'outstanding-balances' then array[]::text[] end;
    if v_keys is null then
      raise exception using errcode = 'HP404', message = 'REPORT_NOT_FOUND';
    end if;
    if v_admin then
      v_keys := v_keys || array['includeQa']
                || case when v_kind in ('commission-earnings', 'recorded-payments', 'outstanding-balances')
                        then array['memberId'] else array[]::text[] end;
    end if;
    if jsonb_typeof(v_filters) <> 'object' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "filters"}';
    end if;
    select filter_key into v_field from jsonb_object_keys(v_filters) filter_key
     where filter_key <> all (v_keys) order by filter_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    if v_filters ? 'includeQa' then
      if jsonb_typeof(v_filters->'includeQa') <> 'boolean' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "includeQa"}';
      end if;
      v_include_qa := (v_filters->>'includeQa')::boolean;
    end if;
    foreach v_field in array array['memberId', 'categoryId', 'serviceId'] loop
      if v_filters ? v_field then
        if jsonb_typeof(v_filters->v_field) <> 'string'
           or v_filters->>v_field !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
          raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
            detail = jsonb_build_object('field', v_field)::text;
        end if;
        if v_field = 'memberId' then v_member := (v_filters->>v_field)::uuid;
        elsif v_field = 'categoryId' then v_category := (v_filters->>v_field)::uuid;
        else v_service := (v_filters->>v_field)::uuid;
        end if;
      end if;
    end loop;
    if v_filters ? 'onboardingStatus' then
      if jsonb_typeof(v_filters->'onboardingStatus') <> 'string'
         or v_filters->>'onboardingStatus' not in ('new', 'contacted', 'in_progress', 'onboarded', 'not_interested') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "onboardingStatus"}';
      end if;
      v_onboarding := v_filters->>'onboardingStatus';
    end if;
    if v_filters ? 'paymentStatus' then
      if jsonb_typeof(v_filters->'paymentStatus') <> 'string'
         or v_filters->>'paymentStatus' not in ('unpaid', 'partially_paid', 'paid') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "paymentStatus"}';
      end if;
      v_payment_status := v_filters->>'paymentStatus';
    end if;
    foreach v_field in array array['from', 'to'] loop
      if v_filters ? v_field then
        begin
          if jsonb_typeof(v_filters->v_field) <> 'string' or v_filters->>v_field !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
            raise exception using errcode = '22007';
          end if;
          if v_field = 'from' then v_from := (v_filters->>v_field)::date; else v_to := (v_filters->>v_field)::date; end if;
        exception when others then
          raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
            detail = jsonb_build_object('field', v_field)::text;
        end;
      end if;
    end loop;

    -- The rows' ids, in the kind's order, first (so the count is known before a row is built).
    if v_kind in ('aggregator-list', 'aggregator-performance', 'outstanding-balances') then
      select array_agg(member_row.id order by lower(member_row.full_name), member_row.id) into v_ids
        from partner.members member_row
       where (case when v_admin then v_include_qa or not member_row.is_qa
                   when v_kind = 'outstanding-balances' then member_row.id = partner.finance_member($3)
                   else member_row.id in (select partner.visible_members($3)) end)
         and (v_member is null or member_row.id = v_member)
         and (v_from is null or member_row.joined_on >= v_from)
         and (v_to is null or member_row.joined_on <= v_to);
    elsif v_kind in ('facility-registrations', 'onboarding-conversions') then
      select array_agg(lead_row.id order by lead_row.registered_on desc, lower(lead_row.name), lead_row.id) into v_ids
        from partner.leads lead_row
        join partner.members member_row on member_row.id = lead_row.member_id
       where (case when v_admin then v_include_qa or not member_row.is_qa
                   else lead_row.member_id in (select partner.visible_members($3)) end)
         and (v_member is null or lead_row.member_id = v_member)
         and (v_category is null or lead_row.category_id = v_category)
         and (v_service is null or exists (select 1 from partner.lead_services link_row
                                            where link_row.lead_id = lead_row.id and link_row.service_id = v_service))
         and (v_onboarding is null or lead_row.onboarding_status = v_onboarding)
         and (v_from is null or lead_row.registered_on >= v_from)
         and (v_to is null or lead_row.registered_on <= v_to);
    elsif v_kind = 'commission-earnings' then
      select array_agg(commission_row.id order by partner.lagos_day(commission_row.created_at) desc,
                                                  commission_row.created_at desc, commission_row.id desc)
        into v_ids
        from partner.commissions commission_row
        join partner.members member_row on member_row.id = commission_row.member_id
        join partner.transactions transaction_row on transaction_row.id = commission_row.transaction_id
        join partner.leads lead_row on lead_row.id = transaction_row.lead_id
       where (case when v_admin then v_include_qa or not member_row.is_qa
                   else commission_row.member_id = partner.finance_member($3) end)
         and (v_member is null or commission_row.member_id = v_member)
         and (v_service is null or transaction_row.service_id = v_service)
         and (v_category is null or lead_row.category_id = v_category)
         and (v_onboarding is null or lead_row.onboarding_status = v_onboarding)
         and (v_payment_status is null
              or (select balance.payment_status from partner.commission_balance(commission_row.id) balance)
                 = v_payment_status)
         and (v_from is null or partner.lagos_day(commission_row.created_at) >= v_from)
         and (v_to is null or partner.lagos_day(commission_row.created_at) <= v_to);
    else
      select array_agg(payment_row.id order by payment_row.payment_date desc, payment_row.created_at desc,
                                               payment_row.id desc)
        into v_ids
        from partner.payments payment_row
        join partner.members member_row on member_row.id = payment_row.member_id
       where (case when v_admin then v_include_qa or not member_row.is_qa
                   else payment_row.member_id = partner.finance_member($3) end)
         and (v_member is null or payment_row.member_id = v_member)
         and (v_from is null or payment_row.payment_date >= v_from)
         and (v_to is null or payment_row.payment_date <= v_to);
    end if;
    if coalesce(cardinality(v_ids), 0) > 10000 then
      raise exception using errcode = 'HP422', message = 'REPORT_TOO_LARGE', detail = '{"limit": 10000}';
    end if;

    -- The rows (a master's agents' email and phone: PENDING Q-D5, built at the recommended option).
    if v_kind = 'aggregator-list' then
      select jsonb_agg(jsonb_build_object(
               'memberId', member_row.id, 'fullName', member_row.full_name,
               'email', coalesce(lower(btrim(account_row.email)), member_row.email), 'phone', member_row.phone,
               'memberType', member_row.member_type, 'manager', coalesce(parent_row.full_name, 'Independent'),
               'status', member_row.status, 'joinedOn', to_char(member_row.joined_on, 'YYYY-MM-DD'))
             order by listed.position)
        into v_rows
        from unnest(v_ids) with ordinality listed(id, position)
        join partner.members member_row on member_row.id = listed.id
        left join partner.members parent_row on parent_row.id = member_row.parent_member_id
        left join auth.accounts account_row on account_row.id = member_row.account_id;
    elsif v_kind in ('aggregator-performance', 'outstanding-balances') then
      select jsonb_agg(case when v_kind = 'aggregator-performance'
                            then jsonb_build_object('memberId', member_row.id, 'fullName', member_row.full_name,
                                                    'facilities', totals.facilities, 'onboarded', totals.onboarded,
                                                    'earnedKobo', totals.earned_kobo)
                            else jsonb_build_object('memberId', member_row.id, 'memberName', member_row.full_name,
                                                    'earnedKobo', totals.earned_kobo, 'paidKobo', totals.paid_kobo,
                                                    'outstandingKobo', totals.outstanding_kobo) end
             order by listed.position)
        into v_rows
        from unnest(v_ids) with ordinality listed(id, position)
        join partner.members member_row on member_row.id = listed.id
        cross join lateral partner.member_totals(member_row.id) totals;
    elsif v_kind in ('facility-registrations', 'onboarding-conversions') then
      select jsonb_agg(jsonb_build_object(
               'leadId', lead_row.id, 'name', lead_row.name, 'categoryName', category_row.name,
               'memberName', member_row.full_name, 'onboardingStatus', lead_row.onboarding_status,
               'registeredOn', to_char(lead_row.registered_on, 'YYYY-MM-DD'),
               'linkedToCustomer', lead_row.organization_id is not null)
             || case when v_kind = 'onboarding-conversions'
                     then jsonb_build_object('converted', lead_row.onboarding_status = 'onboarded')
                     else '{}'::jsonb end
             order by listed.position)
        into v_rows
        from unnest(v_ids) with ordinality listed(id, position)
        join partner.leads lead_row on lead_row.id = listed.id
        join partner.categories category_row on category_row.id = lead_row.category_id
        join partner.members member_row on member_row.id = lead_row.member_id;
    elsif v_kind = 'commission-earnings' then
      select jsonb_agg(jsonb_build_object(
               'commissionId', commission_row.id, 'memberName', member_row.full_name,
               'recordedOn', to_char(partner.lagos_day(commission_row.created_at), 'YYYY-MM-DD'),
               'earningKind', commission_row.earning_kind, 'earnedKobo', balance.earned_kobo,
               'allocatedKobo', balance.allocated_kobo, 'paymentStatus', balance.payment_status)
             order by listed.position)
        into v_rows
        from unnest(v_ids) with ordinality listed(id, position)
        join partner.commissions commission_row on commission_row.id = listed.id
        join partner.members member_row on member_row.id = commission_row.member_id
        cross join lateral partner.commission_balance(commission_row.id) balance;
    else
      select jsonb_agg(jsonb_build_object(
               'paymentId', payment_row.id, 'memberName', member_row.full_name,
               'paymentDate', to_char(payment_row.payment_date, 'YYYY-MM-DD'), 'amountKobo', payment_row.amount_kobo,
               'paymentMethod', payment_row.payment_method, 'reference', payment_row.reference,
               'reversed', exists (select 1 from partner.payment_reversals reversal_row
                                    where reversal_row.payment_id = payment_row.id))
             order by listed.position)
        into v_rows
        from unnest(v_ids) with ordinality listed(id, position)
        join partner.payments payment_row on payment_row.id = listed.id
        join partner.members member_row on member_row.id = payment_row.member_id;
    end if;
    return jsonb_build_object('kind', v_kind, 'rows', coalesce(v_rows, '[]'::jsonb));
  end
  $fn$;
  revoke all on function partner.report_rows(text, jsonb, uuid, boolean) from public;

  -- commission_balance (contract 5.6), replacing E4's stand-in (its body pinned in step 1c; CREATE OR REPLACE keeps
  -- the signature, the columns, the owner and the ACL, which is empty): E4's body with allocated now the sum of the
  -- commission's allocations whose payment is not reversed. Outstanding is earned less allocated; the status is paid
  -- when allocated reaches earned (so a commission whose earned is 0 reads paid), partially paid when some is
  -- allocated, else unpaid. No row for an unknown id.
  create or replace function partner.commission_balance(commission uuid)
  returns table (earned_kobo bigint, allocated_kobo bigint, outstanding_kobo bigint, payment_status text)
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select balance.earned_kobo, balance.allocated_kobo, balance.earned_kobo - balance.allocated_kobo,
           case when balance.allocated_kobo >= balance.earned_kobo then 'paid'
                when balance.allocated_kobo > 0 then 'partially_paid'
                else 'unpaid' end
      from (select (commission_row.commission_amount_kobo
                    + coalesce((select sum(adjustment_row.amount_kobo)
                                  from partner.commission_adjustments adjustment_row
                                 where adjustment_row.commission_id = commission_row.id), 0))::bigint as earned_kobo,
                   coalesce((select sum(allocation_row.amount_kobo)
                               from partner.payment_allocations allocation_row
                              where allocation_row.commission_id = commission_row.id
                                and not exists (select 1 from partner.payment_reversals reversal_row
                                                 where reversal_row.payment_id = allocation_row.payment_id)), 0)::bigint
                     as allocated_kobo
              from partner.commissions commission_row
             where commission_row.id = $1) balance
  $fn$;

  -- member_totals (contract 5.6), replacing E4's (its body pinned in step 1c; CREATE OR REPLACE keeps the signature,
  -- the columns, the owner and the ACL): earned as E4 counts it (the member's commissions and their adjustments);
  -- paid the sum of the member's payments not reversed; outstanding earned less the allocations to the member's
  -- commissions whose payment is not reversed (so paid can exceed what is allocated while an imported payment is not
  -- fully allocated); facilities and onboarded as E3 counts them.
  create or replace function partner.member_totals(member uuid)
  returns table (earned_kobo bigint, paid_kobo bigint, outstanding_kobo bigint, facilities integer, onboarded integer)
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select totals.earned_kobo, totals.paid_kobo, totals.earned_kobo - totals.allocated_kobo,
           (select count(*)::integer from partner.leads lead_row where lead_row.member_id = $1),
           (select count(*)::integer from partner.leads lead_row
             where lead_row.member_id = $1 and lead_row.onboarding_status = 'onboarded')
      from (select (coalesce((select sum(commission_row.commission_amount_kobo) from partner.commissions commission_row
                               where commission_row.member_id = $1), 0)
                    + coalesce((select sum(adjustment_row.amount_kobo)
                                  from partner.commission_adjustments adjustment_row
                                  join partner.commissions commission_row
                                    on commission_row.id = adjustment_row.commission_id
                                 where commission_row.member_id = $1), 0))::bigint as earned_kobo,
                   coalesce((select sum(payment_row.amount_kobo) from partner.payments payment_row
                              where payment_row.member_id = $1
                                and not exists (select 1 from partner.payment_reversals reversal_row
                                                 where reversal_row.payment_id = payment_row.id)), 0)::bigint
                     as paid_kobo,
                   coalesce((select sum(allocation_row.amount_kobo)
                               from partner.payment_allocations allocation_row
                               join partner.commissions commission_row
                                 on commission_row.id = allocation_row.commission_id
                              where commission_row.member_id = $1
                                and not exists (select 1 from partner.payment_reversals reversal_row
                                                 where reversal_row.payment_id = allocation_row.payment_id)), 0)::bigint
                     as allocated_kobo) totals
  $fn$;

  -- F2. The entry points, granted to the identity and schema test runtimes (step 2, grants).
  -- 6.3 #11 overview: the team part over the caller's visible members (contract 4.4: itself and, for a master, its
  -- direct agents of any status): their leads, onboarded and in progress; teamMembers the master's direct agents of
  -- any status, null for a field agent; conversionBasisPoints onboarded per 10 000 leads, rounded half away from
  -- zero, 0 without leads; the registrations of six Lagos months. The finance part is the caller's own (Q-D5):
  -- directKobo and overrideKobo the earned (original and adjustments) of its own commissions of each kind,
  -- outstandingKobo member_totals'. recentActivity: the eight newest events activity_list would show.
  create function partner.overview()
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.self.read');
    v_facilities bigint;
    v_onboarded bigint;
    v_in_progress bigint;
  begin
    select count(*), count(*) filter (where lead_row.onboarding_status = 'onboarded'),
           count(*) filter (where lead_row.onboarding_status = 'in_progress')
      into v_facilities, v_onboarded, v_in_progress
      from partner.leads lead_row
     where lead_row.member_id in (select partner.visible_members(v_caller));
    return jsonb_build_object(
      'counts', jsonb_build_object(
        'facilities', v_facilities, 'onboarded', v_onboarded, 'inProgress', v_in_progress,
        'teamMembers', (select case when member_row.member_type = 'master'
                                    then (select count(*) from partner.members agent_row
                                           where agent_row.parent_member_id = member_row.id) end
                          from partner.members member_row where member_row.id = v_caller)),
      'conversionBasisPoints', case when v_facilities = 0 then 0
                                    else round(v_onboarded * 10000.0 / v_facilities)::bigint end,
      'registrations', partner.registrations_json(array(select partner.visible_members(v_caller))),
      'earnings', (select jsonb_build_object(
                            'directKobo', coalesce(sum(balance.earned_kobo)
                                                     filter (where commission_row.earning_kind = 'direct'), 0),
                            'overrideKobo', coalesce(sum(balance.earned_kobo)
                                                       filter (where commission_row.earning_kind = 'override'), 0),
                            'outstandingKobo', (select totals.outstanding_kobo
                                                  from partner.member_totals(partner.finance_member(v_caller)) totals))
                     from partner.commissions commission_row
                     cross join lateral partner.commission_balance(commission_row.id) balance
                    where commission_row.member_id = partner.finance_member(v_caller)),
      'recentActivity', coalesce((select jsonb_agg(partner.event_json(recent.event_value, false)
                                                   order by recent.created_at desc, recent.id desc)
                                    from (select event_row as event_value, event_row.created_at, event_row.id
                                            from partner.events event_row
                                           where (event_row.scope_kind = 'team'
                                                  and event_row.scope_member_id in (select partner.visible_members(v_caller)))
                                              or (event_row.scope_kind = 'finance'
                                                  and event_row.scope_member_id = v_caller)
                                           order by event_row.created_at desc, event_row.id desc
                                           limit 8) recent), '[]'::jsonb));
  end
  $fn$;
  revoke all on function partner.overview() from public;

  -- 6.3 #23 earnings_list: the caller's own commissions (Q-D5: never an agent's), as EarningRow; filters earningKind,
  -- paymentStatus (through commission_balance), and from and to on the transaction day; newest first.
  create function partner.earnings_list(requested_filters jsonb, requested_page integer, requested_page_size integer)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.earnings.read');
    v_filters jsonb := coalesce($1, '{}'::jsonb);
    v_field text;
    v_kind text;
    v_status text;
    v_from date;
    v_to date;
    v_total bigint;
    v_items jsonb;
  begin
    if jsonb_typeof(v_filters) <> 'object' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "filters"}';
    end if;
    select filter_key into v_field from jsonb_object_keys(v_filters) filter_key
     where filter_key not in ('earningKind', 'paymentStatus', 'from', 'to') order by filter_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    if v_filters ? 'earningKind' then
      if jsonb_typeof(v_filters->'earningKind') <> 'string' or v_filters->>'earningKind' not in ('direct', 'override') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "earningKind"}';
      end if;
      v_kind := v_filters->>'earningKind';
    end if;
    if v_filters ? 'paymentStatus' then
      if jsonb_typeof(v_filters->'paymentStatus') <> 'string'
         or v_filters->>'paymentStatus' not in ('unpaid', 'partially_paid', 'paid') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "paymentStatus"}';
      end if;
      v_status := v_filters->>'paymentStatus';
    end if;
    foreach v_field in array array['from', 'to'] loop
      if v_filters ? v_field then
        begin
          if jsonb_typeof(v_filters->v_field) <> 'string' or v_filters->>v_field !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
            raise exception using errcode = '22007';
          end if;
          if v_field = 'from' then v_from := (v_filters->>v_field)::date; else v_to := (v_filters->>v_field)::date; end if;
        exception when others then
          raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
            detail = jsonb_build_object('field', v_field)::text;
        end;
      end if;
    end loop;
    if $2 is null or $2 < 1 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "page"}';
    end if;
    if $3 is null or $3 not between 1 and 200 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "pageSize"}';
    end if;
    select count(*) into v_total
      from partner.commissions commission_row
      join partner.transactions transaction_row on transaction_row.id = commission_row.transaction_id
     where commission_row.member_id = partner.finance_member(v_caller)
       and (v_kind is null or commission_row.earning_kind = v_kind)
       and (v_status is null or (select balance.payment_status from partner.commission_balance(commission_row.id) balance)
                                = v_status)
       and (v_from is null or transaction_row.transaction_date >= v_from)
       and (v_to is null or transaction_row.transaction_date <= v_to);
    select coalesce(jsonb_agg(partner.earning_json(page_row.id, false) order by page_row.ordinal), '[]'::jsonb)
      into v_items
      from (select commission_row.id,
                   row_number() over (order by transaction_row.transaction_date desc, commission_row.created_at desc,
                                               commission_row.id desc) as ordinal
              from partner.commissions commission_row
              join partner.transactions transaction_row on transaction_row.id = commission_row.transaction_id
             where commission_row.member_id = partner.finance_member(v_caller)
               and (v_kind is null or commission_row.earning_kind = v_kind)
               and (v_status is null
                    or (select balance.payment_status from partner.commission_balance(commission_row.id) balance)
                       = v_status)
               and (v_from is null or transaction_row.transaction_date >= v_from)
               and (v_to is null or transaction_row.transaction_date <= v_to)
             order by transaction_row.transaction_date desc, commission_row.created_at desc, commission_row.id desc
             limit $3 offset ($2::bigint - 1) * $3) page_row;
    return jsonb_build_object('items', v_items, 'page', $2, 'pageSize', $3, 'total', v_total);
  end
  $fn$;
  revoke all on function partner.earnings_list(jsonb, integer, integer) from public;

  -- 6.3 #25 payments_list: the caller's own payments (Q-D5: a master never sees an agent's), reversed ones listed as
  -- reversed; filters from and to on the payment day; newest first. PaymentRow only.
  create function partner.payments_list(requested_filters jsonb, requested_page integer, requested_page_size integer)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.earnings.read');
    v_filters jsonb := coalesce($1, '{}'::jsonb);
    v_field text;
    v_from date;
    v_to date;
    v_total bigint;
    v_items jsonb;
  begin
    if jsonb_typeof(v_filters) <> 'object' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "filters"}';
    end if;
    select filter_key into v_field from jsonb_object_keys(v_filters) filter_key
     where filter_key not in ('from', 'to') order by filter_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    foreach v_field in array array['from', 'to'] loop
      if v_filters ? v_field then
        begin
          if jsonb_typeof(v_filters->v_field) <> 'string' or v_filters->>v_field !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
            raise exception using errcode = '22007';
          end if;
          if v_field = 'from' then v_from := (v_filters->>v_field)::date; else v_to := (v_filters->>v_field)::date; end if;
        exception when others then
          raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
            detail = jsonb_build_object('field', v_field)::text;
        end;
      end if;
    end loop;
    if $2 is null or $2 < 1 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "page"}';
    end if;
    if $3 is null or $3 not between 1 and 200 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "pageSize"}';
    end if;
    select count(*) into v_total
      from partner.payments payment_row
     where payment_row.member_id = partner.finance_member(v_caller)
       and (v_from is null or payment_row.payment_date >= v_from)
       and (v_to is null or payment_row.payment_date <= v_to);
    select coalesce(jsonb_agg(partner.payment_json(page_row.id, false) order by page_row.ordinal), '[]'::jsonb)
      into v_items
      from (select payment_row.id,
                   row_number() over (order by payment_row.payment_date desc, payment_row.created_at desc,
                                               payment_row.id desc) as ordinal
              from partner.payments payment_row
             where payment_row.member_id = partner.finance_member(v_caller)
               and (v_from is null or payment_row.payment_date >= v_from)
               and (v_to is null or payment_row.payment_date <= v_to)
             order by payment_row.payment_date desc, payment_row.created_at desc, payment_row.id desc
             limit $3 offset ($2::bigint - 1) * $3) page_row;
    return jsonb_build_object('items', v_items, 'page', $2, 'pageSize', $3, 'total', v_total);
  end
  $fn$;
  revoke all on function partner.payments_list(jsonb, integer, integer) from public;

  -- 6.3 #26 payment_get: one of the caller's own payments as PaymentRow; another member's (a master's agent's
  -- included) or an unknown one is 404 PAYMENT_NOT_FOUND (contract 4.4).
  create function partner.payment_get(requested_payment_id uuid)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.earnings.read');
  begin
    if $1 is null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "paymentId"}';
    end if;
    if not exists (select 1 from partner.payments payment_row
                    where payment_row.id = $1 and payment_row.member_id = partner.finance_member(v_caller)) then
      raise exception using errcode = 'HP404', message = 'PAYMENT_NOT_FOUND';
    end if;
    return partner.payment_json($1, false);
  end
  $fn$;
  revoke all on function partner.payment_get(uuid) from public;

  -- 6.3 #29 report: a report kind of contract 9.1 for the caller (report_rows: the visible kinds over its visible
  -- members, the finance kinds over its own member only).
  create function partner.report(requested_kind text, requested_filters jsonb)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.report.read');
  begin
    return partner.report_rows($1, $2, v_caller, false);
  end
  $fn$;
  revoke all on function partner.report(text, jsonb) from public;

  -- 6.4 #30 admin_overview: over every member (QA members and their leads left out unless includeQa, the only
  -- filter): masters and field agents of any status, the active members, their leads and those onboarded; earned,
  -- paid and outstanding summed from member_totals; their registrations of six Lagos months; and the ten members
  -- with the most earned (ties by name, then id; the full list is the aggregator-performance report).
  create function partner.admin_overview(requested_filters jsonb)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.read');
    v_filters jsonb := coalesce($1, '{}'::jsonb);
    v_field text;
    v_include_qa boolean := false;
    v_members uuid[];
  begin
    if jsonb_typeof(v_filters) <> 'object' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "filters"}';
    end if;
    select filter_key into v_field from jsonb_object_keys(v_filters) filter_key
     where filter_key <> 'includeQa' order by filter_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    if v_filters ? 'includeQa' then
      if jsonb_typeof(v_filters->'includeQa') <> 'boolean' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "includeQa"}';
      end if;
      v_include_qa := (v_filters->>'includeQa')::boolean;
    end if;
    v_members := array(select member_row.id from partner.members member_row
                        where v_include_qa or not member_row.is_qa);
    return jsonb_build_object(
      'counts', (select jsonb_build_object(
                          'masters', count(*) filter (where member_row.member_type = 'master'),
                          'fieldAgents', count(*) filter (where member_row.member_type = 'field'),
                          'activeMembers', count(*) filter (where member_row.status = 'active'),
                          'facilities', (select count(*) from partner.leads lead_row
                                          where lead_row.member_id = any (v_members)),
                          'onboarded', (select count(*) from partner.leads lead_row
                                         where lead_row.member_id = any (v_members)
                                           and lead_row.onboarding_status = 'onboarded'))
                   from partner.members member_row where member_row.id = any (v_members)),
      'earnings', (select jsonb_build_object('earnedKobo', coalesce(sum(totals.earned_kobo), 0),
                                             'paidKobo', coalesce(sum(totals.paid_kobo), 0),
                                             'outstandingKobo', coalesce(sum(totals.outstanding_kobo), 0))
                     from unnest(v_members) listed(id)
                     cross join lateral partner.member_totals(listed.id) totals),
      'registrations', partner.registrations_json(v_members),
      'aggregatorPerformance', coalesce((
        select jsonb_agg(jsonb_build_object('memberId', top_row.id, 'fullName', top_row.full_name,
                                            'memberType', top_row.member_type, 'facilities', top_row.facilities,
                                            'onboarded', top_row.onboarded, 'earnedKobo', top_row.earned_kobo)
                         order by top_row.earned_kobo desc, lower(top_row.full_name), top_row.id)
          from (select member_row.id, member_row.full_name, member_row.member_type, totals.facilities,
                       totals.onboarded, totals.earned_kobo
                  from partner.members member_row
                  cross join lateral partner.member_totals(member_row.id) totals
                 where member_row.id = any (v_members)
                 order by totals.earned_kobo desc, lower(member_row.full_name), member_row.id
                 limit 10) top_row), '[]'::jsonb));
  end
  $fn$;
  revoke all on function partner.admin_overview(jsonb) from public;

  -- 6.4 #53 admin_adjust: an adjustment of a commission's earned amount, under the ledger lock. The request's own
  -- checks first (a reason under 5 characters after btrim is 422 REASON_TOO_SHORT, a field error, before the
  -- commission is looked up); then the commission unknown is 404 (a QA one is found), and an adjustment that would
  -- leave earned below what is allocated (below 0 included) is 422 ADJUSTMENT_BELOW_ALLOCATED. It writes the
  -- adjustment (the reason btrimmed), the finance event adjustment.recorded for the beneficiary (no reason), the audit
  -- row (ids and the amount, never the reason) and the command. A replay answers the commission's figures now; a
  -- replay of an adjustment that no longer exists (only after an undo) is 404 COMMISSION_NOT_FOUND.
  create function partner.admin_adjust(requested_commission_id uuid, requested_amount_kobo bigint,
    requested_reason text, requested_key text, requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.ledger');
    v_id uuid;
    v_commission uuid;
    v_member uuid;
    v_balance record;
  begin
    v_id := partner.command_replay($4, $5, 'admin.partner.adjustment.record');
    if v_id is not null then
      select adjustment_row.commission_id into v_commission from partner.commission_adjustments adjustment_row
       where adjustment_row.id = v_id;
      if not found then
        raise exception using errcode = 'HP404', message = 'COMMISSION_NOT_FOUND';
      end if;
      select balance.earned_kobo, balance.outstanding_kobo into v_balance
        from partner.commission_balance(v_commission) balance;
      return jsonb_build_object('id', v_id, 'commissionId', v_commission, 'earnedKobo', v_balance.earned_kobo,
                                'outstandingKobo', v_balance.outstanding_kobo, 'replayed', true);
    end if;
    if $1 is null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "commissionId"}';
    end if;
    if $2 is null or $2 = 0 or abs($2::numeric) >= 9007199254740992 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "amountKobo"}';
    end if;
    if $3 is null or length(btrim($3)) > 500 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "reason"}';
    end if;
    if length(btrim($3)) < 5 then
      raise exception using errcode = 'HP422', message = 'REASON_TOO_SHORT',
        detail = '{"field": "reason", "minLength": 5}';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-ledger', 0));
    select commission_row.member_id into v_member from partner.commissions commission_row where commission_row.id = $1;
    if not found then
      raise exception using errcode = 'HP404', message = 'COMMISSION_NOT_FOUND';
    end if;
    select balance.earned_kobo, balance.allocated_kobo into v_balance from partner.commission_balance($1) balance;
    if v_balance.earned_kobo::numeric + $2 < v_balance.allocated_kobo then
      raise exception using errcode = 'HP422', message = 'ADJUSTMENT_BELOW_ALLOCATED', detail = '{"field": "amountKobo"}';
    end if;
    insert into partner.commission_adjustments as adjustment_row (commission_id, amount_kobo, reason, source,
      recorded_by_account_id)
    values ($1, $2, btrim($3), 'manual', v_admin)
    returning adjustment_row.id into v_id;
    perform partner.record_event('platform', v_admin, null, v_member, 'finance', 'adjustment.recorded', 'adjustment',
      v_id, jsonb_build_object('commissionId', $1, 'amountKobo', $2));
    perform partner.audit('admin.partner.adjustment.record', 'success', 'partner-adjustment', v_id,
      jsonb_build_object('partnerMemberId', v_member, 'commissionId', $1, 'adjustmentId', v_id, 'amountKobo', $2));
    perform partner.command_record($4, $5, 'admin.partner.adjustment.record', v_id);
    select balance.earned_kobo, balance.outstanding_kobo into v_balance from partner.commission_balance($1) balance;
    return jsonb_build_object('id', v_id, 'commissionId', $1, 'earnedKobo', v_balance.earned_kobo,
                              'outstandingKobo', v_balance.outstanding_kobo, 'replayed', false);
  end
  $fn$;
  revoke all on function partner.admin_adjust(uuid, bigint, text, text, text) from public;

  -- 6.4 #54 admin_payments_list: every payment, those whose payee is a QA member left out unless includeQa;
  -- memberId (the payee), from and to on the payment day, and q (the reference or the method, case-insensitive);
  -- newest first. AdminPaymentRow.
  create function partner.admin_payments_list(requested_filters jsonb, requested_page integer,
    requested_page_size integer)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.read');
    v_filters jsonb := coalesce($1, '{}'::jsonb);
    v_field text;
    v_include_qa boolean := false;
    v_member uuid;
    v_q text;
    v_from date;
    v_to date;
    v_total bigint;
    v_items jsonb;
  begin
    if jsonb_typeof(v_filters) <> 'object' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "filters"}';
    end if;
    select filter_key into v_field from jsonb_object_keys(v_filters) filter_key
     where filter_key not in ('includeQa', 'memberId', 'from', 'to', 'q') order by filter_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    if v_filters ? 'includeQa' then
      if jsonb_typeof(v_filters->'includeQa') <> 'boolean' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "includeQa"}';
      end if;
      v_include_qa := (v_filters->>'includeQa')::boolean;
    end if;
    if v_filters ? 'memberId' then
      if jsonb_typeof(v_filters->'memberId') <> 'string'
         or v_filters->>'memberId' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "memberId"}';
      end if;
      v_member := (v_filters->>'memberId')::uuid;
    end if;
    if v_filters ? 'q' then
      if jsonb_typeof(v_filters->'q') <> 'string' or length(v_filters->>'q') > 200 then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "q"}';
      end if;
      v_q := lower(btrim(v_filters->>'q'));
    end if;
    foreach v_field in array array['from', 'to'] loop
      if v_filters ? v_field then
        begin
          if jsonb_typeof(v_filters->v_field) <> 'string' or v_filters->>v_field !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
            raise exception using errcode = '22007';
          end if;
          if v_field = 'from' then v_from := (v_filters->>v_field)::date; else v_to := (v_filters->>v_field)::date; end if;
        exception when others then
          raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
            detail = jsonb_build_object('field', v_field)::text;
        end;
      end if;
    end loop;
    if $2 is null or $2 < 1 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "page"}';
    end if;
    if $3 is null or $3 not between 1 and 200 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "pageSize"}';
    end if;
    select count(*) into v_total
      from partner.payments payment_row
      join partner.members member_row on member_row.id = payment_row.member_id
     where (v_include_qa or not member_row.is_qa)
       and (v_member is null or payment_row.member_id = v_member)
       and (v_from is null or payment_row.payment_date >= v_from)
       and (v_to is null or payment_row.payment_date <= v_to)
       and (v_q is null or strpos(lower(coalesce(payment_row.reference, '')), v_q) > 0
            or strpos(lower(payment_row.payment_method), v_q) > 0);
    select coalesce(jsonb_agg(partner.payment_json(page_row.id, true) order by page_row.ordinal), '[]'::jsonb)
      into v_items
      from (select payment_row.id,
                   row_number() over (order by payment_row.payment_date desc, payment_row.created_at desc,
                                               payment_row.id desc) as ordinal
              from partner.payments payment_row
              join partner.members member_row on member_row.id = payment_row.member_id
             where (v_include_qa or not member_row.is_qa)
               and (v_member is null or payment_row.member_id = v_member)
               and (v_from is null or payment_row.payment_date >= v_from)
               and (v_to is null or payment_row.payment_date <= v_to)
               and (v_q is null or strpos(lower(coalesce(payment_row.reference, '')), v_q) > 0
                    or strpos(lower(payment_row.payment_method), v_q) > 0)
             order by payment_row.payment_date desc, payment_row.created_at desc, payment_row.id desc
             limit $3 offset ($2::bigint - 1) * $3) page_row;
    return jsonb_build_object('items', v_items, 'page', $2, 'pageSize', $3, 'total', v_total);
  end
  $fn$;
  revoke all on function partner.admin_payments_list(jsonb, integer, integer) from public;

  -- 6.4 #55 admin_payment_get: any payment (a QA one too) as AdminPaymentRow; unknown is 404.
  create function partner.admin_payment_get(requested_payment_id uuid)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.read');
  begin
    if $1 is null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "paymentId"}';
    end if;
    if not exists (select 1 from partner.payments payment_row where payment_row.id = $1) then
      raise exception using errcode = 'HP404', message = 'PAYMENT_NOT_FOUND';
    end if;
    return partner.payment_json($1, true);
  end
  $fn$;
  revoke all on function partner.admin_payment_get(uuid) from public;

  -- 6.4 #56 admin_record_payment: a payment made to a member outside HID, under the ledger lock, allocated in full to
  -- the member's commissions with something outstanding, oldest first (commissions.created_at, then id); with
  -- commission ids, only those, in that same order (the array's order does not count). Each in turn takes the least
  -- of its outstanding and what remains; one the money does not reach gets no row. The request's own checks first
  -- (400 with the field: the body an object with only memberId, amountKobo, paymentDate, paymentMethod, reference and
  -- notes, so commissionIds in the body is 400 commissionIds; the ids null for every commission, else not empty, no
  -- null and no repeat). Then, in this order: the member unknown 404 (any status, QA or not: money already paid
  -- outside HID); a day after Lagos today 422 DATE_IN_FUTURE; a given id that is not the member's, unknown or with
  -- nothing outstanding 422 COMMISSION_NOT_ELIGIBLE (the first, oldest first); an amount above what is outstanding on
  -- those commissions 422 PAYMENT_EXCEEDS_OUTSTANDING (equal is allowed); a reference another payment holds 409
  -- REFERENCE_IN_USE. It writes the payment and its allocations, the finance events payment.recorded and one
  -- allocation.recorded per allocation for the payee, the audit row (ids, the amount and the count; never the method,
  -- reference or notes) and the command, and returns the internal envelope of contract 6: the notify is the payment id
  -- and the payee's account email (null without an account: nothing is sent), on the first call and on a replay,
  -- never an amount (Q-D6). A replay of a payment that no longer exists (only after an undo) is 404.
  create function partner.admin_record_payment(requested_payment jsonb, requested_commission_ids uuid[],
    requested_key text, requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.ledger');
    v_body jsonb := $1;
    v_id uuid;
    v_field text;
    v_member uuid;
    v_amount bigint;
    v_day date;
    v_method text;
    v_reference text;
    v_notes text := '';
    v_ineligible uuid;
    v_outstanding numeric;
    v_remaining numeric;
    v_share bigint;
    v_eligible record;
    v_count integer := 0;
    v_replayed boolean;
  begin
    v_id := partner.command_replay($3, $4, 'admin.partner.payment.record');
    v_replayed := v_id is not null;
    if v_replayed then
      if not exists (select 1 from partner.payments payment_row where payment_row.id = v_id) then
        raise exception using errcode = 'HP404', message = 'PAYMENT_NOT_FOUND';
      end if;
    else
      if v_body is null or jsonb_typeof(v_body) <> 'object' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "payment"}';
      end if;
      select body_key into v_field from jsonb_object_keys(v_body) body_key
       where body_key not in ('memberId', 'amountKobo', 'paymentDate', 'paymentMethod', 'reference', 'notes')
       order by body_key limit 1;
      if v_field is not null then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
      foreach v_field in array array['memberId', 'amountKobo', 'paymentDate', 'paymentMethod'] loop
        if not v_body ? v_field then
          raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
            detail = jsonb_build_object('field', v_field)::text;
        end if;
      end loop;
      if jsonb_typeof(v_body->'memberId') <> 'string'
         or v_body->>'memberId' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "memberId"}';
      end if;
      v_member := (v_body->>'memberId')::uuid;
      if jsonb_typeof(v_body->'amountKobo') <> 'number' or (v_body->>'amountKobo')::numeric <= 0
         or (v_body->>'amountKobo')::numeric >= 9007199254740992
         or (v_body->>'amountKobo')::numeric <> trunc((v_body->>'amountKobo')::numeric) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "amountKobo"}';
      end if;
      v_amount := (v_body->>'amountKobo')::numeric::bigint;
      begin
        if jsonb_typeof(v_body->'paymentDate') <> 'string'
           or v_body->>'paymentDate' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
          raise exception using errcode = '22007';
        end if;
        v_day := (v_body->>'paymentDate')::date;
      exception when others then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "paymentDate"}';
      end;
      if jsonb_typeof(v_body->'paymentMethod') <> 'string' or btrim(v_body->>'paymentMethod') = ''
         or length(btrim(v_body->>'paymentMethod')) > 60 then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "paymentMethod"}';
      end if;
      v_method := btrim(v_body->>'paymentMethod');
      if v_body ? 'reference' and jsonb_typeof(v_body->'reference') <> 'null' then
        if jsonb_typeof(v_body->'reference') <> 'string' or length(btrim(v_body->>'reference')) > 200 then
          raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "reference"}';
        end if;
        v_reference := nullif(btrim(v_body->>'reference'), '');
      end if;
      if v_body ? 'notes' then
        if jsonb_typeof(v_body->'notes') <> 'string' or length(btrim(v_body->>'notes')) > 2000 then
          raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "notes"}';
        end if;
        v_notes := btrim(v_body->>'notes');
      end if;
      if $2 is not null and (cardinality($2) = 0 or array_position($2, null) is not null
                             or (select count(distinct listed.id) from unnest($2) listed(id)) <> cardinality($2)) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "commissionIds"}';
      end if;
      perform pg_advisory_xact_lock(hashtextextended('hid-partner-ledger', 0));
      if not exists (select 1 from partner.members member_row where member_row.id = v_member) then
        raise exception using errcode = 'HP404', message = 'MEMBER_NOT_FOUND';
      end if;
      if v_day > partner.lagos_day(clock_timestamp()) then
        raise exception using errcode = 'HP422', message = 'DATE_IN_FUTURE', detail = '{"field": "paymentDate"}';
      end if;
      if $2 is not null then
        select listed.id into v_ineligible
          from unnest($2) listed(id)
          left join partner.commissions commission_row on commission_row.id = listed.id
         where commission_row.id is null or commission_row.member_id <> v_member
            or (select balance.outstanding_kobo from partner.commission_balance(commission_row.id) balance) <= 0
         order by commission_row.created_at nulls last, listed.id
         limit 1;
        if found then
          raise exception using errcode = 'HP422', message = 'COMMISSION_NOT_ELIGIBLE',
            detail = jsonb_build_object('field', 'commissionIds', 'commissionId', v_ineligible)::text;
        end if;
      end if;
      select coalesce(sum(balance.outstanding_kobo), 0) into v_outstanding
        from partner.commissions commission_row
        cross join lateral partner.commission_balance(commission_row.id) balance
       where commission_row.member_id = v_member and balance.outstanding_kobo > 0
         and ($2 is null or commission_row.id = any ($2));
      if v_amount > v_outstanding then
        raise exception using errcode = 'HP422', message = 'PAYMENT_EXCEEDS_OUTSTANDING',
          detail = '{"field": "amountKobo"}';
      end if;
      begin
        insert into partner.payments as payment_row (member_id, amount_kobo, payment_date, payment_method, reference,
          notes, source, recorded_by_account_id)
        values (v_member, v_amount, v_day, v_method, v_reference, v_notes, 'manual', v_admin)
        returning payment_row.id into v_id;
      exception when unique_violation then
        raise exception using errcode = 'HP409', message = 'REFERENCE_IN_USE';
      end;
      v_remaining := v_amount;
      for v_eligible in
        select commission_row.id, balance.outstanding_kobo
          from partner.commissions commission_row
          cross join lateral partner.commission_balance(commission_row.id) balance
         where commission_row.member_id = v_member and balance.outstanding_kobo > 0
           and ($2 is null or commission_row.id = any ($2))
         order by commission_row.created_at, commission_row.id
      loop
        exit when v_remaining <= 0;
        v_share := least(v_eligible.outstanding_kobo::numeric, v_remaining)::bigint;
        insert into partner.payment_allocations (payment_id, commission_id, amount_kobo, source)
        values (v_id, v_eligible.id, v_share, 'manual');
        v_remaining := v_remaining - v_share;
        v_count := v_count + 1;
      end loop;
      perform partner.record_event('platform', v_admin, null, v_member, 'finance', 'payment.recorded', 'payment', v_id,
        jsonb_build_object('amountKobo', v_amount, 'allocations', v_count));
      perform partner.record_event('platform', v_admin, null, v_member, 'finance', 'allocation.recorded', 'allocation',
                allocation_row.id, jsonb_build_object('paymentId', v_id, 'commissionId', allocation_row.commission_id,
                                                      'amountKobo', allocation_row.amount_kobo))
         from partner.payment_allocations allocation_row
         join partner.commissions commission_row on commission_row.id = allocation_row.commission_id
        where allocation_row.payment_id = v_id
        order by commission_row.created_at, commission_row.id;
      perform partner.audit('admin.partner.payment.record', 'success', 'partner-payment', v_id,
        jsonb_build_object('partnerMemberId', v_member, 'paymentId', v_id, 'amountKobo', v_amount,
          'allocations', v_count));
      perform partner.command_record($3, $4, 'admin.partner.payment.record', v_id);
    end if;
    return (select jsonb_build_object(
                     'body', jsonb_build_object(
                       'id', payment_row.id,
                       'allocations', coalesce((
                         select jsonb_agg(jsonb_build_object('commissionId', allocation_row.commission_id,
                                                             'amountKobo', allocation_row.amount_kobo)
                                          order by commission_row.created_at, commission_row.id)
                           from partner.payment_allocations allocation_row
                           join partner.commissions commission_row on commission_row.id = allocation_row.commission_id
                          where allocation_row.payment_id = payment_row.id), '[]'::jsonb),
                       'replayed', v_replayed),
                     'notify', jsonb_build_object('paymentId', payment_row.id,
                                                  'recipient', lower(btrim(account_row.email))))
              from partner.payments payment_row
              join partner.members member_row on member_row.id = payment_row.member_id
              left join auth.accounts account_row on account_row.id = member_row.account_id
             where payment_row.id = v_id);
  end
  $fn$;
  revoke all on function partner.admin_record_payment(jsonb, uuid[], text, text) from public;

  -- 6.4 #57 admin_reverse_payment (Q-O5 A): a payment recorded in error reversed, under the ledger lock. The
  -- request's own checks first (a reason under 10 characters after btrim is 422 REASON_TOO_SHORT, a field error);
  -- then the payment unknown is 404 and one reversed already 409 PAYMENT_ALREADY_REVERSED. It writes the reversal (the
  -- reason btrimmed), the finance event payment.reversed for the payee (no reason), the audit row (ids and the amount,
  -- never the reason) and the command. From then on the payment and its allocations count as zero, so the
  -- commissions it paid are outstanding again. No email. A replay of a payment that no longer exists (only after an
  -- undo) is 404.
  create function partner.admin_reverse_payment(requested_payment_id uuid, requested_reason text, requested_key text,
    requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.ledger');
    v_id uuid;
    v_payment partner.payments%rowtype;
    v_reversal uuid;
    v_replayed boolean;
  begin
    v_id := partner.command_replay($3, $4, 'admin.partner.payment.reverse');
    v_replayed := v_id is not null;
    if v_replayed then
      if not exists (select 1 from partner.payments payment_row where payment_row.id = v_id) then
        raise exception using errcode = 'HP404', message = 'PAYMENT_NOT_FOUND';
      end if;
    else
      if $1 is null then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "paymentId"}';
      end if;
      if $2 is null or length(btrim($2)) > 1000 then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "reason"}';
      end if;
      if length(btrim($2)) < 10 then
        raise exception using errcode = 'HP422', message = 'REASON_TOO_SHORT',
          detail = '{"field": "reason", "minLength": 10}';
      end if;
      perform pg_advisory_xact_lock(hashtextextended('hid-partner-ledger', 0));
      select payment_row.* into v_payment from partner.payments payment_row where payment_row.id = $1;
      if not found then
        raise exception using errcode = 'HP404', message = 'PAYMENT_NOT_FOUND';
      end if;
      if exists (select 1 from partner.payment_reversals reversal_row where reversal_row.payment_id = $1) then
        raise exception using errcode = 'HP409', message = 'PAYMENT_ALREADY_REVERSED';
      end if;
      begin
        insert into partner.payment_reversals as reversal_row (payment_id, reason, reversed_by_account_id)
        values ($1, btrim($2), v_admin)
        returning reversal_row.id into v_reversal;
      exception when unique_violation then
        raise exception using errcode = 'HP409', message = 'PAYMENT_ALREADY_REVERSED';
      end;
      perform partner.record_event('platform', v_admin, null, v_payment.member_id, 'finance', 'payment.reversed',
        'payment', $1, jsonb_build_object('reversalId', v_reversal, 'amountKobo', v_payment.amount_kobo));
      perform partner.audit('admin.partner.payment.reverse', 'success', 'partner-payment', $1,
        jsonb_build_object('partnerMemberId', v_payment.member_id, 'paymentId', $1, 'reversalId', v_reversal,
          'amountKobo', v_payment.amount_kobo));
      perform partner.command_record($3, $4, 'admin.partner.payment.reverse', $1);
      v_id := $1;
    end if;
    return (select jsonb_build_object('paymentId', v_id,
                                      'reversedAt', to_char(reversal_row.created_at at time zone 'UTC',
                                                            'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
                                      'replayed', v_replayed)
              from partner.payment_reversals reversal_row where reversal_row.payment_id = v_id);
  end
  $fn$;
  revoke all on function partner.admin_reverse_payment(uuid, text, text, text) from public;

  -- 6.4 #65 admin_report: a report kind of contract 9.1 over every member (report_rows, admin_view: includeQa on
  -- every kind, memberId on the finance kinds too).
  create function partner.admin_report(requested_kind text, requested_filters jsonb)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.read');
  begin
    return partner.report_rows($1, $2, null, true);
  end
  $fn$;
  revoke all on function partner.admin_report(text, jsonb) from public;

  -- 6.4 #66 admin_import (contract 15.2, Q-O8 B): the one-time load of the Partner Hub's export, in one transaction,
  -- under the ledger lock and then the leads lock (the leads functions' order), only while every member is a QA one
  -- (409 IMPORT_NOT_ALLOWED otherwise). identity-api has checked the document's hash (documentSha256, lowercase hex,
  -- else 400), which is recorded, not computed again. Every fault of the document is 422 IMPORT_INVALID with the
  -- first failing path as its field (document.members.3.email: dotted, zero-based) and nothing written: the shape
  -- first (format, exportedAt, the twelve arrays and no other key, each element an object with exactly its keys and
  -- their types), then each row in the order of 15.2, inserted on its own, so a CHECK, unique, foreign key or guard
  -- failure names its row (and its field, read from the constraint's name, where it is one). Every free-text value is
  -- btrimmed before it is written and a blank transaction or payment reference is stored as null, as the record
  -- functions do (a code is taken as given). Categories and services are matched by lower(btrim(name)), and a match
  -- takes the document's status (services also their rate), its row locked FOR NO KEY UPDATE first; masters are
  -- inserted before field members; each member needs a history row from its joined day, and its latest one names its
  -- parent; an imported row names only the document's own members, leads, transactions, commissions and payments
  -- (never a QA member's rows), and an allocation only a commission of its payment's member. An event names its
  -- action's entity type, the document's own row of that type or none, and when it names one, the scope 12.3 gives,
  -- read from that row. Then validate_rates, every commission's earned at least 0 and at least its allocations, and
  -- no payment's allocations above its amount. It writes the finance event import.loaded with the hash and the
  -- counts, the audit row with the same and the command (whose resource is that event). The answer is the counts,
  -- every imported member's totals and the active imported agents whose master is inactive (15.1 step 6). A replay
  -- answers the counts as loaded (from the event) and the totals and agents as they are now.
  create function partner.admin_import(requested_document jsonb, requested_document_sha256 text, requested_key text,
    requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.ledger');
    v_manager uuid := partner.admin_caller('platform.partner.manage');
    v_document jsonb := $1;
    -- Each array's keys and their types: s a string, S a string or null, u a uuid, U a uuid or null, d a day, t an
    -- instant, n an integer, N an integer or null, a an array of strings.
    v_spec constant jsonb := '{
      "categories": {"name": "s", "status": "s"},
      "services": {"name": "s", "commissionType": "S", "defaultCommissionValue": "N", "status": "s"},
      "members": {"id": "u", "fullName": "s", "email": "s", "phone": "s", "memberType": "s", "parentMemberId": "U",
                  "state": "s", "city": "s", "address": "s", "notes": "s", "status": "s", "joinedOn": "d"},
      "parentHistory": {"memberId": "u", "parentMemberId": "U", "validFrom": "d"},
      "leads": {"id": "u", "name": "s", "categoryName": "s", "contactPerson": "s", "contactEmail": "S",
                "contactPhone": "s", "state": "s", "city": "s", "address": "s", "memberId": "u",
                "onboardingStatus": "s", "registeredOn": "d", "notes": "s", "serviceNames": "a", "createdAt": "t"},
      "rules": {"id": "u", "memberId": "u", "serviceName": "s", "ruleScope": "s", "commissionType": "s",
                "commissionValue": "n", "effectiveFrom": "d", "status": "s"},
      "transactions": {"id": "u", "leadId": "u", "serviceName": "s", "memberId": "u", "description": "s",
                       "amountKobo": "n", "transactionDate": "d", "reference": "S", "notes": "s", "createdAt": "t"},
      "commissions": {"id": "u", "transactionId": "u", "memberId": "u", "earningKind": "s", "commissionType": "s",
                      "commissionValue": "n", "commissionAmountKobo": "n", "createdAt": "t"},
      "adjustments": {"id": "u", "commissionId": "u", "amountKobo": "n", "reason": "s", "createdAt": "t"},
      "payments": {"id": "u", "memberId": "u", "amountKobo": "n", "paymentDate": "d", "paymentMethod": "s",
                   "reference": "S", "notes": "s", "createdAt": "t"},
      "allocations": {"paymentId": "u", "commissionId": "u", "amountKobo": "n"},
      "events": {"action": "s", "entityType": "s", "entityId": "U", "scopeMemberId": "U", "createdAt": "t"}}';
    v_arrays constant text[] := array['categories', 'services', 'members', 'parentHistory', 'leads', 'rules',
      'transactions', 'commissions', 'adjustments', 'payments', 'allocations', 'events'];
    v_uuid constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
    v_instant constant text := '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?(Z|[+-][0-9]{2}:[0-9]{2})$';
    v_event uuid;
    v_replayed boolean;
    v_counts jsonb;
    v_array text;
    v_index bigint;
    v_item jsonb;
    v_path text;
    v_field text;
    v_type text;
    v_value jsonb;
    v_ok boolean;
    v_member_ids uuid[];
    v_lead_ids uuid[];
    v_transaction_ids uuid[];
    v_commission_ids uuid[];
    v_payment_ids uuid[];
    v_rule_ids uuid[];
    v_adjustment_ids uuid[];
    v_entity uuid;
    v_category uuid;
    v_service uuid;
    v_name text;
    v_position bigint;
    v_state text;
    v_constraint text;
    v_message text;
    v_balance record;
    v_categories integer := 0;
    v_services integer := 0;
    v_members integer := 0;
    v_leads integer := 0;
    v_rules integer := 0;
    v_transactions integer := 0;
    v_commissions integer := 0;
    v_adjustments integer := 0;
    v_payments integer := 0;
    v_allocations integer := 0;
    v_events integer := 0;
  begin
    v_event := partner.command_replay($3, $4, 'admin.partner.import.load');
    v_replayed := v_event is not null;
    if not v_replayed then
      if $2 is null or $2 !~ '^[0-9a-f]{64}$' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "documentSha256"}';
      end if;
      perform pg_advisory_xact_lock(hashtextextended('hid-partner-ledger', 0));
      perform pg_advisory_xact_lock(hashtextextended('hid-partner-leads', 0));
      if exists (select 1 from partner.members member_row where not member_row.is_qa) then
        raise exception using errcode = 'HP409', message = 'IMPORT_NOT_ALLOWED';
      end if;

      -- The document's shape: its keys, format and export instant, then each array's elements.
      if v_document is null or jsonb_typeof(v_document) <> 'object' then
        raise exception using errcode = 'HP422', message = 'IMPORT_INVALID', detail = '{"field": "document"}';
      end if;
      select document_key into v_field
        from (select jsonb_object_keys(v_document) as document_key
              union select wanted.document_key from unnest(array['format', 'exportedAt'] || v_arrays) wanted(document_key))
             document_keys
       where not (v_document ? document_keys.document_key
                  and document_keys.document_key = any (array['format', 'exportedAt'] || v_arrays))
       order by document_keys.document_key collate "C" limit 1;
      if v_field is not null then
        raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
          detail = jsonb_build_object('field', 'document.' || v_field)::text;
      end if;
      if v_document->'format' is distinct from '"hid-partner-hub-import/1"'::jsonb then
        raise exception using errcode = 'HP422', message = 'IMPORT_INVALID', detail = '{"field": "document.format"}';
      end if;
      v_ok := jsonb_typeof(v_document->'exportedAt') = 'string' and v_document->>'exportedAt' ~ v_instant;
      if v_ok then
        begin
          perform (v_document->>'exportedAt')::timestamptz;
        exception when others then
          v_ok := false;
        end;
      end if;
      if not v_ok then
        raise exception using errcode = 'HP422', message = 'IMPORT_INVALID', detail = '{"field": "document.exportedAt"}';
      end if;
      foreach v_array in array v_arrays loop
        if jsonb_typeof(v_document->v_array) <> 'array' then
          raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
            detail = jsonb_build_object('field', 'document.' || v_array)::text;
        end if;
        for v_index, v_item in
          select element.position - 1, element.value
            from jsonb_array_elements(v_document->v_array) with ordinality element(value, position)
           order by element.position
        loop
          v_path := 'document.' || v_array || '.' || v_index;
          if jsonb_typeof(v_item) <> 'object' then
            raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
              detail = jsonb_build_object('field', v_path)::text;
          end if;
          select item_key into v_field
            from (select jsonb_object_keys(v_item) as item_key union select jsonb_object_keys(v_spec->v_array)) item_keys
           where not (v_item ? item_keys.item_key and v_spec->v_array ? item_keys.item_key)
           order by item_keys.item_key collate "C" limit 1;
          if v_field is not null then
            raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
              detail = jsonb_build_object('field', v_path || '.' || v_field)::text;
          end if;
          for v_field, v_type in
            select spec.key, spec.value from jsonb_each_text(v_spec->v_array) spec order by spec.key collate "C"
          loop
            v_value := v_item->v_field;
            v_ok := case
                      when v_type in ('S', 'U', 'N') and jsonb_typeof(v_value) = 'null' then true
                      when v_type in ('s', 'S') then jsonb_typeof(v_value) = 'string'
                      when v_type in ('u', 'U') then jsonb_typeof(v_value) = 'string' and v_value #>> '{}' ~* v_uuid
                      when v_type in ('n', 'N') then
                        case when jsonb_typeof(v_value) <> 'number' then false
                             else (v_value #>> '{}')::numeric = trunc((v_value #>> '{}')::numeric)
                                  and abs((v_value #>> '{}')::numeric) < 9007199254740992 end
                      when v_type = 'a' then
                        case when jsonb_typeof(v_value) <> 'array' then false
                             else not exists (select 1 from jsonb_array_elements(v_value) element
                                               where jsonb_typeof(element) <> 'string') end
                      when v_type = 'd' then jsonb_typeof(v_value) = 'string'
                                             and v_value #>> '{}' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
                      when v_type = 't' then jsonb_typeof(v_value) = 'string' and v_value #>> '{}' ~ v_instant
                      else false end;
            if v_ok and v_type in ('d', 't') then
              begin
                if v_type = 'd' then
                  perform (v_value #>> '{}')::date;
                else
                  perform (v_value #>> '{}')::timestamptz;
                end if;
              exception when others then
                v_ok := false;
              end;
            end if;
            if not v_ok then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.' || v_field)::text;
            end if;
          end loop;
        end loop;
      end loop;
      v_member_ids := array(select (element->>'id')::uuid from jsonb_array_elements(v_document->'members') element);
      v_lead_ids := array(select (element->>'id')::uuid from jsonb_array_elements(v_document->'leads') element);
      v_transaction_ids := array(select (element->>'id')::uuid
                                   from jsonb_array_elements(v_document->'transactions') element);
      v_commission_ids := array(select (element->>'id')::uuid
                                  from jsonb_array_elements(v_document->'commissions') element);
      v_payment_ids := array(select (element->>'id')::uuid from jsonb_array_elements(v_document->'payments') element);
      v_rule_ids := array(select (element->>'id')::uuid from jsonb_array_elements(v_document->'rules') element);
      v_adjustment_ids := array(select (element->>'id')::uuid
                                  from jsonb_array_elements(v_document->'adjustments') element);

      -- The rows, in the order of contract 15.2, each on its own: a CHECK, unique, foreign key or guard failure is
      -- answered at its row (and at its field where the constraint's name gives one in the document). Between the
      -- history rows and the leads, each member's own history (memberHistory, at the member's path).
      for v_array, v_index, v_item in
        select work.array_name, work.position, work.item
          from (select 1 as phase, 'categories'::text as array_name, element.position - 1 as position,
                       element.value as item
                  from jsonb_array_elements(v_document->'categories') with ordinality element(value, position)
                union all
                select 2, 'services', element.position - 1, element.value
                  from jsonb_array_elements(v_document->'services') with ordinality element(value, position)
                union all
                select 3, 'members', element.position - 1, element.value
                  from jsonb_array_elements(v_document->'members') with ordinality element(value, position)
                 where element.value->>'memberType' = 'master'
                union all
                select 4, 'members', element.position - 1, element.value
                  from jsonb_array_elements(v_document->'members') with ordinality element(value, position)
                 where element.value->>'memberType' <> 'master'
                union all
                select 5, 'parentHistory', element.position - 1, element.value
                  from jsonb_array_elements(v_document->'parentHistory') with ordinality element(value, position)
                union all
                select 6, 'memberHistory', element.position - 1, element.value
                  from jsonb_array_elements(v_document->'members') with ordinality element(value, position)
                union all
                select 7, 'leads', element.position - 1, element.value
                  from jsonb_array_elements(v_document->'leads') with ordinality element(value, position)
                union all
                select 8, 'rules', element.position - 1, element.value
                  from jsonb_array_elements(v_document->'rules') with ordinality element(value, position)
                union all
                select 9, 'transactions', element.position - 1, element.value
                  from jsonb_array_elements(v_document->'transactions') with ordinality element(value, position)
                union all
                select 10, 'commissions', element.position - 1, element.value
                  from jsonb_array_elements(v_document->'commissions') with ordinality element(value, position)
                union all
                select 11, 'adjustments', element.position - 1, element.value
                  from jsonb_array_elements(v_document->'adjustments') with ordinality element(value, position)
                union all
                select 12, 'payments', element.position - 1, element.value
                  from jsonb_array_elements(v_document->'payments') with ordinality element(value, position)
                union all
                select 13, 'allocations', element.position - 1, element.value
                  from jsonb_array_elements(v_document->'allocations') with ordinality element(value, position)
                union all
                select 14, 'events', element.position - 1, element.value
                  from jsonb_array_elements(v_document->'events') with ordinality element(value, position)) work
         order by work.phase, work.position
      loop
        v_path := 'document.' || case when v_array = 'memberHistory' then 'members' else v_array end || '.' || v_index;
        begin
          case v_array
          when 'categories' then
            select category_row.id into v_category from partner.categories category_row
             where lower(category_row.name) = lower(btrim(v_item->>'name')) for no key update of category_row;
            if found then
              update partner.categories category_row
                 set status = v_item->>'status', row_version = category_row.row_version + 1, updated_at = clock_timestamp()
               where category_row.id = v_category;
            else
              insert into partner.categories (name, status) values (btrim(v_item->>'name'), v_item->>'status');
            end if;
            v_categories := v_categories + 1;
          when 'services' then
            select service_row.id into v_service from partner.services service_row
             where lower(service_row.name) = lower(btrim(v_item->>'name')) for no key update of service_row;
            if found then
              update partner.services service_row
                 set status = v_item->>'status', commission_type = v_item->>'commissionType',
                     default_commission_value = (v_item->>'defaultCommissionValue')::numeric::bigint,
                     row_version = service_row.row_version + 1, updated_at = clock_timestamp()
               where service_row.id = v_service;
            else
              insert into partner.services (name, description, product_code, commission_type, default_commission_value,
                status)
              values (btrim(v_item->>'name'), '', null, v_item->>'commissionType',
                (v_item->>'defaultCommissionValue')::numeric::bigint, v_item->>'status');
            end if;
            v_services := v_services + 1;
          when 'members' then
            insert into partner.members (id, account_id, full_name, email, phone, member_type, parent_member_id, state,
              city, address, notes, status, joined_on, is_qa, source, created_by_account_id)
            values ((v_item->>'id')::uuid, null, btrim(v_item->>'fullName'), lower(btrim(v_item->>'email')),
              btrim(v_item->>'phone'), v_item->>'memberType', (v_item->>'parentMemberId')::uuid,
              btrim(v_item->>'state'), btrim(v_item->>'city'), btrim(v_item->>'address'), btrim(v_item->>'notes'),
              v_item->>'status', (v_item->>'joinedOn')::date, false, 'import', null);
            v_members := v_members + 1;
          when 'parentHistory' then
            if (v_item->>'memberId')::uuid <> all (v_member_ids) then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.memberId')::text;
            end if;
            if (v_item->>'parentMemberId')::uuid <> all (v_member_ids) then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.parentMemberId')::text;
            end if;
            insert into partner.member_parent_history (member_id, parent_member_id, valid_from, recorded_by_account_id)
            values ((v_item->>'memberId')::uuid, (v_item->>'parentMemberId')::uuid, (v_item->>'validFrom')::date, null);
          when 'memberHistory' then
            -- A row from the member's joined day, and its latest row (the greatest day, the later row on a tie) names
            -- its parent.
            if not exists (select 1 from jsonb_array_elements(v_document->'parentHistory') history
                            where history->>'memberId' = v_item->>'id'
                              and (history->>'validFrom')::date = (v_item->>'joinedOn')::date) then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.joinedOn')::text;
            end if;
            if (select history.value->>'parentMemberId'
                  from jsonb_array_elements(v_document->'parentHistory') with ordinality history(value, position)
                 where history.value->>'memberId' = v_item->>'id'
                 order by (history.value->>'validFrom')::date desc, history.position desc
                 limit 1)::uuid is distinct from (v_item->>'parentMemberId')::uuid then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.parentMemberId')::text;
            end if;
          when 'leads' then
            if (v_item->>'memberId')::uuid <> all (v_member_ids) then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.memberId')::text;
            end if;
            select category_row.id into v_category from partner.categories category_row
             where lower(category_row.name) = lower(btrim(v_item->>'categoryName'));
            if not found then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.categoryName')::text;
            end if;
            insert into partner.leads (id, name, category_id, contact_person, contact_email, contact_phone, state, city,
              address, member_id, onboarding_status, notes, registered_on, created_by_account_id, created_at,
              updated_at)
            values ((v_item->>'id')::uuid, btrim(v_item->>'name'), v_category, btrim(v_item->>'contactPerson'),
              nullif(lower(btrim(v_item->>'contactEmail')), ''), btrim(v_item->>'contactPhone'),
              btrim(v_item->>'state'), btrim(v_item->>'city'), btrim(v_item->>'address'), (v_item->>'memberId')::uuid,
              v_item->>'onboardingStatus', btrim(v_item->>'notes'), (v_item->>'registeredOn')::date, null,
              (v_item->>'createdAt')::timestamptz, (v_item->>'createdAt')::timestamptz);
            for v_name, v_position in
              select service_name.value, service_name.position - 1
                from jsonb_array_elements_text(v_item->'serviceNames') with ordinality service_name(value, position)
               order by service_name.position
            loop
              select service_row.id into v_service from partner.services service_row
               where lower(service_row.name) = lower(btrim(v_name));
              if not found then
                raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                  detail = jsonb_build_object('field', v_path || '.serviceNames.' || v_position)::text;
              end if;
              begin
                insert into partner.lead_services (lead_id, service_id) values ((v_item->>'id')::uuid, v_service);
              exception when unique_violation then
                raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                  detail = jsonb_build_object('field', v_path || '.serviceNames.' || v_position)::text;
              end;
            end loop;
            insert into partner.lead_status_history (lead_id, from_status, to_status, changed_by_account_id, changed_at)
            values ((v_item->>'id')::uuid, null, v_item->>'onboardingStatus', null, (v_item->>'createdAt')::timestamptz);
            v_leads := v_leads + 1;
          when 'rules' then
            if (v_item->>'memberId')::uuid <> all (v_member_ids) then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.memberId')::text;
            end if;
            select service_row.id into v_service from partner.services service_row
             where lower(service_row.name) = lower(btrim(v_item->>'serviceName'));
            if not found then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.serviceName')::text;
            end if;
            insert into partner.commission_rules (id, member_id, service_id, commission_type, commission_value, rule_scope,
              effective_from, status, created_by_account_id)
            values ((v_item->>'id')::uuid, (v_item->>'memberId')::uuid, v_service, v_item->>'commissionType',
              (v_item->>'commissionValue')::numeric::bigint, v_item->>'ruleScope', (v_item->>'effectiveFrom')::date,
              v_item->>'status', null);
            insert into partner.commission_rule_revisions (rule_id, revision, before, after, changed_by_account_id)
            values ((v_item->>'id')::uuid, 1, null,
              partner.rule_json((v_item->>'id')::uuid)
                - array['id', 'memberId', 'memberName', 'serviceId', 'serviceName', 'rowVersion'], null);
            v_rules := v_rules + 1;
          when 'transactions' then
            if (v_item->>'leadId')::uuid <> all (v_lead_ids) then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.leadId')::text;
            end if;
            if (v_item->>'memberId')::uuid <> all (v_member_ids) then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.memberId')::text;
            end if;
            select service_row.id into v_service from partner.services service_row
             where lower(service_row.name) = lower(btrim(v_item->>'serviceName'));
            if not found then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.serviceName')::text;
            end if;
            insert into partner.transactions (id, lead_id, service_id, member_id, description, amount_kobo,
              transaction_date, reference, notes, source, preview_sha256, recorded_by_account_id, created_at)
            values ((v_item->>'id')::uuid, (v_item->>'leadId')::uuid, v_service, (v_item->>'memberId')::uuid,
              btrim(v_item->>'description'), (v_item->>'amountKobo')::numeric::bigint,
              (v_item->>'transactionDate')::date, nullif(btrim(v_item->>'reference'), ''), btrim(v_item->>'notes'),
              'import', null, null, (v_item->>'createdAt')::timestamptz);
            v_transactions := v_transactions + 1;
          when 'commissions' then
            if (v_item->>'transactionId')::uuid <> all (v_transaction_ids) then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.transactionId')::text;
            end if;
            if (v_item->>'memberId')::uuid <> all (v_member_ids) then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.memberId')::text;
            end if;
            insert into partner.commissions (id, transaction_id, member_id, earning_kind, commission_type,
              commission_value, commission_amount_kobo, source, created_at)
            values ((v_item->>'id')::uuid, (v_item->>'transactionId')::uuid, (v_item->>'memberId')::uuid,
              v_item->>'earningKind', v_item->>'commissionType', (v_item->>'commissionValue')::numeric::bigint,
              (v_item->>'commissionAmountKobo')::numeric::bigint, 'import', (v_item->>'createdAt')::timestamptz);
            v_commissions := v_commissions + 1;
          when 'adjustments' then
            if (v_item->>'commissionId')::uuid <> all (v_commission_ids) then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.commissionId')::text;
            end if;
            insert into partner.commission_adjustments (id, commission_id, amount_kobo, reason, source,
              recorded_by_account_id, created_at)
            values ((v_item->>'id')::uuid, (v_item->>'commissionId')::uuid, (v_item->>'amountKobo')::numeric::bigint,
              btrim(v_item->>'reason'), 'import', null, (v_item->>'createdAt')::timestamptz);
            v_adjustments := v_adjustments + 1;
          when 'payments' then
            if (v_item->>'memberId')::uuid <> all (v_member_ids) then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.memberId')::text;
            end if;
            insert into partner.payments (id, member_id, amount_kobo, payment_date, payment_method, reference, notes,
              source, recorded_by_account_id, created_at)
            values ((v_item->>'id')::uuid, (v_item->>'memberId')::uuid, (v_item->>'amountKobo')::numeric::bigint,
              (v_item->>'paymentDate')::date, btrim(v_item->>'paymentMethod'), nullif(btrim(v_item->>'reference'), ''),
              btrim(v_item->>'notes'), 'import', null, (v_item->>'createdAt')::timestamptz);
            v_payments := v_payments + 1;
          when 'allocations' then
            if (v_item->>'paymentId')::uuid <> all (v_payment_ids) then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.paymentId')::text;
            end if;
            -- An allocation settles a commission of its payment's own member (so member_totals reads the same
            -- through payments or through commissions).
            if (v_item->>'commissionId')::uuid <> all (v_commission_ids)
               or (select commission_row.member_id from partner.commissions commission_row
                    where commission_row.id = (v_item->>'commissionId')::uuid)
                  is distinct from (select payment_row.member_id from partner.payments payment_row
                                     where payment_row.id = (v_item->>'paymentId')::uuid) then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.commissionId')::text;
            end if;
            insert into partner.payment_allocations (payment_id, commission_id, amount_kobo, source, created_at)
            select (v_item->>'paymentId')::uuid, (v_item->>'commissionId')::uuid,
                   (v_item->>'amountKobo')::numeric::bigint, 'import', payment_row.created_at
              from partner.payments payment_row where payment_row.id = (v_item->>'paymentId')::uuid;
            v_allocations := v_allocations + 1;
          when 'events' then
            if (v_item->>'scopeMemberId')::uuid <> all (v_member_ids) then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.scopeMemberId')::text;
            end if;
            insert into partner.events (actor_kind, actor_account_id, actor_member_id, scope_member_id, scope_kind,
              action, entity_type, entity_id, details, correlation_id, created_at)
            values ('system', null, null, (v_item->>'scopeMemberId')::uuid,
              case when v_item->>'action' in ('rule.saved', 'commission.created', 'adjustment.recorded',
                                              'payment.recorded', 'allocation.recorded', 'payment.reversed',
                                              'import.loaded')
                   then 'finance' else 'team' end,
              v_item->>'action', v_item->>'entityType', (v_item->>'entityId')::uuid, '{"imported": true}'::jsonb, null,
              (v_item->>'createdAt')::timestamptz);
            -- Its entity (the row's CHECKs have passed, so the action is a known one): the type the functions write for
            -- the action; the document's own row of that type or none (only these seven types have ids in the
            -- document); and when it names one, the scope 12.3 gives, read from that row (a transaction's member is
            -- the lead's member when the sale was recorded; rule.saved has none, which the row's CHECK holds).
            v_type := case when v_item->>'action' = 'agreement.accepted' then 'agreement-acceptance'
                           else split_part(v_item->>'action', '.', 1) end;
            if v_item->>'entityType' <> v_type then
              raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                detail = jsonb_build_object('field', v_path || '.entityType')::text;
            end if;
            if v_item->>'entityId' is not null then
              v_entity := (v_item->>'entityId')::uuid;
              if v_entity <> all (case v_type when 'member' then v_member_ids when 'lead' then v_lead_ids
                                              when 'rule' then v_rule_ids when 'transaction' then v_transaction_ids
                                              when 'commission' then v_commission_ids
                                              when 'adjustment' then v_adjustment_ids when 'payment' then v_payment_ids
                                              else array[]::uuid[] end) then
                raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                  detail = jsonb_build_object('field', v_path || '.entityId')::text;
              end if;
              if v_type <> 'rule'
                 and (v_item->>'scopeMemberId')::uuid is distinct from
                     (case v_type
                        when 'member' then v_entity
                        when 'lead' then (select lead_row.member_id from partner.leads lead_row
                                           where lead_row.id = v_entity)
                        when 'transaction' then (select transaction_row.member_id
                                                   from partner.transactions transaction_row
                                                  where transaction_row.id = v_entity)
                        when 'commission' then (select commission_row.member_id from partner.commissions commission_row
                                                 where commission_row.id = v_entity)
                        when 'adjustment' then (select commission_row.member_id
                                                  from partner.commission_adjustments adjustment_row
                                                  join partner.commissions commission_row
                                                    on commission_row.id = adjustment_row.commission_id
                                                 where adjustment_row.id = v_entity)
                        when 'payment' then (select payment_row.member_id from partner.payments payment_row
                                              where payment_row.id = v_entity) end) then
                raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
                  detail = jsonb_build_object('field', v_path || '.scopeMemberId')::text;
              end if;
            end if;
            v_events := v_events + 1;
          end case;
        exception when check_violation or unique_violation or foreign_key_violation or not_null_violation
                       or sqlstate 'HP422' then
          get stacked diagnostics v_state = returned_sqlstate, v_constraint = constraint_name, v_message = message_text;
          -- IMPORT_INVALID raised above, and a refusal that is not a row's fault, go on as they are.
          if v_state = 'HP422' and v_message not in ('PARENT_NOT_ACTIVE_MASTER', 'OVERRIDE_REQUIRES_MASTER') then
            raise;
          end if;
          if v_message = 'PARENT_NOT_ACTIVE_MASTER' then
            v_field := 'parentMemberId';
          elsif v_message = 'OVERRIDE_REQUIRES_MASTER' then
            v_field := 'ruleScope';
          elsif v_constraint like '%\_pkey' then
            v_field := 'id';
          else
            v_field := regexp_replace(regexp_replace(coalesce(v_constraint, ''),
                         '^' || case v_array when 'parentHistory' then 'member_parent_history'
                                             when 'rules' then 'commission_rules'
                                             when 'adjustments' then 'commission_adjustments'
                                             when 'allocations' then 'payment_allocations'
                                             else v_array end || '_', ''), '_(ck|key|fkey|uq)$', '');
            v_field := lower(left(v_field, 1)) || substr(replace(initcap(replace(v_field, '_', ' ')), ' ', ''), 2);
          end if;
          raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
            detail = jsonb_build_object('field', v_path || case when v_spec->v_array ? v_field then '.' || v_field
                                                                else '' end)::text;
        end;
      end loop;

      -- The checks over the result: the rates (validate_rates refuses as it does for any save), every commission's
      -- earned at least 0 and at least its allocations, and no payment's allocations above its amount.
      perform partner.validate_rates();
      for v_index, v_item in
        select element.position - 1, element.value
          from jsonb_array_elements(v_document->'commissions') with ordinality element(value, position)
         order by element.position
      loop
        select balance.earned_kobo, balance.allocated_kobo into v_balance
          from partner.commission_balance((v_item->>'id')::uuid) balance;
        if v_balance.earned_kobo < 0 or v_balance.earned_kobo < v_balance.allocated_kobo then
          raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
            detail = jsonb_build_object('field', 'document.commissions.' || v_index)::text;
        end if;
      end loop;
      for v_index, v_item in
        select element.position - 1, element.value
          from jsonb_array_elements(v_document->'payments') with ordinality element(value, position)
         order by element.position
      loop
        if (select coalesce(sum(allocation_row.amount_kobo), 0) from partner.payment_allocations allocation_row
             where allocation_row.payment_id = (v_item->>'id')::uuid) > (v_item->>'amountKobo')::numeric then
          raise exception using errcode = 'HP422', message = 'IMPORT_INVALID',
            detail = jsonb_build_object('field', 'document.payments.' || v_index)::text;
        end if;
      end loop;

      v_counts := jsonb_build_object('documentSha256', $2, 'categories', v_categories, 'services', v_services,
        'members', v_members, 'leads', v_leads, 'rules', v_rules, 'transactions', v_transactions,
        'commissions', v_commissions, 'adjustments', v_adjustments, 'payments', v_payments,
        'allocations', v_allocations, 'events', v_events);
      v_event := partner.record_event('platform', v_admin, null, null, 'finance', 'import.loaded', 'import', null,
        v_counts);
      perform partner.audit('admin.partner.import.load', 'success', 'partner-import', v_event, v_counts);
      perform partner.command_record($3, $4, 'admin.partner.import.load', v_event);
    end if;
    return jsonb_build_object(
      'imported', (select event_row.details - 'documentSha256' from partner.events event_row where event_row.id = v_event),
      'totals', coalesce((select jsonb_agg(jsonb_build_object('memberId', member_row.id,
                                                              'earnedKobo', totals.earned_kobo,
                                                              'paidKobo', totals.paid_kobo,
                                                              'outstandingKobo', totals.outstanding_kobo,
                                                              'facilities', totals.facilities,
                                                              'onboarded', totals.onboarded)
                                           order by member_row.id)
                            from partner.members member_row
                            cross join lateral partner.member_totals(member_row.id) totals
                           where member_row.source = 'import'), '[]'::jsonb),
      'agentsUnderInactiveMaster', coalesce((select jsonb_agg(member_row.id order by member_row.id)
                                               from partner.members member_row
                                               join partner.members parent_row
                                                 on parent_row.id = member_row.parent_member_id
                                              where member_row.source = 'import' and member_row.member_type = 'field'
                                                and member_row.status = 'active' and parent_row.status = 'inactive'),
                                            '[]'::jsonb),
      'replayed', v_replayed);
  end
  $fn$;
  revoke all on function partner.admin_import(jsonb, text, text, text) from public;

  -- The grants: EXECUTE on the 13 entry points to each of the two runtimes that exists (runtime-grants.sql gives
  -- both at its end, after the migrations, on a new database). The two replaced functions keep their grants (none).
  foreach runtime_role in array usage_roles loop
    if exists (select 1 from pg_roles role_row where role_row.rolname = runtime_role) then
      foreach signature in array entry_points loop
        execute format('grant execute on function %s to %I', signature, runtime_role);
      end loop;
      granted_to := granted_to || runtime_role;
    end if;
  end loop;

  -- Q. The sealed QA step (contract 14), last, only where 0123 installed the sealed QA tenant: QA Hospital is a QA
  -- facility of its organization (0151's install check, word for word). The applier owns identity.sealed_qa_members
  -- (step e), so the rows are written as that owner, with no SET ROLE.
  qa_installed := exists (select 1 from identity.facilities facility_row
                           where facility_row.id = qa_hospital and facility_row.organization_id = qa_hospital_organization)
                  and identity.sealed_qa_facility(qa_hospital);
  if qa_installed and not qa_kept then
    -- An address held elsewhere (0123's rule, as 0151 writes it), or by a partner member that is not this step's.
    if exists (select 1 from auth.accounts account_row
                 join jsonb_to_recordset(qa_logins) login(account uuid, email text)
                   on lower(account_row.email) = login.email
                where account_row.status <> 'deleted' and account_row.id <> login.account)
       or exists (select 1 from identity.staff staff_row
                    join jsonb_to_recordset(qa_logins) login(email text) on lower(staff_row.email) = login.email)
       or exists (select 1 from identity.organization_applications application_row
                    join jsonb_to_recordset(qa_logins) login(email text)
                      on lower(application_row.administrator_email) = login.email
                   where application_row.status in ('pending_verification', 'ready_for_review'))
       or exists (select 1 from identity.staff_invitations invitation_row
                    join jsonb_to_recordset(qa_logins) login(email text) on lower(invitation_row.invitee_email) = login.email
                   where invitation_row.status = 'pending' and invitation_row.expires_at > clock_timestamp())
       or exists (select 1 from partner.members member_row
                    join jsonb_to_recordset(qa_logins) login(member uuid, email text)
                      on lower(member_row.email) = login.email
                   where member_row.id <> login.member) then
      raise exception using errcode = '55000', message = 'earn1e: SEALED_QA_ADDRESS_TAKEN';
    end if;

    -- The accounts' sealed members first, so that 0123's seal sees them; then the rows (0151's order).
    insert into identity.sealed_qa_members (member_kind, member_id)
    select 'account', login.account from jsonb_to_recordset(qa_logins) login(account uuid);
    get diagnostics qa_step = row_count; qa_written := qa_written + qa_step;

    insert into auth.accounts (id, subject, email, display_name, status, email_verified_at, source_system)
    select login.account, login.subject, login.email, login.name, 'pending_reset', clock_timestamp(), 'hid-sealed-qa'
      from jsonb_to_recordset(qa_logins) login(account uuid, subject text, email text, name text);
    get diagnostics qa_step = row_count; qa_written := qa_written + qa_step;

    -- The master first, then the field member (its parent must be there).
    foreach qa_kind in array array['master', 'field'] loop
      insert into partner.members (id, account_id, full_name, email, member_type, parent_member_id, status, is_qa,
        source, created_by_account_id)
      select login.member, login.account, login.name, login.email, login."memberType", login.parent, 'active', true,
             'qa_seed', null
        from jsonb_to_recordset(qa_logins) login(member uuid, account uuid, name text, email text, "memberType" text,
               parent uuid)
       where login."memberType" = qa_kind;
      get diagnostics qa_step = row_count; qa_written := qa_written + qa_step;
    end loop;

    insert into partner.member_parent_history (member_id, parent_member_id, valid_from, recorded_by_account_id)
    select member_row.id, member_row.parent_member_id, member_row.joined_on, null
      from jsonb_to_recordset(qa_logins) login(member uuid)
      join partner.members member_row on member_row.id = login.member;
    get diagnostics qa_step = row_count; qa_written := qa_written + qa_step;

    -- One audit row per login, as the system actor: ids and the decision only.
    insert into audit.events (correlation_id, actor_type, action, outcome, resource_type, resource_id, purpose_of_use,
      reason, provenance, source_system, details)
    select qa_correlation, 'system', 'identity.sealed-qa.partner-login-add', 'success', 'partner-member',
           login.member::text, 'healthcare-operations', qa_reason, 'migration', 'hid-sealed-qa',
           jsonb_build_object('memberId', login.member, 'accountId', login.account, 'memberType', login."memberType",
             'decision', 'Q-O10')
      from jsonb_to_recordset(qa_logins) login(member uuid, account uuid, "memberType" text);
    get diagnostics qa_step = row_count; qa_written := qa_written + qa_step;
  end if;

  -- 3. Post-checks (still under the fixed search_path, so every definition reads as measured).
  -- Schema partner holds the 23 tables, their indexes and row types (and those types' arrays), and nothing else but
  -- the functions checked below.
  if (select count(*) from pg_class class_row
       where class_row.relnamespace = 'partner'::regnamespace and class_row.relkind = 'r'
         and class_row.oid::regclass::text = any (e234_tables || e5_tables)) <> 23
     or exists (select 1 from pg_class class_row
                 where class_row.relnamespace = 'partner'::regnamespace
                   and not (class_row.relkind = 'r' and class_row.oid::regclass::text = any (e234_tables || e5_tables))
                   and not (class_row.relkind = 'i'
                            and exists (select 1 from pg_index index_row
                                         where index_row.indexrelid = class_row.oid
                                           and index_row.indrelid::regclass::text = any (e234_tables || e5_tables))))
     or exists (select 1 from pg_type type_row
                 where type_row.typnamespace = 'partner'::regnamespace
                   and not (type_row.typrelid <> 0
                            and type_row.typrelid::regclass::text = any (e234_tables || e5_tables))
                   and not exists (select 1 from pg_type element_row
                                    where element_row.oid = type_row.typelem and element_row.typrelid <> 0
                                      and element_row.typrelid::regclass::text = any (e234_tables || e5_tables))) then
    raise exception using errcode = '55000', message = 'earn1e: post-check failed: schema partner holds other objects';
  end if;
  -- Each of the 23 tables: the applier's, row level security enabled and forced, every ACL entry the owner's, no
  -- column grant, exactly one policy, partner_owner_rows, permissive, for all, to PUBLIC, USING equal to WITH CHECK,
  -- its expression's md5.
  select string_agg(expected.name, ', ' order by expected.name) into mismatch
    from (values
      ('partner.agreement_acceptances', '0f8b0558effe7baaef7e381de949901b'),
      ('partner.agreement_versions', '6501d370a597aba5f62b09647b8e4e20'),
      ('partner.categories', '34b331850ffdc5064f3a5ec56a1b90b4'),
      ('partner.commands', 'faa584e72f39a851b17b34a98fc076cb'),
      ('partner.commission_adjustments', '8adc3ca02fefbd23b9da278d75184e16'),
      ('partner.commission_rule_revisions', '5d17351f04d82f8fd6527c7bc3372080'),
      ('partner.commission_rules', '8cf58e6ad0a52e38eaa946109a1a3e1d'),
      ('partner.commissions', 'b278f6822bce4d90350cd012ed5244cc'),
      ('partner.duplicate_reviews', '2a85f6df0783b262e0f4798a1f01d974'),
      ('partner.events', 'bf518bae2bf3ba29a5f8917859f48341'),
      ('partner.invitations', '5ac2b279c7ebe60b1637cd5a99f0c245'),
      ('partner.lead_services', 'e65d843788d16602b591393d232b10bb'),
      ('partner.lead_status_history', 'b9396535e2e8f29286c83002930dd727'),
      ('partner.leads', '8d5295012116b0936850d61d1bb869f4'),
      ('partner.member_parent_history', '295a84e04fc7e51e1cb2aec615452630'),
      ('partner.members', 'c3d7b318d19bcded51ce068cf143bdd6'),
      ('partner.payment_allocations', '07510c40e67e2a69f0a943ad31ef0081'),
      ('partner.payment_reversals', 'bb23e07c621b7afb46d3a480e1c6aec2'),
      ('partner.payments', 'b96ee9c75216d161c59b8a8d3dbb64d3'),
      ('partner.role_grants', 'b5a2117d39917a0baa5ce69490db9ec2'),
      ('partner.services', 'b48d684ceaf6b9b75679b1a069793076'),
      ('partner.settings', '832cdc1f5fe5c5f271473093c16e0292'),
      ('partner.transactions', '7173fe7a708932f007fee87347c742d4')
    ) expected(name, policy_md5)
   where not exists (select 1 from pg_class class_row
                      where class_row.oid = to_regclass(expected.name) and class_row.relkind = 'r'
                        and class_row.relowner = applier and class_row.relrowsecurity
                        and class_row.relforcerowsecurity)
      or exists (select 1 from pg_class class_row,
                        lateral aclexplode(coalesce(class_row.relacl, acldefault('r', class_row.relowner))) acl
                  where class_row.oid = to_regclass(expected.name) and acl.grantee <> class_row.relowner)
      or exists (select 1 from pg_attribute attribute_row
                  where attribute_row.attrelid = to_regclass(expected.name) and attribute_row.attnum > 0
                    and attribute_row.attacl is not null)
      or (select count(*) from pg_policy policy_row where policy_row.polrelid = to_regclass(expected.name)) <> 1
      or not exists (select 1 from pg_policy policy_row
                      where policy_row.polrelid = to_regclass(expected.name)
                        and policy_row.polname = 'partner_owner_rows' and policy_row.polpermissive
                        and policy_row.polcmd = '*' and policy_row.polroles = array[0]::oid[]
                        and pg_get_expr(policy_row.polqual, policy_row.polrelid)
                            = pg_get_expr(policy_row.polwithcheck, policy_row.polrelid)
                        and md5(pg_get_expr(policy_row.polqual, policy_row.polrelid)) = expected.policy_md5);
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = 'earn1e: post-check failed: row level security, the policy or the privileges of ' || mismatch;
  end if;
  -- The constraints of the three tables exactly as made (one md5 of their definitions), each validated; every
  -- foreign key of schema partner that leaves it is still E2's one and E3's three, ON DELETE RESTRICT; E2's, E3's and
  -- E4's constraints as they were.
  if (select md5(string_agg(constraint_row.conrelid::regclass::text || ' ' || constraint_row.conname || ' '
                            || pg_get_constraintdef(constraint_row.oid), chr(10)
                            order by constraint_row.conrelid::regclass::text collate "C",
                                     constraint_row.conname collate "C"))
        from pg_constraint constraint_row
       where constraint_row.conrelid::regclass::text = any (e5_tables)) is distinct from 'c1d86b631f7f490eccb6da53785d9f61'
     or exists (select 1 from pg_constraint constraint_row
                 where constraint_row.conrelid::regclass::text = any (e234_tables || e5_tables)
                   and not constraint_row.convalidated)
     or (select string_agg(constraint_row.conname || ' ' || constraint_row.confrelid::regclass::text || ' '
                           || constraint_row.confdeltype::text, ',' order by constraint_row.conname collate "C")
           from pg_constraint constraint_row
          where constraint_row.connamespace = 'partner'::regnamespace and constraint_row.contype = 'f'
            and constraint_row.confrelid::regclass::text <> all (e234_tables || e5_tables))
        is distinct from 'leads_facility_id_organization_id_fkey identity.facilities r,'
                         || 'leads_organization_application_id_fkey identity.organization_applications r,'
                         || 'leads_organization_id_fkey identity.organizations r,members_account_id_fkey auth.accounts r'
     or exists (select 1 from (values ('E2', e2_tables, 'dfd684d99fa8e0aa7456fdb18307b0e6'),
                                      ('E3', e3_tables, '4249a053ec553412586ec24027aae462'),
                                      ('E4', e4_tables, '2506c5462b1bd0597e5316e06ad7f6f8'))
                                expected(part, tables, definitions_md5)
                 where (select md5(string_agg(constraint_row.conrelid::regclass::text || ' ' || constraint_row.conname
                                              || ' ' || pg_get_constraintdef(constraint_row.oid), chr(10)
                                              order by constraint_row.conrelid::regclass::text collate "C",
                                                       constraint_row.conname collate "C"))
                          from pg_constraint constraint_row
                         where constraint_row.conrelid::regclass::text = any (expected.tables))
                       is distinct from expected.definitions_md5) then
    raise exception using errcode = '55000', message = 'earn1e: post-check failed: the constraints';
  end if;
  -- The indexes of the three tables exactly as made (one md5 of their names and definitions), each valid and ready:
  -- the partial unique index on a payment's reference, the allocations' key and the reversals' unique key are the
  -- backstops of contract 5.5. E2's, E3's and E4's as they were.
  if (select md5(string_agg(index_row.indexrelid::regclass::text || ' ' || pg_get_indexdef(index_row.indexrelid),
                            chr(10) order by index_row.indexrelid::regclass::text collate "C"))
        from pg_index index_row
       where index_row.indrelid::regclass::text = any (e5_tables)) is distinct from 'ec8b03900696edc37d5229eb3c9ffd81'
     or exists (select 1 from pg_index index_row
                 where index_row.indrelid::regclass::text = any (e234_tables || e5_tables)
                   and not (index_row.indisvalid and index_row.indisready))
     or exists (select 1 from (values ('E2', e2_tables, 'c8d55e4d3348a3e1cd80a30f0d12f75e'),
                                      ('E3', e3_tables, 'c7bd04ba9cd3dc1b068257d036f07d82'),
                                      ('E4', e4_tables, '376e2f899dc169a114c20aba573b0947'))
                                expected(part, tables, definitions_md5)
                 where (select md5(string_agg(index_row.indexrelid::regclass::text || ' '
                                              || pg_get_indexdef(index_row.indexrelid),
                                              chr(10) order by index_row.indexrelid::regclass::text collate "C"))
                          from pg_index index_row
                         where index_row.indrelid::regclass::text = any (expected.tables))
                       is distinct from expected.definitions_md5) then
    raise exception using errcode = '55000', message = 'earn1e: post-check failed: the indexes';
  end if;
  -- The columns of the three tables that may be null, exactly (pg_constraint does not hold NOT NULL in PostgreSQL
  -- 16, so the constraints' md5 above does not see it): every other column is NOT NULL. The generated columns of
  -- schema partner: E2's body_sha256 and E3's two keys, none added.
  if (select string_agg(class_row.relname || '.' || attribute_row.attname, ' '
                        order by class_row.relname collate "C", attribute_row.attname collate "C")
        from pg_attribute attribute_row
        join pg_class class_row on class_row.oid = attribute_row.attrelid
       where class_row.oid::regclass::text = any (e5_tables) and attribute_row.attnum > 0
         and not attribute_row.attisdropped and not attribute_row.attnotnull)
     is distinct from 'payments.recorded_by_account_id payments.reference' then
    raise exception using errcode = '55000', message = 'earn1e: post-check failed: the columns that may be null';
  end if;
  if (select string_agg(attribute_row.attrelid::regclass::text || '.' || attribute_row.attname || ' '
                        || attribute_row.attgenerated::text || ' ' || md5(pg_get_expr(default_row.adbin, default_row.adrelid)),
                        ', ' order by attribute_row.attrelid::regclass::text collate "C", attribute_row.attname collate "C")
        from pg_attribute attribute_row
        join pg_class class_row on class_row.oid = attribute_row.attrelid
        join pg_attrdef default_row on default_row.adrelid = attribute_row.attrelid
                                   and default_row.adnum = attribute_row.attnum
       where class_row.relnamespace = 'partner'::regnamespace and attribute_row.attgenerated <> '')
     is distinct from 'partner.agreement_versions.body_sha256 s fb47f42e13159a30f6eaab4d7446cc56, '
                      || 'partner.leads.name_key s 884708e061ea60c692a6b3be12f212fc, '
                      || 'partner.leads.phone_digits s 05ebae4bdf08a559dda08430853665e9' then
    raise exception using errcode = '55000', message = 'earn1e: post-check failed: the generated columns';
  end if;
  -- Exactly E2's 23 triggers, E3's 12, E4's 11 and the 6 here (pg_trigger.tgtype: 1 for each row, 2 before, 4
  -- insert, 8 delete, 16 update, 32 truncate), each with its function, its UPDATE OF columns (members_hierarchy
  -- only), no WHEN condition and no arguments, enabled in origin mode, not internal; and no trigger outside schema
  -- partner that this file's foreign keys did not make (they all point into the schema).
  select string_agg(coalesce(expected.relation || ' ' || expected.name, made.relation || ' ' || made.name), ', '
                    order by coalesce(expected.relation || ' ' || expected.name, made.relation || ' ' || made.name))
    into mismatch
    from (values
      ('partner.settings', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.settings', 'no_delete', 11, 'platform.reject_mutation()', ''),
      ('partner.members', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.members', 'no_delete', 11, 'platform.reject_mutation()', ''),
      ('partner.members', 'members_guard', 19, 'partner.members_guard()', ''),
      ('partner.members', 'members_hierarchy', 23, 'partner.members_hierarchy()', 'member_type parent_member_id status'),
      ('partner.member_parent_history', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.member_parent_history', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.invitations', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.invitations', 'no_delete', 11, 'platform.reject_mutation()', ''),
      ('partner.invitations', 'invitations_guard', 19, 'partner.invitations_guard()', ''),
      ('partner.role_grants', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.role_grants', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.agreement_versions', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.agreement_versions', 'no_delete', 11, 'platform.reject_mutation()', ''),
      ('partner.agreement_versions', 'agreement_versions_guard', 23, 'partner.agreement_versions_guard()', ''),
      ('partner.agreement_acceptances', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.agreement_acceptances', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.agreement_acceptances', 'acceptances_guard', 7, 'partner.acceptances_guard()', ''),
      ('partner.events', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.events', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.commands', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.commands', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.categories', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.categories', 'no_delete', 11, 'platform.reject_mutation()', ''),
      ('partner.services', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.services', 'no_delete', 11, 'platform.reject_mutation()', ''),
      ('partner.leads', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.leads', 'no_delete', 11, 'platform.reject_mutation()', ''),
      ('partner.lead_services', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.lead_services', 'lead_services_guard', 27, 'partner.lead_services_guard()', ''),
      ('partner.lead_status_history', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.lead_status_history', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.duplicate_reviews', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.duplicate_reviews', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.commission_rules', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.commission_rules', 'no_delete', 11, 'platform.reject_mutation()', ''),
      ('partner.commission_rules', 'commission_rules_guard', 23, 'partner.commission_rules_guard()', ''),
      ('partner.commission_rule_revisions', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.commission_rule_revisions', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.transactions', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.transactions', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.commissions', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.commissions', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.commission_adjustments', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.commission_adjustments', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.payments', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.payments', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.payment_allocations', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.payment_allocations', 'append_only', 27, 'platform.reject_mutation()', ''),
      ('partner.payment_reversals', 'no_truncate', 34, 'platform.reject_mutation()', ''),
      ('partner.payment_reversals', 'append_only', 27, 'platform.reject_mutation()', '')
    ) expected(relation, name, trigger_type, function_signature, columns)
    full join (select trigger_row.tgrelid::regclass::text as relation, trigger_row.tgname as name,
                      trigger_row.tgtype::integer as trigger_type,
                      trigger_row.tgfoid::regprocedure::text as function_signature,
                      coalesce((select string_agg(attribute_row.attname, ' ' order by attribute_row.attname collate "C")
                                  from unnest(trigger_row.tgattr::int2[]) column_number
                                  join pg_attribute attribute_row on attribute_row.attrelid = trigger_row.tgrelid
                                                                  and attribute_row.attnum = column_number), '')
                        as columns,
                      trigger_row.tgenabled, trigger_row.tgnargs, trigger_row.tgqual, trigger_row.tgconstraint
                 from pg_trigger trigger_row
                where trigger_row.tgrelid::regclass::text = any (e234_tables || e5_tables)
                  and not trigger_row.tgisinternal) made
      on made.relation = expected.relation and made.name = expected.name
   where made.name is null or expected.name is null
      or made.trigger_type is distinct from expected.trigger_type
      or made.function_signature is distinct from expected.function_signature
      or made.columns is distinct from expected.columns
      or made.tgenabled is distinct from 'O' or made.tgnargs <> 0 or made.tgqual is not null
      or made.tgconstraint <> 0;
  if mismatch is not null
     or exists (select 1 from pg_trigger trigger_row
                  join pg_constraint constraint_row on constraint_row.oid = trigger_row.tgconstraint
                 where constraint_row.conrelid::regclass::text = any (e5_tables)
                   and (select class_row.relnamespace from pg_class class_row where class_row.oid = trigger_row.tgrelid)
                       <> 'partner'::regnamespace) then
    raise exception using errcode = '55000', message = 'earn1e: post-check failed: the triggers ('
      || coalesce(mismatch, 'outside schema partner') || ')';
  end if;
  -- The 106 functions: each the applier's, a plain function, SECURITY DEFINER, the fixed search_path, its volatility
  -- and its body (md5 of prosrc): E2's, E3's and E4's as E4 left them, but the two replaced here at this file's
  -- bodies, and the 16 made here. The two replaced keep their results and argument names.
  select string_agg(coalesce(expected.signature, made.signature), ', '
                    order by coalesce(expected.signature, made.signature))
    into mismatch
    from (select split_part(pin, '=', 1) as signature, split_part(pin, '=', 2) as volatility,
                 split_part(pin, '=', 3) as body_md5
            from unnest(array(select pin_row.item from unnest(e234_pins) pin_row(item)
                               where split_part(pin_row.item, '=', 1) <> all (replaced_functions))
                        || replaced_pins || e5_pins) pin) expected
    full join (select proc.oid::regprocedure::text as signature, proc.provolatile::text as volatility,
                      md5(proc.prosrc) as body_md5, proc.proowner, proc.prosecdef, proc.proconfig, proc.prokind
                 from pg_proc proc where proc.pronamespace = 'partner'::regnamespace) made
      on made.signature = expected.signature
   where made.signature is null or expected.signature is null
      or made.volatility is distinct from expected.volatility
      or made.body_md5 is distinct from expected.body_md5
      or made.proowner <> applier or not made.prosecdef or made.prokind <> 'f'
      or made.proconfig is distinct from array['search_path=pg_catalog, pg_temp'];
  if mismatch is not null or cardinality(e234_pins) + cardinality(e5_pins) <> 106
     or (select string_agg(proc.oid::regprocedure::text || ' ' || pg_get_function_result(proc.oid) || ' '
                           || coalesce(array_to_string(proc.proargnames, ','), ''), ' | '
                           order by proc.oid::regprocedure::text)
           from pg_proc proc where proc.oid::regprocedure::text = any (replaced_functions))
        is distinct from 'partner.commission_balance(uuid) TABLE(earned_kobo bigint, allocated_kobo bigint, '
                         || 'outstanding_kobo bigint, payment_status text) '
                         || 'commission,earned_kobo,allocated_kobo,outstanding_kobo,payment_status | '
                         || 'partner.member_totals(uuid) TABLE(earned_kobo bigint, paid_kobo bigint, '
                         || 'outstanding_kobo bigint, facilities integer, onboarded integer) '
                         || 'member,earned_kobo,paid_kobo,outstanding_kobo,facilities,onboarded' then
    raise exception using errcode = '55000',
      message = 'earn1e: post-check failed: these functions are not as made: ' || coalesce(mismatch, 'the list');
  end if;
  -- EXECUTE: on each of the 13 entry points made here exactly the two runtimes that exist, never with grant option;
  -- on the three helpers made here nobody; PUBLIC on none of them; the two replaced functions' grants as they were.
  if exists (select 1 from pg_proc proc,
                    lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
              where proc.oid::regprocedure::text = any (e5_functions)
                and acl.grantee <> proc.proowner
                and (acl.grantee = 0 or acl.is_grantable or acl.privilege_type <> 'EXECUTE'
                     or pg_get_userbyid(acl.grantee) <> all (granted_to)
                     or proc.oid::regprocedure::text <> all (entry_points)))
     or (select count(*) from pg_proc proc, lateral aclexplode(proc.proacl) acl
          where proc.oid::regprocedure::text = any (entry_points) and acl.grantee <> proc.proowner
            and acl.privilege_type = 'EXECUTE')
        <> cardinality(entry_points) * cardinality(granted_to)
     or (select string_agg(proc.oid::regprocedure::text || ' ' || coalesce(proc.proacl::text, ''), ', '
                           order by proc.oid::regprocedure::text)
           from pg_proc proc where proc.oid::regprocedure::text = any (replaced_functions))
        is distinct from replaced_acl_before then
    raise exception using errcode = '55000', message = 'earn1e: post-check failed: the functions'' grants';
  end if;
  -- The three tables are empty (no seed).
  if exists (select 1 from partner.payments) or exists (select 1 from partner.payment_allocations)
     or exists (select 1 from partner.payment_reversals) then
    raise exception using errcode = '55000', message = 'earn1e: post-check failed: the three tables are not empty';
  end if;
  -- This transaction's own counters: where the QA step wrote, exactly two inserts in each of audit.events,
  -- auth.accounts, identity.sealed_qa_members, partner.members and partner.member_parent_history and nothing else;
  -- elsewhere nothing at all.
  if (select array_agg(counter.value order by watched.position, counter.kind)
        from unnest(watched_tables) with ordinality watched(name, position)
       cross join lateral (values (1, pg_stat_get_xact_tuples_inserted(watched.name::regclass)),
                                  (2, pg_stat_get_xact_tuples_updated(watched.name::regclass)),
                                  (3, pg_stat_get_xact_tuples_deleted(watched.name::regclass))) counter(kind, value))
     is distinct from
     (select array_agg(before.value + case when qa_written > 0 and before.kind = 1 and before.position <= 5 then 2 else 0 end
                       order by before.position, before.kind)
        from unnest(shared_writes) with ordinality counted(value, ordinal)
       cross join lateral (select counted.value, (counted.ordinal - 1) / 3 + 1 as position,
                                  (counted.ordinal - 1) % 3 + 1 as kind) before) then
    raise exception using errcode = '55000', message = 'earn1e: post-check failed: a shared or partner row was written';
  end if;
  -- The QA step (0151's post-check, for partner logins): where it wrote, exactly the two accounts, members, history
  -- rows and audit rows, and no other live account, staff record or partner member with either address; where its
  -- rows were already there (a redo after the undo), they are as found; elsewhere no fixed id held and no audit row
  -- of the step.
  if qa_written > 0 then
    if qa_written <> 10
       or (select count(*)
             from jsonb_to_recordset(qa_logins) login(account uuid, member uuid, subject text, email text, name text,
                    "memberType" text, parent uuid)
             join auth.accounts account_row on account_row.id = login.account and account_row.subject = login.subject
              and account_row.email = login.email and account_row.display_name = login.name
              and account_row.status = 'pending_reset' and account_row.password_hash is null
              and account_row.email_verified_at is not null and account_row.source_system = 'hid-sealed-qa'
             join partner.members member_row on member_row.id = login.member and member_row.account_id = login.account
              and member_row.member_type = login."memberType"
              and member_row.parent_member_id is not distinct from login.parent and member_row.is_qa
              and member_row.source = 'qa_seed' and member_row.status = 'active'
              and member_row.created_by_account_id is null and member_row.email = login.email
              and member_row.full_name = login.name
            where identity.sealed_qa_account(login.account)
              and (select count(*) from partner.member_parent_history history_row
                    where history_row.member_id = login.member) = 1
              and exists (select 1 from partner.member_parent_history history_row
                           where history_row.member_id = login.member and history_row.valid_from = member_row.joined_on
                             and history_row.parent_member_id is not distinct from login.parent
                             and history_row.recorded_by_account_id is null)
              and (select count(*) from auth.accounts other_row
                    where lower(other_row.email) = login.email and other_row.status <> 'deleted') = 1
              and not exists (select 1 from identity.staff staff_row where lower(staff_row.email) = login.email)
              and (select count(*) from partner.members other_row where other_row.email = login.email) = 1) <> 2
       or (select count(*) from audit.events event_row
            where event_row.correlation_id = qa_correlation and event_row.actor_type = 'system'
              and event_row.actor_subject is null and event_row.actor_account_id is null
              and event_row.actor_membership_id is null and event_row.facility_id is null
              and event_row.organization_id is null and event_row.patient_id is null
              and event_row.action = 'identity.sealed-qa.partner-login-add'
              and event_row.resource_type = 'partner-member'
              and event_row.resource_id in ('c0a0000e-0000-4000-8000-0000000000e1',
                                            'c0a0000e-0000-4000-8000-0000000000e2')) <> 2
       or (select count(*) from audit.events event_row where event_row.correlation_id = qa_correlation) <> 2 then
      raise exception using errcode = '55000',
        message = 'earn1e: post-check failed: the two QA partner logins are not as written';
    end if;
  elsif not qa_kept
        and (exists (select 1 from jsonb_to_recordset(qa_logins) login(account uuid, member uuid, subject text)
                      where exists (select 1 from auth.accounts account_row
                                     where account_row.id = login.account or account_row.subject = login.subject)
                         or identity.sealed_qa_account(login.account)
                         or exists (select 1 from partner.members member_row where member_row.id = login.member))
             or exists (select 1 from audit.events event_row where event_row.correlation_id = qa_correlation)) then
    raise exception using errcode = '55000', message = 'earn1e: post-check failed: QA rows written without the step';
  end if;
  -- Schema partner's owner and ACL as they were, and the role this file runs as.
  if (select namespace.nspowner::text || ' ' || coalesce(namespace.nspacl::text, '')
        from pg_namespace namespace where namespace.nspname = 'partner') is distinct from schema_before
     or current_user <> (select role_row.rolname from pg_roles role_row where role_row.oid = applier) then
    raise exception using errcode = '55000', message = 'earn1e: post-check failed: schema partner or the role';
  end if;

  perform set_config('search_path', saved_path, true);
  raise notice 'earn1e: 3 partner tables (row level security forced, one owner policy each), 13 partner functions for '
    '% and 3 helpers; commission_balance and member_totals count payments, allocations and reversals%',
    coalesce(nullif(array_to_string(granted_to, ' and '), ''), 'no runtime role yet'),
    case when qa_written > 0
         then '; QA Partner Master (earn@) and QA Partner Field (earn2@), sealed QA, pending_reset (the owner sets each '
              || 'password with Forgot password); two audit rows.'
         when qa_kept then '; the sealed QA partner logins were there already (a redo after the undo): nothing written '
              || 'for them.'
         else '. earn1e: the sealed QA tenant is not installed here (QA Hospital is not a QA facility): no QA partner '
              || 'login written.' end;
end
$earn1e$;
