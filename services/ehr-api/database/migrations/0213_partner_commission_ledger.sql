-- EARN-1 E4 (Partner Hub, provisional 0213): the commission ledger of the
-- partner network: the commission rules and their revisions, the
-- transactions Health ID records and the commissions they earn, and the
-- commission adjustments; the functions identity-api calls for a partner's
-- transactions and for the admin console's rules, previews, transactions and
-- commissions. Written on feature/earn1-e4-ledger on E3 (d037b978; 0001-0164,
-- E1, E2 and E3 applied). The number is provisional: EARN-1 holds the block
-- 0210-0214 for E1-E5 on #258 and is renumbered at integration, in release
-- order (docs/PARTNER_HUB_CONTRACT.md, section 16, Q-R3). No number appears
-- in this file's DO tag, refusals, pins or preconditions; E1, E2 and E3 are
-- found by their objects. Renumbering renames the file and changes only the
-- comments that name its number (these first lines and the undo note's file
-- name), and so the sha256; no statement changes. The declaration in
-- config/production-schema-compatibility.json stays as it is until the owner
-- signs this file.
--
-- Decisions this file builds, verbatim from the contract: the owner's Q-O2 A
-- (Health ID staff keep the commission rules and record the transactions in
-- the admin console), Q-O8 A (7 Dec 2026: nothing is imported, so every
-- ledger row is recorded by an admin: source is 'manual' only) and Q-O9 A
-- (the override goes to the member's master on the transaction day, read
-- from the parent history; an inactive historical master still earns it;
-- only the direct member must be active); the owner's 7 Dec rule for a lead
-- that has left a partner's view (contract 4.4: the partner keeps its rows
-- and totals, and the lead shows as moved, with no id or name, and a
-- transaction with no description or reference either; keyed on the lead's
-- current member and judged from the parent history on the Lagos day of
-- reading); Rahman's
-- Q-R2 A (one owner-relative policy per table, scope inside the functions),
-- Q-R5 A (grants at the end of runtime-grants.sql, unguarded) and Q-R7 A (no
-- foreign key to a shared table, and none on a *_by_account_id column).
-- PENDING, built at the recommended option: Q-D3 (the ledger is kept;
-- nothing here deletes a rule, transaction, commission or adjustment) and
-- Q-D5 (a master sees its agents' transactions without notes, recorder or
-- preview hash, and never another member's commission rows).
--
-- WHAT IT DOES (nothing else)
-- T1-T5 the five tables of contract 5.4 in schema partner, owned by the
--    applier: commission_rules, commission_rule_revisions, transactions,
--    commissions and commission_adjustments. Each has row level security
--    enabled and forced, exactly one policy, partner_owner_rows (contract 5.1:
--    owner-relative, the same text everywhere, pinned by md5), nothing for
--    PUBLIC and no privilege for any runtime role; a no_truncate trigger;
--    no_delete (commission_rules) or append_only (the other four) through
--    platform.reject_mutation; and commission_rules_guard on commission_rules
--    (member, service, scope, creator and creation never change, row_version
--    by exactly 1, an override rule only for a master). Every foreign key
--    stays inside schema partner, ON DELETE RESTRICT, declared in the CREATE
--    TABLE. Money is bigint kobo; a percentage commission is
--    (amount_kobo * bp + 5000) / 10000 in integer arithmetic, computed in
--    numeric so that it never overflows (the bigint form overflows above
--    922,337,203,685,477 kobo at 10000 bp), with the same results.
-- F1 helpers, no grant: the four of contract 6.1 whose tables are here
--    (resolve_rate, compute_commissions, commission_balance, and the trigger
--    function commission_rules_guard) and four internal ones: rule_json
--    (RuleRow), lead_moved (the one moved rule of contract 4.4),
--    transaction_json (TransactionRow and AdminTransactionRow) and
--    earning_json (EarningRow), which build the answers in one place. The
--    last two take a viewer (default null): given one, a partner's read, a
--    row whose lead lead_moved finds out of the viewer's view shows as moved
--    (contract 4.4); E5's payment_json uses the same helper.
-- F2 entry points, EXECUTE for hid_identity_runtime and
--    hid_schema_test_runtime only, each where the role exists
--    (runtime-grants.sql gives the same at its end): 6.3 #24 and 6.4 #40-#42
--    and #49-#52 (8).
-- Replaced (CREATE OR REPLACE, the same signature, result and argument
--    names, owner and ACL; each body pinned first):
--    partner.validate_rates (E2's stand-in): the check of contract 6.1;
--    partner.member_totals (E3's): earned and outstanding count the member's
--      commissions and their adjustments;
--    partner.lead_commissions (E3's stand-in): a lead's commissions as
--      EarningRow;
--    partner.admin_member_create (E2's): initialRule writes a direct
--      percentage rule and its first revision before E2's validate_rates
--      call. Its other rules are E2's, byte for byte.
--    partner.member_invite (E2's): E2's body with one line added, a
--      validate_rates call after the new agent's first history row, under
--      the ledger lock it already takes. A master's invite that would put a
--      rate total above 100% is refused, nothing written, so no violation
--      is left to refuse every later admin rate, service and member save.
--    No other entry point of E2 or E3 is replaced: what their reads show of
--    the ledger comes through member_totals and lead_commissions.
-- No seed. No audit row and no partner event: this file changes no existing
--    row.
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
--   created here (16): resolve_rate, compute_commissions, commission_balance,
--       commission_rules_guard, rule_json, lead_moved, transaction_json,
--       earning_json;
--       #24, #40-#42, #49-#52. Replaces validate_rates (the real check),
--       member_totals (earned, outstanding), lead_commissions (EarningRow),
--       admin_member_create (initialRule) and member_invite (validate_rates).
--   E5: #11, #23, #25, #26, #29, #30, #53-#57, #65 (#66 is removed) and
--       their helpers; the sealed QA step. Replaces commission_balance
--       (allocated, outstanding, paymentStatus) and member_totals (paid,
--       outstanding).
-- Left to E5, and why: #25, #26, #54-#57 read or write the payment tables;
-- #11 and #30 answer the payments' paid and outstanding figures with the
-- rest; #29 and #65 have the recorded-payments kind; #23 and #53 stay with
-- E5 as E2's and E3's headers say (both read allocated figures). Every
-- allocated figure reaches E4's answers through commission_balance, so E5
-- replaces it and member_totals and nothing else of this file.
-- The stand-ins are exact at this stop point, where no payment table exists:
-- commission_balance answers allocated 0, so outstanding is earned and the
-- payment status follows contract 5.6 (a commission whose earned is 0 reads
-- paid); member_totals answers paid 0 and outstanding equal to earned.
--
-- Pins (measured on a copy of the live schema at 0164 with E1, E2 and E3;
-- confirm on live e822557e before signing). md5 of pg_proc.prosrc, with
-- SECURITY DEFINER, volatility and the function's settings (auth.*:
-- search_path=auth, pg_temp; identity.*: search_path=pg_catalog, pg_temp;
-- platform.*: none); the bodies this file's functions reach:
--   platform.reject_mutation()                398738f39f6eebed2c54da5009495def  invoker, volatile
--   platform.current_account_id()             b715ffe72856836d13ab16656fa6e94a  invoker, stable
--   platform.current_actor_subject()          cf14c2d4a16d44a79ea9dbef9dc79c2b  invoker, stable
--   platform.current_correlation_id()         48d3bf187101d33bfda51dac829aa223  invoker, stable
--   auth.account_id_for_subject(text)         4678770cf6a210034740f09422fdfbaa  definer, stable
--   auth.account_has_platform_permission(uuid,text)
--                                             2145c72b864abf1b69d23d96265e5ba7  definer, stable
--   identity.sealed_qa_recipient(text)        7bb9434e607271d72c1e02f0961bce13  invoker, immutable
--                                             (0123; admin_member_create and member_invite call it)
-- The audit pins of contract 12.1 (the rule and transaction writes audit
-- through E2's partner.audit), md5 of pg_get_constraintdef on audit.events,
-- each a validated CHECK:
--   audit_actor_type_ck      d630642d19ec60d7d0cfab2d90533dba
--   audit_actor_facility_ck  d74856f4b11b9e7e378d1a586f3a284b
--   audit_platform_scope_ck  bc5f610696515dc7475eadde912e0a30
--   the system/subject check, found by its definition, exactly one:
--                            00e01007dbbeaae3cbdabec2d9602933
--   audit.authorize_platform_event() 41e4102669ab23df53ac4d73badc8a8c (definer,
--   search_path=audit, auth, pg_temp), and its trigger
--   audit_platform_authority (before insert, for each row, enabled).
-- The columns the functions read, by name and type: auth.accounts (id,
-- email) and the audit.events columns partner.audit writes. No key or check
-- of a shared table is pinned: no foreign key here leaves schema partner.
-- E2 and E3 as reviewed (read only while this file is absent, so no later
-- file can have replaced anything): their 75 functions at their md5s (E2's
-- 51 that E3 left as E2 made them, member_totals at E3's
-- a92ad8ab86bc55eb0bb25ca96b2370ad, E3's 23; validate_rates
-- b100756ba6861f6cccbb57d0b4f3ffa9, admin_member_create
-- 01f33f75ca79b5a088ef6a87bd45ce56, member_invite
-- c2e42096c62fb5b3509e30c5634cd7c5 and lead_commissions
-- 61d155eee61fcf1f80d379f61116f616 among them), the constraints of their
-- tables (E2's 9ad201d3a8e21824abc3125848bdae50, E3's
-- 4249a053ec553412586ec24027aae462), their indexes (E2's
-- c8d55e4d3348a3e1cd80a30f0d12f75e, E3's c7bd04ba9cd3dc1b068257d036f07d82),
-- their 35 triggers, their fifteen policies, E3's columns that may be null
-- and the generated columns.
--
-- Locks, taken first, NOWAIT, in one attempt made up to 50 times 100 ms apart
-- (about 5 seconds), then 55P03 "earn1d: ... stayed busy for 5 seconds;
-- nothing applied; run the release again at a quieter time"; one attempt, no
-- sleep, when this transaction already holds an earlier migration's locks
-- (the dry run applies every pending file in one transaction: "... so it does
-- not wait; nothing applied; ..."):
--   SHARE ROW EXCLUSIVE on partner.members, partner.services and
--   partner.leads (the foreign keys of the five tables to them: each CREATE
--   TABLE takes this lock, and without it first the file would queue behind a
--   member, service or lead write).
-- No other existing table is locked, and none outside schema partner: there is
-- no foreign key to a shared table, and every function that names an auth.*
-- or audit.* table is plpgsql, whose body takes no lock when it is created (a
-- language sql body takes ACCESS SHARE on every table it names; the sql
-- bodies here name only the three tables above and this file's own). What
-- waits while this runs: not readers, not sign-in, refresh or logout, and not
-- a row lock or a foreign key check into these tables (an agreement
-- acceptance, an invitation resent or opened, every partner and admin read go
-- on). The writers of these rows wait until this file commits (milliseconds;
-- in the dry run, until the end of the run's transaction):
--   partner.members: a member created or updated (an admin, a master inviting
--     or editing an agent, a partner editing itself) and an invitation
--     accepted (it sets account_id);
--   partner.services: an admin's service save;
--   partner.leads: a lead created or updated by a partner or an admin, and a
--     customer link or unlink.
-- Run it outside partner onboarding sessions, with no vacuum or analyze on the
-- three tables (SHARE UPDATE EXCLUSIVE, like an index build's SHARE, gives the
-- busy refusal). Waits that are not NOWAIT (an index or catalog maintenance)
-- end at the runner's lock_timeout (nothing applied).
--
-- Old services on this schema: nothing they read changes shape. Release K's
-- identity-api calls nothing here. Once identity-api serves the partner
-- routes, the rule, preview, transaction and commission routes answer (the
-- admin ones with the flag off, contract 3); the earned figures of E2's member
-- answers and the commissions of E3's lead answers become real; a master's
-- POST /members answers 422 RATE_TOTAL_EXCEEDS_100 when the new agent's rates
-- would pass 100%; a route whose function E5 makes still fails as a database
-- failure and answers 503 PARTNER_UNAVAILABLE (contract 16).
--
-- Undo (not in the ledger; docs/rollback/0213_partner_commission_ledger.md;
-- by hand, only if the owner signs it, only after E5 is undone, and only after
-- the five tables are exported: they are the partner ledger, kept 6 years
-- under Q-D3): drop the five tables and the 16 functions and put E2's
-- validate_rates, admin_member_create and member_invite and E3's
-- member_totals and lead_commissions back, in one transaction. While any of
-- the five tables holds a row, the undo refuses unless the export's sha256
-- and the owner's written approval are named first (hid.undo_export_sha256,
-- hid.undo_owner_approval). Dropping the tables takes ACCESS EXCLUSIVE on
-- partner.members, partner.services and partner.leads and on nothing outside
-- schema partner. This file writes no audit row, so after the undo it applies
-- again as written.
--
-- The whole file is one statement (do $earn1d$), so whatever raises in it,
-- however the file is run, applies nothing:
-- 0. The locks (above).
-- 1. Preconditions (55000, or 42501 for ownership and privileges; nothing
--    applied), read under a fixed search_path (pg_catalog, pg_temp; the
--    session's is put back at the end):
--    a. E1, by its schema; the applier owns schema partner (contract 5.1:
--       equality, not membership); E2 and E3, by their objects (their fifteen
--       tables and 75 functions);
--    b. not applied yet: "earn1d: already applied" when every table and
--       function of this file is there, whatever later files added or
--       replaced (no md5 here: E5 replaces commission_balance and
--       member_totals); "earn1d: schema partner is not in the reviewed state"
--       when only part of it is, or when none of it is and schema partner
--       holds anything beyond E2's and E3's objects;
--    c. E2 and E3 as reviewed (above);
--    d. the shared pins above, by family, each refusal naming what differs;
--    e. the applier may read auth.accounts and insert into audit.events.
-- 2. T1-T5, the guard and the triggers, row level security, F1, the five
--    replacements, F2 and the grants.
-- 3. Post-checks: schema partner holds exactly the twenty tables of E2, E3
--    and this file (their row and array types and their indexes) and the 91
--    functions; each table is a plain table of the applier, row level
--    security enabled and forced, every ACL entry the owner's, no column
--    grant, exactly the one policy (permissive, for all, to PUBLIC, USING
--    equal to WITH CHECK, its md5); the constraints and the indexes of the
--    five tables as made (one md5 each), every foreign key inside the schema,
--    E2's and E3's unchanged; the columns that may be null; the generated
--    columns; exactly the 11 triggers here and E2's and E3's 35; each function
--    the applier's, SECURITY DEFINER, the fixed search_path, its volatility
--    and body md5, the five replaced ones with their results and argument
--    names; EXECUTE on the 8 entry points for exactly the two runtimes that
--    exist, on the helpers and on validate_rates, member_totals and
--    lead_commissions for nobody, admin_member_create's and member_invite's
--    grants as they were, never PUBLIC or with grant option; the five tables
--    empty; no row of audit.events, auth.accounts, partner.members,
--    partner.member_parent_history, partner.invitations, partner.services,
--    partner.leads, partner.events or partner.commands inserted, updated or
--    deleted (this transaction's own counters); schema partner's owner and ACL
--    as they were.

do $earn1d$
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
  -- its 29 entry points), each with its volatility and the md5 of its body as E2 and E3 left it: E2's, but
  -- member_totals at E3's body.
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
    'partner.members_hierarchy()=v=1234f8de54acd85f60974ddf13c7f54a',
    'partner.invitations_guard()=v=6446782c564ad6f75c6a65af7866bf1d',
    'partner.agreement_versions_guard()=v=19bc4b8aacb5d92a5440739d943b5553',
    'partner.acceptances_guard()=v=5cdce7dab224de510bd6f68c9a393f45',
    'partner.session_member(uuid)=s=78053a9842337d0b3f541c0fb4355268',
    'partner.account_is_partner(uuid)=s=93e315fe0cf219700f57d0316407aa19',
    'partner.invitation_email(uuid)=s=6ea8723adc1bb29e45461ddd531b193e',
    'partner.invitation_open(uuid,text,text,text,text,boolean)=v=d5876bc473926f238ab6a8ea9ce076fd',
    'partner.invitation_accept(uuid,uuid,text,boolean)=v=bb2ae87cd98d9e4a5d8e088d3ea2ee2a',
    'partner.invitation_send_result(uuid,boolean)=v=81c61ab76c2edfff1b8484eb5f7991db',
    'partner.audit_refusal(text,text,uuid)=v=6ffb7048a95ddd606406f4913798a376',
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
  -- Every function this file makes (its eight helpers, then its eight entry points), with its volatility and the md5
  -- of its body.
  e4_pins constant text[] := array[
    'partner.resolve_rate(uuid,uuid,date,text)=s=031137eabc7b9fe3aaacb37e91b7dc20',
    'partner.commission_balance(uuid)=s=61f988adddbee5ef3afa6afba8e53b9b',
    'partner.rule_json(uuid)=s=0958f8291ed1dd03c0b3e67efd14a24a',
    'partner.lead_moved(uuid,uuid)=s=11d54314dd6cc0148a54bf7f59cd4912',
    'partner.transaction_json(uuid,boolean,uuid)=s=857cd4f2a1b8b2adeba9d2e3baa6817f',
    'partner.earning_json(uuid,boolean,uuid)=s=41b505fdc29324a15200f06c97f425b6',
    'partner.compute_commissions(uuid,uuid,bigint,date)=s=f3c8e0c0c76251bda110bdb9f493aab2',
    'partner.commission_rules_guard()=v=14113ccb734396c6ac4e634337e80c47',
    'partner.transactions_list(jsonb,integer,integer)=s=607b5be9ea2ca3fe175985a97c8f2a78',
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
  -- The 8 of them identity-api calls (the last 8 above).
  entry_points constant text[] := e4_functions[9:16];
  -- The five functions this file replaces, as replaced here.
  replaced_pins constant text[] := array[
    'partner.validate_rates()=s=f2de1b7699846bd102672435be44aa00',
    'partner.member_totals(uuid)=s=da0e81d8f2221f271e6da5817ac03427',
    'partner.lead_commissions(uuid,uuid)=s=f2e56b5a2feb219e2a8e79ca0ecdb786',
    'partner.admin_member_create(jsonb,uuid,text,text,text,boolean,text,text)=v=c37a29aa66ae644ac0e89a635379963e',
    'partner.member_invite(jsonb,uuid,text,text,text,text,text)=v=4dcd1dded701a75ffcad659dacd4ad68'];
  replaced_functions constant text[] := array(select split_part(pin.item, '=', 1)
                                                from unnest(replaced_pins) with ordinality pin(item, position)
                                               order by pin.position);
  usage_roles constant text[] := array['hid_identity_runtime', 'hid_schema_test_runtime'];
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
begin
  -- 0. The locks, NOWAIT. The three partner tables are locked only where the applier owns schema partner and the
  -- three tables (otherwise step 1 refuses, with what differs; their names could not even be looked up without USAGE
  -- on the schema, and another owner's table could not be locked).
  loop
  attempt := attempt + 1;
  begin
  if exists (select 1 from pg_catalog.pg_namespace namespace
              where namespace.nspname = 'partner' and namespace.nspowner = applier) then
    if (select count(*) from pg_catalog.pg_class class_row
         where class_row.oid in (pg_catalog.to_regclass('partner.members'), pg_catalog.to_regclass('partner.services'),
                                 pg_catalog.to_regclass('partner.leads'))
           and class_row.relowner = applier) = 3 then
      lock table partner.members, partner.services, partner.leads in share row exclusive mode nowait;
    end if;
  end if;
  exit;
  exception when lock_not_available then
    if holding then
      raise exception using errcode = '55P03',
        message = 'earn1d: partner.members, partner.services or partner.leads is busy, and this transaction already '
          || 'holds an earlier migration''s locks, so it does not wait; nothing applied; run the release again at a '
          || 'quieter time';
    end if;
    if attempt >= 50 then
      raise exception using errcode = '55P03',
        message = 'earn1d: partner.members, partner.services or partner.leads stayed busy for 5 seconds; nothing '
          || 'applied; run the release again at a quieter time';
    end if;
    perform pg_sleep(0.1);
  end;
  end loop;

  -- 1. Preconditions, under the fixed search_path (so every definition and name below reads the same in any
  -- session); the session's own is put back at the end.
  perform set_config('search_path', 'pg_catalog, pg_temp', true);
  -- a. E1, the applier owns its schema (before any name in it is looked up), then E2 and E3, by their objects.
  if to_regnamespace('partner') is null then
    raise exception using errcode = '55000', message = 'earn1d: E1 is not applied (schema partner); nothing applied';
  end if;
  if (select namespace.nspowner from pg_namespace namespace where namespace.nspname = 'partner') <> applier then
    raise exception using errcode = '42501',
      message = format('earn1d: %s must own schema partner, which %s owns; nothing applied', current_user,
        pg_get_userbyid((select namespace.nspowner from pg_namespace namespace where namespace.nspname = 'partner')));
  end if;
  if exists (select 1 from unnest(e2_tables) wanted(name) where to_regclass(wanted.name) is null)
     or exists (select 1 from unnest(e2_functions) wanted(signature) where to_regprocedure(wanted.signature) is null) then
    raise exception using errcode = '55000',
      message = 'earn1d: E2 is not applied (the partner members, invitations and agreements tables and functions); '
        || 'nothing applied';
  end if;
  if exists (select 1 from unnest(e3_tables) wanted(name) where to_regclass(wanted.name) is null)
     or exists (select 1 from unnest(e3_functions) wanted(signature) where to_regprocedure(wanted.signature) is null) then
    raise exception using errcode = '55000',
      message = 'earn1d: E3 is not applied (the partner leads and catalogue tables and functions); nothing applied';
  end if;

  -- b. Not applied yet.
  select count(*) into present_tables from unnest(e4_tables) wanted(name) where to_regclass(wanted.name) is not null;
  select count(*) into present_functions
    from unnest(e4_functions) wanted(signature) where to_regprocedure(wanted.signature) is not null;
  if present_tables + present_functions > 0 then
    if present_tables = cardinality(e4_tables) and present_functions = cardinality(e4_functions) then
      raise exception using errcode = '55000', message = 'earn1d: already applied';
    end if;
    raise exception using errcode = '55000',
      message = 'earn1d: schema partner is not in the reviewed state (part of this file, or another object, is '
        || 'there); nothing applied';
  end if;
  if exists (select 1 from pg_class class_row
              where class_row.relnamespace = 'partner'::regnamespace
                and not (class_row.relkind = 'r' and class_row.oid::regclass::text = any (e2_tables || e3_tables))
                and not (class_row.relkind = 'i'
                         and exists (select 1 from pg_index index_row
                                      where index_row.indexrelid = class_row.oid
                                        and index_row.indrelid::regclass::text = any (e2_tables || e3_tables))))
     or exists (select 1 from pg_proc proc
                 where proc.pronamespace = 'partner'::regnamespace
                   and proc.oid::regprocedure::text <> all (e2_functions || e3_functions))
     or exists (select 1 from pg_type type_row
                 where type_row.typnamespace = 'partner'::regnamespace
                   and not (type_row.typrelid <> 0 and type_row.typrelid::regclass::text = any (e2_tables || e3_tables))
                   and not exists (select 1 from pg_type element_row
                                    where element_row.oid = type_row.typelem and element_row.typrelid <> 0
                                      and element_row.typrelid::regclass::text = any (e2_tables || e3_tables))) then
    raise exception using errcode = '55000',
      message = 'earn1d: schema partner is not in the reviewed state (part of this file, or another object, is '
        || 'there); nothing applied';
  end if;

  -- c. E2 and E3 as reviewed: their functions, constraints, indexes, triggers, policies, the columns that may be null
  -- and the generated columns, as E3's post-checks left them.
  select string_agg(coalesce(expected.signature, made.signature), ', '
                    order by coalesce(expected.signature, made.signature))
    into mismatch
    from (select split_part(pin, '=', 1) as signature, split_part(pin, '=', 2) as volatility,
                 split_part(pin, '=', 3) as body_md5
            from unnest(e2_pins || e3_pins) pin) expected
    full join (select proc.oid::regprocedure::text as signature, proc.provolatile::text as volatility,
                      md5(proc.prosrc) as body_md5, proc.proowner, proc.prosecdef, proc.proconfig, proc.prokind
                 from pg_proc proc where proc.pronamespace = 'partner'::regnamespace) made
      on made.signature = expected.signature
   where made.signature is null or expected.signature is null
      or made.volatility is distinct from expected.volatility
      or made.body_md5 is distinct from expected.body_md5
      or made.proowner <> applier or not made.prosecdef or made.prokind <> 'f'
      or made.proconfig is distinct from array['search_path=pg_catalog, pg_temp'];
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = 'earn1d: E2 or E3 is not as reviewed: these functions are not as E2 and E3 left them: ' || mismatch
        || '; nothing applied';
  end if;
  if (select md5(string_agg(constraint_row.conrelid::regclass::text || ' ' || constraint_row.conname || ' '
                            || pg_get_constraintdef(constraint_row.oid), chr(10)
                            order by constraint_row.conrelid::regclass::text collate "C",
                                     constraint_row.conname collate "C"))
        from pg_constraint constraint_row
       where constraint_row.conrelid::regclass::text = any (e2_tables)) is distinct from '9ad201d3a8e21824abc3125848bdae50'
     or (select md5(string_agg(constraint_row.conrelid::regclass::text || ' ' || constraint_row.conname || ' '
                               || pg_get_constraintdef(constraint_row.oid), chr(10)
                               order by constraint_row.conrelid::regclass::text collate "C",
                                        constraint_row.conname collate "C"))
           from pg_constraint constraint_row
          where constraint_row.conrelid::regclass::text = any (e3_tables)) is distinct from '4249a053ec553412586ec24027aae462'
     or exists (select 1 from pg_constraint constraint_row
                 where constraint_row.conrelid::regclass::text = any (e2_tables || e3_tables)
                   and not constraint_row.convalidated) then
    raise exception using errcode = '55000',
      message = 'earn1d: E2 or E3 is not as reviewed: the constraints of their tables; nothing applied';
  end if;
  if (select md5(string_agg(index_row.indexrelid::regclass::text || ' ' || pg_get_indexdef(index_row.indexrelid),
                            chr(10) order by index_row.indexrelid::regclass::text collate "C"))
        from pg_index index_row
       where index_row.indrelid::regclass::text = any (e2_tables)) is distinct from 'c8d55e4d3348a3e1cd80a30f0d12f75e'
     or (select md5(string_agg(index_row.indexrelid::regclass::text || ' ' || pg_get_indexdef(index_row.indexrelid),
                               chr(10) order by index_row.indexrelid::regclass::text collate "C"))
           from pg_index index_row
          where index_row.indrelid::regclass::text = any (e3_tables)) is distinct from 'c7bd04ba9cd3dc1b068257d036f07d82'
     or exists (select 1 from pg_index index_row
                 where index_row.indrelid::regclass::text = any (e2_tables || e3_tables)
                   and not (index_row.indisvalid and index_row.indisready)) then
    raise exception using errcode = '55000',
      message = 'earn1d: E2 or E3 is not as reviewed: the indexes of their tables; nothing applied';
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
      ('partner.duplicate_reviews', 'append_only', 27, 'platform.reject_mutation()', '')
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
                where trigger_row.tgrelid::regclass::text = any (e2_tables || e3_tables)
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
      message = 'earn1d: E2 or E3 is not as reviewed: the triggers (' || mismatch || '); nothing applied';
  end if;
  select string_agg(expected.name, ', ' order by expected.name) into mismatch
    from (values
      ('partner.agreement_acceptances', '0f8b0558effe7baaef7e381de949901b'),
      ('partner.agreement_versions', '6501d370a597aba5f62b09647b8e4e20'),
      ('partner.categories', '34b331850ffdc5064f3a5ec56a1b90b4'),
      ('partner.commands', 'faa584e72f39a851b17b34a98fc076cb'),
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
      ('partner.settings', '832cdc1f5fe5c5f271473093c16e0292')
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
      message = 'earn1d: E2 or E3 is not as reviewed: row level security, the policy or the privileges of ' || mismatch
        || '; nothing applied';
  end if;
  if (select string_agg(class_row.relname || '.' || attribute_row.attname, ' '
                        order by class_row.relname collate "C", attribute_row.attname collate "C")
        from pg_attribute attribute_row
        join pg_class class_row on class_row.oid = attribute_row.attrelid
       where class_row.oid::regclass::text = any (e3_tables) and attribute_row.attnum > 0
         and not attribute_row.attisdropped and not attribute_row.attnotnull)
     is distinct from 'lead_status_history.changed_by_account_id lead_status_history.from_status leads.contact_email '
                      || 'leads.created_by_account_id leads.facility_id leads.linked_at leads.linked_by_account_id '
                      || 'leads.name_key leads.organization_application_id leads.organization_id leads.phone_digits '
                      || 'services.commission_type services.default_commission_value services.product_code'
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
      message = 'earn1d: E2 or E3 is not as reviewed: the columns that may be null or the generated columns; '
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
       'search_path=pg_catalog, pg_temp')
    ) expected(signature, body_md5, security_definer, volatility, settings)
   where not exists (select 1 from pg_proc proc
                      where proc.oid = to_regprocedure(expected.signature) and md5(proc.prosrc) = expected.body_md5
                        and proc.prosecdef = expected.security_definer
                        and proc.provolatile::text = expected.volatility
                        and coalesce(array_to_string(proc.proconfig, chr(10)), '') = expected.settings);
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = 'earn1d: these functions are missing or not as 0001-0164 left them (body, SECURITY DEFINER, volatility '
        || 'or search_path): ' || mismatch || '; nothing applied';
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
      message = 'earn1d: the audit constraints or the platform audit trigger are not as reviewed: ' || mismatch
        || '; nothing applied';
  end if;
  select string_agg(wanted.relation || '.' || wanted.column_name, ', ' order by wanted.relation, wanted.column_name)
    into mismatch
    from (values
      ('auth.accounts', 'id', 'uuid'), ('auth.accounts', 'email', 'text'),
      ('audit.events', 'correlation_id', 'text'), ('audit.events', 'actor_type', 'text'),
      ('audit.events', 'actor_subject', 'text'), ('audit.events', 'actor_account_id', 'uuid'),
      ('audit.events', 'action', 'text'), ('audit.events', 'outcome', 'text'),
      ('audit.events', 'resource_type', 'text'), ('audit.events', 'resource_id', 'text'),
      ('audit.events', 'purpose_of_use', 'text'), ('audit.events', 'provenance', 'text'),
      ('audit.events', 'source_system', 'text'), ('audit.events', 'details', 'jsonb')
    ) wanted(relation, column_name, type_name)
   where not exists (select 1 from pg_attribute attribute_row
                      where attribute_row.attrelid = to_regclass(wanted.relation)
                        and attribute_row.attname = wanted.column_name and attribute_row.attnum > 0
                        and not attribute_row.attisdropped
                        and format_type(attribute_row.atttypid, attribute_row.atttypmod) = wanted.type_name);
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = 'earn1d: these columns are missing or of another type: ' || mismatch || '; nothing applied';
  end if;

  -- e. Privileges: admin_member_create and member_invite read auth.accounts (EMAIL_IN_USE), and the writes audit
  -- through partner.audit as their owner.
  if not has_table_privilege(applier, 'auth.accounts', 'SELECT')
     or not has_table_privilege(applier, 'audit.events', 'INSERT') then
    raise exception using errcode = '42501',
      message = format('earn1d: %s may not read auth.accounts or insert into audit.events; nothing applied',
        current_user);
  end if;

  -- What step 3 compares: schema partner as it was, the grants of the five functions replaced here, and this
  -- transaction's own row counters (inserted, updated, deleted; kept while track_counts is on, PostgreSQL's default)
  -- for the shared and partner tables this file must not write.
  select namespace.nspowner::text || ' ' || coalesce(namespace.nspacl::text, '') into schema_before
    from pg_namespace namespace where namespace.nspname = 'partner';
  select string_agg(proc.oid::regprocedure::text || ' ' || coalesce(proc.proacl::text, ''), ', '
                    order by proc.oid::regprocedure::text)
    into replaced_acl_before
    from pg_proc proc where proc.oid::regprocedure::text = any (replaced_functions);
  select array_agg(counter.value order by watched.position, counter.kind) into shared_writes
    from unnest(array['audit.events', 'auth.accounts', 'partner.members', 'partner.member_parent_history',
                      'partner.invitations', 'partner.services', 'partner.leads', 'partner.events',
                      'partner.commands']) with ordinality watched(name, position)
   cross join lateral (values (1, pg_stat_get_xact_tuples_inserted(watched.name::regclass)),
                              (2, pg_stat_get_xact_tuples_updated(watched.name::regclass)),
                              (3, pg_stat_get_xact_tuples_deleted(watched.name::regclass))) counter(kind, value);

  -- 2. T1-T5, the guard and the triggers, row level security, F1, the replacements, F2 and the grants.
  -- Every statement runs under the fixed search_path set above and names its schema.
  -- T1 partner.commission_rules (never deleted; commission_rules_guard below). Its unique key is contract 5.4's, and
  -- its index serves resolve_rate (member, service and scope, then the effective day).
  create table partner.commission_rules (
    id uuid not null default gen_random_uuid(),
    member_id uuid not null,
    service_id uuid not null,
    commission_type text not null,
    commission_value bigint not null,
    rule_scope text not null,
    effective_from date not null,
    status text not null default 'active',
    created_by_account_id uuid,
    row_version bigint not null default 1,
    created_at timestamptz not null default clock_timestamp(),
    updated_at timestamptz not null default clock_timestamp(),
    constraint commission_rules_pkey primary key (id),
    constraint commission_rules_member_id_fkey foreign key (member_id) references partner.members (id)
      on delete restrict,
    constraint commission_rules_service_id_fkey foreign key (service_id) references partner.services (id)
      on delete restrict,
    constraint commission_rules_member_service_scope_from_key unique (member_id, service_id, rule_scope, effective_from),
    constraint commission_rules_commission_type_ck check (commission_type in ('percentage', 'fixed')),
    constraint commission_rules_value_ck check (commission_value >= 0
      and (commission_type <> 'percentage' or commission_value <= 10000)),
    constraint commission_rules_rule_scope_ck check (rule_scope in ('direct', 'override')),
    constraint commission_rules_status_ck check (status in ('active', 'inactive')),
    constraint commission_rules_row_version_ck check (row_version > 0)
  );
  comment on table partner.commission_rules is
    'EARN-1 E4: the commission rates of each member and service, direct or override, from a Lagos day on (contract '
    '5.4). Never deleted; a rule is set inactive instead. Only the partner functions read and write it, as its owner.';

  -- T2 partner.commission_rule_revisions (append-only): one row per save of a rule. Revision 1 has no before (the
  -- create), every later one has one; both sides hold exactly the five keys of contract 5.4.
  create table partner.commission_rule_revisions (
    id uuid not null default gen_random_uuid(),
    rule_id uuid not null,
    revision integer not null,
    before jsonb,
    after jsonb not null,
    changed_by_account_id uuid,
    created_at timestamptz not null default clock_timestamp(),
    constraint commission_rule_revisions_pkey primary key (id),
    constraint commission_rule_revisions_rule_id_fkey foreign key (rule_id) references partner.commission_rules (id)
      on delete restrict,
    constraint commission_rule_revisions_rule_revision_key unique (rule_id, revision),
    constraint commission_rule_revisions_revision_ck check (revision > 0 and (revision = 1) = (before is null)),
    constraint commission_rule_revisions_before_ck check (before is null or (jsonb_typeof(before) = 'object'
      and before ?& array['commissionType', 'commissionValue', 'ruleScope', 'effectiveFrom', 'status']
      and before - array['commissionType', 'commissionValue', 'ruleScope', 'effectiveFrom', 'status'] = '{}'::jsonb)),
    constraint commission_rule_revisions_after_ck check (jsonb_typeof(after) = 'object'
      and after ?& array['commissionType', 'commissionValue', 'ruleScope', 'effectiveFrom', 'status']
      and after - array['commissionType', 'commissionValue', 'ruleScope', 'effectiveFrom', 'status'] = '{}'::jsonb)
  );
  comment on table partner.commission_rule_revisions is
    'EARN-1 E4: every save of a commission rule, its rate before and after. Append-only. Only the partner functions '
    'read and write it, as its owner.';

  -- T3 partner.transactions (append-only): a payment Health ID received for a lead's service. member_id is the lead's
  -- member when it was recorded. Each carries its recorder and the preview hash it was checked against (nothing is
  -- imported, Q-O8 A).
  create table partner.transactions (
    id uuid not null default gen_random_uuid(),
    lead_id uuid not null,
    service_id uuid not null,
    member_id uuid not null,
    description text not null,
    amount_kobo bigint not null,
    currency text not null default 'NGN',
    transaction_date date not null,
    reference text,
    notes text not null default '',
    source text not null,
    preview_sha256 text,
    recorded_by_account_id uuid,
    created_at timestamptz not null default clock_timestamp(),
    constraint transactions_pkey primary key (id),
    constraint transactions_lead_id_fkey foreign key (lead_id) references partner.leads (id) on delete restrict,
    constraint transactions_service_id_fkey foreign key (service_id) references partner.services (id)
      on delete restrict,
    constraint transactions_member_id_fkey foreign key (member_id) references partner.members (id) on delete restrict,
    constraint transactions_description_ck check (btrim(description) <> '' and description = btrim(description)
      and length(description) <= 200),
    constraint transactions_amount_ck check (amount_kobo > 0),
    constraint transactions_currency_ck check (currency = 'NGN'),
    constraint transactions_reference_ck check (reference is null or (btrim(reference) <> ''
      and reference = btrim(reference) and length(reference) <= 200)),
    constraint transactions_notes_ck check (notes = btrim(notes) and length(notes) <= 2000),
    constraint transactions_source_value_ck check (source = 'manual'),
    constraint transactions_preview_sha256_ck check (preview_sha256 is null or preview_sha256 ~ '^[0-9a-f]{64}$'),
    constraint transactions_source_ck check (recorded_by_account_id is not null and preview_sha256 is not null)
  );
  create unique index transactions_reference_uq on partner.transactions (reference) where reference is not null;
  create index transactions_lead_idx on partner.transactions (lead_id);
  create index transactions_member_idx on partner.transactions (member_id, transaction_date);
  create index transactions_date_idx on partner.transactions (transaction_date);
  comment on table partner.transactions is
    'EARN-1 E4: the payments Health ID received for a lead''s service, each with the member the lead had when it was '
    'recorded (contract 5.4). Append-only. Only the partner functions read and write it, as its owner.';

  -- T4 partner.commissions (append-only): what a transaction earned each beneficiary, its rate and amount frozen.
  create table partner.commissions (
    id uuid not null default gen_random_uuid(),
    transaction_id uuid not null,
    member_id uuid not null,
    earning_kind text not null,
    commission_type text not null,
    commission_value bigint not null,
    commission_amount_kobo bigint not null,
    source text not null,
    created_at timestamptz not null default clock_timestamp(),
    constraint commissions_pkey primary key (id),
    constraint commissions_transaction_id_fkey foreign key (transaction_id) references partner.transactions (id)
      on delete restrict,
    constraint commissions_member_id_fkey foreign key (member_id) references partner.members (id) on delete restrict,
    constraint commissions_transaction_member_kind_key unique (transaction_id, member_id, earning_kind),
    constraint commissions_earning_kind_ck check (earning_kind in ('direct', 'override')),
    constraint commissions_commission_type_ck check (commission_type in ('percentage', 'fixed')),
    constraint commissions_value_ck check (commission_value >= 0),
    constraint commissions_amount_ck check (commission_amount_kobo >= 0),
    constraint commissions_source_ck check (source = 'manual')
  );
  create index commissions_member_idx on partner.commissions (member_id, created_at, id);
  comment on table partner.commissions is
    'EARN-1 E4: the commission each transaction earned its direct member and the override master, with the rate and '
    'the amount frozen at recording. Append-only. Only the partner functions read and write it, as its owner.';

  -- T5 partner.commission_adjustments (append-only): a correction of a commission's earned amount (E5 writes them).
  create table partner.commission_adjustments (
    id uuid not null default gen_random_uuid(),
    commission_id uuid not null,
    amount_kobo bigint not null,
    reason text not null,
    source text not null,
    recorded_by_account_id uuid,
    created_at timestamptz not null default clock_timestamp(),
    constraint commission_adjustments_pkey primary key (id),
    constraint commission_adjustments_commission_id_fkey foreign key (commission_id)
      references partner.commissions (id) on delete restrict,
    constraint commission_adjustments_amount_ck check (amount_kobo <> 0),
    constraint commission_adjustments_reason_ck check (reason = btrim(reason) and length(reason) between 5 and 500),
    constraint commission_adjustments_source_value_ck check (source = 'manual'),
    constraint commission_adjustments_source_ck check (recorded_by_account_id is not null)
  );
  create index commission_adjustments_commission_idx on partner.commission_adjustments (commission_id);
  comment on table partner.commission_adjustments is
    'EARN-1 E4: the adjustments of a commission''s earned amount, each with its reason. Append-only. Only the partner '
    'functions read and write it, as its owner.';

  -- commission_rules_guard (contract 5.4, the backstop: the functions refuse first, with the contract's codes): id,
  -- member, service, scope, creator and creation never change, row_version moves by exactly 1, and an override rule
  -- belongs to a master (member_type never changes, so no row lock is needed). A breach with no contract code is 55000
  -- with the guard's own name.
  create function partner.commission_rules_guard()
  returns trigger
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  begin
    if tg_op = 'UPDATE'
       and (new.id is distinct from old.id
            or new.member_id is distinct from old.member_id
            or new.service_id is distinct from old.service_id
            or new.rule_scope is distinct from old.rule_scope
            or new.created_by_account_id is distinct from old.created_by_account_id
            or new.created_at is distinct from old.created_at
            or new.row_version is distinct from old.row_version + 1) then
      raise exception using errcode = '55000', message = 'PARTNER_COMMISSION_RULE_IMMUTABLE';
    end if;
    if new.rule_scope = 'override'
       and not exists (select 1 from partner.members member_row
                        where member_row.id = new.member_id and member_row.member_type = 'master') then
      raise exception using errcode = 'HP422', message = 'OVERRIDE_REQUIRES_MASTER';
    end if;
    return new;
  end
  $fn$;
  revoke all on function partner.commission_rules_guard() from public;

  -- Row level security on every table: enabled and forced, the owner-relative policy of contract 5.1 (the owner's
  -- name is never written, so a reassigned owner still reads its rows; exact equality, so a member of the owner
  -- reads none), nothing for PUBLIC and no privilege for any other role; and TRUNCATE refused, even to the owner.
  foreach table_name in array e4_tables loop
    execute format('alter table %s enable row level security', table_name);
    execute format('alter table %s force row level security', table_name);
    execute format('revoke all on %s from public', table_name);
    execute format('create policy partner_owner_rows on %s for all '
      || 'using ((select current_user) = (select pg_get_userbyid(c.relowner) from pg_class c where c.oid = %L::regclass)) '
      || 'with check ((select current_user) = (select pg_get_userbyid(c.relowner) from pg_class c '
      || 'where c.oid = %L::regclass))', table_name, table_name, table_name);
    execute format('create trigger no_truncate before truncate on %s for each statement '
      || 'execute function platform.reject_mutation()', table_name);
  end loop;
  -- The rules refuse DELETE (and pass through their guard); the four others are append-only.
  create trigger no_delete before delete on partner.commission_rules
    for each row execute function platform.reject_mutation();
  create trigger commission_rules_guard before insert or update on partner.commission_rules
    for each row execute function partner.commission_rules_guard();
  create trigger append_only before update or delete on partner.commission_rule_revisions
    for each row execute function platform.reject_mutation();
  create trigger append_only before update or delete on partner.transactions
    for each row execute function platform.reject_mutation();
  create trigger append_only before update or delete on partner.commissions
    for each row execute function platform.reject_mutation();
  create trigger append_only before update or delete on partner.commission_adjustments
    for each row execute function platform.reject_mutation();

  -- F1. The helpers of contract 6.1 that these tables are enough for, and three internal ones (no grant on any).
  -- resolve_rate: the active rule with the greatest effective_from on or before the day, for the member, service and
  -- scope (an inactive rule is skipped, so the active one before it applies again); for direct only, without such a
  -- rule, the service's default (rule_id null); an override never falls back. The unique key makes the greatest day
  -- one rule. A null argument answers no row. Statuses of the member and service are the callers' to check.
  create function partner.resolve_rate(member uuid, service uuid, on_day date, scope text)
  returns table (commission_type text, commission_value bigint, rule_id uuid)
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select found_row.commission_type, found_row.commission_value, found_row.rule_id
      from (select rule_row.commission_type, rule_row.commission_value, rule_row.id as rule_id
              from partner.commission_rules rule_row
             where rule_row.member_id = $1 and rule_row.service_id = $2 and rule_row.rule_scope = $4
               and rule_row.status = 'active' and rule_row.effective_from <= $3
             order by rule_row.effective_from desc
             limit 1) found_row
    union all
    select service_row.commission_type, service_row.default_commission_value, null::uuid
      from partner.services service_row
     where $4 = 'direct' and $1 is not null and $3 is not null
       and service_row.id = $2 and service_row.commission_type is not null
       and not exists (select 1 from partner.commission_rules rule_row
                        where rule_row.member_id = $1 and rule_row.service_id = $2 and rule_row.rule_scope = 'direct'
                          and rule_row.status = 'active' and rule_row.effective_from <= $3)
  $fn$;
  revoke all on function partner.resolve_rate(uuid, uuid, date, text) from public;

  -- commission_balance (contract 5.6): a commission's earned amount (its original plus its adjustments), what is
  -- allocated to it, what is outstanding and its payment status. A stand-in, exact while no payment table exists
  -- (allocated 0); E5 replaces it (CREATE OR REPLACE, the same signature and columns) with the allocations of payments
  -- not reversed, so every figure built on it follows. No row for an unknown id.
  create function partner.commission_balance(commission uuid)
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
                   0::bigint as allocated_kobo
              from partner.commissions commission_row
             where commission_row.id = $1) balance
  $fn$;
  revoke all on function partner.commission_balance(uuid) from public;

  -- rule_json: a rule as RuleRow (contract 10), built in one place so first answers, replays, lists and the
  -- revisions' before and after (RuleRow without its ids, names and version) agree. Null for an unknown id.
  create function partner.rule_json(rule uuid)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_rule jsonb;
  begin
    select jsonb_build_object(
             'id', rule_row.id, 'memberId', rule_row.member_id, 'memberName', member_row.full_name,
             'serviceId', rule_row.service_id, 'serviceName', service_row.name, 'ruleScope', rule_row.rule_scope,
             'commissionType', rule_row.commission_type, 'commissionValue', rule_row.commission_value,
             'effectiveFrom', to_char(rule_row.effective_from, 'YYYY-MM-DD'), 'status', rule_row.status,
             'rowVersion', rule_row.row_version)
      into v_rule
      from partner.commission_rules rule_row
      join partner.members member_row on member_row.id = rule_row.member_id
      join partner.services service_row on service_row.id = rule_row.service_id
     where rule_row.id = $1;
    return v_rule;
  end
  $fn$;
  revoke all on function partner.rule_json(uuid) from public;

  -- lead_moved: whether a lead has left a viewer's view (contract 4.4), the one rule of every row that shows a lead
  -- (transaction_json and earning_json here, E5's payment_json). True only with a viewer, when the lead's member as it
  -- is now is not the viewer and its parent on the Lagos day of reading (override_beneficiary, from the parent
  -- history) is not the viewer either. Keyed on the lead, never on a transaction's or a commission's member: an
  -- agent's move, an agent made independent and an admin's reassignment of the lead all count, and a move or a
  -- reassignment back names the lead again. False without a viewer and for an unknown lead.
  create function partner.lead_moved(lead uuid, viewer uuid)
  returns boolean
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  begin
    return $2 is not null
           and coalesce((select lead_row.member_id <> $2
                                and partner.override_beneficiary(lead_row.member_id,
                                      partner.lagos_day(clock_timestamp())) is distinct from $2
                           from partner.leads lead_row
                          where lead_row.id = $1), false);
  end
  $fn$;
  revoke all on function partner.lead_moved(uuid, uuid) from public;

  -- transaction_json: a transaction as TransactionRow (contract 9), or as AdminTransactionRow for the admin functions
  -- (its notes, source, recorder, preview hash, creation and commissions, direct first). Never the notes, the recorder
  -- or the hash without admin_view (contract 6.3). With a viewer (a partner's read; contract 4.4) the row is moved
  -- when lead_moved says so: then leadId, leadName, description and reference are null (an admin types the last two
  -- and may name the facility there), and the rest of the row stays. Without a viewer (the admin functions) moved is
  -- false. Null for an unknown id.
  create function partner.transaction_json(transaction uuid, admin_view boolean, viewer uuid default null)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_transaction jsonb;
  begin
    select jsonb_build_object(
             'id', transaction_row.id, 'transactionDate', to_char(transaction_row.transaction_date, 'YYYY-MM-DD'),
             'leadId', case when view_row.moved then null else transaction_row.lead_id end,
             'leadName', case when view_row.moved then null else lead_row.name end, 'moved', view_row.moved,
             'serviceId', transaction_row.service_id,
             'serviceName', service_row.name, 'memberId', transaction_row.member_id,
             'description', case when view_row.moved then null else transaction_row.description end,
             'amountKobo', transaction_row.amount_kobo,
             'reference', case when view_row.moved then null else transaction_row.reference end)
           || case when $2 then jsonb_build_object(
                'notes', transaction_row.notes, 'source', transaction_row.source,
                'recordedByAccountId', transaction_row.recorded_by_account_id,
                'previewSha256', transaction_row.preview_sha256,
                'createdAt', to_char(transaction_row.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
                'commissions', coalesce((
                  select jsonb_agg(jsonb_build_object('id', commission_row.id, 'memberId', commission_row.member_id,
                                                      'earningKind', commission_row.earning_kind,
                                                      'commissionAmountKobo', commission_row.commission_amount_kobo)
                                   order by commission_row.earning_kind = 'override', commission_row.id)
                    from partner.commissions commission_row
                   where commission_row.transaction_id = transaction_row.id), '[]'::jsonb))
              else '{}'::jsonb end
      into v_transaction
      from partner.transactions transaction_row
      join partner.leads lead_row on lead_row.id = transaction_row.lead_id
      join partner.services service_row on service_row.id = transaction_row.service_id
      cross join lateral (select partner.lead_moved(lead_row.id, $3) as moved) view_row
     where transaction_row.id = $1;
    return v_transaction;
  end
  $fn$;
  revoke all on function partner.transaction_json(uuid, boolean, uuid) from public;

  -- earning_json: a commission as EarningRow (contract 9), its balance from commission_balance (so E5's replacement
  -- of it reaches every answer), adjustmentsKobo the sum of its adjustments (0 when none); with with_member also its
  -- beneficiary's id and name (the admin list's EarningRow & {memberId, memberName}). With a viewer (a partner's
  -- read; contract 4.4) the row is moved when lead_moved says so: leadId and leadName null, the rest kept. Without a
  -- viewer (lead_commissions, whose lead is in view, and the admin functions) moved is false. Null for an unknown id.
  create function partner.earning_json(commission uuid, with_member boolean, viewer uuid default null)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_earning jsonb;
  begin
    select jsonb_build_object(
             'commissionId', commission_row.id, 'transactionId', transaction_row.id,
             'transactionDate', to_char(transaction_row.transaction_date, 'YYYY-MM-DD'),
             'leadId', case when view_row.moved then null else transaction_row.lead_id end,
             'leadName', case when view_row.moved then null else lead_row.name end, 'moved', view_row.moved,
             'serviceId', transaction_row.service_id, 'serviceName', service_row.name,
             'earningKind', commission_row.earning_kind,
             'rate', jsonb_build_object('commissionType', commission_row.commission_type,
                                        'commissionValue', commission_row.commission_value),
             'originalKobo', commission_row.commission_amount_kobo,
             'adjustmentsKobo', coalesce((select sum(adjustment_row.amount_kobo)
                                            from partner.commission_adjustments adjustment_row
                                           where adjustment_row.commission_id = commission_row.id), 0),
             'earnedKobo', balance.earned_kobo, 'allocatedKobo', balance.allocated_kobo,
             'outstandingKobo', balance.outstanding_kobo, 'paymentStatus', balance.payment_status,
             'createdAt', to_char(commission_row.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'))
           || case when $2 then jsonb_build_object('memberId', commission_row.member_id,
                                                    'memberName', member_row.full_name)
              else '{}'::jsonb end
      into v_earning
      from partner.commissions commission_row
      join partner.transactions transaction_row on transaction_row.id = commission_row.transaction_id
      join partner.leads lead_row on lead_row.id = transaction_row.lead_id
      join partner.services service_row on service_row.id = transaction_row.service_id
      join partner.members member_row on member_row.id = commission_row.member_id
      cross join lateral partner.commission_balance(commission_row.id) balance
      cross join lateral (select partner.lead_moved(lead_row.id, $3) as moved) view_row
     where commission_row.id = $1;
    return v_earning;
  end
  $fn$;
  revoke all on function partner.earning_json(uuid, boolean, uuid) from public;

  -- compute_commissions (contract 6.4, admin_preview): the rows a transaction would earn and their hash, shared by the
  -- preview and the record. Refusals in this order, nothing written: the lead unknown, the day after Lagos today, the
  -- service not among the lead's or not active (or unknown), the lead's member (read now) not active, no direct rate.
  -- The override goes to the member's master on that day (override_beneficiary, from the history), whatever that
  -- master's status now (Q-O9 A), when it has an override rule for the service on the day. A percentage row is
  -- (amount * bp + 5000) / 10000 in integer arithmetic (round half away from zero; computed in numeric, which never
  -- overflows and gives the same results); a fixed row is its value. The two rows above the amount refuse (equal is
  -- allowed). The hash is over the document of contract 6.4 (rows direct then override, no names: names change).
  create function partner.compute_commissions(lead uuid, service uuid, amount_kobo bigint, on_day date)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_member uuid;
    v_beneficiary uuid;
    v_direct record;
    v_override record;
    v_direct_kobo bigint;
    v_override_kobo bigint;
    v_rows jsonb;
    v_document jsonb;
  begin
    select lead_row.member_id into v_member from partner.leads lead_row where lead_row.id = $1;
    if not found then
      raise exception using errcode = 'HP404', message = 'LEAD_NOT_FOUND';
    end if;
    if $4 > partner.lagos_day(clock_timestamp()) then
      raise exception using errcode = 'HP422', message = 'DATE_IN_FUTURE', detail = '{"field": "transactionDate"}';
    end if;
    if not exists (select 1 from partner.lead_services link_row
                     join partner.services service_row on service_row.id = link_row.service_id
                    where link_row.lead_id = $1 and link_row.service_id = $2 and service_row.status = 'active') then
      raise exception using errcode = 'HP422', message = 'SERVICE_NOT_ON_LEAD', detail = '{"field": "serviceId"}';
    end if;
    if not exists (select 1 from partner.members member_row
                    where member_row.id = v_member and member_row.status = 'active') then
      raise exception using errcode = 'HP422', message = 'MEMBER_INACTIVE';
    end if;
    select rate.commission_type, rate.commission_value into v_direct
      from partner.resolve_rate(v_member, $2, $4, 'direct') rate;
    if not found then
      raise exception using errcode = 'HP422', message = 'NO_DIRECT_RATE';
    end if;
    v_direct_kobo := case when v_direct.commission_type = 'percentage'
                          then div($3::numeric * v_direct.commission_value + 5000, 10000)::bigint
                          else v_direct.commission_value end;
    v_beneficiary := partner.override_beneficiary(v_member, $4);
    if v_beneficiary is not null then
      select rate.commission_type, rate.commission_value into v_override
        from partner.resolve_rate(v_beneficiary, $2, $4, 'override') rate;
      if found then
        v_override_kobo := case when v_override.commission_type = 'percentage'
                                then div($3::numeric * v_override.commission_value + 5000, 10000)::bigint
                                else v_override.commission_value end;
      end if;
    end if;
    if v_direct_kobo::numeric + coalesce(v_override_kobo, 0) > $3 then
      raise exception using errcode = 'HP422', message = 'COMMISSION_TOTAL_EXCEEDS_AMOUNT';
    end if;
    v_rows := jsonb_build_array(jsonb_build_object('memberId', v_member, 'earningKind', 'direct',
                                                   'commissionType', v_direct.commission_type,
                                                   'commissionValue', v_direct.commission_value,
                                                   'commissionAmountKobo', v_direct_kobo))
              || case when v_override_kobo is null then '[]'::jsonb
                      else jsonb_build_array(jsonb_build_object('memberId', v_beneficiary, 'earningKind', 'override',
                                                                'commissionType', v_override.commission_type,
                                                                'commissionValue', v_override.commission_value,
                                                                'commissionAmountKobo', v_override_kobo)) end;
    v_document := jsonb_build_object('leadId', $1, 'serviceId', $2, 'amountKobo', $3,
                                     'transactionDate', to_char($4, 'YYYY-MM-DD'), 'rows', v_rows);
    return jsonb_build_object(
      'rows', (select jsonb_agg(preview_row.value || jsonb_build_object('memberName', member_row.full_name)
                                order by preview_row.position)
                 from jsonb_array_elements(v_rows) with ordinality preview_row(value, position)
                 join partner.members member_row on member_row.id = (preview_row.value->>'memberId')::uuid),
      'totalKobo', v_direct_kobo + coalesce(v_override_kobo, 0),
      'previewSha256', encode(sha256(convert_to(v_document::text, 'UTF8')), 'hex'));
  end
  $fn$;
  revoke all on function partner.compute_commissions(uuid, uuid, bigint, date) from public;

  -- validate_rates (contract 6.1), replacing E2's stand-in (its body pinned in step 1c; CREATE OR REPLACE keeps the
  -- signature, the owner and the ACL, which is empty). For every member with a parent on a day d, every service, and
  -- every d in {Lagos today} and every rule's effective_from and every member_parent_history.valid_from: the member's
  -- direct percentage plus its parent's override percentage on d above 10000 bp is HP422 RATE_TOTAL_EXCEEDS_100, an
  -- inactive historical parent included; only percentages count (a fixed amount is checked per transaction by
  -- COMMISSION_TOTAL_EXCEEDS_AMOUNT). Read as date ranges: the parent (the latest history row of each day, as
  -- override_beneficiary reads it), the direct rate (each active direct rule up to the next one, and the service
  -- default before the first) and the override rate are step functions that change only on a rule's effective_from or
  -- a valid_from, so the first day of any overlap of the three is one of those days, and every such day lies in some
  -- overlap checked: the same violations as reading every day of the set, without a loop. The first violation is
  -- named in the detail. Callers hold the ledger lock.
  create or replace function partner.validate_rates()
  returns void
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_violation record;
  begin
    with parent_days as (
      select distinct on (history_row.member_id, history_row.valid_from)
             history_row.member_id, history_row.valid_from, history_row.parent_member_id
        from partner.member_parent_history history_row
       order by history_row.member_id, history_row.valid_from, history_row.created_at desc, history_row.id desc),
    parents as (
      select parent_day.member_id, parent_day.parent_member_id,
             daterange(parent_day.valid_from,
                       lead(parent_day.valid_from) over (partition by parent_day.member_id
                                                         order by parent_day.valid_from)) as span
        from parent_days parent_day),
    directs as (
      select rule_row.member_id, rule_row.service_id, rule_row.commission_type, rule_row.commission_value,
             daterange(rule_row.effective_from,
                       lead(rule_row.effective_from) over (partition by rule_row.member_id, rule_row.service_id
                                                           order by rule_row.effective_from)) as span
        from partner.commission_rules rule_row
       where rule_row.rule_scope = 'direct' and rule_row.status = 'active'
      union all
      select agent_row.member_id, service_row.id, service_row.commission_type, service_row.default_commission_value,
             daterange(null, (select min(rule_row.effective_from) from partner.commission_rules rule_row
                               where rule_row.member_id = agent_row.member_id and rule_row.service_id = service_row.id
                                 and rule_row.rule_scope = 'direct' and rule_row.status = 'active'))
        from (select distinct parent_row.member_id from parents parent_row
               where parent_row.parent_member_id is not null) agent_row
       cross join partner.services service_row
       where service_row.commission_type is not null),
    overrides as (
      select rule_row.member_id, rule_row.service_id, rule_row.commission_type, rule_row.commission_value,
             daterange(rule_row.effective_from,
                       lead(rule_row.effective_from) over (partition by rule_row.member_id, rule_row.service_id
                                                           order by rule_row.effective_from)) as span
        from partner.commission_rules rule_row
       where rule_row.rule_scope = 'override' and rule_row.status = 'active')
    select parent_row.member_id, direct_row.service_id,
           lower(parent_row.span * direct_row.span * override_row.span) as on_day
      into v_violation
      from parents parent_row
      join directs direct_row on direct_row.member_id = parent_row.member_id
                             and direct_row.commission_type = 'percentage'
      join overrides override_row on override_row.member_id = parent_row.parent_member_id
                                 and override_row.service_id = direct_row.service_id
                                 and override_row.commission_type = 'percentage'
     where parent_row.parent_member_id is not null
       and not isempty(parent_row.span * direct_row.span * override_row.span)
       and direct_row.commission_value + override_row.commission_value > 10000
     order by 1, 2, 3
     limit 1;
    if found then
      raise exception using errcode = 'HP422', message = 'RATE_TOTAL_EXCEEDS_100',
        detail = jsonb_build_object('memberId', v_violation.member_id, 'serviceId', v_violation.service_id,
                                    'onDay', to_char(v_violation.on_day, 'YYYY-MM-DD'))::text;
    end if;
  end
  $fn$;

  -- member_totals (contract 5.6), replacing E3's (its body pinned in step 1c; CREATE OR REPLACE keeps the signature,
  -- the columns, the owner and the ACL): earned is the sum of the member's commissions and their adjustments; paid
  -- is 0 and outstanding equals earned, exact while no payment table exists; facilities and onboarded as E3 counts
  -- them. E5 replaces it again (paid, outstanding).
  create or replace function partner.member_totals(member uuid)
  returns table (earned_kobo bigint, paid_kobo bigint, outstanding_kobo bigint, facilities integer, onboarded integer)
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select totals.earned_kobo, 0::bigint, totals.earned_kobo,
           (select count(*)::integer from partner.leads lead_row where lead_row.member_id = $1),
           (select count(*)::integer from partner.leads lead_row
             where lead_row.member_id = $1 and lead_row.onboarding_status = 'onboarded')
      from (select (coalesce((select sum(commission_row.commission_amount_kobo) from partner.commissions commission_row
                               where commission_row.member_id = $1), 0)
                    + coalesce((select sum(adjustment_row.amount_kobo)
                                  from partner.commission_adjustments adjustment_row
                                  join partner.commissions commission_row
                                    on commission_row.id = adjustment_row.commission_id
                                 where commission_row.member_id = $1), 0))::bigint as earned_kobo) totals
  $fn$;

  -- lead_commissions, replacing E3's stand-in (its body pinned in step 1c): the lead's commissions as EarningRow,
  -- only member's when member is not null (lead_get passes the caller: a master sees its override rows on an agent's
  -- lead, never the agent's direct row; admin_lead_get passes null), newest transaction first. It passes no viewer to
  -- earning_json: the lead is in the caller's view (lead_get answers 404 otherwise). lead_get and admin_lead_get are
  -- not replaced.
  create or replace function partner.lead_commissions(lead uuid, member uuid)
  returns jsonb
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select coalesce(jsonb_agg(partner.earning_json(commission_row.id, false)
                              order by transaction_row.transaction_date desc, commission_row.created_at desc,
                                       commission_row.id desc), '[]'::jsonb)
      from partner.commissions commission_row
      join partner.transactions transaction_row on transaction_row.id = commission_row.transaction_id
     where transaction_row.lead_id = $1 and ($2 is null or commission_row.member_id = $2)
  $fn$;

  -- 6.4 #33 admin_member_create, replacing E2's (its body pinned in step 1c; CREATE OR REPLACE keeps the signature,
  -- the owner and the grants): E2's body but for initialRule and the audit row's ruleId. initialRule, when given and
  -- not JSON null, is exactly {serviceId, directPercentBasisPoints} (an integer 0-10000), else 400 (initialRule for
  -- its shape, initialRule.serviceId or initialRule.directPercentBasisPoints for a value); its service unknown is
  -- 404, nothing written (an inactive service is allowed, as for admin_rules_save). It writes a direct percentage
  -- rule effective on the member's joined day (Lagos today), by the admin, and its first revision, before E2's
  -- validate_rates call (a total above 100% rolls the member, the rule and the invitation back), and the event
  -- rule.saved. Returns the internal envelope.
  create or replace function partner.admin_member_create(requested_member jsonb, requested_invitation_id uuid,
    requested_token_hmac text, requested_code_hmac text, requested_hmac_key_version text, requested_qa_only boolean,
    requested_key text, requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.manage');
    v_body jsonb := $1;
    v_member uuid;
    v_parent uuid;
    v_email text;
    v_type text;
    v_is_qa boolean := false;
    v_field text;
    v_limit integer;
    v_invitation partner.invitations;
    v_rule jsonb;
    v_service uuid;
    v_rule_id uuid;
  begin
    v_member := partner.command_replay($7, $8, 'admin.partner.member.create');
    if v_member is not null then
      select invitation_row.* into v_invitation from partner.invitations invitation_row
       where invitation_row.member_id = v_member and invitation_row.send_count = 1;
      return jsonb_build_object('body', jsonb_build_object('id', v_member, 'invitationId', v_invitation.id,
        'invitationSent', v_invitation.last_sent_at is not null, 'replayed', true), 'notify', null);
    end if;
    if v_body is null or jsonb_typeof(v_body) <> 'object' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "member"}';
    end if;
    select body_key into v_field from jsonb_object_keys(v_body) body_key
     where body_key not in ('fullName', 'email', 'phone', 'memberType', 'parentMemberId', 'state', 'city', 'address',
                            'notes', 'isQa', 'initialRule')
     order by body_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    for v_field, v_limit in
      select wanted.name, wanted.max_length
        from (values ('fullName', 200), ('email', 254), ('phone', 40), ('state', 100), ('city', 100),
                     ('address', 500), ('notes', 2000)) wanted(name, max_length)
    loop
      if (v_field in ('fullName', 'email') and not v_body ? v_field)
         or (v_body ? v_field and (jsonb_typeof(v_body->v_field) <> 'string'
                                   or length(btrim(v_body->>v_field)) > v_limit))
         or (v_field = 'fullName' and btrim(v_body->>v_field) = '') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    v_email := partner.normalize_email(v_body->>'email');
    if length(v_email) < 3 or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "email"}';
    end if;
    if jsonb_typeof(v_body->'memberType') is distinct from 'string' or v_body->>'memberType' not in ('master', 'field') then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "memberType"}';
    end if;
    v_type := v_body->>'memberType';
    if v_body ? 'parentMemberId' and jsonb_typeof(v_body->'parentMemberId') <> 'null' then
      if jsonb_typeof(v_body->'parentMemberId') <> 'string'
         or v_body->>'parentMemberId' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "parentMemberId"}';
      end if;
      v_parent := (v_body->>'parentMemberId')::uuid;
    end if;
    if v_body ? 'isQa' then
      if jsonb_typeof(v_body->'isQa') <> 'boolean' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "isQa"}';
      end if;
      v_is_qa := (v_body->>'isQa')::boolean;
    end if;
    if $6 is null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED';
    end if;
    if $6 and not v_is_qa then
      raise exception using errcode = 'HP503', message = 'PARTNER_UNAVAILABLE';
    end if;
    if v_body ? 'initialRule' and jsonb_typeof(v_body->'initialRule') <> 'null' then
      v_rule := v_body->'initialRule';
      if jsonb_typeof(v_rule) <> 'object' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "initialRule"}';
      end if;
      if not (v_rule ? 'serviceId' and v_rule ? 'directPercentBasisPoints')
         or exists (select 1 from jsonb_object_keys(v_rule) rule_key
                     where rule_key not in ('serviceId', 'directPercentBasisPoints')) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "initialRule"}';
      end if;
      if jsonb_typeof(v_rule->'serviceId') <> 'string'
         or v_rule->>'serviceId' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = '{"field": "initialRule.serviceId"}';
      end if;
      if jsonb_typeof(v_rule->'directPercentBasisPoints') <> 'number'
         or (v_rule->>'directPercentBasisPoints')::numeric < 0
         or (v_rule->>'directPercentBasisPoints')::numeric > 10000
         or (v_rule->>'directPercentBasisPoints')::numeric <> trunc((v_rule->>'directPercentBasisPoints')::numeric) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = '{"field": "initialRule.directPercentBasisPoints"}';
      end if;
      v_service := (v_rule->>'serviceId')::uuid;
    end if;
    if v_type = 'master' and v_parent is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "parentMemberId"}';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-ledger', 0));
    if v_parent is not null
       and not exists (select 1 from partner.members parent_row
                        where parent_row.id = v_parent and parent_row.member_type = 'master'
                          and parent_row.status = 'active' and parent_row.is_qa = v_is_qa) then
      raise exception using errcode = 'HP422', message = 'PARENT_NOT_ACTIVE_MASTER';
    end if;
    if v_is_qa and not identity.sealed_qa_recipient(v_email) then
      raise exception using errcode = 'HP422', message = 'QA_ADDRESS_REQUIRED';
    end if;
    if exists (select 1 from partner.members member_row
                 left join auth.accounts account_row on account_row.id = member_row.account_id
                where member_row.email = v_email or lower(btrim(account_row.email)) = v_email) then
      raise exception using errcode = 'HP409', message = 'EMAIL_IN_USE';
    end if;
    if v_rule is not null and not exists (select 1 from partner.services service_row where service_row.id = v_service) then
      raise exception using errcode = 'HP404', message = 'SERVICE_NOT_FOUND';
    end if;
    insert into partner.members as member_row (full_name, email, phone, member_type, parent_member_id, state, city,
      address, notes, is_qa, source, created_by_account_id)
    values (btrim(v_body->>'fullName'), v_email, btrim(coalesce(v_body->>'phone', '')), v_type, v_parent,
      btrim(coalesce(v_body->>'state', '')), btrim(coalesce(v_body->>'city', '')),
      btrim(coalesce(v_body->>'address', '')), btrim(coalesce(v_body->>'notes', '')), v_is_qa, 'manual', v_admin)
    returning member_row.id into v_member;
    insert into partner.member_parent_history (member_id, parent_member_id, valid_from, recorded_by_account_id)
    select member_row.id, member_row.parent_member_id, member_row.joined_on, v_admin
      from partner.members member_row where member_row.id = v_member;
    if v_rule is not null then
      insert into partner.commission_rules as rule_row (member_id, service_id, commission_type, commission_value,
        rule_scope, effective_from, status, created_by_account_id)
      select member_row.id, v_service, 'percentage', (v_rule->>'directPercentBasisPoints')::numeric::bigint, 'direct',
             member_row.joined_on, 'active', v_admin
        from partner.members member_row where member_row.id = v_member
      returning rule_row.id into v_rule_id;
      insert into partner.commission_rule_revisions (rule_id, revision, before, after, changed_by_account_id)
      values (v_rule_id, 1, null,
              partner.rule_json(v_rule_id) - array['id', 'memberId', 'memberName', 'serviceId', 'serviceName', 'rowVersion'],
              v_admin);
    end if;
    perform partner.validate_rates();
    perform partner.record_event('platform', v_admin, null, v_member, 'team', 'member.created', 'member', v_member,
      jsonb_build_object('memberType', v_type, 'parentMemberId', v_parent));
    if v_rule_id is not null then
      perform partner.record_event('platform', v_admin, null, null, 'finance', 'rule.saved', 'rule', v_rule_id,
        jsonb_build_object('created', true, 'revision', 1, 'ruleScope', 'direct', 'status', 'active'));
    end if;
    v_invitation := partner.invitation_issue(v_member, $2, v_admin, null, $3, $4, $5);
    perform partner.audit('admin.partner.member.create', 'success', 'partner-member', v_member,
      jsonb_build_object('partnerMemberId', v_member, 'memberType', v_type, 'isQa', v_is_qa,
        'invitationId', v_invitation.id, 'ruleId', v_rule_id));
    perform partner.command_record($7, $8, 'admin.partner.member.create', v_member);
    return jsonb_build_object(
      'body', jsonb_build_object('id', v_member, 'invitationId', v_invitation.id, 'invitationSent', false,
        'replayed', false),
      'notify', jsonb_build_object('invitationId', v_invitation.id, 'recipient', v_invitation.email,
        'memberType', v_type,
        'expiresAt', to_char(v_invitation.expires_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
        'sendCount', v_invitation.send_count));
  end
  $fn$;

  -- 6.3 #14 member_invite, replacing E2's (its body pinned in step 1c; CREATE OR REPLACE keeps the signature, the
  -- owner and the grants): E2's body with one line added. After the new agent's first history row it calls
  -- validate_rates, under the ledger lock it already holds: when the master's override and a service's default (the
  -- new agent's direct rate, as it has no rule yet) pass 100% together, the invite is HP422 RATE_TOTAL_EXCEEDS_100
  -- and nothing is written (the detail names the agent it would have made, the service and the day). Without the call
  -- the violation would stay and refuse every later admin rate, service and member save. Returns the internal
  -- envelope; a replay sends nothing (notify null).
  create or replace function partner.member_invite(requested_member jsonb, requested_invitation_id uuid,
    requested_token_hmac text, requested_code_hmac text, requested_hmac_key_version text, requested_key text,
    requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.team.invite');
    v_account uuid := platform.current_account_id();
    v_body jsonb := $1;
    v_member uuid;
    v_email text;
    v_field text;
    v_limit integer;
    v_caller_qa boolean;
    v_invitation partner.invitations;
  begin
    v_member := partner.command_replay($6, $7, 'partner.member.invite');
    if v_member is not null then
      select invitation_row.* into v_invitation from partner.invitations invitation_row
       where invitation_row.member_id = v_member and invitation_row.send_count = 1;
      return jsonb_build_object('body', jsonb_build_object('id', v_member, 'invitationId', v_invitation.id,
        'invitationSent', v_invitation.last_sent_at is not null, 'replayed', true), 'notify', null);
    end if;
    if v_body is null or jsonb_typeof(v_body) <> 'object' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "member"}';
    end if;
    select body_key into v_field from jsonb_object_keys(v_body) body_key
     where body_key not in ('fullName', 'email', 'phone', 'state', 'city', 'address') order by body_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    for v_field, v_limit in
      select wanted.name, wanted.max_length
        from (values ('fullName', 200), ('email', 254), ('phone', 40), ('state', 100), ('city', 100),
                     ('address', 500)) wanted(name, max_length)
    loop
      if (v_field in ('fullName', 'email') and not v_body ? v_field)
         or (v_body ? v_field and (jsonb_typeof(v_body->v_field) <> 'string'
                                   or length(btrim(v_body->>v_field)) > v_limit))
         or (v_field = 'fullName' and btrim(v_body->>v_field) = '') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    v_email := partner.normalize_email(v_body->>'email');
    if length(v_email) < 3 or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "email"}';
    end if;
    select member_row.is_qa into v_caller_qa from partner.members member_row where member_row.id = v_caller;
    if v_caller_qa and not identity.sealed_qa_recipient(v_email) then
      raise exception using errcode = 'HP422', message = 'QA_ADDRESS_REQUIRED';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-ledger', 0));
    if exists (select 1 from partner.members member_row
                 left join auth.accounts account_row on account_row.id = member_row.account_id
                where member_row.email = v_email or lower(btrim(account_row.email)) = v_email) then
      raise exception using errcode = 'HP409', message = 'EMAIL_IN_USE';
    end if;
    insert into partner.members as member_row (full_name, email, phone, member_type, parent_member_id, state, city,
      address, is_qa, source, created_by_account_id)
    values (btrim(v_body->>'fullName'), v_email, btrim(coalesce(v_body->>'phone', '')), 'field', v_caller,
      btrim(coalesce(v_body->>'state', '')), btrim(coalesce(v_body->>'city', '')),
      btrim(coalesce(v_body->>'address', '')), v_caller_qa, 'manual', v_account)
    returning member_row.id into v_member;
    insert into partner.member_parent_history (member_id, parent_member_id, valid_from, recorded_by_account_id)
    select member_row.id, member_row.parent_member_id, member_row.joined_on, v_account
      from partner.members member_row where member_row.id = v_member;
    perform partner.validate_rates();
    perform partner.record_event('partner', v_account, v_caller, v_member, 'team', 'member.created', 'member', v_member,
      jsonb_build_object('memberType', 'field', 'parentMemberId', v_caller));
    v_invitation := partner.invitation_issue(v_member, $2, v_account, v_caller, $3, $4, $5);
    perform partner.audit('partner.member.invite', 'success', 'partner-member', v_member,
      jsonb_build_object('partnerMemberId', v_caller, 'memberId', v_member, 'invitationId', v_invitation.id));
    perform partner.command_record($6, $7, 'partner.member.invite', v_member);
    return jsonb_build_object(
      'body', jsonb_build_object('id', v_member, 'invitationId', v_invitation.id, 'invitationSent', false,
        'replayed', false),
      'notify', jsonb_build_object('invitationId', v_invitation.id, 'recipient', v_invitation.email,
        'memberType', 'field',
        'expiresAt', to_char(v_invitation.expires_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
        'sendCount', v_invitation.send_count));
  end
  $fn$;

  -- F2. The entry points, granted to the identity and schema test runtimes (step 2, grants).
  -- 6.3 #24 transactions_list: the transactions of the caller's visible members (contract 4.4: itself and, for a
  -- master, its direct agents, of any status) and those on which the caller earned a commission (an override a master
  -- keeps seeing after its agent moved away; contract 6.3); filters from and to on the transaction day; newest first.
  -- TransactionRow only: never the notes, the recorder or the preview hash. The caller is the viewer, so a row whose
  -- lead has left its view shows as moved, with no lead id, name, description or reference (contract 4.4).
  create function partner.transactions_list(requested_filters jsonb, requested_page integer,
    requested_page_size integer)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.lead.read');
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
      from partner.transactions transaction_row
     where (transaction_row.member_id in (select partner.visible_members(v_caller))
            or exists (select 1 from partner.commissions commission_row
                        where commission_row.transaction_id = transaction_row.id
                          and commission_row.member_id = partner.finance_member(v_caller)))
       and (v_from is null or transaction_row.transaction_date >= v_from)
       and (v_to is null or transaction_row.transaction_date <= v_to);
    select coalesce(jsonb_agg(partner.transaction_json(page_row.id, false, v_caller) order by page_row.ordinal),
                    '[]'::jsonb)
      into v_items
      from (select transaction_row.id,
                   row_number() over (order by transaction_row.transaction_date desc, transaction_row.created_at desc,
                                               transaction_row.id desc) as ordinal
              from partner.transactions transaction_row
             where (transaction_row.member_id in (select partner.visible_members(v_caller))
                    or exists (select 1 from partner.commissions commission_row
                                where commission_row.transaction_id = transaction_row.id
                                  and commission_row.member_id = partner.finance_member(v_caller)))
               and (v_from is null or transaction_row.transaction_date >= v_from)
               and (v_to is null or transaction_row.transaction_date <= v_to)
             order by transaction_row.transaction_date desc, transaction_row.created_at desc, transaction_row.id desc
             limit $3 offset ($2::bigint - 1) * $3) page_row;
    return jsonb_build_object('items', v_items, 'page', $2, 'pageSize', $3, 'total', v_total);
  end
  $fn$;
  revoke all on function partner.transactions_list(jsonb, integer, integer) from public;

  -- 6.4 #40 admin_rules_list: every rule, those of QA members left out unless includeQa; memberId, serviceId,
  -- ruleScope and status; by member name, service name, scope and newest effective day.
  create function partner.admin_rules_list(requested_filters jsonb, requested_page integer,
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
    v_service uuid;
    v_scope text;
    v_status text;
    v_total bigint;
    v_items jsonb;
  begin
    if jsonb_typeof(v_filters) <> 'object' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "filters"}';
    end if;
    select filter_key into v_field from jsonb_object_keys(v_filters) filter_key
     where filter_key not in ('includeQa', 'memberId', 'serviceId', 'ruleScope', 'status')
     order by filter_key limit 1;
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
    foreach v_field in array array['memberId', 'serviceId'] loop
      if v_filters ? v_field then
        if jsonb_typeof(v_filters->v_field) <> 'string'
           or v_filters->>v_field !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
          raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
            detail = jsonb_build_object('field', v_field)::text;
        end if;
        if v_field = 'memberId' then v_member := (v_filters->>v_field)::uuid;
        else v_service := (v_filters->>v_field)::uuid;
        end if;
      end if;
    end loop;
    if v_filters ? 'ruleScope' then
      if jsonb_typeof(v_filters->'ruleScope') <> 'string' or v_filters->>'ruleScope' not in ('direct', 'override') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "ruleScope"}';
      end if;
      v_scope := v_filters->>'ruleScope';
    end if;
    if v_filters ? 'status' then
      if jsonb_typeof(v_filters->'status') <> 'string' or v_filters->>'status' not in ('active', 'inactive') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "status"}';
      end if;
      v_status := v_filters->>'status';
    end if;
    if $2 is null or $2 < 1 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "page"}';
    end if;
    if $3 is null or $3 not between 1 and 200 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "pageSize"}';
    end if;
    select count(*) into v_total
      from partner.commission_rules rule_row
      join partner.members member_row on member_row.id = rule_row.member_id
     where (v_include_qa or not member_row.is_qa)
       and (v_member is null or rule_row.member_id = v_member)
       and (v_service is null or rule_row.service_id = v_service)
       and (v_scope is null or rule_row.rule_scope = v_scope)
       and (v_status is null or rule_row.status = v_status);
    select coalesce(jsonb_agg(partner.rule_json(page_row.id) order by page_row.ordinal), '[]'::jsonb)
      into v_items
      from (select rule_row.id,
                   row_number() over (order by lower(member_row.full_name), member_row.id, lower(service_row.name),
                                               service_row.id, rule_row.rule_scope, rule_row.effective_from desc,
                                               rule_row.id) as ordinal
              from partner.commission_rules rule_row
              join partner.members member_row on member_row.id = rule_row.member_id
              join partner.services service_row on service_row.id = rule_row.service_id
             where (v_include_qa or not member_row.is_qa)
               and (v_member is null or rule_row.member_id = v_member)
               and (v_service is null or rule_row.service_id = v_service)
               and (v_scope is null or rule_row.rule_scope = v_scope)
               and (v_status is null or rule_row.status = v_status)
             order by lower(member_row.full_name), member_row.id, lower(service_row.name), service_row.id,
                      rule_row.rule_scope, rule_row.effective_from desc, rule_row.id
             limit $3 offset ($2::bigint - 1) * $3) page_row;
    return jsonb_build_object('items', v_items, 'page', $2, 'pageSize', $3, 'total', v_total);
  end
  $fn$;
  revoke all on function partner.admin_rules_list(jsonb, integer, integer) from public;

  -- 6.4 #41 admin_rules_save: POST (id and version null) or PATCH of a rule, under the ledger lock, ending with
  -- validate_rates. A create names the member, service and scope, which never change after (5.4); a PATCH names only
  -- the type, value, day and status. Every save writes a revision, even one that changes nothing (6.4), and raises
  -- row_version. A rule for an inactive member or service, and a past or future day, are allowed. A replay of a rule
  -- that no longer exists (only after an undo) is 404.
  create function partner.admin_rules_save(requested_rule_id uuid, requested_rule jsonb, requested_row_version bigint,
    requested_key text, requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.manage');
    v_command text := case when $1 is null then 'admin.partner.rule.create' else 'admin.partner.rule.update' end;
    v_body jsonb := $2;
    v_rule partner.commission_rules%rowtype;
    v_id uuid;
    v_field text;
    v_day date;
    v_type text;
    v_value bigint;
    v_before jsonb;
    v_revision integer;
    -- A revision's before and after are RuleRow without these: its five keys of contract 5.4.
    v_row_only constant text[] := array['id', 'memberId', 'memberName', 'serviceId', 'serviceName', 'rowVersion'];
  begin
    v_id := partner.command_replay($4, $5, v_command);
    if v_id is not null then
      if not exists (select 1 from partner.commission_rules rule_row where rule_row.id = v_id) then
        raise exception using errcode = 'HP404', message = 'RULE_NOT_FOUND';
      end if;
      return partner.rule_json(v_id) || jsonb_build_object('replayed', true);
    end if;
    if v_body is null or jsonb_typeof(v_body) <> 'object' or ($1 is not null and v_body = '{}'::jsonb) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "rule"}';
    end if;
    select body_key into v_field from jsonb_object_keys(v_body) body_key
     where body_key not in ('commissionType', 'commissionValue', 'effectiveFrom', 'status')
       and ($1 is not null or body_key not in ('memberId', 'serviceId', 'ruleScope'))
     order by body_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    if $1 is null then
      foreach v_field in array array['memberId', 'serviceId', 'ruleScope', 'commissionType', 'commissionValue',
                                     'effectiveFrom'] loop
        if not v_body ? v_field then
          raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
            detail = jsonb_build_object('field', v_field)::text;
        end if;
      end loop;
      if $3 is not null then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "rowVersion"}';
      end if;
    end if;
    foreach v_field in array array['memberId', 'serviceId'] loop
      if v_body ? v_field and (jsonb_typeof(v_body->v_field) <> 'string'
                               or v_body->>v_field !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    if v_body ? 'ruleScope' and (jsonb_typeof(v_body->'ruleScope') <> 'string'
                                 or v_body->>'ruleScope' not in ('direct', 'override')) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "ruleScope"}';
    end if;
    if v_body ? 'commissionType' and (jsonb_typeof(v_body->'commissionType') <> 'string'
                                      or v_body->>'commissionType' not in ('percentage', 'fixed')) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "commissionType"}';
    end if;
    if v_body ? 'commissionValue' and (jsonb_typeof(v_body->'commissionValue') <> 'number'
                                       or (v_body->>'commissionValue')::numeric < 0
                                       or (v_body->>'commissionValue')::numeric >= 9007199254740992
                                       or (v_body->>'commissionValue')::numeric
                                          <> trunc((v_body->>'commissionValue')::numeric)) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "commissionValue"}';
    end if;
    if v_body ? 'effectiveFrom' then
      begin
        if jsonb_typeof(v_body->'effectiveFrom') <> 'string'
           or v_body->>'effectiveFrom' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
          raise exception using errcode = '22007';
        end if;
        v_day := (v_body->>'effectiveFrom')::date;
      exception when others then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "effectiveFrom"}';
      end;
    end if;
    if v_body ? 'status' and (jsonb_typeof(v_body->'status') <> 'string'
                              or v_body->>'status' not in ('active', 'inactive')) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "status"}';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-ledger', 0));
    if $1 is null then
      if not exists (select 1 from partner.members member_row where member_row.id = (v_body->>'memberId')::uuid) then
        raise exception using errcode = 'HP404', message = 'MEMBER_NOT_FOUND';
      end if;
      if not exists (select 1 from partner.services service_row where service_row.id = (v_body->>'serviceId')::uuid) then
        raise exception using errcode = 'HP404', message = 'SERVICE_NOT_FOUND';
      end if;
      if v_body->>'ruleScope' = 'override'
         and not exists (select 1 from partner.members member_row
                          where member_row.id = (v_body->>'memberId')::uuid and member_row.member_type = 'master') then
        raise exception using errcode = 'HP422', message = 'OVERRIDE_REQUIRES_MASTER';
      end if;
    else
      -- FOR NO KEY UPDATE: the revision's foreign key check takes FOR KEY SHARE on the rule, which this does not block.
      select rule_row.* into v_rule from partner.commission_rules rule_row
       where rule_row.id = $1 for no key update of rule_row;
      if not found then
        raise exception using errcode = 'HP404', message = 'RULE_NOT_FOUND';
      end if;
      if $3 is null or $3 <> v_rule.row_version then
        raise exception using errcode = 'HP412', message = 'VERSION_CONFLICT';
      end if;
      v_before := partner.rule_json($1) - v_row_only;
    end if;
    v_type := coalesce(v_body->>'commissionType', v_rule.commission_type);
    v_value := coalesce((v_body->>'commissionValue')::numeric::bigint, v_rule.commission_value);
    if v_type = 'percentage' and v_value > 10000 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "commissionValue"}';
    end if;
    begin
      if $1 is null then
        insert into partner.commission_rules as rule_row (member_id, service_id, commission_type, commission_value,
          rule_scope, effective_from, status, created_by_account_id)
        values ((v_body->>'memberId')::uuid, (v_body->>'serviceId')::uuid, v_type, v_value, v_body->>'ruleScope', v_day,
          coalesce(v_body->>'status', 'active'), v_admin)
        returning rule_row.id into v_id;
      else
        update partner.commission_rules rule_row
           set commission_type = v_type, commission_value = v_value,
               effective_from = coalesce(v_day, rule_row.effective_from),
               status = coalesce(v_body->>'status', rule_row.status),
               row_version = rule_row.row_version + 1, updated_at = clock_timestamp()
         where rule_row.id = $1;
        v_id := $1;
      end if;
    exception when unique_violation then
      raise exception using errcode = 'HP409', message = 'RULE_EXISTS';
    end;
    select coalesce(max(revision_row.revision), 0) + 1 into v_revision
      from partner.commission_rule_revisions revision_row where revision_row.rule_id = v_id;
    insert into partner.commission_rule_revisions (rule_id, revision, before, after, changed_by_account_id)
    values (v_id, v_revision, v_before, partner.rule_json(v_id) - v_row_only, v_admin);
    perform partner.validate_rates();
    select rule_row.* into v_rule from partner.commission_rules rule_row where rule_row.id = v_id;
    perform partner.record_event('platform', v_admin, null, null, 'finance', 'rule.saved', 'rule', v_id,
      jsonb_build_object('created', $1 is null, 'revision', v_revision, 'ruleScope', v_rule.rule_scope,
        'status', v_rule.status));
    perform partner.audit(v_command, 'success', 'partner-rule', v_id,
      jsonb_build_object('partnerMemberId', v_rule.member_id, 'ruleId', v_id, 'revision', v_revision,
        'created', $1 is null));
    perform partner.command_record($4, $5, v_command, v_id);
    return partner.rule_json(v_id) || jsonb_build_object('replayed', false);
  end
  $fn$;
  revoke all on function partner.admin_rules_save(uuid, jsonb, bigint, text, text) from public;

  -- 6.4 #42 admin_rule_revisions: every save of a rule, oldest first (a QA member's rule too); an unknown rule is 404.
  create function partner.admin_rule_revisions(requested_rule_id uuid)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.read');
  begin
    if $1 is null or not exists (select 1 from partner.commission_rules rule_row where rule_row.id = $1) then
      raise exception using errcode = 'HP404', message = 'RULE_NOT_FOUND';
    end if;
    return jsonb_build_object('items', coalesce((
      select jsonb_agg(jsonb_build_object('revision', revision_row.revision, 'before', revision_row.before,
                                          'after', revision_row.after,
                                          'changedByAccountId', revision_row.changed_by_account_id,
                                          'createdAt', to_char(revision_row.created_at at time zone 'UTC',
                                                               'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'))
                       order by revision_row.revision)
        from partner.commission_rule_revisions revision_row where revision_row.rule_id = $1), '[]'::jsonb));
  end
  $fn$;
  revoke all on function partner.admin_rule_revisions(uuid) from public;

  -- 6.4 #49 admin_preview: the commission rows a transaction would earn and their hash (compute_commissions, with
  -- its refusals). A read: no lock, no audit row of its own (the request's HTTP row is identity-api's), no event. The
  -- amount is a positive integer below 2^53 (what a JSON number holds exactly).
  create function partner.admin_preview(requested_lead_id uuid, requested_service_id uuid,
    requested_amount_kobo bigint, requested_transaction_date date)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.ledger');
  begin
    if $1 is null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "leadId"}';
    end if;
    if $2 is null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "serviceId"}';
    end if;
    if $3 is null or $3 <= 0 or $3 >= 9007199254740992 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "amountKobo"}';
    end if;
    if $4 is null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "transactionDate"}';
    end if;
    return partner.compute_commissions($1, $2, $3, $4);
  end
  $fn$;
  revoke all on function partner.admin_preview(uuid, uuid, bigint, date) from public;

  -- 6.4 #50 admin_transactions_list: every transaction, those whose member is a QA member left out unless includeQa;
  -- memberId (the transaction's member), leadId, serviceId, from and to on the transaction day, and q (description or
  -- reference, by position, never LIKE); newest first. AdminTransactionRow.
  create function partner.admin_transactions_list(requested_filters jsonb, requested_page integer,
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
    v_lead uuid;
    v_service uuid;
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
     where filter_key not in ('includeQa', 'memberId', 'leadId', 'serviceId', 'from', 'to', 'q')
     order by filter_key limit 1;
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
    foreach v_field in array array['memberId', 'leadId', 'serviceId'] loop
      if v_filters ? v_field then
        if jsonb_typeof(v_filters->v_field) <> 'string'
           or v_filters->>v_field !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
          raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
            detail = jsonb_build_object('field', v_field)::text;
        end if;
        if v_field = 'memberId' then v_member := (v_filters->>v_field)::uuid;
        elsif v_field = 'leadId' then v_lead := (v_filters->>v_field)::uuid;
        else v_service := (v_filters->>v_field)::uuid;
        end if;
      end if;
    end loop;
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
      from partner.transactions transaction_row
      join partner.members member_row on member_row.id = transaction_row.member_id
     where (v_include_qa or not member_row.is_qa)
       and (v_member is null or transaction_row.member_id = v_member)
       and (v_lead is null or transaction_row.lead_id = v_lead)
       and (v_service is null or transaction_row.service_id = v_service)
       and (v_from is null or transaction_row.transaction_date >= v_from)
       and (v_to is null or transaction_row.transaction_date <= v_to)
       and (v_q is null or strpos(lower(transaction_row.description), v_q) > 0
            or strpos(lower(coalesce(transaction_row.reference, '')), v_q) > 0);
    select coalesce(jsonb_agg(partner.transaction_json(page_row.id, true) order by page_row.ordinal), '[]'::jsonb)
      into v_items
      from (select transaction_row.id,
                   row_number() over (order by transaction_row.transaction_date desc, transaction_row.created_at desc,
                                               transaction_row.id desc) as ordinal
              from partner.transactions transaction_row
              join partner.members member_row on member_row.id = transaction_row.member_id
             where (v_include_qa or not member_row.is_qa)
               and (v_member is null or transaction_row.member_id = v_member)
               and (v_lead is null or transaction_row.lead_id = v_lead)
               and (v_service is null or transaction_row.service_id = v_service)
               and (v_from is null or transaction_row.transaction_date >= v_from)
               and (v_to is null or transaction_row.transaction_date <= v_to)
               and (v_q is null or strpos(lower(transaction_row.description), v_q) > 0
                    or strpos(lower(coalesce(transaction_row.reference, '')), v_q) > 0)
             order by transaction_row.transaction_date desc, transaction_row.created_at desc, transaction_row.id desc
             limit $3 offset ($2::bigint - 1) * $3) page_row;
    return jsonb_build_object('items', v_items, 'page', $2, 'pageSize', $3, 'total', v_total);
  end
  $fn$;
  revoke all on function partner.admin_transactions_list(jsonb, integer, integer) from public;

  -- 6.4 #51 admin_record_transaction: under the ledger lock, with the lead's row held FOR SHARE (so the lead's member
  -- at recording is the committed one, and a reassignment, which locks the lead FOR NO KEY UPDATE, waits for this
  -- commit), the rows are computed again; a hash other than the one the admin previewed is 409 PREVIEW_STALE and a
  -- reference in use 409 REFERENCE_IN_USE, nothing written. Then the transaction (the lead's member, the hash, the
  -- recorder), its commissions with their rates and amounts frozen (direct first), the team event transaction.recorded
  -- (no amount; leadId puts it in the lead's activity), one finance event commission.created per row, the audit row
  -- (ids and amounts only) and the command. The expected hash travels as its own argument, never in the body. A
  -- replay of a transaction that no longer exists (only after an undo) is 404.
  create function partner.admin_record_transaction(requested_transaction jsonb,
    requested_expected_preview_sha256 text, requested_key text, requested_sha256 text)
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
    v_lead uuid;
    v_service uuid;
    v_amount bigint;
    v_day date;
    v_reference text;
    v_member uuid;
    v_preview jsonb;
  begin
    v_id := partner.command_replay($3, $4, 'admin.partner.transaction.record');
    if v_id is not null then
      if not exists (select 1 from partner.transactions transaction_row where transaction_row.id = v_id) then
        raise exception using errcode = 'HP404', message = 'TRANSACTION_NOT_FOUND';
      end if;
      return jsonb_build_object('id', v_id, 'commissions', partner.transaction_json(v_id, true)->'commissions',
                                'replayed', true);
    end if;
    if v_body is null or jsonb_typeof(v_body) <> 'object' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "transaction"}';
    end if;
    select body_key into v_field from jsonb_object_keys(v_body) body_key
     where body_key not in ('leadId', 'serviceId', 'description', 'amountKobo', 'transactionDate', 'reference', 'notes')
     order by body_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    foreach v_field in array array['leadId', 'serviceId', 'description', 'amountKobo', 'transactionDate'] loop
      if not v_body ? v_field then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    foreach v_field in array array['leadId', 'serviceId'] loop
      if jsonb_typeof(v_body->v_field) <> 'string'
         or v_body->>v_field !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    v_lead := (v_body->>'leadId')::uuid;
    v_service := (v_body->>'serviceId')::uuid;
    if jsonb_typeof(v_body->'description') <> 'string' or btrim(v_body->>'description') = ''
       or length(btrim(v_body->>'description')) > 200 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "description"}';
    end if;
    if jsonb_typeof(v_body->'amountKobo') <> 'number' or (v_body->>'amountKobo')::numeric <= 0
       or (v_body->>'amountKobo')::numeric >= 9007199254740992
       or (v_body->>'amountKobo')::numeric <> trunc((v_body->>'amountKobo')::numeric) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "amountKobo"}';
    end if;
    v_amount := (v_body->>'amountKobo')::numeric::bigint;
    begin
      if jsonb_typeof(v_body->'transactionDate') <> 'string'
         or v_body->>'transactionDate' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
        raise exception using errcode = '22007';
      end if;
      v_day := (v_body->>'transactionDate')::date;
    exception when others then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "transactionDate"}';
    end;
    if v_body ? 'reference' and jsonb_typeof(v_body->'reference') <> 'null' then
      if jsonb_typeof(v_body->'reference') <> 'string' or length(btrim(v_body->>'reference')) > 200 then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "reference"}';
      end if;
      v_reference := nullif(btrim(v_body->>'reference'), '');
    end if;
    if v_body ? 'notes' and (jsonb_typeof(v_body->'notes') <> 'string' or length(btrim(v_body->>'notes')) > 2000) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "notes"}';
    end if;
    if $2 is null or $2 !~ '^[0-9a-f]{64}$' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = '{"field": "expectedPreviewSha256"}';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-ledger', 0));
    select lead_row.member_id into v_member from partner.leads lead_row where lead_row.id = v_lead for share;
    if not found then
      raise exception using errcode = 'HP404', message = 'LEAD_NOT_FOUND';
    end if;
    v_preview := partner.compute_commissions(v_lead, v_service, v_amount, v_day);
    if v_preview->>'previewSha256' <> $2 then
      raise exception using errcode = 'HP409', message = 'PREVIEW_STALE';
    end if;
    begin
      insert into partner.transactions as transaction_row (lead_id, service_id, member_id, description, amount_kobo,
        transaction_date, reference, notes, source, preview_sha256, recorded_by_account_id)
      values (v_lead, v_service, v_member, btrim(v_body->>'description'), v_amount, v_day, v_reference,
        btrim(coalesce(v_body->>'notes', '')), 'manual', v_preview->>'previewSha256', v_admin)
      returning transaction_row.id into v_id;
    exception when unique_violation then
      raise exception using errcode = 'HP409', message = 'REFERENCE_IN_USE';
    end;
    insert into partner.commissions (transaction_id, member_id, earning_kind, commission_type, commission_value,
      commission_amount_kobo, source)
    select v_id, (preview_row.value->>'memberId')::uuid, preview_row.value->>'earningKind',
           preview_row.value->>'commissionType', (preview_row.value->>'commissionValue')::bigint,
           (preview_row.value->>'commissionAmountKobo')::bigint, 'manual'
      from jsonb_array_elements(v_preview->'rows') with ordinality preview_row(value, position)
     order by preview_row.position;
    perform partner.record_event('platform', v_admin, null, v_member, 'team', 'transaction.recorded', 'transaction',
      v_id, jsonb_build_object('leadId', v_lead, 'serviceId', v_service));
    perform partner.record_event('platform', v_admin, null, commission_row.member_id, 'finance', 'commission.created',
              'commission', commission_row.id,
              jsonb_build_object('transactionId', v_id, 'earningKind', commission_row.earning_kind,
                                 'commissionAmountKobo', commission_row.commission_amount_kobo))
       from partner.commissions commission_row
      where commission_row.transaction_id = v_id
      order by commission_row.earning_kind = 'override', commission_row.id;
    perform partner.audit('admin.partner.transaction.record', 'success', 'partner-transaction', v_id,
      jsonb_build_object('partnerMemberId', v_member, 'transactionId', v_id, 'leadId', v_lead, 'serviceId', v_service,
        'amountKobo', v_amount, 'commissions', jsonb_array_length(v_preview->'rows')));
    perform partner.command_record($3, $4, 'admin.partner.transaction.record', v_id);
    return jsonb_build_object('id', v_id, 'commissions', partner.transaction_json(v_id, true)->'commissions',
                              'replayed', false);
  end
  $fn$;
  revoke all on function partner.admin_record_transaction(jsonb, text, text, text) from public;

  -- 6.4 #52 admin_commissions_list: every commission, those of QA beneficiaries left out unless includeQa; memberId
  -- (the beneficiary), paymentStatus (through commission_balance), and from and to on the transaction day; newest
  -- first. EarningRow & {memberId, memberName}.
  create function partner.admin_commissions_list(requested_filters jsonb, requested_page integer,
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
     where filter_key not in ('includeQa', 'memberId', 'paymentStatus', 'from', 'to')
     order by filter_key limit 1;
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
      join partner.members member_row on member_row.id = commission_row.member_id
     where (v_include_qa or not member_row.is_qa)
       and (v_member is null or commission_row.member_id = v_member)
       and (v_status is null or (select balance.payment_status from partner.commission_balance(commission_row.id) balance)
                                = v_status)
       and (v_from is null or transaction_row.transaction_date >= v_from)
       and (v_to is null or transaction_row.transaction_date <= v_to);
    select coalesce(jsonb_agg(partner.earning_json(page_row.id, true) order by page_row.ordinal), '[]'::jsonb)
      into v_items
      from (select commission_row.id,
                   row_number() over (order by transaction_row.transaction_date desc, commission_row.created_at desc,
                                               commission_row.id desc) as ordinal
              from partner.commissions commission_row
              join partner.transactions transaction_row on transaction_row.id = commission_row.transaction_id
              join partner.members member_row on member_row.id = commission_row.member_id
             where (v_include_qa or not member_row.is_qa)
               and (v_member is null or commission_row.member_id = v_member)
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
  revoke all on function partner.admin_commissions_list(jsonb, integer, integer) from public;

  -- The grants: EXECUTE on the 8 entry points to each of the two runtimes that exists (runtime-grants.sql gives
  -- both at its end, after the migrations, on a new database). The five replaced functions keep their grants.
  foreach runtime_role in array usage_roles loop
    if exists (select 1 from pg_roles role_row where role_row.rolname = runtime_role) then
      foreach signature in array entry_points loop
        execute format('grant execute on function %s to %I', signature, runtime_role);
      end loop;
      granted_to := granted_to || runtime_role;
    end if;
  end loop;

  -- 3. Post-checks (still under the fixed search_path, so every definition reads as measured).
  -- Schema partner holds the twenty tables, their indexes and row types (and those types' arrays), and nothing else
  -- but the functions checked below.
  if (select count(*) from pg_class class_row
       where class_row.relnamespace = 'partner'::regnamespace and class_row.relkind = 'r'
         and class_row.oid::regclass::text = any (e2_tables || e3_tables || e4_tables)) <> 20
     or exists (select 1 from pg_class class_row
                 where class_row.relnamespace = 'partner'::regnamespace
                   and not (class_row.relkind = 'r'
                            and class_row.oid::regclass::text = any (e2_tables || e3_tables || e4_tables))
                   and not (class_row.relkind = 'i'
                            and exists (select 1 from pg_index index_row
                                         where index_row.indexrelid = class_row.oid
                                           and index_row.indrelid::regclass::text
                                               = any (e2_tables || e3_tables || e4_tables))))
     or exists (select 1 from pg_type type_row
                 where type_row.typnamespace = 'partner'::regnamespace
                   and not (type_row.typrelid <> 0
                            and type_row.typrelid::regclass::text = any (e2_tables || e3_tables || e4_tables))
                   and not exists (select 1 from pg_type element_row
                                    where element_row.oid = type_row.typelem and element_row.typrelid <> 0
                                      and element_row.typrelid::regclass::text
                                          = any (e2_tables || e3_tables || e4_tables))) then
    raise exception using errcode = '55000', message = 'earn1d: post-check failed: schema partner holds other objects';
  end if;
  -- Each of the twenty tables: the applier's, row level security enabled and forced, every ACL entry the owner's, no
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
      message = 'earn1d: post-check failed: row level security, the policy or the privileges of ' || mismatch;
  end if;
  -- The constraints of the five tables exactly as made (one md5 of their definitions), each validated; every foreign
  -- key of schema partner that leaves it is still E2's one and E3's three, ON DELETE RESTRICT; E2's and E3's
  -- constraints as they were.
  if (select md5(string_agg(constraint_row.conrelid::regclass::text || ' ' || constraint_row.conname || ' '
                            || pg_get_constraintdef(constraint_row.oid), chr(10)
                            order by constraint_row.conrelid::regclass::text collate "C",
                                     constraint_row.conname collate "C"))
        from pg_constraint constraint_row
       where constraint_row.conrelid::regclass::text = any (e4_tables)) is distinct from 'bd6b52bf8274d1ceaedfbb3f33c721b1'
     or exists (select 1 from pg_constraint constraint_row
                 where constraint_row.conrelid::regclass::text = any (e2_tables || e3_tables || e4_tables)
                   and not constraint_row.convalidated)
     or (select string_agg(constraint_row.conname || ' ' || constraint_row.confrelid::regclass::text || ' '
                           || constraint_row.confdeltype::text, ',' order by constraint_row.conname collate "C")
           from pg_constraint constraint_row
          where constraint_row.connamespace = 'partner'::regnamespace and constraint_row.contype = 'f'
            and constraint_row.confrelid::regclass::text <> all (e2_tables || e3_tables || e4_tables))
        is distinct from 'leads_facility_id_organization_id_fkey identity.facilities r,'
                         || 'leads_organization_application_id_fkey identity.organization_applications r,'
                         || 'leads_organization_id_fkey identity.organizations r,members_account_id_fkey auth.accounts r'
     or (select md5(string_agg(constraint_row.conrelid::regclass::text || ' ' || constraint_row.conname || ' '
                               || pg_get_constraintdef(constraint_row.oid), chr(10)
                               order by constraint_row.conrelid::regclass::text collate "C",
                                        constraint_row.conname collate "C"))
           from pg_constraint constraint_row
          where constraint_row.conrelid::regclass::text = any (e2_tables)) is distinct from '9ad201d3a8e21824abc3125848bdae50'
     or (select md5(string_agg(constraint_row.conrelid::regclass::text || ' ' || constraint_row.conname || ' '
                               || pg_get_constraintdef(constraint_row.oid), chr(10)
                               order by constraint_row.conrelid::regclass::text collate "C",
                                        constraint_row.conname collate "C"))
           from pg_constraint constraint_row
          where constraint_row.conrelid::regclass::text = any (e3_tables)) is distinct from '4249a053ec553412586ec24027aae462' then
    raise exception using errcode = '55000', message = 'earn1d: post-check failed: the constraints';
  end if;
  -- The indexes of the five tables exactly as made (one md5 of their names and definitions), each valid and ready:
  -- the rules' unique key and the partial unique index on a transaction's reference are the backstops of contract 5.4.
  -- E2's and E3's as they were.
  if (select md5(string_agg(index_row.indexrelid::regclass::text || ' ' || pg_get_indexdef(index_row.indexrelid),
                            chr(10) order by index_row.indexrelid::regclass::text collate "C"))
        from pg_index index_row
       where index_row.indrelid::regclass::text = any (e4_tables)) is distinct from '376e2f899dc169a114c20aba573b0947'
     or exists (select 1 from pg_index index_row
                 where index_row.indrelid::regclass::text = any (e2_tables || e3_tables || e4_tables)
                   and not (index_row.indisvalid and index_row.indisready))
     or (select md5(string_agg(index_row.indexrelid::regclass::text || ' ' || pg_get_indexdef(index_row.indexrelid),
                               chr(10) order by index_row.indexrelid::regclass::text collate "C"))
           from pg_index index_row
          where index_row.indrelid::regclass::text = any (e2_tables)) is distinct from 'c8d55e4d3348a3e1cd80a30f0d12f75e'
     or (select md5(string_agg(index_row.indexrelid::regclass::text || ' ' || pg_get_indexdef(index_row.indexrelid),
                               chr(10) order by index_row.indexrelid::regclass::text collate "C"))
           from pg_index index_row
          where index_row.indrelid::regclass::text = any (e3_tables)) is distinct from 'c7bd04ba9cd3dc1b068257d036f07d82' then
    raise exception using errcode = '55000', message = 'earn1d: post-check failed: the indexes';
  end if;
  -- The columns of the five tables that may be null, exactly (pg_constraint does not hold NOT NULL in PostgreSQL 16,
  -- so the constraints' md5 above does not see it): every other column is NOT NULL.
  if (select string_agg(class_row.relname || '.' || attribute_row.attname, ' '
                        order by class_row.relname collate "C", attribute_row.attname collate "C")
        from pg_attribute attribute_row
        join pg_class class_row on class_row.oid = attribute_row.attrelid
       where class_row.oid::regclass::text = any (e4_tables) and attribute_row.attnum > 0
         and not attribute_row.attisdropped and not attribute_row.attnotnull)
     is distinct from 'commission_adjustments.recorded_by_account_id commission_rule_revisions.before '
                      || 'commission_rule_revisions.changed_by_account_id commission_rules.created_by_account_id '
                      || 'transactions.preview_sha256 transactions.recorded_by_account_id transactions.reference' then
    raise exception using errcode = '55000', message = 'earn1d: post-check failed: the columns that may be null';
  end if;
  -- The generated columns of schema partner: E2's body_sha256 and E3's two keys, none added.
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
    raise exception using errcode = '55000', message = 'earn1d: post-check failed: the generated columns';
  end if;
  -- Exactly E2's 23 triggers, E3's 12 and the 11 here (pg_trigger.tgtype: 1 for each row, 2 before, 4 insert, 8
  -- delete, 16 update, 32 truncate), each with its function, its UPDATE OF columns (members_hierarchy only), no WHEN
  -- condition and no arguments, enabled in origin mode, not internal; and no trigger outside schema partner that
  -- this file's foreign keys did not make (they all point into the schema).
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
                where trigger_row.tgrelid::regclass::text = any (e2_tables || e3_tables || e4_tables)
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
                 where constraint_row.conrelid::regclass::text = any (e4_tables)
                   and (select class_row.relnamespace from pg_class class_row where class_row.oid = trigger_row.tgrelid)
                       <> 'partner'::regnamespace) then
    raise exception using errcode = '55000', message = 'earn1d: post-check failed: the triggers ('
      || coalesce(mismatch, 'outside schema partner') || ')';
  end if;
  -- The 91 functions: each the applier's, a plain function, SECURITY DEFINER, the fixed search_path, its volatility
  -- and its body (md5 of prosrc): E2's and E3's as they left them, but the five replaced here at this file's bodies,
  -- and the 16 made here. The replaced ones keep their results and argument names; commission_balance has the
  -- columns of contract 6.1.
  select string_agg(coalesce(expected.signature, made.signature), ', '
                    order by coalesce(expected.signature, made.signature))
    into mismatch
    from (select split_part(pin, '=', 1) as signature, split_part(pin, '=', 2) as volatility,
                 split_part(pin, '=', 3) as body_md5
            from unnest(array(select pin_row.item from unnest(e2_pins || e3_pins) pin_row(item)
                               where split_part(pin_row.item, '=', 1) <> all (replaced_functions))
                        || replaced_pins || e4_pins) pin) expected
    full join (select proc.oid::regprocedure::text as signature, proc.provolatile::text as volatility,
                      md5(proc.prosrc) as body_md5, proc.proowner, proc.prosecdef, proc.proconfig, proc.prokind
                 from pg_proc proc where proc.pronamespace = 'partner'::regnamespace) made
      on made.signature = expected.signature
   where made.signature is null or expected.signature is null
      or made.volatility is distinct from expected.volatility
      or made.body_md5 is distinct from expected.body_md5
      or made.proowner <> applier or not made.prosecdef or made.prokind <> 'f'
      or made.proconfig is distinct from array['search_path=pg_catalog, pg_temp'];
  if mismatch is not null or cardinality(e2_pins) + cardinality(e3_pins) + cardinality(e4_pins) <> 91
     or (select string_agg(proc.oid::regprocedure::text || ' ' || pg_get_function_result(proc.oid) || ' '
                           || coalesce(array_to_string(proc.proargnames, ','), ''), ' | '
                           order by proc.oid::regprocedure::text)
           from pg_proc proc
          where proc.oid::regprocedure::text = any (replaced_functions || 'partner.commission_balance(uuid)'::text))
        is distinct from 'partner.admin_member_create(jsonb,uuid,text,text,text,boolean,text,text) jsonb '
                         || 'requested_member,requested_invitation_id,requested_token_hmac,requested_code_hmac,'
                         || 'requested_hmac_key_version,requested_qa_only,requested_key,requested_sha256 | '
                         || 'partner.commission_balance(uuid) TABLE(earned_kobo bigint, allocated_kobo bigint, '
                         || 'outstanding_kobo bigint, payment_status text) '
                         || 'commission,earned_kobo,allocated_kobo,outstanding_kobo,payment_status | '
                         || 'partner.lead_commissions(uuid,uuid) jsonb lead,member | '
                         || 'partner.member_invite(jsonb,uuid,text,text,text,text,text) jsonb '
                         || 'requested_member,requested_invitation_id,requested_token_hmac,requested_code_hmac,'
                         || 'requested_hmac_key_version,requested_key,requested_sha256 | '
                         || 'partner.member_totals(uuid) TABLE(earned_kobo bigint, paid_kobo bigint, '
                         || 'outstanding_kobo bigint, facilities integer, onboarded integer) '
                         || 'member,earned_kobo,paid_kobo,outstanding_kobo,facilities,onboarded | '
                         || 'partner.validate_rates() void ' then
    raise exception using errcode = '55000',
      message = 'earn1d: post-check failed: these functions are not as made: ' || coalesce(mismatch, 'the list');
  end if;
  -- EXECUTE: on each of the 8 entry points made here exactly the two runtimes that exist, never with grant option;
  -- on the eight helpers made here and on validate_rates, member_totals and lead_commissions nobody; PUBLIC on none
  -- of them; the five replaced functions' grants as they were (admin_member_create and member_invite keep E2's).
  if exists (select 1 from pg_proc proc,
                    lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
              where proc.oid::regprocedure::text = any (e4_functions || replaced_functions)
                and acl.grantee <> proc.proowner
                and (acl.grantee = 0 or acl.is_grantable
                     or (proc.oid::regprocedure::text
                         <> all (array['partner.admin_member_create(jsonb,uuid,text,text,text,boolean,text,text)',
                                       'partner.member_invite(jsonb,uuid,text,text,text,text,text)'])
                         and (acl.privilege_type <> 'EXECUTE' or pg_get_userbyid(acl.grantee) <> all (granted_to)
                              or proc.oid::regprocedure::text <> all (entry_points)))))
     or (select count(*) from pg_proc proc, lateral aclexplode(proc.proacl) acl
          where proc.oid::regprocedure::text = any (entry_points) and acl.grantee <> proc.proowner
            and acl.privilege_type = 'EXECUTE')
        <> cardinality(entry_points) * cardinality(granted_to)
     or (select string_agg(proc.oid::regprocedure::text || ' ' || coalesce(proc.proacl::text, ''), ', '
                           order by proc.oid::regprocedure::text)
           from pg_proc proc where proc.oid::regprocedure::text = any (replaced_functions))
        is distinct from replaced_acl_before then
    raise exception using errcode = '55000', message = 'earn1d: post-check failed: the functions'' grants';
  end if;
  -- The five tables are empty (no seed).
  if exists (select 1 from partner.commission_rules) or exists (select 1 from partner.commission_rule_revisions)
     or exists (select 1 from partner.transactions) or exists (select 1 from partner.commissions)
     or exists (select 1 from partner.commission_adjustments) then
    raise exception using errcode = '55000', message = 'earn1d: post-check failed: the five tables are not empty';
  end if;
  -- No row of audit.events, auth.accounts or the seven partner tables watched inserted, updated or deleted.
  if (select array_agg(counter.value order by watched.position, counter.kind)
        from unnest(array['audit.events', 'auth.accounts', 'partner.members', 'partner.member_parent_history',
                          'partner.invitations', 'partner.services', 'partner.leads', 'partner.events',
                          'partner.commands']) with ordinality watched(name, position)
       cross join lateral (values (1, pg_stat_get_xact_tuples_inserted(watched.name::regclass)),
                                  (2, pg_stat_get_xact_tuples_updated(watched.name::regclass)),
                                  (3, pg_stat_get_xact_tuples_deleted(watched.name::regclass))) counter(kind, value))
     is distinct from shared_writes then
    raise exception using errcode = '55000', message = 'earn1d: post-check failed: a shared or partner row was written';
  end if;
  -- Schema partner's owner and ACL as they were.
  if (select namespace.nspowner::text || ' ' || coalesce(namespace.nspacl::text, '')
        from pg_namespace namespace where namespace.nspname = 'partner') is distinct from schema_before then
    raise exception using errcode = '55000', message = 'earn1d: post-check failed: schema partner';
  end if;

  perform set_config('search_path', saved_path, true);
  raise notice 'earn1d: 5 partner tables (row level security forced, one owner policy each), 8 partner functions for '
    '% and 8 helpers; validate_rates checks the rates, member_totals counts earnings, lead_commissions lists them, '
    'admin_member_create takes an initial rule, member_invite checks the rates.',
    coalesce(nullif(array_to_string(granted_to, ' and '), ''), 'no runtime role yet');
end
$earn1d$;
