-- EARN-1 E3 (Partner Hub, provisional 0212): the leads and the catalogue of
-- the partner network, the tables they live in, and the functions
-- identity-api calls for a partner's leads, the service and category lists,
-- and the admin console's catalogue, leads and customer links. Written on
-- feature/earn1-e3-leads on E2 (19198675; 0001-0164, E1 and E2 applied). The
-- number is provisional: EARN-1 holds the block 0210-0214 for E1-E5 on #258
-- and is renumbered at integration, in release order
-- (docs/PARTNER_HUB_CONTRACT.md, section 16, Q-R3). No number appears in this
-- file's DO tag, refusals, pins or preconditions; E1 and E2 are found by their
-- objects. Renumbering renames the file and changes only the comments that
-- name its number (these first lines and the undo note's file name), and so
-- the sha256; no statement changes. The declaration in
-- config/production-schema-compatibility.json stays as it is until the owner
-- signs this file.
--
-- Decisions this file builds, verbatim from the contract: the owner's Q-O2 A
-- (Health ID staff manage the catalogue, the leads and their customer links in
-- the admin console) and Q-O8 A (7 Dec 2026: nothing is imported; the eight
-- categories and the eight services are seeded here with the hub's
-- descriptions and no rates, and a platform admin sets the rates);
-- Rahman's Q-R2 A (one owner-relative policy per table, scope inside the
-- functions), Q-R5 A (grants at the end of runtime-grants.sql, unguarded), Q-R6
-- (a lead and everything it touches stay on one side: its member, a
-- reassignment, its customer link and its duplicate check) and Q-R7 A (the
-- three inline foreign keys to identity.*, under the locks below). PENDING,
-- built at the recommended option: Q-D1 (facility contacts as minimal fields:
-- a person, an email and a phone), Q-D3 (unconverted leads' contacts are
-- anonymised later, by another file; nothing here deletes them) and Q-D5 (a
-- master sees its agents' leads with their contact fields).
--
-- WHAT IT DOES (nothing else)
-- T1-T6 the six tables of contract 5.3 in schema partner, owned by the
--    applier: categories, services, leads, lead_services, lead_status_history
--    and duplicate_reviews. Each has row level security enabled and forced,
--    exactly one policy, partner_owner_rows (contract 5.1: owner-relative, the
--    same text everywhere, pinned by md5), nothing for PUBLIC and no privilege
--    for any runtime role; a no_truncate trigger; no_delete (categories,
--    services, leads) or append_only (lead_status_history, duplicate_reviews)
--    through platform.reject_mutation; and lead_services_guard on
--    lead_services (its rows are never updated, and deleted only by the save
--    functions, which name the lead first). The three foreign keys that leave
--    the schema are on leads: organization_id to identity.organizations(id),
--    (facility_id, organization_id) to identity.facilities(id,
--    organization_id) and organization_application_id to
--    identity.organization_applications(id), each ON DELETE RESTRICT and
--    declared in the CREATE TABLE (no validation scan). leads.name_key and
--    leads.phone_digits are generated from the name and the phone with the
--    contract's expressions.
-- F1 helpers, no grant: the four of contract 6.1 whose tables are here
--    (normalize_name_key, normalize_phone_digits, duplicate_matches,
--    identity_name_match), the trigger function lead_services_guard, and two
--    internal ones: lead_json (LeadRow and AdminLeadRow, built in one place)
--    and lead_commissions (a lead's EarningRow list; a stand-in, below).
-- F2 entry points, EXECUTE for hid_identity_runtime and
--    hid_schema_test_runtime only, each where the role exists (runtime-grants.sql
--    gives the same at its end): 6.3 #17-#22 and 6.4 #36-#39 and #43-#48 (16).
-- partner.member_totals is replaced (CREATE OR REPLACE, the same signature
--    and columns; E2's body pinned first): facilities and onboarded now count
--    the member's leads. E2's member functions call it and are not replaced.
-- Seeds: the eight categories of 5.3 and the eight services of 5.3 with their
--    product codes, all active, with no rates. The services' descriptions are
--    the hub's, word for word (D-Eminence/hid-earn
--    supabase/migrations/202610230003_seed.sql, lines 4-8; contract 5.3). The
--    seed list below holds them, and the post-check compares against it.
-- No audit row and no partner event: this file changes no existing row.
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
--   created here (23): normalize_name_key, normalize_phone_digits,
--       duplicate_matches, identity_name_match, lead_json, lead_commissions,
--       lead_services_guard; #17-#22, #36-#39, #43-#48. Replaces member_totals
--       (facilities, onboarded).
--   E4: resolve_rate, compute_commissions, commission_balance,
--       commission_rules_guard, rule_json, lead_moved, transaction_json,
--       earning_json; #24, #40-#42, #49-#52. Replaces member_totals (earned),
--       validate_rates (the real check), admin_member_create (initialRule),
--       member_invite and lead_commissions (EarningRow).
--   E5: #11, #23, #25, #26, #29, #30, #53-#57, #65 (#66 is removed); the
--       sealed QA step. Replaces commission_balance (allocated, outstanding,
--       payment status) and member_totals (paid, outstanding).
-- Left to E4 and E5, and why: every other function of 6.3 and 6.4 reads or
-- writes a table of theirs (rules, transactions, commissions, adjustments,
-- payments); #11 and #30 read leads but also the ledger, and #29 and #65 read
-- the ledger. No entry point made here is ever replaced: what a later file
-- adds to a lead's answer comes through lead_commissions.
-- The stand-ins are exact at this stop point: member_totals answers the
-- member's leads and onboarded leads, and zeros for the ledger figures (no
-- commission or payment table exists yet); lead_commissions answers an empty
-- list (no commission exists yet).
--
-- Pins (measured on a copy of the live schema at 0164 with E1 and E2; confirm
-- on live e822557e before signing). md5 of pg_proc.prosrc, with SECURITY
-- DEFINER, volatility and the function's settings (auth.*: search_path=auth,
-- pg_temp; identity.*: search_path=pg_catalog, pg_temp; platform.*: none):
--   platform.reject_mutation()                398738f39f6eebed2c54da5009495def  invoker, volatile
--   platform.current_account_id()             b715ffe72856836d13ab16656fa6e94a  invoker, stable
--   platform.current_actor_subject()          cf14c2d4a16d44a79ea9dbef9dc79c2b  invoker, stable
--   platform.current_correlation_id()         48d3bf187101d33bfda51dac829aa223  invoker, stable
--   auth.account_id_for_subject(text)         4678770cf6a210034740f09422fdfbaa  definer, stable
--   auth.account_has_platform_permission(uuid,text)
--                                             2145c72b864abf1b69d23d96265e5ba7  definer, stable
--   identity.sealed_qa_account(uuid)          2c19c76bff02b394097724f99e09fc9d  definer, stable (0123)
--   identity.sealed_qa_ids(text)              9c981f879f71bd5c21768a49d5eeb8c0  definer, stable (0123; admin_lead_link calls it)
--   identity.sealed_qa_recipient(text)        7bb9434e607271d72c1e02f0961bce13  invoker, immutable (0123)
--   identity.sealed_qa_members_not_demo()     b306df4f70f9d207467cedbf75a5c7aa  definer, volatile (0123), and its
--                                             trigger on identity.sealed_qa_members, enabled
--   identity.demo_members_never_qa()          36d7fcc27e5c496a6b5dba46b4901386  definer, volatile (0123)
--   identity.sealed_demo_account(uuid)        16eae1d6c33b3bef793796cf66f1cdf6  definer, stable (0098)
-- The audit pins of contract 12.1 (the lead and catalogue writes audit through
-- E2's partner.audit), md5 of pg_get_constraintdef on audit.events, each a
-- validated CHECK:
--   audit_actor_type_ck      d630642d19ec60d7d0cfab2d90533dba
--   audit_actor_facility_ck  d74856f4b11b9e7e378d1a586f3a284b
--   audit_platform_scope_ck  bc5f610696515dc7475eadde912e0a30
--   the system/subject check, found by its definition, exactly one:
--                            00e01007dbbeaae3cbdabec2d9602933
--   audit.authorize_platform_event() 41e4102669ab23df53ac4d73badc8a8c (definer,
--   search_path=audit, auth, pg_temp), and its trigger
--   audit_platform_authority (before insert, for each row, enabled).
-- The keys the three foreign keys use, and the check whose value the link
-- tests, md5 of pg_get_constraintdef, each validated:
--   identity.organizations_pkey                     4c6419b3704337bbfe50f018842a9ad3  PRIMARY KEY (id)
--   identity.facilities_id_organization_id_key      1aef4c73efcea9d03fea0ecad709ff9b  UNIQUE (id, organization_id)
--   identity.organization_applications_pkey         4c6419b3704337bbfe50f018842a9ad3  PRIMARY KEY (id)
--   identity.organization_applications_status_check 16853dba7eb2157209e66cd74ce416f2  (approved among its values)
-- Row level security is off on the three identity tables (a definer that is
-- not their owner would otherwise read only part of them). The columns the
-- functions read, by name and type: identity.organizations (id),
-- identity.facilities (id, organization_id, name),
-- identity.organization_applications (id, organization_id, facility_id,
-- status), identity.sealed_qa_members (member_kind, member_id) and the
-- audit.events columns partner.audit writes.
-- E2 as reviewed (read only while this file is absent, so no later file can
-- have replaced anything): its 52 functions at E2's md5s (member_totals
-- 9693c2a083a9cecc34ff5c2543f2fa18 among them), the constraints of its nine
-- tables (9ad201d3a8e21824abc3125848bdae50), their indexes
-- (c8d55e4d3348a3e1cd80a30f0d12f75e), its 23 triggers and its nine policies.
-- name_key follows the database's LC_CTYPE, which step 1f holds to a short
-- list of known libc ctypes: under C and POSIX a letter outside ASCII drops
-- out of the key; under C.UTF-8, C.utf8, en_US.UTF-8 and en_US.utf8 it is
-- kept. A database's ctype never changes after it is made, so the key is
-- stable on it. The duplicate check compares keys made the same way.
--
-- Locks, taken first, NOWAIT, in one attempt made up to 50 times 100 ms apart
-- (about 5 seconds), then 55P03 "earn1c: ... stayed busy for 5 seconds;
-- nothing applied; run the release again at a quieter time"; one attempt, no
-- sleep, when this transaction already holds an earlier migration's locks
-- (the dry run applies every pending file in one transaction: "... so it does
-- not wait; nothing applied; ..."):
--   SHARE ROW EXCLUSIVE on identity.organizations, identity.facilities and
--   identity.organization_applications (the three inline foreign keys);
--   SHARE ROW EXCLUSIVE on partner.members (the foreign key from leads to it;
--   CREATE TABLE takes this lock, and without it first the file would queue
--   behind a member write).
-- No other existing table is locked: every function that names an
-- identity.*, auth.* or audit.* table is plpgsql, whose body takes no lock
-- when it is created (a language sql body would take ACCESS SHARE on every
-- table it names; the sql bodies here name only partner tables). What waits
-- while this runs (contract 16, Q-R7): not readers, not sign-in, refresh or
-- logout, and not a foreign key check into these tables (staff membership,
-- registration and the EHR writes that name a facility go on). The writers of
-- these rows wait until this file commits (milliseconds; in the dry run, until
-- the end of the run's transaction):
--   identity.organization_applications: provider sign-up
--     (submit_organization_application,
--     submit_self_service_organization_application), CAC verification results
--     (admin_record_organization_cac_result,
--     public_record_organization_cac_result), profile completion
--     (complete_organization_profile), Health ID review, approval and
--     rejection, and the self-service steps (activation, preparation, lapse,
--     withdrawal, review, release, rejection, refusal waiver, administrator
--     licence, administrator role and end of probation:
--     admin_set_self_service_administrator_role,
--     admin_end_self_service_probation);
--   identity.organizations: an organisation's creation at approval, at
--     self-service activation and for an outreach group
--     (create_outreach_group), and its release
--     (admin_release_self_service_facility);
--   identity.facilities: a facility's creation at the same three points,
--     every lifecycle change by a platform admin (admin_transition_facility)
--     and its alert phone set by a platform admin
--     (admin_set_facility_alert_phone);
--   all three: the ops steps that install the sealed QA and demo tenants
--     (identity.sealed_qa_install, identity.sealed_demo_install);
--   partner.members: every partner member write (an admin creating or
--     updating a member, a master inviting or editing an agent, an invitation
--     accepted).
-- Run it outside outreach events and onboarding peaks, with no vacuum or
-- analyze on the three identity tables (SHARE UPDATE EXCLUSIVE, like an index
-- build's SHARE, gives the busy refusal). 0158 is the precedent for
-- identity.facilities only; identity.organizations and
-- identity.organization_applications have none at this mode (contract 16).
-- Waits that are not NOWAIT (an index or catalog maintenance) end at the
-- runner's lock_timeout (nothing applied).
--
-- Old services on this schema: nothing they read changes. Release K's
-- identity-api calls nothing here. Once identity-api serves the partner
-- routes, the lead and catalogue routes answer (the admin ones with the flag
-- off, contract 3), and a route whose function E4 or E5 makes still fails as
-- a database failure and answers 503 PARTNER_UNAVAILABLE (contract 16).
--
-- Undo (not in the ledger; docs/rollback/0212_partner_leads_and_catalogue.md;
-- by hand, only if the owner signs it, only after E4 and E5 are undone): drop
-- the six tables and the 23 functions and put E2's member_totals back, in one
-- transaction. Dropping partner.leads (or one of its identity foreign keys)
-- takes ACCESS EXCLUSIVE on identity.organizations, identity.facilities and
-- identity.organization_applications, so every reader of a facility waits
-- while the undo runs: run it at a quiet time behind its own NOWAIT lock on
-- the six tables, partner.members and the three identity tables, taken before
-- anything is dropped (a drop that waited for a reader of a partner table
-- would hold the identity tables meanwhile). This file writes no audit row,
-- so after the undo it applies again as written.
--
-- The whole file is one statement (do $earn1c$), so whatever raises in it,
-- however the file is run, applies nothing:
-- 0. The locks (above).
-- 1. Preconditions (55000, or 42501 for ownership and privileges; nothing
--    applied), read under a fixed search_path (pg_catalog, pg_temp; the
--    session's is put back at the end):
--    a. E1, by its schema; the applier owns schema partner (contract 5.1:
--       equality, not membership); E2, by its objects (its nine tables and 52
--       functions);
--    b. not applied yet: "earn1c: already applied" when every table and
--       function of this file and at least its eight categories and eight
--       services are there, whatever later files added or replaced (no md5
--       here: E4 and E5 replace member_totals and lead_commissions); "earn1c:
--       schema partner is not in the reviewed state" when only part of it is,
--       or when none of it is and schema partner holds anything beyond E2's
--       objects;
--    c. E2 as reviewed (above);
--    d. the shared pins above, by family, each refusal naming what differs;
--    e. the applier owns identity.sealed_qa_members (contract 6.2: the file
--       that creates admin_lead_link), may read and reference the three
--       identity tables, may execute identity.sealed_qa_ids(text) and may
--       insert into audit.events;
--    f. the database's locale provider is libc and its LC_CTYPE one of C,
--       POSIX, C.UTF-8, C.utf8, en_US.UTF-8 and en_US.utf8 (contract 5.3,
--       16), so name_key is computed under a known character type; any other
--       ctype, and the ICU provider, is refused, naming the ctype found. This
--       repository's databases are C with libc (initdb --no-locale).
--       infra/aws makes the RDS database hid with RDS's default locale, which
--       the repository does not name and which is expected to be en_US.UTF-8
--       (not measured); the list accepts it. Before this file is signed, the
--       lead reads datctype and datlocprovider on staging and production
--       (read-only) and narrows the list to the measured value.
-- 2. T1-T6, F1, the replacement, F2, the seeds and the grants.
-- 3. Post-checks: schema partner holds exactly the fifteen tables of E2 and
--    this file (their row and array types and their indexes) and the 75
--    functions; each table is a plain table of the applier, row level security
--    enabled and forced, every ACL entry the owner's, exactly the one policy
--    (permissive, for all, to PUBLIC, USING equal to WITH CHECK, its md5); the
--    constraints and the indexes of the six tables as made (one md5 each), the
--    three identity foreign keys among them and no other leaving the schema,
--    E2's unchanged; the columns that may be null; the generated columns;
--    exactly the 12 triggers here and E2's 23, and on each identity table
--    exactly two new internal triggers,
--    both of this file's foreign keys; each function the applier's, SECURITY
--    DEFINER, the fixed search_path, its volatility and body md5
--    (member_totals at this file's); EXECUTE on the 16 entry points for
--    exactly the two runtimes that exist, on its seven helpers and
--    member_totals for nobody, never PUBLIC or with grant option; the seeds exactly and the four other tables empty; no
--    row of audit.events, the three identity tables,
--    identity.sealed_qa_members, partner.members, partner.events or
--    partner.commands inserted, updated or deleted (this transaction's own
--    counters); schema partner's owner and ACL as they were.

do $earn1c$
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
  -- its 29 entry points), each with its volatility and the md5 of its body as E2 made it.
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
    'partner.member_totals(uuid)=s=9693c2a083a9cecc34ff5c2543f2fa18',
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
  -- Every function this file makes (its seven helpers, then its 16 entry points), with its volatility and the md5
  -- of its body; and member_totals as this file replaces it.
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
  member_totals_pin constant text := 'partner.member_totals(uuid)=s=a92ad8ab86bc55eb0bb25ca96b2370ad';
  e3_functions constant text[] := array(select split_part(pin.item, '=', 1)
                                          from unnest(e3_pins) with ordinality pin(item, position)
                                         order by pin.position);
  -- The 16 of them identity-api calls (the last 16 above).
  entry_points constant text[] := e3_functions[8:23];
  -- The seeds of contract 5.3: the categories, and the services with their product codes ('' for none) and
  -- descriptions (the hub's descriptions, word for word).
  category_seed constant text[] := array['Hospital', 'Clinic', 'Laboratory', 'Pharmacy', 'Diagnostic Centre',
    'Medical Outreach Organization', 'Other Healthcare Organization', 'Other Eligible Customer'];
  service_seed constant text[] := array[
    ['Health ID Patient Identity', '', 'Connected patient identification'],
    ['Hospital EMR', 'ehr', 'Electronic medical records for hospitals'],
    ['Laboratory Management', 'laboratory', 'Laboratory workflows and results'],
    ['Pharmacy Management', 'pharmacy', 'Pharmacy operations'],
    ['Medical Outreach', 'outreach', 'Community health outreach'],
    ['HID Migrate', 'migrate', 'Migration into the Health ID ecosystem'],
    ['Health ID API Integration', 'api', 'Integrations with Health ID'],
    ['Other Services', '', 'Other eligible Health ID services']];
  usage_roles constant text[] := array['hid_identity_runtime', 'hid_schema_test_runtime'];
  granted_to text[] := array[]::text[];
  runtime_role text;
  table_name text;
  signature text;
  mismatch text;
  present_tables integer;
  present_functions integer;
  complete boolean;
  schema_before text;
  shared_writes bigint[];
  identity_triggers text;
  seed text[];
begin
  -- 0. The locks, NOWAIT. partner.members is locked only where the applier owns schema partner and the table is
  -- there (otherwise 1a refuses, and the name could not even be looked up without USAGE on the schema).
  loop
  attempt := attempt + 1;
  begin
  lock table identity.organizations, identity.facilities, identity.organization_applications
    in share row exclusive mode nowait;
  if exists (select 1 from pg_catalog.pg_namespace namespace
              where namespace.nspname = 'partner' and namespace.nspowner = applier)
     and pg_catalog.to_regclass('partner.members') is not null then
    lock table partner.members in share row exclusive mode nowait;
  end if;
  exit;
  exception when lock_not_available then
    if holding then
      raise exception using errcode = '55P03',
        message = 'earn1c: identity.organizations, identity.facilities, identity.organization_applications or '
          || 'partner.members is busy, and this transaction already holds an earlier migration''s locks, so it does '
          || 'not wait; nothing applied; run the release again at a quieter time';
    end if;
    if attempt >= 50 then
      raise exception using errcode = '55P03',
        message = 'earn1c: identity.organizations, identity.facilities, identity.organization_applications or '
          || 'partner.members stayed busy for 5 seconds; nothing applied; run the release again at a quieter time';
    end if;
    perform pg_sleep(0.1);
  end;
  end loop;

  -- 1. Preconditions, under the fixed search_path (so every definition and name below reads the same in any
  -- session); the session's own is put back at the end.
  perform set_config('search_path', 'pg_catalog, pg_temp', true);
  -- a. E1, the applier owns its schema (before any name in it is looked up), and E2, by their objects.
  if to_regnamespace('partner') is null then
    raise exception using errcode = '55000', message = 'earn1c: E1 is not applied (schema partner); nothing applied';
  end if;
  if (select namespace.nspowner from pg_namespace namespace where namespace.nspname = 'partner') <> applier then
    raise exception using errcode = '42501',
      message = format('earn1c: %s must own schema partner, which %s owns; nothing applied', current_user,
        pg_get_userbyid((select namespace.nspowner from pg_namespace namespace where namespace.nspname = 'partner')));
  end if;
  if exists (select 1 from unnest(e2_tables) wanted(name) where to_regclass(wanted.name) is null)
     or exists (select 1 from unnest(e2_functions) wanted(signature) where to_regprocedure(wanted.signature) is null) then
    raise exception using errcode = '55000',
      message = 'earn1c: E2 is not applied (the partner members, invitations and agreements tables and functions); '
        || 'nothing applied';
  end if;

  -- b. Not applied yet.
  select count(*) into present_tables from unnest(e3_tables) wanted(name) where to_regclass(wanted.name) is not null;
  select count(*) into present_functions
    from unnest(e3_functions) wanted(signature) where to_regprocedure(wanted.signature) is not null;
  if present_tables + present_functions > 0 then
    complete := false;
    if present_tables = cardinality(e3_tables) and present_functions = cardinality(e3_functions) then
      complete := (select count(*) from partner.categories category_row) >= cardinality(category_seed)
                  and (select count(*) from partner.services service_row) >= array_length(service_seed, 1);
    end if;
    if complete then
      raise exception using errcode = '55000', message = 'earn1c: already applied';
    end if;
    raise exception using errcode = '55000',
      message = 'earn1c: schema partner is not in the reviewed state (part of this file, or another object, is '
        || 'there); nothing applied';
  end if;
  if exists (select 1 from pg_class class_row
              where class_row.relnamespace = 'partner'::regnamespace
                and not (class_row.relkind = 'r' and class_row.oid::regclass::text = any (e2_tables))
                and not (class_row.relkind = 'i'
                         and exists (select 1 from pg_index index_row
                                      where index_row.indexrelid = class_row.oid
                                        and index_row.indrelid::regclass::text = any (e2_tables))))
     or exists (select 1 from pg_proc proc
                 where proc.pronamespace = 'partner'::regnamespace
                   and proc.oid::regprocedure::text <> all (e2_functions))
     or exists (select 1 from pg_type type_row
                 where type_row.typnamespace = 'partner'::regnamespace
                   and not (type_row.typrelid <> 0 and type_row.typrelid::regclass::text = any (e2_tables))
                   and not exists (select 1 from pg_type element_row
                                    where element_row.oid = type_row.typelem and element_row.typrelid <> 0
                                      and element_row.typrelid::regclass::text = any (e2_tables))) then
    raise exception using errcode = '55000',
      message = 'earn1c: schema partner is not in the reviewed state (part of this file, or another object, is '
        || 'there); nothing applied';
  end if;

  -- c. E2 as reviewed: its functions, constraints, indexes, triggers and policies as E2's post-checks left them.
  select string_agg(coalesce(expected.signature, made.signature), ', '
                    order by coalesce(expected.signature, made.signature))
    into mismatch
    from (select split_part(pin, '=', 1) as signature, split_part(pin, '=', 2) as volatility,
                 split_part(pin, '=', 3) as body_md5
            from unnest(e2_pins) pin) expected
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
      message = 'earn1c: E2 is not as reviewed: these functions are not as E2 made them: ' || mismatch
        || '; nothing applied';
  end if;
  if (select md5(string_agg(constraint_row.conrelid::regclass::text || ' ' || constraint_row.conname || ' '
                            || pg_get_constraintdef(constraint_row.oid), chr(10)
                            order by constraint_row.conrelid::regclass::text collate "C",
                                     constraint_row.conname collate "C"))
        from pg_constraint constraint_row
       where constraint_row.conrelid::regclass::text = any (e2_tables)) is distinct from '9ad201d3a8e21824abc3125848bdae50'
     or exists (select 1 from pg_constraint constraint_row
                 where constraint_row.conrelid::regclass::text = any (e2_tables) and not constraint_row.convalidated) then
    raise exception using errcode = '55000',
      message = 'earn1c: E2 is not as reviewed: the constraints of its tables; nothing applied';
  end if;
  if (select md5(string_agg(index_row.indexrelid::regclass::text || ' ' || pg_get_indexdef(index_row.indexrelid),
                            chr(10) order by index_row.indexrelid::regclass::text collate "C"))
        from pg_index index_row
       where index_row.indrelid::regclass::text = any (e2_tables)) is distinct from 'c8d55e4d3348a3e1cd80a30f0d12f75e'
     or exists (select 1 from pg_index index_row
                 where index_row.indrelid::regclass::text = any (e2_tables)
                   and not (index_row.indisvalid and index_row.indisready)) then
    raise exception using errcode = '55000',
      message = 'earn1c: E2 is not as reviewed: the indexes of its tables; nothing applied';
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
      ('partner.commands', 'append_only', 27, 'platform.reject_mutation()', '')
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
                where trigger_row.tgrelid::regclass::text = any (e2_tables) and not trigger_row.tgisinternal) made
      on made.relation = expected.relation and made.name = expected.name
   where made.name is null or expected.name is null
      or made.trigger_type is distinct from expected.trigger_type
      or made.function_signature is distinct from expected.function_signature
      or made.columns is distinct from expected.columns
      or made.tgenabled is distinct from 'O' or made.tgnargs <> 0 or made.tgqual is not null
      or made.tgconstraint <> 0;
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = 'earn1c: E2 is not as reviewed: the triggers (' || mismatch || '); nothing applied';
  end if;
  select string_agg(expected.name, ', ' order by expected.name) into mismatch
    from (values
      ('partner.agreement_acceptances', '0f8b0558effe7baaef7e381de949901b'),
      ('partner.agreement_versions', '6501d370a597aba5f62b09647b8e4e20'),
      ('partner.commands', 'faa584e72f39a851b17b34a98fc076cb'),
      ('partner.events', 'bf518bae2bf3ba29a5f8917859f48341'),
      ('partner.invitations', '5ac2b279c7ebe60b1637cd5a99f0c245'),
      ('partner.member_parent_history', '295a84e04fc7e51e1cb2aec615452630'),
      ('partner.members', 'c3d7b318d19bcded51ce068cf143bdd6'),
      ('partner.role_grants', 'b5a2117d39917a0baa5ce69490db9ec2'),
      ('partner.settings', '832cdc1f5fe5c5f271473093c16e0292')
    ) expected(name, policy_md5)
   where not exists (select 1 from pg_class class_row
                      where class_row.oid = to_regclass(expected.name) and class_row.relkind = 'r'
                        and class_row.relowner = applier and class_row.relrowsecurity
                        and class_row.relforcerowsecurity)
      or exists (select 1 from pg_class class_row,
                        lateral aclexplode(coalesce(class_row.relacl, acldefault('r', class_row.relowner))) acl
                  where class_row.oid = to_regclass(expected.name) and acl.grantee <> class_row.relowner)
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
      message = 'earn1c: E2 is not as reviewed: row level security, the policy or the privileges of ' || mismatch
        || '; nothing applied';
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
      ('identity.sealed_qa_account(uuid)', '2c19c76bff02b394097724f99e09fc9d', true, 's',
       'search_path=pg_catalog, pg_temp'),
      ('identity.sealed_qa_ids(text)', '9c981f879f71bd5c21768a49d5eeb8c0', true, 's', 'search_path=pg_catalog, pg_temp'),
      ('identity.sealed_qa_recipient(text)', '7bb9434e607271d72c1e02f0961bce13', false, 'i',
       'search_path=pg_catalog, pg_temp'),
      ('identity.sealed_qa_members_not_demo()', 'b306df4f70f9d207467cedbf75a5c7aa', true, 'v',
       'search_path=pg_catalog, pg_temp'),
      ('identity.demo_members_never_qa()', '36d7fcc27e5c496a6b5dba46b4901386', true, 'v',
       'search_path=pg_catalog, pg_temp'),
      ('identity.sealed_demo_account(uuid)', '16eae1d6c33b3bef793796cf66f1cdf6', true, 's',
       'search_path=pg_catalog, pg_temp')
    ) expected(signature, body_md5, security_definer, volatility, settings)
   where not exists (select 1 from pg_proc proc
                      where proc.oid = to_regprocedure(expected.signature) and md5(proc.prosrc) = expected.body_md5
                        and proc.prosecdef = expected.security_definer
                        and proc.provolatile::text = expected.volatility
                        and coalesce(array_to_string(proc.proconfig, chr(10)), '') = expected.settings);
  if not exists (select 1 from pg_trigger trigger_row
                  where trigger_row.tgrelid = 'identity.sealed_qa_members'::regclass
                    and trigger_row.tgfoid = to_regprocedure('identity.sealed_qa_members_not_demo()')
                    and trigger_row.tgenabled = 'O' and not trigger_row.tgisinternal) then
    mismatch := concat_ws(', ', mismatch, 'the trigger of identity.sealed_qa_members_not_demo()');
  end if;
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = 'earn1c: these functions are missing or not as 0001-0164 left them (body, SECURITY DEFINER, volatility '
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
      message = 'earn1c: the audit constraints or the platform audit trigger are not as reviewed: ' || mismatch
        || '; nothing applied';
  end if;
  select string_agg(wanted.relation || '.' || wanted.column_name, ', ' order by wanted.relation, wanted.column_name)
    into mismatch
    from (values
      ('identity.organizations', 'id', 'uuid'),
      ('identity.facilities', 'id', 'uuid'), ('identity.facilities', 'organization_id', 'uuid'),
      ('identity.facilities', 'name', 'text'),
      ('identity.organization_applications', 'id', 'uuid'),
      ('identity.organization_applications', 'organization_id', 'uuid'),
      ('identity.organization_applications', 'facility_id', 'uuid'),
      ('identity.organization_applications', 'status', 'text'),
      ('identity.sealed_qa_members', 'member_kind', 'text'), ('identity.sealed_qa_members', 'member_id', 'uuid'),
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
      message = 'earn1c: these columns are missing or of another type: ' || mismatch || '; nothing applied';
  end if;
  -- The keys the three foreign keys use, and the status check whose approved the link tests.
  select string_agg(expected.relation || '.' || expected.name, ', ' order by expected.relation, expected.name)
    into mismatch
    from (values
      ('identity.organizations', 'organizations_pkey', 'p', '4c6419b3704337bbfe50f018842a9ad3'),
      ('identity.facilities', 'facilities_id_organization_id_key', 'u', '1aef4c73efcea9d03fea0ecad709ff9b'),
      ('identity.organization_applications', 'organization_applications_pkey', 'p', '4c6419b3704337bbfe50f018842a9ad3'),
      ('identity.organization_applications', 'organization_applications_status_check', 'c',
       '16853dba7eb2157209e66cd74ce416f2')
    ) expected(relation, name, kind, definition_md5)
   where not exists (select 1 from pg_constraint constraint_row
                      where constraint_row.conrelid = to_regclass(expected.relation)
                        and constraint_row.conname = expected.name and constraint_row.contype::text = expected.kind
                        and constraint_row.convalidated
                        and md5(pg_get_constraintdef(constraint_row.oid)) = expected.definition_md5);
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = 'earn1c: these keys or checks are missing or not as 0001-0164 left them: ' || mismatch
        || '; nothing applied';
  end if;
  select string_agg(class_row.oid::regclass::text, ', ' order by class_row.oid::regclass::text) into mismatch
    from pg_class class_row
   where class_row.oid in ('identity.organizations'::regclass, 'identity.facilities'::regclass,
                           'identity.organization_applications'::regclass)
     and class_row.relrowsecurity;
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = 'earn1c: row level security is enabled on ' || mismatch || ' (the partner functions read every row '
        || 'of it); nothing applied';
  end if;

  -- e. Ownership and privileges.
  if (select class_row.relowner from pg_class class_row
       where class_row.oid = 'identity.sealed_qa_members'::regclass) <> applier then
    raise exception using errcode = '42501',
      message = format('earn1c: %s must own identity.sealed_qa_members, which %s owns (contract 6.2: the file that '
        || 'creates admin_lead_link); nothing applied', current_user,
        pg_get_userbyid((select class_row.relowner from pg_class class_row
                          where class_row.oid = 'identity.sealed_qa_members'::regclass)));
  end if;
  if not has_table_privilege(applier, 'identity.organizations', 'SELECT')
     or not has_table_privilege(applier, 'identity.organizations', 'REFERENCES')
     or not has_table_privilege(applier, 'identity.facilities', 'SELECT')
     or not has_table_privilege(applier, 'identity.facilities', 'REFERENCES')
     or not has_table_privilege(applier, 'identity.organization_applications', 'SELECT')
     or not has_table_privilege(applier, 'identity.organization_applications', 'REFERENCES')
     or not has_function_privilege(applier, 'identity.sealed_qa_ids(text)', 'EXECUTE')
     or not has_table_privilege(applier, 'audit.events', 'INSERT') then
    raise exception using errcode = '42501',
      message = format('earn1c: %s may not read or reference identity.organizations, identity.facilities or '
        || 'identity.organization_applications, execute identity.sealed_qa_ids or insert into audit.events; '
        || 'nothing applied', current_user);
  end if;

  -- f. The character type name_key is computed under (contract 5.3): the libc provider with one of the ctypes below.
  -- Under C and POSIX, [[:alnum:]] keeps ASCII letters and digits only; under the UTF-8 ctypes it also keeps letters
  -- outside ASCII. Under ICU the regex classes follow ICU, not the ctype. The lead narrows the list to staging's and
  -- production's measured value before signing.
  if (select database_row.datlocprovider = 'c'
             and database_row.datctype = any (array['C', 'POSIX', 'C.UTF-8', 'C.utf8', 'en_US.UTF-8', 'en_US.utf8'])
        from pg_database database_row where database_row.datname = current_database()) is not true then
    raise exception using errcode = '55000',
      message = format('earn1c: the database''s LC_CTYPE is %s (locale provider %s), not one E3 accepts (C, POSIX, '
        || 'C.UTF-8, C.utf8, en_US.UTF-8 or en_US.utf8, with libc), so name_key would be computed under an unknown '
        || 'character type; nothing applied',
        (select database_row.datctype from pg_database database_row where database_row.datname = current_database()),
        (select case database_row.datlocprovider when 'c' then 'libc' when 'i' then 'icu'
                  else database_row.datlocprovider::text end
           from pg_database database_row where database_row.datname = current_database()));
  end if;

  -- What step 3 compares: schema partner as it was, this transaction's own row counters (inserted, updated,
  -- deleted; kept while track_counts is on, PostgreSQL's default) for the shared and partner tables this file must
  -- not write, and the triggers already on the three identity tables.
  select namespace.nspowner::text || ' ' || coalesce(namespace.nspacl::text, '') into schema_before
    from pg_namespace namespace where namespace.nspname = 'partner';
  select array_agg(counter.value order by watched.position, counter.kind) into shared_writes
    from unnest(array['audit.events', 'identity.organizations', 'identity.facilities',
                      'identity.organization_applications', 'identity.sealed_qa_members', 'partner.members',
                      'partner.events', 'partner.commands']) with ordinality watched(name, position)
   cross join lateral (values (1, pg_stat_get_xact_tuples_inserted(watched.name::regclass)),
                              (2, pg_stat_get_xact_tuples_updated(watched.name::regclass)),
                              (3, pg_stat_get_xact_tuples_deleted(watched.name::regclass))) counter(kind, value);
  select string_agg(trigger_row.oid::text, ',' order by trigger_row.oid) into identity_triggers
    from pg_trigger trigger_row
   where trigger_row.tgrelid in ('identity.organizations'::regclass, 'identity.facilities'::regclass,
                                 'identity.organization_applications'::regclass);

  -- 2. T1-T6, F1, the replacement, F2, the seeds and the grants.
  -- Every statement runs under the fixed search_path set above and names its schema.
  -- The two normalisers come first: they are the expressions of the generated columns, and the duplicate check
  -- compares through them.
  create function partner.normalize_name_key(text)
  returns text
  language sql
  immutable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select lower(regexp_replace($1, '[^[:alnum:]]', '', 'g'))
  $fn$;
  revoke all on function partner.normalize_name_key(text) from public;

  create function partner.normalize_phone_digits(text)
  returns text
  language sql
  immutable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select regexp_replace($1, '[^0-9]', '', 'g')
  $fn$;
  revoke all on function partner.normalize_phone_digits(text) from public;

  -- T1 partner.categories (never deleted).
  create table partner.categories (
    id uuid not null default gen_random_uuid(),
    name text not null,
    status text not null default 'active',
    row_version bigint not null default 1,
    created_at timestamptz not null default clock_timestamp(),
    updated_at timestamptz not null default clock_timestamp(),
    constraint categories_pkey primary key (id),
    constraint categories_name_ck check (btrim(name) <> '' and name = btrim(name) and length(name) <= 100),
    constraint categories_status_ck check (status in ('active', 'inactive')),
    constraint categories_row_version_ck check (row_version > 0)
  );
  create unique index categories_name_uq on partner.categories (lower(name));
  comment on table partner.categories is
    'EARN-1 E3: the kinds of facility a lead can be (contract 5.3). Never deleted. Only the partner functions read '
    'and write it, as its owner.';

  -- T2 partner.services (never deleted). services_rate_ck is contract 5.3's rule with "is not null" on the value:
  -- without it a type with a null value would pass the CHECK (null is not false).
  create table partner.services (
    id uuid not null default gen_random_uuid(),
    name text not null,
    description text not null default '',
    product_code text,
    commission_type text,
    default_commission_value bigint,
    status text not null default 'active',
    row_version bigint not null default 1,
    created_at timestamptz not null default clock_timestamp(),
    updated_at timestamptz not null default clock_timestamp(),
    constraint services_pkey primary key (id),
    constraint services_name_ck check (btrim(name) <> '' and name = btrim(name) and length(name) <= 100),
    constraint services_description_ck check (description = btrim(description) and length(description) <= 500),
    constraint services_product_code_ck check (product_code is null
      or product_code in ('ehr', 'laboratory', 'pharmacy', 'migrate', 'outreach', 'api')),
    constraint services_commission_type_ck check (commission_type is null
      or commission_type in ('percentage', 'fixed')),
    constraint services_rate_ck check ((commission_type is null and default_commission_value is null)
      or (commission_type is not null and default_commission_value is not null and default_commission_value >= 0
          and (commission_type <> 'percentage' or default_commission_value <= 10000))),
    constraint services_status_ck check (status in ('active', 'inactive')),
    constraint services_row_version_ck check (row_version > 0)
  );
  create unique index services_name_uq on partner.services (lower(name));
  comment on table partner.services is
    'EARN-1 E3: the services a lead can take and their default commission rates (contract 5.3). Never deleted. '
    'Only the partner functions read and write it, as its owner.';

  -- T3 partner.leads (never deleted). The three foreign keys that leave the schema are declared here, in the
  -- CREATE TABLE, under the locks of step 0. The composite one is MATCH SIMPLE, so a facility with no organization
  -- would pass it; leads_link_ck refuses that.
  create table partner.leads (
    id uuid not null default gen_random_uuid(),
    name text not null,
    name_key text generated always as (lower(regexp_replace(name, '[^[:alnum:]]', '', 'g'))) stored,
    category_id uuid not null,
    contact_person text not null default '',
    contact_email text,
    contact_phone text not null default '',
    phone_digits text generated always as (regexp_replace(contact_phone, '[^0-9]', '', 'g')) stored,
    state text not null default '',
    city text not null default '',
    address text not null default '',
    member_id uuid not null,
    onboarding_status text not null default 'new',
    notes text not null default '',
    registered_on date not null,
    organization_id uuid,
    facility_id uuid,
    organization_application_id uuid,
    linked_at timestamptz,
    linked_by_account_id uuid,
    created_by_account_id uuid,
    row_version bigint not null default 1,
    created_at timestamptz not null default clock_timestamp(),
    updated_at timestamptz not null default clock_timestamp(),
    constraint leads_pkey primary key (id),
    constraint leads_category_id_fkey foreign key (category_id) references partner.categories (id) on delete restrict,
    constraint leads_member_id_fkey foreign key (member_id) references partner.members (id) on delete restrict,
    constraint leads_organization_id_fkey foreign key (organization_id)
      references identity.organizations (id) on delete restrict,
    constraint leads_facility_id_organization_id_fkey foreign key (facility_id, organization_id)
      references identity.facilities (id, organization_id) on delete restrict,
    constraint leads_organization_application_id_fkey foreign key (organization_application_id)
      references identity.organization_applications (id) on delete restrict,
    constraint leads_name_ck check (btrim(name) <> '' and name = btrim(name) and length(name) <= 200),
    constraint leads_contact_person_ck check (contact_person = btrim(contact_person) and length(contact_person) <= 200),
    constraint leads_contact_email_ck check (contact_email is null or (length(contact_email) between 3 and 254
      and contact_email = lower(btrim(contact_email))
      and contact_email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$')),
    constraint leads_contact_phone_ck check (contact_phone = btrim(contact_phone) and length(contact_phone) <= 40),
    constraint leads_state_ck check (state = btrim(state) and length(state) <= 100),
    constraint leads_city_ck check (city = btrim(city) and length(city) <= 100),
    constraint leads_address_ck check (address = btrim(address) and length(address) <= 500),
    constraint leads_onboarding_status_ck check (onboarding_status in ('new', 'contacted', 'in_progress', 'onboarded',
      'not_interested')),
    constraint leads_notes_ck check (notes = btrim(notes) and length(notes) <= 2000),
    constraint leads_row_version_ck check (row_version > 0),
    constraint leads_link_ck check ((organization_id is null) = (linked_at is null)
      and (facility_id is null or organization_id is not null)
      and (organization_application_id is null or organization_id is not null)),
    constraint leads_linked_by_ck check ((organization_id is null) = (linked_by_account_id is null))
  );
  create unique index leads_organization_uq on partner.leads (organization_id) where organization_id is not null;
  create index leads_member_idx on partner.leads (member_id);
  create index leads_registered_on_idx on partner.leads (registered_on);
  create index leads_name_key_idx on partner.leads (name_key);
  create index leads_phone_digits_idx on partner.leads (phone_digits);
  comment on table partner.leads is
    'EARN-1 E3: the facilities partners register (contract 5.3): contact, attributed member, onboarding status and '
    'the Health ID customer it became. Never deleted. Only the partner functions read and write it, as its owner.';

  -- T4 partner.lead_services: a lead's services, replaced in full by the save functions.
  create table partner.lead_services (
    lead_id uuid not null,
    service_id uuid not null,
    constraint lead_services_pkey primary key (lead_id, service_id),
    constraint lead_services_lead_id_fkey foreign key (lead_id) references partner.leads (id) on delete restrict,
    constraint lead_services_service_id_fkey foreign key (service_id)
      references partner.services (id) on delete restrict
  );
  comment on table partner.lead_services is
    'EARN-1 E3: the services of each lead. Rows are inserted, and deleted only when a save function replaces a '
    'lead''s services; never updated. Only the partner functions read and write it, as its owner.';

  -- T5 partner.lead_status_history (append-only): one row when a lead is made, one per status change.
  create table partner.lead_status_history (
    id uuid not null default gen_random_uuid(),
    lead_id uuid not null,
    from_status text,
    to_status text not null,
    changed_by_account_id uuid,
    changed_at timestamptz not null default clock_timestamp(),
    constraint lead_status_history_pkey primary key (id),
    constraint lead_status_history_lead_id_fkey foreign key (lead_id) references partner.leads (id) on delete restrict,
    constraint lead_status_history_from_ck check (from_status is null or from_status in ('new', 'contacted',
      'in_progress', 'onboarded', 'not_interested')),
    constraint lead_status_history_to_ck check (to_status in ('new', 'contacted', 'in_progress', 'onboarded',
      'not_interested')),
    constraint lead_status_history_change_ck check (from_status is null or from_status <> to_status)
  );
  create index lead_status_history_lead_idx on partner.lead_status_history (lead_id, changed_at);
  comment on table partner.lead_status_history is
    'EARN-1 E3: each lead''s onboarding status changes. Append-only. Only the partner functions read and write it, '
    'as its owner.';

  -- T6 partner.duplicate_reviews (append-only): an admin's reason for keeping a lead that matched another.
  create table partner.duplicate_reviews (
    id uuid not null default gen_random_uuid(),
    lead_id uuid not null,
    matched_lead_id uuid not null,
    reason text not null,
    reviewed_by_account_id uuid not null,
    created_at timestamptz not null default clock_timestamp(),
    constraint duplicate_reviews_pkey primary key (id),
    constraint duplicate_reviews_lead_id_fkey foreign key (lead_id) references partner.leads (id) on delete restrict,
    constraint duplicate_reviews_matched_lead_id_fkey foreign key (matched_lead_id)
      references partner.leads (id) on delete restrict,
    constraint duplicate_reviews_self_ck check (matched_lead_id <> lead_id),
    constraint duplicate_reviews_reason_ck check (reason = btrim(reason) and length(reason) between 10 and 1000)
  );
  create index duplicate_reviews_lead_idx on partner.duplicate_reviews (lead_id);
  comment on table partner.duplicate_reviews is
    'EARN-1 E3: one row per lead an admin kept although it matched another, with the admin''s reason. Append-only. '
    'Only the partner functions read and write it, as its owner.';

  -- lead_services_guard: a lead's services are never updated, and deleted only by a save function, which names the
  -- lead in partner.lead_services_replace (this transaction only) right before it replaces them. The functions are
  -- the only writers; this is the backstop of contract 5.3.
  create function partner.lead_services_guard()
  returns trigger
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  begin
    if tg_op = 'DELETE' and current_setting('partner.lead_services_replace', true) = old.lead_id::text then
      return old;
    end if;
    raise exception using errcode = '55000', message = 'PARTNER_LEAD_SERVICES_IMMUTABLE';
  end
  $fn$;
  revoke all on function partner.lead_services_guard() from public;

  -- Row level security on every table: enabled and forced, the owner-relative policy of contract 5.1 (the owner's
  -- name is never written, so a reassigned owner still reads its rows; exact equality, so a member of the owner
  -- reads none), nothing for PUBLIC and no privilege for any other role; and TRUNCATE refused, even to the owner.
  foreach table_name in array e3_tables loop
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
  -- Append-only tables refuse UPDATE and DELETE; the others refuse DELETE (platform.reject_mutation, pinned).
  create trigger no_delete before delete on partner.categories
    for each row execute function platform.reject_mutation();
  create trigger no_delete before delete on partner.services
    for each row execute function platform.reject_mutation();
  create trigger no_delete before delete on partner.leads
    for each row execute function platform.reject_mutation();
  create trigger lead_services_guard before update or delete on partner.lead_services
    for each row execute function partner.lead_services_guard();
  create trigger append_only before update or delete on partner.lead_status_history
    for each row execute function platform.reject_mutation();
  create trigger append_only before update or delete on partner.duplicate_reviews
    for each row execute function platform.reject_mutation();

  -- F1. The helpers of contract 6.1 that these tables are enough for, and two internal ones (no grant on any).
  -- duplicate_matches: the leads with the same name key and the same phone digits or email (an empty key, empty
  -- digits or no email match nothing), across every network on one side only (qa_side, the attributed member's
  -- is_qa; Q-R6), but not except_lead itself.
  create function partner.duplicate_matches(name text, phone text, email text, except_lead uuid, qa_side boolean)
  returns setof uuid
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select lead_row.id
      from partner.leads lead_row
      join partner.members member_row on member_row.id = lead_row.member_id
     where partner.normalize_name_key($1) <> ''
       and lead_row.name_key = partner.normalize_name_key($1)
       and ((partner.normalize_phone_digits(coalesce($2, '')) <> ''
             and lead_row.phone_digits = partner.normalize_phone_digits(coalesce($2, '')))
            or (nullif(partner.normalize_email($3), '') is not null
                and lead_row.contact_email = nullif(partner.normalize_email($3), '')))
       and lead_row.id is distinct from $4
       and member_row.is_qa = $5
     order by lead_row.id
  $fn$;
  revoke all on function partner.duplicate_matches(text, text, text, uuid, boolean) from public;

  -- identity_name_match: the name key equals the key of a Health ID facility's name (every facility). An admin hint
  -- only; nothing a partner sees uses it.
  create function partner.identity_name_match(name text)
  returns boolean
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_key text := partner.normalize_name_key($1);
  begin
    return coalesce(v_key <> ''
                    and exists (select 1 from identity.facilities facility_row
                                 where partner.normalize_name_key(facility_row.name) = v_key), false);
  end
  $fn$;
  revoke all on function partner.identity_name_match(text) from public;

  -- lead_commissions: a lead's commissions as EarningRow (contract 9), the given member's only when member is not
  -- null. A stand-in, exact while no commission table exists; E4 or E5, whichever builds EarningRow, replaces it
  -- (CREATE OR REPLACE, the same signature), so lead_get and admin_lead_get are never replaced.
  create function partner.lead_commissions(lead uuid, member uuid)
  returns jsonb
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select '[]'::jsonb
  $fn$;
  revoke all on function partner.lead_commissions(uuid, uuid) from public;

  -- lead_json: a lead as LeadRow (contract 9), or as AdminLeadRow for the admin functions (its customer link and
  -- identityNameMatch), built in one place so first answers, replays and lists agree.
  create function partner.lead_json(lead uuid, admin_view boolean)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_lead jsonb;
  begin
    select jsonb_build_object(
             'id', lead_row.id, 'name', lead_row.name, 'categoryId', lead_row.category_id,
             'categoryName', category_row.name, 'contactPerson', lead_row.contact_person,
             'contactEmail', lead_row.contact_email, 'contactPhone', lead_row.contact_phone,
             'state', lead_row.state, 'city', lead_row.city, 'address', lead_row.address,
             'memberId', lead_row.member_id, 'memberName', member_row.full_name,
             'onboardingStatus', lead_row.onboarding_status,
             'registeredOn', to_char(lead_row.registered_on, 'YYYY-MM-DD'), 'notes', lead_row.notes,
             'serviceIds', coalesce((select jsonb_agg(link_row.service_id order by link_row.service_id::text collate "C")
                                       from partner.lead_services link_row where link_row.lead_id = lead_row.id),
                                    '[]'::jsonb),
             'linkedToCustomer', lead_row.organization_id is not null, 'rowVersion', lead_row.row_version,
             'createdAt', to_char(lead_row.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
             'updatedAt', to_char(lead_row.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'))
           || case when $2 then jsonb_build_object(
                'organizationId', lead_row.organization_id, 'facilityId', lead_row.facility_id,
                'organizationApplicationId', lead_row.organization_application_id,
                'linkedAt', to_char(lead_row.linked_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
                'identityNameMatch', partner.identity_name_match(lead_row.name))
              else '{}'::jsonb end
      into v_lead
      from partner.leads lead_row
      join partner.categories category_row on category_row.id = lead_row.category_id
      join partner.members member_row on member_row.id = lead_row.member_id
     where lead_row.id = $1;
    return v_lead;
  end
  $fn$;
  revoke all on function partner.lead_json(uuid, boolean) from public;

  -- member_totals (contract 5.6), replacing E2's stand-in (its body pinned in step 1c; CREATE OR REPLACE keeps the
  -- signature, the columns, the owner and the ACL): facilities and onboarded count the member's leads. The ledger
  -- figures stay 0, exact while no commission or payment table exists; E4 and E5 replace it again.
  create or replace function partner.member_totals(member uuid)
  returns table (earned_kobo bigint, paid_kobo bigint, outstanding_kobo bigint, facilities integer, onboarded integer)
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select 0::bigint, 0::bigint, 0::bigint,
           (select count(*)::integer from partner.leads lead_row where lead_row.member_id = $1),
           (select count(*)::integer from partner.leads lead_row
             where lead_row.member_id = $1 and lead_row.onboarding_status = 'onboarded')
  $fn$;

  -- F2. The entry points, granted to the identity and schema test runtimes (step 2, grants).
  -- 6.3 #17 leads_list: the leads of the caller's visible members (contract 4.4); filters onboardingStatus,
  -- categoryId, serviceId, memberId (one outside the scope finds nothing), from and to on the registered day, and q
  -- (name, contact person or contact email, by position, never LIKE); newest registered first.
  create function partner.leads_list(requested_filters jsonb, requested_page integer, requested_page_size integer)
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
    v_status text;
    v_category uuid;
    v_service uuid;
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
     where filter_key not in ('onboardingStatus', 'categoryId', 'serviceId', 'memberId', 'from', 'to', 'q')
     order by filter_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    if v_filters ? 'onboardingStatus' then
      if jsonb_typeof(v_filters->'onboardingStatus') <> 'string'
         or v_filters->>'onboardingStatus' not in ('new', 'contacted', 'in_progress', 'onboarded', 'not_interested') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "onboardingStatus"}';
      end if;
      v_status := v_filters->>'onboardingStatus';
    end if;
    foreach v_field in array array['categoryId', 'serviceId', 'memberId'] loop
      if v_filters ? v_field then
        if jsonb_typeof(v_filters->v_field) <> 'string'
           or v_filters->>v_field !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
          raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
            detail = jsonb_build_object('field', v_field)::text;
        end if;
        if v_field = 'categoryId' then v_category := (v_filters->>v_field)::uuid;
        elsif v_field = 'serviceId' then v_service := (v_filters->>v_field)::uuid;
        else v_member := (v_filters->>v_field)::uuid;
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
      from partner.leads lead_row
     where lead_row.member_id in (select partner.visible_members(v_caller))
       and (v_member is null or lead_row.member_id = v_member)
       and (v_status is null or lead_row.onboarding_status = v_status)
       and (v_category is null or lead_row.category_id = v_category)
       and (v_service is null or exists (select 1 from partner.lead_services link_row
                                          where link_row.lead_id = lead_row.id and link_row.service_id = v_service))
       and (v_from is null or lead_row.registered_on >= v_from)
       and (v_to is null or lead_row.registered_on <= v_to)
       and (v_q is null or strpos(lower(lead_row.name), v_q) > 0 or strpos(lower(lead_row.contact_person), v_q) > 0
            or strpos(coalesce(lead_row.contact_email, ''), v_q) > 0);
    select coalesce(jsonb_agg(partner.lead_json(page_row.id, false) order by page_row.ordinal), '[]'::jsonb)
      into v_items
      from (select lead_row.id,
                   row_number() over (order by lead_row.registered_on desc, lower(lead_row.name), lead_row.id)
                     as ordinal
              from partner.leads lead_row
             where lead_row.member_id in (select partner.visible_members(v_caller))
               and (v_member is null or lead_row.member_id = v_member)
               and (v_status is null or lead_row.onboarding_status = v_status)
               and (v_category is null or lead_row.category_id = v_category)
               and (v_service is null or exists (select 1 from partner.lead_services link_row
                                                  where link_row.lead_id = lead_row.id
                                                    and link_row.service_id = v_service))
               and (v_from is null or lead_row.registered_on >= v_from)
               and (v_to is null or lead_row.registered_on <= v_to)
               and (v_q is null or strpos(lower(lead_row.name), v_q) > 0
                    or strpos(lower(lead_row.contact_person), v_q) > 0
                    or strpos(coalesce(lead_row.contact_email, ''), v_q) > 0)
             order by lead_row.registered_on desc, lower(lead_row.name), lead_row.id
             limit $3 offset ($2::bigint - 1) * $3) page_row;
    return jsonb_build_object('items', v_items, 'page', $2, 'pageSize', $3, 'total', v_total);
  end
  $fn$;
  revoke all on function partner.leads_list(jsonb, integer, integer) from public;

  -- 6.3 #18 lead_get: one lead of the caller's visible members, else 404 (an unknown id answers the same). Its
  -- status history, the caller's own commissions on it, and its team events in the caller's scope (the lead as the
  -- entity, or named as details.leadId), newest first, at most 50.
  create function partner.lead_get(requested_lead_id uuid)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.lead.read');
  begin
    if $1 is null or not exists (select 1 from partner.leads lead_row
                                  where lead_row.id = $1
                                    and lead_row.member_id in (select partner.visible_members(v_caller))) then
      raise exception using errcode = 'HP404', message = 'LEAD_NOT_FOUND';
    end if;
    return partner.lead_json($1, false)
      || jsonb_build_object(
           'statusHistory', coalesce((
             select jsonb_agg(jsonb_build_object('fromStatus', history_row.from_status, 'toStatus', history_row.to_status,
                                                 'changedAt', to_char(history_row.changed_at at time zone 'UTC',
                                                                      'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'))
                              order by history_row.changed_at, history_row.id)
               from partner.lead_status_history history_row where history_row.lead_id = $1), '[]'::jsonb),
           'commissions', partner.lead_commissions($1, v_caller),
           'activity', coalesce((
             select jsonb_agg(partner.event_json(page_row.event_value, false)
                              order by page_row.created_at desc, page_row.id desc)
               from (select event_row as event_value, event_row.created_at, event_row.id
                       from partner.events event_row
                      where event_row.scope_kind = 'team'
                        and event_row.scope_member_id in (select partner.visible_members(v_caller))
                        and ((event_row.entity_type = 'lead' and event_row.entity_id = $1)
                             or event_row.details->>'leadId' = $1::text)
                      order by event_row.created_at desc, event_row.id desc
                      limit 50) page_row), '[]'::jsonb));
  end
  $fn$;
  revoke all on function partner.lead_get(uuid) from public;

  -- 6.3 #19 lead_create: a lead for the caller or one of its visible members (active), on that member's side for
  -- the duplicate check. A replay answers only while the lead is still in the caller's scope.
  create function partner.lead_create(requested_lead jsonb, requested_service_ids uuid[], requested_key text,
    requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.lead.write');
    v_account uuid := platform.current_account_id();
    v_body jsonb := $1;
    v_lead uuid;
    v_field text;
    v_limit integer;
    v_email text;
    v_day date;
    v_member uuid;
    v_member_status text;
    v_side boolean;
    v_status text;
  begin
    v_lead := partner.command_replay($3, $4, 'partner.lead.create');
    if v_lead is not null then
      if not exists (select 1 from partner.leads lead_row
                      where lead_row.id = v_lead and lead_row.member_id in (select partner.visible_members(v_caller))) then
        raise exception using errcode = 'HP404', message = 'LEAD_NOT_FOUND';
      end if;
      return jsonb_build_object('id', v_lead, 'replayed', true);
    end if;
    if v_body is null or jsonb_typeof(v_body) <> 'object' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "lead"}';
    end if;
    select body_key into v_field from jsonb_object_keys(v_body) body_key
     where body_key not in ('name', 'categoryId', 'contactPerson', 'contactEmail', 'contactPhone', 'state', 'city',
                            'address', 'memberId', 'onboardingStatus', 'registeredOn', 'notes')
     order by body_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    foreach v_field in array array['name', 'categoryId', 'registeredOn'] loop
      if not v_body ? v_field then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    for v_field, v_limit in
      select wanted.name, wanted.max_length
        from (values ('name', 200), ('contactPerson', 200), ('contactPhone', 40), ('state', 100), ('city', 100),
                     ('address', 500), ('notes', 2000)) wanted(name, max_length)
    loop
      if v_body ? v_field and (jsonb_typeof(v_body->v_field) <> 'string'
                               or length(btrim(v_body->>v_field)) > v_limit
                               or (v_field = 'name' and btrim(v_body->>v_field) = '')) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    foreach v_field in array array['categoryId', 'memberId'] loop
      if v_body ? v_field and (jsonb_typeof(v_body->v_field) <> 'string'
                               or v_body->>v_field !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    if v_body ? 'contactEmail' and jsonb_typeof(v_body->'contactEmail') <> 'null' then
      v_email := nullif(partner.normalize_email(v_body->>'contactEmail'), '');
      if jsonb_typeof(v_body->'contactEmail') <> 'string'
         or (v_email is not null and (length(v_email) not between 3 and 254
                                      or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$')) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "contactEmail"}';
      end if;
    end if;
    if v_body ? 'onboardingStatus'
       and (jsonb_typeof(v_body->'onboardingStatus') <> 'string'
            or v_body->>'onboardingStatus' not in ('new', 'contacted', 'in_progress', 'onboarded', 'not_interested')) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "onboardingStatus"}';
    end if;
    begin
      if jsonb_typeof(v_body->'registeredOn') <> 'string'
         or v_body->>'registeredOn' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
        raise exception using errcode = '22007';
      end if;
      v_day := (v_body->>'registeredOn')::date;
    exception when others then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "registeredOn"}';
    end;
    if $2 is null or coalesce(array_ndims($2), 1) <> 1 or array_position($2, null) is not null
       or cardinality($2) <> (select count(distinct wanted.service_id) from unnest($2) wanted(service_id)) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "serviceIds"}';
    end if;
    -- The member: the caller unless named; one outside the caller's scope is unknown to it (contract 4.4).
    v_member := coalesce((v_body->>'memberId')::uuid, v_caller);
    select member_row.status, member_row.is_qa into v_member_status, v_side
      from partner.members member_row
     where member_row.id = v_member and member_row.id in (select partner.visible_members(v_caller));
    if not found then
      raise exception using errcode = 'HP404', message = 'MEMBER_NOT_FOUND';
    end if;
    if v_member_status <> 'active' then
      raise exception using errcode = 'HP422', message = 'MEMBER_INACTIVE';
    end if;
    if v_day > partner.lagos_day(clock_timestamp()) then
      raise exception using errcode = 'HP422', message = 'DATE_IN_FUTURE', detail = '{"field": "registeredOn"}';
    end if;
    if not exists (select 1 from partner.categories category_row
                    where category_row.id = (v_body->>'categoryId')::uuid and category_row.status = 'active') then
      raise exception using errcode = 'HP422', message = 'CATEGORY_INACTIVE', detail = '{"field": "categoryId"}';
    end if;
    if exists (select 1 from unnest($2) wanted(service_id)
                where not exists (select 1 from partner.services service_row
                                   where service_row.id = wanted.service_id and service_row.status = 'active')) then
      raise exception using errcode = 'HP422', message = 'SERVICE_INACTIVE', detail = '{"field": "serviceIds"}';
    end if;
    -- The leads lock makes the duplicate check exact across sessions.
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-leads', 0));
    if exists (select 1 from partner.duplicate_matches(v_body->>'name', v_body->>'contactPhone', v_email, null, v_side)) then
      raise exception using errcode = 'HP409', message = 'POTENTIAL_DUPLICATE';
    end if;
    v_status := coalesce(v_body->>'onboardingStatus', 'new');
    insert into partner.leads as lead_row (name, category_id, contact_person, contact_email, contact_phone, state, city,
      address, member_id, onboarding_status, notes, registered_on, created_by_account_id)
    values (btrim(v_body->>'name'), (v_body->>'categoryId')::uuid, btrim(coalesce(v_body->>'contactPerson', '')),
      v_email, btrim(coalesce(v_body->>'contactPhone', '')), btrim(coalesce(v_body->>'state', '')),
      btrim(coalesce(v_body->>'city', '')), btrim(coalesce(v_body->>'address', '')), v_member, v_status,
      btrim(coalesce(v_body->>'notes', '')), v_day, v_account)
    returning lead_row.id into v_lead;
    insert into partner.lead_services (lead_id, service_id)
    select v_lead, wanted.service_id from unnest($2) wanted(service_id);
    insert into partner.lead_status_history (lead_id, from_status, to_status, changed_by_account_id)
    values (v_lead, null, v_status, v_account);
    perform partner.record_event('partner', v_account, v_caller, v_member, 'team', 'lead.created', 'lead', v_lead,
      jsonb_build_object('memberId', v_member, 'categoryId', (v_body->>'categoryId')::uuid, 'onboardingStatus', v_status));
    perform partner.audit('partner.lead.create', 'success', 'partner-lead', v_lead,
      jsonb_build_object('partnerMemberId', v_caller, 'leadId', v_lead, 'memberId', v_member));
    perform partner.command_record($3, $4, 'partner.lead.create', v_lead);
    return jsonb_build_object('id', v_lead, 'replayed', false);
  end
  $fn$;
  revoke all on function partner.lead_create(jsonb, uuid[], text, text) from public;

  -- 6.3 #20 lead_update: PATCH of a lead of the caller's visible members, never its member. requested_service_ids
  -- null keeps the services, an array replaces them in full. The lead's member must be active. A category change and
  -- an added service must be active (those already on the lead may stay). The duplicate check runs only when the
  -- name key, the phone digits or the email changes.
  create function partner.lead_update(requested_lead_id uuid, requested_changes jsonb, requested_service_ids uuid[],
    requested_row_version bigint, requested_key text, requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.lead.write');
    v_account uuid := platform.current_account_id();
    v_changes jsonb := coalesce($2, '{}'::jsonb);
    v_lead partner.leads%rowtype;
    v_after partner.leads%rowtype;
    v_replayed uuid;
    v_field text;
    v_limit integer;
    v_email text;
    v_day date;
    v_member_status text;
    v_side boolean;
    v_name text;
    v_phone text;
    v_services uuid[];
    v_services_changed boolean := false;
  begin
    v_replayed := partner.command_replay($5, $6, 'partner.lead.update');
    if v_replayed is not null then
      if not exists (select 1 from partner.leads lead_row
                      where lead_row.id = v_replayed
                        and lead_row.member_id in (select partner.visible_members(v_caller))) then
        raise exception using errcode = 'HP404', message = 'LEAD_NOT_FOUND';
      end if;
      return partner.lead_json(v_replayed, false) || jsonb_build_object('replayed', true);
    end if;
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-leads', 0));
    select lead_row.* into v_lead from partner.leads lead_row
     where lead_row.id = $1 and lead_row.member_id in (select partner.visible_members(v_caller))
       for no key update of lead_row;
    if not found then
      raise exception using errcode = 'HP404', message = 'LEAD_NOT_FOUND';
    end if;
    if jsonb_typeof(v_changes) <> 'object' or (v_changes = '{}'::jsonb and $3 is null) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "changes"}';
    end if;
    select change_key into v_field from jsonb_object_keys(v_changes) change_key
     where change_key not in ('name', 'categoryId', 'contactPerson', 'contactEmail', 'contactPhone', 'state', 'city',
                              'address', 'onboardingStatus', 'registeredOn', 'notes')
     order by change_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    for v_field, v_limit in
      select wanted.name, wanted.max_length
        from (values ('name', 200), ('contactPerson', 200), ('contactPhone', 40), ('state', 100), ('city', 100),
                     ('address', 500), ('notes', 2000)) wanted(name, max_length)
    loop
      if v_changes ? v_field and (jsonb_typeof(v_changes->v_field) <> 'string'
                                  or length(btrim(v_changes->>v_field)) > v_limit
                                  or (v_field = 'name' and btrim(v_changes->>v_field) = '')) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    if v_changes ? 'categoryId'
       and (jsonb_typeof(v_changes->'categoryId') <> 'string'
            or v_changes->>'categoryId' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "categoryId"}';
    end if;
    v_email := v_lead.contact_email;
    if v_changes ? 'contactEmail' then
      v_email := nullif(partner.normalize_email(v_changes->>'contactEmail'), '');
      if jsonb_typeof(v_changes->'contactEmail') not in ('string', 'null')
         or (v_email is not null and (length(v_email) not between 3 and 254
                                      or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$')) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "contactEmail"}';
      end if;
    end if;
    if v_changes ? 'onboardingStatus'
       and (jsonb_typeof(v_changes->'onboardingStatus') <> 'string'
            or v_changes->>'onboardingStatus' not in ('new', 'contacted', 'in_progress', 'onboarded', 'not_interested')) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "onboardingStatus"}';
    end if;
    if v_changes ? 'registeredOn' then
      begin
        if jsonb_typeof(v_changes->'registeredOn') <> 'string'
           or v_changes->>'registeredOn' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
          raise exception using errcode = '22007';
        end if;
        v_day := (v_changes->>'registeredOn')::date;
      exception when others then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "registeredOn"}';
      end;
    end if;
    if $3 is not null and (coalesce(array_ndims($3), 1) <> 1 or array_position($3, null) is not null
                           or cardinality($3) <> (select count(distinct wanted.service_id)
                                                    from unnest($3) wanted(service_id))) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "serviceIds"}';
    end if;
    if $4 is null or $4 <> v_lead.row_version then
      raise exception using errcode = 'HP412', message = 'VERSION_CONFLICT';
    end if;
    select member_row.status, member_row.is_qa into v_member_status, v_side
      from partner.members member_row where member_row.id = v_lead.member_id;
    if v_member_status <> 'active' then
      raise exception using errcode = 'HP422', message = 'MEMBER_INACTIVE';
    end if;
    if v_day > partner.lagos_day(clock_timestamp()) then
      raise exception using errcode = 'HP422', message = 'DATE_IN_FUTURE', detail = '{"field": "registeredOn"}';
    end if;
    if v_changes ? 'categoryId' and (v_changes->>'categoryId')::uuid <> v_lead.category_id
       and not exists (select 1 from partner.categories category_row
                        where category_row.id = (v_changes->>'categoryId')::uuid and category_row.status = 'active') then
      raise exception using errcode = 'HP422', message = 'CATEGORY_INACTIVE', detail = '{"field": "categoryId"}';
    end if;
    v_services := array(select link_row.service_id from partner.lead_services link_row
                          where link_row.lead_id = v_lead.id order by link_row.service_id);
    if $3 is not null
       and exists (select 1 from unnest($3) wanted(service_id)
                    where wanted.service_id <> all (v_services)
                      and not exists (select 1 from partner.services service_row
                                       where service_row.id = wanted.service_id and service_row.status = 'active')) then
      raise exception using errcode = 'HP422', message = 'SERVICE_INACTIVE', detail = '{"field": "serviceIds"}';
    end if;
    v_name := coalesce(btrim(v_changes->>'name'), v_lead.name);
    v_phone := coalesce(btrim(v_changes->>'contactPhone'), v_lead.contact_phone);
    if (partner.normalize_name_key(v_name) <> v_lead.name_key
        or partner.normalize_phone_digits(v_phone) <> v_lead.phone_digits
        or v_email is distinct from v_lead.contact_email)
       and exists (select 1 from partner.duplicate_matches(v_name, v_phone, v_email, v_lead.id, v_side)) then
      raise exception using errcode = 'HP409', message = 'POTENTIAL_DUPLICATE';
    end if;
    update partner.leads lead_row
       set name = v_name,
           category_id = coalesce((v_changes->>'categoryId')::uuid, lead_row.category_id),
           contact_person = coalesce(btrim(v_changes->>'contactPerson'), lead_row.contact_person),
           contact_email = v_email,
           contact_phone = v_phone,
           state = coalesce(btrim(v_changes->>'state'), lead_row.state),
           city = coalesce(btrim(v_changes->>'city'), lead_row.city),
           address = coalesce(btrim(v_changes->>'address'), lead_row.address),
           onboarding_status = coalesce(v_changes->>'onboardingStatus', lead_row.onboarding_status),
           notes = coalesce(btrim(v_changes->>'notes'), lead_row.notes),
           registered_on = coalesce(v_day, lead_row.registered_on),
           row_version = lead_row.row_version + 1, updated_at = clock_timestamp()
     where lead_row.id = v_lead.id
    returning lead_row.* into v_after;
    if $3 is not null then
      v_services_changed := v_services is distinct from array(select wanted.service_id from unnest($3) wanted(service_id)
                                                               order by wanted.service_id);
      if v_services_changed then
        perform set_config('partner.lead_services_replace', v_lead.id::text, true);
        delete from partner.lead_services link_row where link_row.lead_id = v_lead.id;
        perform set_config('partner.lead_services_replace', '', true);
        insert into partner.lead_services (lead_id, service_id)
        select v_lead.id, wanted.service_id from unnest($3) wanted(service_id);
      end if;
    end if;
    if v_after.onboarding_status <> v_lead.onboarding_status then
      insert into partner.lead_status_history (lead_id, from_status, to_status, changed_by_account_id)
      values (v_lead.id, v_lead.onboarding_status, v_after.onboarding_status, v_account);
      perform partner.record_event('partner', v_account, v_caller, v_after.member_id, 'team', 'lead.status-changed',
        'lead', v_lead.id, jsonb_build_object('fromStatus', v_lead.onboarding_status,
                                              'toStatus', v_after.onboarding_status));
    end if;
    if v_services_changed
       or (v_after.name, v_after.category_id, v_after.contact_person, v_after.contact_email, v_after.contact_phone,
           v_after.state, v_after.city, v_after.address, v_after.notes, v_after.registered_on)
          is distinct from (v_lead.name, v_lead.category_id, v_lead.contact_person, v_lead.contact_email,
                            v_lead.contact_phone, v_lead.state, v_lead.city, v_lead.address, v_lead.notes,
                            v_lead.registered_on) then
      perform partner.record_event('partner', v_account, v_caller, v_after.member_id, 'team', 'lead.updated', 'lead',
        v_lead.id, jsonb_build_object('servicesChanged', v_services_changed));
    end if;
    perform partner.audit('partner.lead.update', 'success', 'partner-lead', v_lead.id,
      jsonb_build_object('partnerMemberId', v_caller, 'leadId', v_lead.id,
                         'statusChanged', v_after.onboarding_status <> v_lead.onboarding_status,
                         'servicesChanged', v_services_changed));
    perform partner.command_record($5, $6, 'partner.lead.update', v_lead.id);
    return partner.lead_json(v_lead.id, false) || jsonb_build_object('replayed', false);
  end
  $fn$;
  revoke all on function partner.lead_update(uuid, jsonb, uuid[], bigint, text, text) from public;

  -- 6.3 #21 services_list: the active services, by name.
  create function partner.services_list()
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.self.read');
  begin
    return jsonb_build_object('items', coalesce((
      select jsonb_agg(jsonb_build_object('id', service_row.id, 'name', service_row.name,
                                          'description', service_row.description,
                                          'productCode', service_row.product_code)
                       order by lower(service_row.name), service_row.id)
        from partner.services service_row where service_row.status = 'active'), '[]'::jsonb));
  end
  $fn$;
  revoke all on function partner.services_list() from public;

  -- 6.3 #22 categories_list: the active categories, by name.
  create function partner.categories_list()
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.self.read');
  begin
    return jsonb_build_object('items', coalesce((
      select jsonb_agg(jsonb_build_object('id', category_row.id, 'name', category_row.name)
                       order by lower(category_row.name), category_row.id)
        from partner.categories category_row where category_row.status = 'active'), '[]'::jsonb));
  end
  $fn$;
  revoke all on function partner.categories_list() from public;

  -- 6.4 #36 admin_services_list: every service with its default rate, by name.
  create function partner.admin_services_list()
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.read');
  begin
    return jsonb_build_object('items', coalesce((
      select jsonb_agg(jsonb_build_object('id', service_row.id, 'name', service_row.name,
                                          'description', service_row.description,
                                          'productCode', service_row.product_code,
                                          'commissionType', service_row.commission_type,
                                          'defaultCommissionValue', service_row.default_commission_value,
                                          'status', service_row.status, 'rowVersion', service_row.row_version)
                       order by lower(service_row.name), service_row.id)
        from partner.services service_row), '[]'::jsonb));
  end
  $fn$;
  revoke all on function partner.admin_services_list() from public;

  -- 6.4 #37 admin_services_save: POST (id and version null) or PATCH of a service, under the ledger lock (a rate is
  -- configuration the ledger reads), ending with validate_rates. A name another service has, in any case, is 409.
  -- A replay of a service that no longer exists (only after an undo) is 404, as for the admin lead writes below.
  create function partner.admin_services_save(requested_service_id uuid, requested_service jsonb,
    requested_row_version bigint, requested_key text, requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.manage');
    v_command text := case when $1 is null then 'admin.partner.service.create' else 'admin.partner.service.update' end;
    v_body jsonb := $2;
    v_service partner.services%rowtype;
    v_id uuid;
    v_replayed boolean;
    v_field text;
    v_name text;
    v_type text;
    v_value bigint;
  begin
    v_id := partner.command_replay($4, $5, v_command);
    v_replayed := v_id is not null;
    if v_replayed and not exists (select 1 from partner.services service_row where service_row.id = v_id) then
      raise exception using errcode = 'HP404', message = 'SERVICE_NOT_FOUND';
    end if;
    if not v_replayed then
      if v_body is null or jsonb_typeof(v_body) <> 'object' or ($1 is not null and v_body = '{}'::jsonb) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "service"}';
      end if;
      select body_key into v_field from jsonb_object_keys(v_body) body_key
       where body_key not in ('name', 'description', 'productCode', 'commissionType', 'defaultCommissionValue', 'status')
       order by body_key limit 1;
      if v_field is not null then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
      if $1 is null and not v_body ? 'name' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "name"}';
      end if;
      if $1 is null and $3 is not null then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "rowVersion"}';
      end if;
      if v_body ? 'name' and (jsonb_typeof(v_body->'name') <> 'string' or btrim(v_body->>'name') = ''
                              or length(btrim(v_body->>'name')) > 100) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "name"}';
      end if;
      if v_body ? 'description' and (jsonb_typeof(v_body->'description') <> 'string'
                                     or length(btrim(v_body->>'description')) > 500) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "description"}';
      end if;
      if v_body ? 'productCode' and jsonb_typeof(v_body->'productCode') <> 'null'
         and (jsonb_typeof(v_body->'productCode') <> 'string'
              or v_body->>'productCode' not in ('ehr', 'laboratory', 'pharmacy', 'migrate', 'outreach', 'api')) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "productCode"}';
      end if;
      if v_body ? 'commissionType' and jsonb_typeof(v_body->'commissionType') <> 'null'
         and (jsonb_typeof(v_body->'commissionType') <> 'string'
              or v_body->>'commissionType' not in ('percentage', 'fixed')) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "commissionType"}';
      end if;
      if v_body ? 'defaultCommissionValue' and jsonb_typeof(v_body->'defaultCommissionValue') <> 'null'
         and (jsonb_typeof(v_body->'defaultCommissionValue') <> 'number'
              or (v_body->>'defaultCommissionValue')::numeric < 0
              or (v_body->>'defaultCommissionValue')::numeric >= 9007199254740992
              or (v_body->>'defaultCommissionValue')::numeric <> trunc((v_body->>'defaultCommissionValue')::numeric)) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = '{"field": "defaultCommissionValue"}';
      end if;
      if v_body ? 'status' and (jsonb_typeof(v_body->'status') <> 'string'
                                or v_body->>'status' not in ('active', 'inactive')) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "status"}';
      end if;
      perform pg_advisory_xact_lock(hashtextextended('hid-partner-ledger', 0));
      if $1 is not null then
        select service_row.* into v_service from partner.services service_row
         where service_row.id = $1 for no key update of service_row;
        if not found then
          raise exception using errcode = 'HP404', message = 'SERVICE_NOT_FOUND';
        end if;
        if $3 is null or $3 <> v_service.row_version then
          raise exception using errcode = 'HP412', message = 'VERSION_CONFLICT';
        end if;
      end if;
      v_name := coalesce(btrim(v_body->>'name'), v_service.name);
      v_type := case when v_body ? 'commissionType' then v_body->>'commissionType' else v_service.commission_type end;
      v_value := case when v_body ? 'defaultCommissionValue' then (v_body->>'defaultCommissionValue')::numeric::bigint
                      else v_service.default_commission_value end;
      if not coalesce((v_type is null and v_value is null)
                      or (v_type is not null and v_value >= 0 and (v_type <> 'percentage' or v_value <= 10000)), false) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = '{"field": "defaultCommissionValue"}';
      end if;
      if exists (select 1 from partner.services other_row
                  where lower(other_row.name) = lower(v_name) and other_row.id is distinct from $1) then
        raise exception using errcode = 'HP409', message = 'NAME_IN_USE';
      end if;
      begin
        if $1 is null then
          insert into partner.services as service_row (name, description, product_code, commission_type,
            default_commission_value, status)
          values (v_name, btrim(coalesce(v_body->>'description', '')), v_body->>'productCode', v_type, v_value,
            coalesce(v_body->>'status', 'active'))
          returning service_row.id into v_id;
        else
          update partner.services service_row
             set name = v_name,
                 description = coalesce(btrim(v_body->>'description'), service_row.description),
                 product_code = case when v_body ? 'productCode' then v_body->>'productCode'
                                     else service_row.product_code end,
                 commission_type = v_type, default_commission_value = v_value,
                 status = coalesce(v_body->>'status', service_row.status),
                 row_version = service_row.row_version + 1, updated_at = clock_timestamp()
           where service_row.id = $1;
          v_id := $1;
        end if;
      exception when unique_violation then
        raise exception using errcode = 'HP409', message = 'NAME_IN_USE';
      end;
      perform partner.validate_rates();
      select service_row.* into v_service from partner.services service_row where service_row.id = v_id;
      perform partner.record_event('platform', v_admin, null, null, 'team', 'service.saved', 'service', v_id,
        jsonb_build_object('created', $1 is null, 'status', v_service.status));
      perform partner.audit(v_command, 'success', 'partner-service', v_id,
        jsonb_build_object('created', $1 is null, 'status', v_service.status));
      perform partner.command_record($4, $5, v_command, v_id);
    end if;
    return (select jsonb_build_object('id', service_row.id, 'name', service_row.name,
                     'description', service_row.description, 'productCode', service_row.product_code,
                     'commissionType', service_row.commission_type,
                     'defaultCommissionValue', service_row.default_commission_value,
                     'status', service_row.status, 'rowVersion', service_row.row_version, 'replayed', v_replayed)
              from partner.services service_row where service_row.id = v_id);
  end
  $fn$;
  revoke all on function partner.admin_services_save(uuid, jsonb, bigint, text, text) from public;

  -- 6.4 #38 admin_categories_list: every category, by name.
  create function partner.admin_categories_list()
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.read');
  begin
    return jsonb_build_object('items', coalesce((
      select jsonb_agg(jsonb_build_object('id', category_row.id, 'name', category_row.name,
                                          'status', category_row.status, 'rowVersion', category_row.row_version)
                       order by lower(category_row.name), category_row.id)
        from partner.categories category_row), '[]'::jsonb));
  end
  $fn$;
  revoke all on function partner.admin_categories_list() from public;

  -- 6.4 #39 admin_categories_save: POST (id and version null) or PATCH of a category. No advisory lock: a category
  -- holds no rate; its row lock and the unique index on lower(name) are enough. A replay of a category that no
  -- longer exists (only after an undo) is 404.
  create function partner.admin_categories_save(requested_category_id uuid, requested_category jsonb,
    requested_row_version bigint, requested_key text, requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.manage');
    v_command text := case when $1 is null then 'admin.partner.category.create' else 'admin.partner.category.update' end;
    v_body jsonb := $2;
    v_category partner.categories%rowtype;
    v_id uuid;
    v_replayed boolean;
    v_field text;
    v_name text;
  begin
    v_id := partner.command_replay($4, $5, v_command);
    v_replayed := v_id is not null;
    if v_replayed and not exists (select 1 from partner.categories category_row where category_row.id = v_id) then
      raise exception using errcode = 'HP404', message = 'CATEGORY_NOT_FOUND';
    end if;
    if not v_replayed then
      if v_body is null or jsonb_typeof(v_body) <> 'object' or ($1 is not null and v_body = '{}'::jsonb) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "category"}';
      end if;
      select body_key into v_field from jsonb_object_keys(v_body) body_key
       where body_key not in ('name', 'status') order by body_key limit 1;
      if v_field is not null then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
      if $1 is null and not v_body ? 'name' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "name"}';
      end if;
      if $1 is null and $3 is not null then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "rowVersion"}';
      end if;
      if v_body ? 'name' and (jsonb_typeof(v_body->'name') <> 'string' or btrim(v_body->>'name') = ''
                              or length(btrim(v_body->>'name')) > 100) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "name"}';
      end if;
      if v_body ? 'status' and (jsonb_typeof(v_body->'status') <> 'string'
                                or v_body->>'status' not in ('active', 'inactive')) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "status"}';
      end if;
      if $1 is not null then
        select category_row.* into v_category from partner.categories category_row
         where category_row.id = $1 for no key update of category_row;
        if not found then
          raise exception using errcode = 'HP404', message = 'CATEGORY_NOT_FOUND';
        end if;
        if $3 is null or $3 <> v_category.row_version then
          raise exception using errcode = 'HP412', message = 'VERSION_CONFLICT';
        end if;
      end if;
      v_name := coalesce(btrim(v_body->>'name'), v_category.name);
      if exists (select 1 from partner.categories other_row
                  where lower(other_row.name) = lower(v_name) and other_row.id is distinct from $1) then
        raise exception using errcode = 'HP409', message = 'NAME_IN_USE';
      end if;
      begin
        if $1 is null then
          insert into partner.categories as category_row (name, status)
          values (v_name, coalesce(v_body->>'status', 'active'))
          returning category_row.id into v_id;
        else
          update partner.categories category_row
             set name = v_name, status = coalesce(v_body->>'status', category_row.status),
                 row_version = category_row.row_version + 1, updated_at = clock_timestamp()
           where category_row.id = $1;
          v_id := $1;
        end if;
      exception when unique_violation then
        raise exception using errcode = 'HP409', message = 'NAME_IN_USE';
      end;
      select category_row.* into v_category from partner.categories category_row where category_row.id = v_id;
      perform partner.record_event('platform', v_admin, null, null, 'team', 'category.saved', 'category', v_id,
        jsonb_build_object('created', $1 is null, 'status', v_category.status));
      perform partner.audit(v_command, 'success', 'partner-category', v_id,
        jsonb_build_object('created', $1 is null, 'status', v_category.status));
      perform partner.command_record($4, $5, v_command, v_id);
    end if;
    return (select jsonb_build_object('id', category_row.id, 'name', category_row.name, 'status', category_row.status,
                     'rowVersion', category_row.row_version, 'replayed', v_replayed)
              from partner.categories category_row where category_row.id = v_id);
  end
  $fn$;
  revoke all on function partner.admin_categories_save(uuid, jsonb, bigint, text, text) from public;

  -- 6.4 #43 admin_leads_list: every lead, those of QA members left out unless includeQa; memberId (the attributed
  -- member), onboardingStatus, categoryId, serviceId, q, and from and to on the registered day.
  create function partner.admin_leads_list(requested_filters jsonb, requested_page integer,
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
    v_status text;
    v_category uuid;
    v_service uuid;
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
     where filter_key not in ('includeQa', 'onboardingStatus', 'categoryId', 'serviceId', 'memberId', 'from', 'to', 'q')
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
    if v_filters ? 'onboardingStatus' then
      if jsonb_typeof(v_filters->'onboardingStatus') <> 'string'
         or v_filters->>'onboardingStatus' not in ('new', 'contacted', 'in_progress', 'onboarded', 'not_interested') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "onboardingStatus"}';
      end if;
      v_status := v_filters->>'onboardingStatus';
    end if;
    foreach v_field in array array['categoryId', 'serviceId', 'memberId'] loop
      if v_filters ? v_field then
        if jsonb_typeof(v_filters->v_field) <> 'string'
           or v_filters->>v_field !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
          raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
            detail = jsonb_build_object('field', v_field)::text;
        end if;
        if v_field = 'categoryId' then v_category := (v_filters->>v_field)::uuid;
        elsif v_field = 'serviceId' then v_service := (v_filters->>v_field)::uuid;
        else v_member := (v_filters->>v_field)::uuid;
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
      from partner.leads lead_row
      join partner.members member_row on member_row.id = lead_row.member_id
     where (v_include_qa or not member_row.is_qa)
       and (v_member is null or lead_row.member_id = v_member)
       and (v_status is null or lead_row.onboarding_status = v_status)
       and (v_category is null or lead_row.category_id = v_category)
       and (v_service is null or exists (select 1 from partner.lead_services link_row
                                          where link_row.lead_id = lead_row.id and link_row.service_id = v_service))
       and (v_from is null or lead_row.registered_on >= v_from)
       and (v_to is null or lead_row.registered_on <= v_to)
       and (v_q is null or strpos(lower(lead_row.name), v_q) > 0 or strpos(lower(lead_row.contact_person), v_q) > 0
            or strpos(coalesce(lead_row.contact_email, ''), v_q) > 0);
    select coalesce(jsonb_agg(partner.lead_json(page_row.id, true) order by page_row.ordinal), '[]'::jsonb)
      into v_items
      from (select lead_row.id,
                   row_number() over (order by lead_row.registered_on desc, lower(lead_row.name), lead_row.id)
                     as ordinal
              from partner.leads lead_row
              join partner.members member_row on member_row.id = lead_row.member_id
             where (v_include_qa or not member_row.is_qa)
               and (v_member is null or lead_row.member_id = v_member)
               and (v_status is null or lead_row.onboarding_status = v_status)
               and (v_category is null or lead_row.category_id = v_category)
               and (v_service is null or exists (select 1 from partner.lead_services link_row
                                                  where link_row.lead_id = lead_row.id
                                                    and link_row.service_id = v_service))
               and (v_from is null or lead_row.registered_on >= v_from)
               and (v_to is null or lead_row.registered_on <= v_to)
               and (v_q is null or strpos(lower(lead_row.name), v_q) > 0
                    or strpos(lower(lead_row.contact_person), v_q) > 0
                    or strpos(coalesce(lead_row.contact_email, ''), v_q) > 0)
             order by lead_row.registered_on desc, lower(lead_row.name), lead_row.id
             limit $3 offset ($2::bigint - 1) * $3) page_row;
    return jsonb_build_object('items', v_items, 'page', $2, 'pageSize', $3, 'total', v_total);
  end
  $fn$;
  revoke all on function partner.admin_leads_list(jsonb, integer, integer) from public;

  -- 6.4 #44 admin_lead_get: any lead by id, QA or not, with its status history, its duplicate reviews, every
  -- commission on it, and every event of it (the lead as the entity, or named as details.leadId), newest first, at
  -- most 50.
  create function partner.admin_lead_get(requested_lead_id uuid)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.read');
  begin
    if $1 is null or not exists (select 1 from partner.leads lead_row where lead_row.id = $1) then
      raise exception using errcode = 'HP404', message = 'LEAD_NOT_FOUND';
    end if;
    return partner.lead_json($1, true)
      || jsonb_build_object(
           'statusHistory', coalesce((
             select jsonb_agg(jsonb_build_object('fromStatus', history_row.from_status, 'toStatus', history_row.to_status,
                                                 'changedAt', to_char(history_row.changed_at at time zone 'UTC',
                                                                      'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'))
                              order by history_row.changed_at, history_row.id)
               from partner.lead_status_history history_row where history_row.lead_id = $1), '[]'::jsonb),
           'duplicateReviews', coalesce((
             select jsonb_agg(jsonb_build_object('matchedLeadId', review_row.matched_lead_id, 'reason', review_row.reason,
                                                 'reviewedAt', to_char(review_row.created_at at time zone 'UTC',
                                                                       'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'))
                              order by review_row.created_at, review_row.id)
               from partner.duplicate_reviews review_row where review_row.lead_id = $1), '[]'::jsonb),
           'commissions', partner.lead_commissions($1, null),
           'activity', coalesce((
             select jsonb_agg(partner.event_json(page_row.event_value, true)
                              order by page_row.created_at desc, page_row.id desc)
               from (select event_row as event_value, event_row.created_at, event_row.id
                       from partner.events event_row
                      where (event_row.entity_type = 'lead' and event_row.entity_id = $1)
                         or event_row.details->>'leadId' = $1::text
                      order by event_row.created_at desc, event_row.id desc
                      limit 50) page_row), '[]'::jsonb));
  end
  $fn$;
  revoke all on function partner.admin_lead_get(uuid) from public;

  -- 6.4 #45 admin_lead_create: a lead for any active member. A duplicate on the member's side is kept only with a
  -- reason of at least 10 characters (one review row per match); without one it is 409 with the matched ids, which
  -- the console shows. The answer carries identityNameMatch. A replay of this or any admin lead write whose lead no
  -- longer exists (only after an undo: leads are never deleted) is 404, as the partner replays are.
  create function partner.admin_lead_create(requested_lead jsonb, requested_service_ids uuid[],
    requested_duplicate_reason text, requested_key text, requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.manage');
    v_body jsonb := $1;
    v_reason text := nullif(btrim($3), '');
    v_lead uuid;
    v_field text;
    v_limit integer;
    v_email text;
    v_day date;
    v_member uuid;
    v_member_status text;
    v_side boolean;
    v_status text;
    v_matches uuid[];
  begin
    v_lead := partner.command_replay($4, $5, 'admin.partner.lead.create');
    if v_lead is not null then
      if not exists (select 1 from partner.leads lead_row where lead_row.id = v_lead) then
        raise exception using errcode = 'HP404', message = 'LEAD_NOT_FOUND';
      end if;
      return (select jsonb_build_object('id', lead_row.id, 'identityNameMatch', partner.identity_name_match(lead_row.name),
                       'replayed', true)
                from partner.leads lead_row where lead_row.id = v_lead);
    end if;
    if v_body is null or jsonb_typeof(v_body) <> 'object' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "lead"}';
    end if;
    select body_key into v_field from jsonb_object_keys(v_body) body_key
     where body_key not in ('name', 'categoryId', 'contactPerson', 'contactEmail', 'contactPhone', 'state', 'city',
                            'address', 'memberId', 'onboardingStatus', 'registeredOn', 'notes')
     order by body_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    foreach v_field in array array['name', 'categoryId', 'memberId', 'registeredOn'] loop
      if not v_body ? v_field then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    for v_field, v_limit in
      select wanted.name, wanted.max_length
        from (values ('name', 200), ('contactPerson', 200), ('contactPhone', 40), ('state', 100), ('city', 100),
                     ('address', 500), ('notes', 2000)) wanted(name, max_length)
    loop
      if v_body ? v_field and (jsonb_typeof(v_body->v_field) <> 'string'
                               or length(btrim(v_body->>v_field)) > v_limit
                               or (v_field = 'name' and btrim(v_body->>v_field) = '')) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    foreach v_field in array array['categoryId', 'memberId'] loop
      if jsonb_typeof(v_body->v_field) <> 'string'
         or v_body->>v_field !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    if v_body ? 'contactEmail' and jsonb_typeof(v_body->'contactEmail') <> 'null' then
      v_email := nullif(partner.normalize_email(v_body->>'contactEmail'), '');
      if jsonb_typeof(v_body->'contactEmail') <> 'string'
         or (v_email is not null and (length(v_email) not between 3 and 254
                                      or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$')) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "contactEmail"}';
      end if;
    end if;
    if v_body ? 'onboardingStatus'
       and (jsonb_typeof(v_body->'onboardingStatus') <> 'string'
            or v_body->>'onboardingStatus' not in ('new', 'contacted', 'in_progress', 'onboarded', 'not_interested')) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "onboardingStatus"}';
    end if;
    begin
      if jsonb_typeof(v_body->'registeredOn') <> 'string'
         or v_body->>'registeredOn' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
        raise exception using errcode = '22007';
      end if;
      v_day := (v_body->>'registeredOn')::date;
    exception when others then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "registeredOn"}';
    end;
    if $2 is null or coalesce(array_ndims($2), 1) <> 1 or array_position($2, null) is not null
       or cardinality($2) <> (select count(distinct wanted.service_id) from unnest($2) wanted(service_id)) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "serviceIds"}';
    end if;
    if length(v_reason) > 1000 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = '{"field": "duplicateReviewReason"}';
    end if;
    v_member := (v_body->>'memberId')::uuid;
    select member_row.status, member_row.is_qa into v_member_status, v_side
      from partner.members member_row where member_row.id = v_member;
    if not found then
      raise exception using errcode = 'HP404', message = 'MEMBER_NOT_FOUND';
    end if;
    if v_member_status <> 'active' then
      raise exception using errcode = 'HP422', message = 'MEMBER_INACTIVE';
    end if;
    if v_day > partner.lagos_day(clock_timestamp()) then
      raise exception using errcode = 'HP422', message = 'DATE_IN_FUTURE', detail = '{"field": "registeredOn"}';
    end if;
    if not exists (select 1 from partner.categories category_row
                    where category_row.id = (v_body->>'categoryId')::uuid and category_row.status = 'active') then
      raise exception using errcode = 'HP422', message = 'CATEGORY_INACTIVE', detail = '{"field": "categoryId"}';
    end if;
    if exists (select 1 from unnest($2) wanted(service_id)
                where not exists (select 1 from partner.services service_row
                                   where service_row.id = wanted.service_id and service_row.status = 'active')) then
      raise exception using errcode = 'HP422', message = 'SERVICE_INACTIVE', detail = '{"field": "serviceIds"}';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-leads', 0));
    v_matches := array(select match_row.id
                         from partner.duplicate_matches(v_body->>'name', v_body->>'contactPhone', v_email, null, v_side)
                              match_row(id)
                        order by match_row.id);
    if cardinality(v_matches) > 0 and coalesce(length(v_reason), 0) < 10 then
      raise exception using errcode = 'HP409', message = 'POTENTIAL_DUPLICATE',
        detail = jsonb_build_object('matchedLeadIds', to_jsonb(v_matches))::text;
    end if;
    v_status := coalesce(v_body->>'onboardingStatus', 'new');
    insert into partner.leads as lead_row (name, category_id, contact_person, contact_email, contact_phone, state, city,
      address, member_id, onboarding_status, notes, registered_on, created_by_account_id)
    values (btrim(v_body->>'name'), (v_body->>'categoryId')::uuid, btrim(coalesce(v_body->>'contactPerson', '')),
      v_email, btrim(coalesce(v_body->>'contactPhone', '')), btrim(coalesce(v_body->>'state', '')),
      btrim(coalesce(v_body->>'city', '')), btrim(coalesce(v_body->>'address', '')), v_member, v_status,
      btrim(coalesce(v_body->>'notes', '')), v_day, v_admin)
    returning lead_row.id into v_lead;
    insert into partner.lead_services (lead_id, service_id)
    select v_lead, wanted.service_id from unnest($2) wanted(service_id);
    insert into partner.lead_status_history (lead_id, from_status, to_status, changed_by_account_id)
    values (v_lead, null, v_status, v_admin);
    insert into partner.duplicate_reviews (lead_id, matched_lead_id, reason, reviewed_by_account_id)
    select v_lead, matched.id, v_reason, v_admin from unnest(v_matches) matched(id);
    perform partner.record_event('platform', v_admin, null, v_member, 'team', 'lead.created', 'lead', v_lead,
      jsonb_build_object('memberId', v_member, 'categoryId', (v_body->>'categoryId')::uuid, 'onboardingStatus', v_status));
    if cardinality(v_matches) > 0 then
      perform partner.record_event('platform', v_admin, null, v_member, 'team', 'lead.duplicate-reviewed', 'lead',
        v_lead, jsonb_build_object('reviewCount', cardinality(v_matches)));
    end if;
    perform partner.audit('admin.partner.lead.create', 'success', 'partner-lead', v_lead,
      jsonb_build_object('partnerMemberId', v_member, 'leadId', v_lead, 'duplicateReviews', cardinality(v_matches),
                         'identityNameMatch', partner.identity_name_match(btrim(v_body->>'name'))));
    perform partner.command_record($4, $5, 'admin.partner.lead.create', v_lead);
    return jsonb_build_object('id', v_lead, 'identityNameMatch', partner.identity_name_match(btrim(v_body->>'name')),
      'replayed', false);
  end
  $fn$;
  revoke all on function partner.admin_lead_create(jsonb, uuid[], text, text, text) from public;

  -- 6.4 #46 admin_lead_update: PATCH of any lead, memberId included (a reassignment: the new member active and on
  -- the lead's side, Q-R6). Without a reassignment the member's status is not checked, so an inactive agent's lead
  -- can be annotated or moved. The duplicate check and its reason as admin_lead_create, on the lead's side, only
  -- when the name key, the phone digits or the email changes.
  create function partner.admin_lead_update(requested_lead_id uuid, requested_changes jsonb,
    requested_service_ids uuid[], requested_duplicate_reason text, requested_row_version bigint, requested_key text,
    requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.manage');
    v_changes jsonb := coalesce($2, '{}'::jsonb);
    v_reason text := nullif(btrim($4), '');
    v_lead partner.leads%rowtype;
    v_after partner.leads%rowtype;
    v_replayed uuid;
    v_field text;
    v_limit integer;
    v_email text;
    v_day date;
    v_member uuid;
    v_member_status text;
    v_side boolean;
    v_new_side boolean;
    v_name text;
    v_phone text;
    v_matches uuid[] := array[]::uuid[];
    v_services uuid[];
    v_services_changed boolean := false;
  begin
    v_replayed := partner.command_replay($6, $7, 'admin.partner.lead.update');
    if v_replayed is not null then
      if not exists (select 1 from partner.leads lead_row where lead_row.id = v_replayed) then
        raise exception using errcode = 'HP404', message = 'LEAD_NOT_FOUND';
      end if;
      return partner.lead_json(v_replayed, true) || jsonb_build_object('replayed', true);
    end if;
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-leads', 0));
    select lead_row.* into v_lead from partner.leads lead_row where lead_row.id = $1 for no key update of lead_row;
    if not found then
      raise exception using errcode = 'HP404', message = 'LEAD_NOT_FOUND';
    end if;
    if jsonb_typeof(v_changes) <> 'object' or (v_changes = '{}'::jsonb and $3 is null) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "changes"}';
    end if;
    select change_key into v_field from jsonb_object_keys(v_changes) change_key
     where change_key not in ('name', 'categoryId', 'contactPerson', 'contactEmail', 'contactPhone', 'state', 'city',
                              'address', 'memberId', 'onboardingStatus', 'registeredOn', 'notes')
     order by change_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    for v_field, v_limit in
      select wanted.name, wanted.max_length
        from (values ('name', 200), ('contactPerson', 200), ('contactPhone', 40), ('state', 100), ('city', 100),
                     ('address', 500), ('notes', 2000)) wanted(name, max_length)
    loop
      if v_changes ? v_field and (jsonb_typeof(v_changes->v_field) <> 'string'
                                  or length(btrim(v_changes->>v_field)) > v_limit
                                  or (v_field = 'name' and btrim(v_changes->>v_field) = '')) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    foreach v_field in array array['categoryId', 'memberId'] loop
      if v_changes ? v_field
         and (jsonb_typeof(v_changes->v_field) <> 'string'
              or v_changes->>v_field !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    v_email := v_lead.contact_email;
    if v_changes ? 'contactEmail' then
      v_email := nullif(partner.normalize_email(v_changes->>'contactEmail'), '');
      if jsonb_typeof(v_changes->'contactEmail') not in ('string', 'null')
         or (v_email is not null and (length(v_email) not between 3 and 254
                                      or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$')) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "contactEmail"}';
      end if;
    end if;
    if v_changes ? 'onboardingStatus'
       and (jsonb_typeof(v_changes->'onboardingStatus') <> 'string'
            or v_changes->>'onboardingStatus' not in ('new', 'contacted', 'in_progress', 'onboarded', 'not_interested')) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "onboardingStatus"}';
    end if;
    if v_changes ? 'registeredOn' then
      begin
        if jsonb_typeof(v_changes->'registeredOn') <> 'string'
           or v_changes->>'registeredOn' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
          raise exception using errcode = '22007';
        end if;
        v_day := (v_changes->>'registeredOn')::date;
      exception when others then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "registeredOn"}';
      end;
    end if;
    if $3 is not null and (coalesce(array_ndims($3), 1) <> 1 or array_position($3, null) is not null
                           or cardinality($3) <> (select count(distinct wanted.service_id)
                                                    from unnest($3) wanted(service_id))) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "serviceIds"}';
    end if;
    if length(v_reason) > 1000 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = '{"field": "duplicateReviewReason"}';
    end if;
    if $5 is null or $5 <> v_lead.row_version then
      raise exception using errcode = 'HP412', message = 'VERSION_CONFLICT';
    end if;
    select member_row.is_qa into v_side from partner.members member_row where member_row.id = v_lead.member_id;
    v_member := coalesce((v_changes->>'memberId')::uuid, v_lead.member_id);
    if v_member <> v_lead.member_id then
      select member_row.status, member_row.is_qa into v_member_status, v_new_side
        from partner.members member_row where member_row.id = v_member;
      if not found then
        raise exception using errcode = 'HP404', message = 'MEMBER_NOT_FOUND';
      end if;
      if v_member_status <> 'active' then
        raise exception using errcode = 'HP422', message = 'MEMBER_INACTIVE';
      end if;
      if v_new_side <> v_side then
        raise exception using errcode = 'HP422', message = 'QA_SIDE_MISMATCH';
      end if;
    end if;
    if v_day > partner.lagos_day(clock_timestamp()) then
      raise exception using errcode = 'HP422', message = 'DATE_IN_FUTURE', detail = '{"field": "registeredOn"}';
    end if;
    if v_changes ? 'categoryId' and (v_changes->>'categoryId')::uuid <> v_lead.category_id
       and not exists (select 1 from partner.categories category_row
                        where category_row.id = (v_changes->>'categoryId')::uuid and category_row.status = 'active') then
      raise exception using errcode = 'HP422', message = 'CATEGORY_INACTIVE', detail = '{"field": "categoryId"}';
    end if;
    v_services := array(select link_row.service_id from partner.lead_services link_row
                          where link_row.lead_id = v_lead.id order by link_row.service_id);
    if $3 is not null
       and exists (select 1 from unnest($3) wanted(service_id)
                    where wanted.service_id <> all (v_services)
                      and not exists (select 1 from partner.services service_row
                                       where service_row.id = wanted.service_id and service_row.status = 'active')) then
      raise exception using errcode = 'HP422', message = 'SERVICE_INACTIVE', detail = '{"field": "serviceIds"}';
    end if;
    v_name := coalesce(btrim(v_changes->>'name'), v_lead.name);
    v_phone := coalesce(btrim(v_changes->>'contactPhone'), v_lead.contact_phone);
    if partner.normalize_name_key(v_name) <> v_lead.name_key
       or partner.normalize_phone_digits(v_phone) <> v_lead.phone_digits
       or v_email is distinct from v_lead.contact_email then
      v_matches := array(select match_row.id
                           from partner.duplicate_matches(v_name, v_phone, v_email, v_lead.id, v_side) match_row(id)
                          order by match_row.id);
      if cardinality(v_matches) > 0 and coalesce(length(v_reason), 0) < 10 then
        raise exception using errcode = 'HP409', message = 'POTENTIAL_DUPLICATE',
          detail = jsonb_build_object('matchedLeadIds', to_jsonb(v_matches))::text;
      end if;
    end if;
    update partner.leads lead_row
       set name = v_name,
           category_id = coalesce((v_changes->>'categoryId')::uuid, lead_row.category_id),
           contact_person = coalesce(btrim(v_changes->>'contactPerson'), lead_row.contact_person),
           contact_email = v_email,
           contact_phone = v_phone,
           state = coalesce(btrim(v_changes->>'state'), lead_row.state),
           city = coalesce(btrim(v_changes->>'city'), lead_row.city),
           address = coalesce(btrim(v_changes->>'address'), lead_row.address),
           member_id = v_member,
           onboarding_status = coalesce(v_changes->>'onboardingStatus', lead_row.onboarding_status),
           notes = coalesce(btrim(v_changes->>'notes'), lead_row.notes),
           registered_on = coalesce(v_day, lead_row.registered_on),
           row_version = lead_row.row_version + 1, updated_at = clock_timestamp()
     where lead_row.id = v_lead.id
    returning lead_row.* into v_after;
    if $3 is not null then
      v_services_changed := v_services is distinct from array(select wanted.service_id from unnest($3) wanted(service_id)
                                                               order by wanted.service_id);
      if v_services_changed then
        perform set_config('partner.lead_services_replace', v_lead.id::text, true);
        delete from partner.lead_services link_row where link_row.lead_id = v_lead.id;
        perform set_config('partner.lead_services_replace', '', true);
        insert into partner.lead_services (lead_id, service_id)
        select v_lead.id, wanted.service_id from unnest($3) wanted(service_id);
      end if;
    end if;
    if v_after.onboarding_status <> v_lead.onboarding_status then
      insert into partner.lead_status_history (lead_id, from_status, to_status, changed_by_account_id)
      values (v_lead.id, v_lead.onboarding_status, v_after.onboarding_status, v_admin);
    end if;
    insert into partner.duplicate_reviews (lead_id, matched_lead_id, reason, reviewed_by_account_id)
    select v_lead.id, matched.id, v_reason, v_admin from unnest(v_matches) matched(id);
    if v_after.member_id <> v_lead.member_id then
      perform partner.record_event('platform', v_admin, null, v_after.member_id, 'team', 'lead.reassigned', 'lead',
        v_lead.id, '{}'::jsonb);
    end if;
    if v_after.onboarding_status <> v_lead.onboarding_status then
      perform partner.record_event('platform', v_admin, null, v_after.member_id, 'team', 'lead.status-changed', 'lead',
        v_lead.id, jsonb_build_object('fromStatus', v_lead.onboarding_status, 'toStatus', v_after.onboarding_status));
    end if;
    if v_services_changed
       or (v_after.name, v_after.category_id, v_after.contact_person, v_after.contact_email, v_after.contact_phone,
           v_after.state, v_after.city, v_after.address, v_after.notes, v_after.registered_on)
          is distinct from (v_lead.name, v_lead.category_id, v_lead.contact_person, v_lead.contact_email,
                            v_lead.contact_phone, v_lead.state, v_lead.city, v_lead.address, v_lead.notes,
                            v_lead.registered_on) then
      perform partner.record_event('platform', v_admin, null, v_after.member_id, 'team', 'lead.updated', 'lead',
        v_lead.id, jsonb_build_object('servicesChanged', v_services_changed));
    end if;
    if cardinality(v_matches) > 0 then
      perform partner.record_event('platform', v_admin, null, v_after.member_id, 'team', 'lead.duplicate-reviewed',
        'lead', v_lead.id, jsonb_build_object('reviewCount', cardinality(v_matches)));
    end if;
    perform partner.audit('admin.partner.lead.update', 'success', 'partner-lead', v_lead.id,
      jsonb_build_object('partnerMemberId', v_after.member_id, 'leadId', v_lead.id,
                         'reassigned', v_after.member_id <> v_lead.member_id, 'fromMemberId', v_lead.member_id,
                         'toMemberId', v_after.member_id,
                         'statusChanged', v_after.onboarding_status <> v_lead.onboarding_status,
                         'servicesChanged', v_services_changed, 'duplicateReviews', cardinality(v_matches)));
    perform partner.command_record($6, $7, 'admin.partner.lead.update', v_lead.id);
    return partner.lead_json(v_lead.id, true) || jsonb_build_object('replayed', false);
  end
  $fn$;
  revoke all on function partner.admin_lead_update(uuid, jsonb, uuid[], text, bigint, text, text) from public;

  -- 6.4 #47 admin_lead_link: PUT of a lead's customer link (a linked lead is relinked in place). The organization
  -- must exist; a facility must be the organization's; an application must exist, be approved, and be the
  -- organization's (and its facility the one given); no other lead may have the organization; and the organization
  -- and the facility must be on the lead's side (Q-R6): QA through identity.sealed_qa_ids, never
  -- identity.sealed_qa_members directly.
  create function partner.admin_lead_link(requested_lead_id uuid, requested_organization_id uuid,
    requested_facility_id uuid, requested_application_id uuid, requested_row_version bigint, requested_key text,
    requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.manage');
    v_lead partner.leads%rowtype;
    v_replayed uuid;
    v_side boolean;
    v_application record;
  begin
    v_replayed := partner.command_replay($6, $7, 'admin.partner.lead.link');
    if v_replayed is not null then
      if not exists (select 1 from partner.leads lead_row where lead_row.id = v_replayed) then
        raise exception using errcode = 'HP404', message = 'LEAD_NOT_FOUND';
      end if;
      return partner.lead_json(v_replayed, true) || jsonb_build_object('replayed', true);
    end if;
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-leads', 0));
    select lead_row.* into v_lead from partner.leads lead_row where lead_row.id = $1 for no key update of lead_row;
    if not found then
      raise exception using errcode = 'HP404', message = 'LEAD_NOT_FOUND';
    end if;
    if $2 is null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "organizationId"}';
    end if;
    if $5 is null or $5 <> v_lead.row_version then
      raise exception using errcode = 'HP412', message = 'VERSION_CONFLICT';
    end if;
    if not exists (select 1 from identity.organizations organization_row where organization_row.id = $2) then
      raise exception using errcode = 'HP404', message = 'ORGANIZATION_NOT_FOUND';
    end if;
    if $3 is not null and not exists (select 1 from identity.facilities facility_row
                                       where facility_row.id = $3 and facility_row.organization_id = $2) then
      raise exception using errcode = 'HP422', message = 'LINK_MISMATCH', detail = '{"field": "facilityId"}';
    end if;
    if $4 is not null then
      select application_row.organization_id, application_row.facility_id, application_row.status
        into v_application
        from identity.organization_applications application_row where application_row.id = $4;
      if not found then
        raise exception using errcode = 'HP422', message = 'LINK_MISMATCH', detail = '{"field": "applicationId"}';
      end if;
      if v_application.status <> 'approved' then
        raise exception using errcode = 'HP422', message = 'APPLICATION_NOT_APPROVED';
      end if;
      if v_application.organization_id is distinct from $2
         or ($3 is not null and v_application.facility_id is not null and v_application.facility_id <> $3) then
        raise exception using errcode = 'HP422', message = 'LINK_MISMATCH', detail = '{"field": "applicationId"}';
      end if;
    end if;
    if exists (select 1 from partner.leads other_row where other_row.organization_id = $2 and other_row.id <> v_lead.id) then
      raise exception using errcode = 'HP409', message = 'ORGANIZATION_ALREADY_ATTRIBUTED';
    end if;
    select member_row.is_qa into v_side from partner.members member_row where member_row.id = v_lead.member_id;
    if ($2 = any (identity.sealed_qa_ids('organization'))) <> v_side
       or ($3 is not null and ($3 = any (identity.sealed_qa_ids('facility'))) <> v_side) then
      raise exception using errcode = 'HP422', message = 'QA_SIDE_MISMATCH';
    end if;
    update partner.leads lead_row
       set organization_id = $2, facility_id = $3, organization_application_id = $4, linked_at = clock_timestamp(),
           linked_by_account_id = v_admin, row_version = lead_row.row_version + 1, updated_at = clock_timestamp()
     where lead_row.id = v_lead.id;
    perform partner.record_event('platform', v_admin, null, v_lead.member_id, 'team', 'lead.linked', 'lead', v_lead.id,
      '{}'::jsonb);
    perform partner.audit('admin.partner.lead.link', 'success', 'partner-lead', v_lead.id,
      jsonb_build_object('partnerMemberId', v_lead.member_id, 'leadId', v_lead.id, 'organizationId', $2,
                         'facilityId', $3, 'applicationId', $4));
    perform partner.command_record($6, $7, 'admin.partner.lead.link', v_lead.id);
    return partner.lead_json(v_lead.id, true) || jsonb_build_object('replayed', false);
  end
  $fn$;
  revoke all on function partner.admin_lead_link(uuid, uuid, uuid, uuid, bigint, text, text) from public;

  -- 6.4 #48 admin_lead_unlink: DELETE of a lead's customer link; the five link columns are cleared together. A lead
  -- with no link answers its row unchanged (no event; the command and its audit row are recorded).
  create function partner.admin_lead_unlink(requested_lead_id uuid, requested_row_version bigint, requested_key text,
    requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.manage');
    v_lead partner.leads%rowtype;
    v_replayed uuid;
  begin
    v_replayed := partner.command_replay($3, $4, 'admin.partner.lead.unlink');
    if v_replayed is not null then
      if not exists (select 1 from partner.leads lead_row where lead_row.id = v_replayed) then
        raise exception using errcode = 'HP404', message = 'LEAD_NOT_FOUND';
      end if;
      return partner.lead_json(v_replayed, true) || jsonb_build_object('replayed', true);
    end if;
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-leads', 0));
    select lead_row.* into v_lead from partner.leads lead_row where lead_row.id = $1 for no key update of lead_row;
    if not found then
      raise exception using errcode = 'HP404', message = 'LEAD_NOT_FOUND';
    end if;
    if $2 is null or $2 <> v_lead.row_version then
      raise exception using errcode = 'HP412', message = 'VERSION_CONFLICT';
    end if;
    if v_lead.organization_id is not null then
      update partner.leads lead_row
         set organization_id = null, facility_id = null, organization_application_id = null, linked_at = null,
             linked_by_account_id = null, row_version = lead_row.row_version + 1, updated_at = clock_timestamp()
       where lead_row.id = v_lead.id;
      perform partner.record_event('platform', v_admin, null, v_lead.member_id, 'team', 'lead.unlinked', 'lead',
        v_lead.id, '{}'::jsonb);
    end if;
    perform partner.audit('admin.partner.lead.unlink', 'success', 'partner-lead', v_lead.id,
      jsonb_build_object('partnerMemberId', v_lead.member_id, 'leadId', v_lead.id,
                         'organizationId', v_lead.organization_id, 'changed', v_lead.organization_id is not null));
    perform partner.command_record($3, $4, 'admin.partner.lead.unlink', v_lead.id);
    return partner.lead_json(v_lead.id, true) || jsonb_build_object('replayed', false);
  end
  $fn$;
  revoke all on function partner.admin_lead_unlink(uuid, bigint, text, text) from public;

  -- The seeds, after the triggers: the eight categories and eight services of contract 5.3, active, no rates.
  insert into partner.categories (name) select seed_name from unnest(category_seed) seed_name;
  foreach seed slice 1 in array service_seed loop
    insert into partner.services (name, product_code, description) values (seed[1], nullif(seed[2], ''), seed[3]);
  end loop;

  -- The grants: EXECUTE on the 16 entry points to each of the two runtimes that exists (runtime-grants.sql gives
  -- both at its end, after the migrations, on a new database).
  foreach runtime_role in array usage_roles loop
    if exists (select 1 from pg_roles role_row where role_row.rolname = runtime_role) then
      foreach signature in array entry_points loop
        execute format('grant execute on function %s to %I', signature, runtime_role);
      end loop;
      granted_to := granted_to || runtime_role;
    end if;
  end loop;

  -- 3. Post-checks (still under the fixed search_path, so every definition reads as measured).
  -- Schema partner holds the fifteen tables, their indexes and row types (and those types' arrays), and nothing
  -- else but the functions checked below.
  if (select count(*) from pg_class class_row
       where class_row.relnamespace = 'partner'::regnamespace and class_row.relkind = 'r'
         and class_row.oid::regclass::text = any (e2_tables || e3_tables)) <> 15
     or exists (select 1 from pg_class class_row
                 where class_row.relnamespace = 'partner'::regnamespace
                   and not (class_row.relkind = 'r' and class_row.oid::regclass::text = any (e2_tables || e3_tables))
                   and not (class_row.relkind = 'i'
                            and exists (select 1 from pg_index index_row
                                         where index_row.indexrelid = class_row.oid
                                           and index_row.indrelid::regclass::text = any (e2_tables || e3_tables))))
     or exists (select 1 from pg_type type_row
                 where type_row.typnamespace = 'partner'::regnamespace
                   and not (type_row.typrelid <> 0 and type_row.typrelid::regclass::text = any (e2_tables || e3_tables))
                   and not exists (select 1 from pg_type element_row
                                    where element_row.oid = type_row.typelem and element_row.typrelid <> 0
                                      and element_row.typrelid::regclass::text = any (e2_tables || e3_tables))) then
    raise exception using errcode = '55000', message = 'earn1c: post-check failed: schema partner holds other objects';
  end if;
  -- Each of the fifteen tables: the applier's, row level security enabled and forced, every ACL entry the owner's,
  -- no column grant, exactly one policy, partner_owner_rows, permissive, for all, to PUBLIC, USING equal to WITH
  -- CHECK, its expression's md5.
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
      message = 'earn1c: post-check failed: row level security, the policy or the privileges of ' || mismatch;
  end if;
  -- The constraints of the six tables exactly as made (one md5 of their definitions), each validated; the three
  -- foreign keys leaving the schema are the lead link's, ON DELETE RESTRICT; E2's as they were.
  if (select md5(string_agg(constraint_row.conrelid::regclass::text || ' ' || constraint_row.conname || ' '
                            || pg_get_constraintdef(constraint_row.oid), chr(10)
                            order by constraint_row.conrelid::regclass::text collate "C",
                                     constraint_row.conname collate "C"))
        from pg_constraint constraint_row
       where constraint_row.conrelid::regclass::text = any (e3_tables)) is distinct from '4249a053ec553412586ec24027aae462'
     or exists (select 1 from pg_constraint constraint_row
                 where constraint_row.conrelid::regclass::text = any (e2_tables || e3_tables)
                   and not constraint_row.convalidated)
     or (select string_agg(constraint_row.conname || ' ' || constraint_row.confrelid::regclass::text || ' '
                           || constraint_row.confdeltype::text, ',' order by constraint_row.conname collate "C")
           from pg_constraint constraint_row
          where constraint_row.conrelid::regclass::text = any (e2_tables || e3_tables) and constraint_row.contype = 'f'
            and constraint_row.confrelid::regclass::text <> all (e2_tables || e3_tables))
        is distinct from 'leads_facility_id_organization_id_fkey identity.facilities r,'
                         || 'leads_organization_application_id_fkey identity.organization_applications r,'
                         || 'leads_organization_id_fkey identity.organizations r,members_account_id_fkey auth.accounts r'
     or (select md5(string_agg(constraint_row.conrelid::regclass::text || ' ' || constraint_row.conname || ' '
                               || pg_get_constraintdef(constraint_row.oid), chr(10)
                               order by constraint_row.conrelid::regclass::text collate "C",
                                        constraint_row.conname collate "C"))
           from pg_constraint constraint_row
          where constraint_row.conrelid::regclass::text = any (e2_tables)) is distinct from '9ad201d3a8e21824abc3125848bdae50' then
    raise exception using errcode = '55000', message = 'earn1c: post-check failed: the constraints';
  end if;
  -- The indexes of the six tables exactly as made (one md5 of their names and definitions), each valid: the partial
  -- unique index on organization_id and the two unique indexes on lower(name) are the backstops of contract 5.3.
  -- E2's as they were.
  if (select md5(string_agg(index_row.indexrelid::regclass::text || ' ' || pg_get_indexdef(index_row.indexrelid),
                            chr(10) order by index_row.indexrelid::regclass::text collate "C"))
        from pg_index index_row
       where index_row.indrelid::regclass::text = any (e3_tables)) is distinct from 'c7bd04ba9cd3dc1b068257d036f07d82'
     or exists (select 1 from pg_index index_row
                 where index_row.indrelid::regclass::text = any (e2_tables || e3_tables)
                   and not (index_row.indisvalid and index_row.indisready))
     or (select md5(string_agg(index_row.indexrelid::regclass::text || ' ' || pg_get_indexdef(index_row.indexrelid),
                               chr(10) order by index_row.indexrelid::regclass::text collate "C"))
           from pg_index index_row
          where index_row.indrelid::regclass::text = any (e2_tables)) is distinct from 'c8d55e4d3348a3e1cd80a30f0d12f75e' then
    raise exception using errcode = '55000', message = 'earn1c: post-check failed: the indexes';
  end if;
  -- The columns of the six tables that may be null, exactly (pg_constraint does not hold NOT NULL in PostgreSQL 16,
  -- so the constraints' md5 above does not see it): every other column is NOT NULL.
  if (select string_agg(class_row.relname || '.' || attribute_row.attname, ' '
                        order by class_row.relname collate "C", attribute_row.attname collate "C")
        from pg_attribute attribute_row
        join pg_class class_row on class_row.oid = attribute_row.attrelid
       where class_row.oid::regclass::text = any (e3_tables) and attribute_row.attnum > 0
         and not attribute_row.attisdropped and not attribute_row.attnotnull)
     is distinct from 'lead_status_history.changed_by_account_id lead_status_history.from_status leads.contact_email '
                      || 'leads.created_by_account_id leads.facility_id leads.linked_at leads.linked_by_account_id '
                      || 'leads.name_key leads.organization_application_id leads.organization_id leads.phone_digits '
                      || 'services.commission_type services.default_commission_value services.product_code' then
    raise exception using errcode = '55000', message = 'earn1c: post-check failed: the columns that may be null';
  end if;
  -- The generated columns of schema partner: E2's body_sha256 and the two keys here, with the contract's
  -- expressions.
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
    raise exception using errcode = '55000', message = 'earn1c: post-check failed: the generated columns';
  end if;
  -- Exactly E2's 23 triggers and the 12 here (pg_trigger.tgtype: 1 for each row, 2 before, 4 insert, 8 delete,
  -- 16 update, 32 truncate), each with its function, its UPDATE OF columns (members_hierarchy only), no WHEN
  -- condition and no arguments, enabled in origin mode, not internal.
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
    raise exception using errcode = '55000', message = 'earn1c: post-check failed: the triggers (' || mismatch || ')';
  end if;
  -- On each identity table: every trigger it had, and exactly the two internal ones of this file's foreign key to
  -- it (a delete restricted, an update of the key checked).
  if (select string_agg(trigger_row.oid::text, ',' order by trigger_row.oid)
        from pg_trigger trigger_row
       where trigger_row.tgrelid in ('identity.organizations'::regclass, 'identity.facilities'::regclass,
                                     'identity.organization_applications'::regclass)
         and not exists (select 1 from pg_constraint constraint_row
                          where constraint_row.oid = trigger_row.tgconstraint
                            and constraint_row.conrelid = 'partner.leads'::regclass)) is distinct from identity_triggers
     or (select string_agg(trigger_row.tgrelid::regclass::text || ' ' || constraint_row.conname || ' '
                           || trigger_row.tgfoid::regproc::text || ' ' || trigger_row.tgtype,
                           ', ' order by trigger_row.tgrelid::regclass::text collate "C",
                                         trigger_row.tgfoid::regproc::text collate "C")
           from pg_trigger trigger_row
           join pg_constraint constraint_row on constraint_row.oid = trigger_row.tgconstraint
          where trigger_row.tgrelid in ('identity.organizations'::regclass, 'identity.facilities'::regclass,
                                        'identity.organization_applications'::regclass)
            and constraint_row.conrelid = 'partner.leads'::regclass and trigger_row.tgisinternal)
        is distinct from
          'identity.facilities leads_facility_id_organization_id_fkey "RI_FKey_noaction_upd" 17, '
          || 'identity.facilities leads_facility_id_organization_id_fkey "RI_FKey_restrict_del" 9, '
          || 'identity.organization_applications leads_organization_application_id_fkey "RI_FKey_noaction_upd" 17, '
          || 'identity.organization_applications leads_organization_application_id_fkey "RI_FKey_restrict_del" 9, '
          || 'identity.organizations leads_organization_id_fkey "RI_FKey_noaction_upd" 17, '
          || 'identity.organizations leads_organization_id_fkey "RI_FKey_restrict_del" 9' then
    raise exception using errcode = '55000', message = 'earn1c: post-check failed: the triggers on the identity tables';
  end if;
  -- The 75 functions: each the applier's, a plain function, SECURITY DEFINER, the fixed search_path, its volatility
  -- and its body (md5 of prosrc): E2's as E2 made them, but member_totals as replaced here, and the 23 made here.
  -- member_totals keeps its argument name and its columns.
  select string_agg(coalesce(expected.signature, made.signature), ', '
                    order by coalesce(expected.signature, made.signature))
    into mismatch
    from (select split_part(pin, '=', 1) as signature, split_part(pin, '=', 2) as volatility,
                 split_part(pin, '=', 3) as body_md5
            from unnest(array(select pin_row.item from unnest(e2_pins) pin_row(item)
                               where split_part(pin_row.item, '=', 1) <> split_part(member_totals_pin, '=', 1))
                        || member_totals_pin || e3_pins) pin) expected
    full join (select proc.oid::regprocedure::text as signature, proc.provolatile::text as volatility,
                      md5(proc.prosrc) as body_md5, proc.proowner, proc.prosecdef, proc.proconfig, proc.prokind
                 from pg_proc proc where proc.pronamespace = 'partner'::regnamespace) made
      on made.signature = expected.signature
   where made.signature is null or expected.signature is null
      or made.volatility is distinct from expected.volatility
      or made.body_md5 is distinct from expected.body_md5
      or made.proowner <> applier or not made.prosecdef or made.prokind <> 'f'
      or made.proconfig is distinct from array['search_path=pg_catalog, pg_temp'];
  if mismatch is not null or cardinality(e2_pins) + cardinality(e3_pins) <> 75
     or (select pg_get_function_result(proc.oid) || ' ' || array_to_string(proc.proargnames, ',')
           from pg_proc proc where proc.oid = 'partner.member_totals(uuid)'::regprocedure)
        is distinct from 'TABLE(earned_kobo bigint, paid_kobo bigint, outstanding_kobo bigint, facilities integer, '
                         || 'onboarded integer) member,earned_kobo,paid_kobo,outstanding_kobo,facilities,onboarded' then
    raise exception using errcode = '55000',
      message = 'earn1c: post-check failed: these functions are not as made: ' || coalesce(mismatch, 'the list');
  end if;
  -- EXECUTE: on each of the 16 entry points made here exactly the two runtimes that exist, never with grant option;
  -- on the seven helpers made here and on member_totals nobody; PUBLIC on none of them. E2's grants are E2's: this
  -- file neither gives nor takes any.
  if exists (select 1 from pg_proc proc,
                    lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
              where proc.oid::regprocedure::text = any (e3_functions || split_part(member_totals_pin, '=', 1))
                and acl.grantee <> proc.proowner
                and (acl.grantee = 0 or acl.is_grantable or acl.privilege_type <> 'EXECUTE'
                     or pg_get_userbyid(acl.grantee) <> all (granted_to)
                     or proc.oid::regprocedure::text <> all (entry_points)))
     or (select count(*) from pg_proc proc, lateral aclexplode(proc.proacl) acl
          where proc.oid::regprocedure::text = any (entry_points) and acl.grantee <> proc.proowner
            and acl.privilege_type = 'EXECUTE')
        <> cardinality(entry_points) * cardinality(granted_to) then
    raise exception using errcode = '55000', message = 'earn1c: post-check failed: the functions'' grants';
  end if;
  -- The seeds, and the four other tables empty.
  if (select string_agg(category_row.name || ' ' || category_row.status || ' ' || category_row.row_version, ','
                        order by category_row.name collate "C")
        from partner.categories category_row)
     is distinct from (select string_agg(seed_name || ' active 1', ',' order by seed_name collate "C")
                         from unnest(category_seed) seed_name)
     or (select string_agg(concat_ws(' | ', service_row.name, coalesce(service_row.product_code, ''),
                                     service_row.description, coalesce(service_row.commission_type, 'no rate'),
                                     coalesce(service_row.default_commission_value::text, 'no value'),
                                     service_row.status, service_row.row_version), ','
                           order by service_row.name collate "C")
           from partner.services service_row)
        is distinct from (select string_agg(concat_ws(' | ', service_seed[seed_index][1], service_seed[seed_index][2],
                                                      service_seed[seed_index][3], 'no rate', 'no value', 'active', 1), ','
                                            order by service_seed[seed_index][1] collate "C")
                            from generate_subscripts(service_seed, 1) seed_index)
     or exists (select 1 from partner.leads) or exists (select 1 from partner.lead_services)
     or exists (select 1 from partner.lead_status_history) or exists (select 1 from partner.duplicate_reviews) then
    raise exception using errcode = '55000', message = 'earn1c: post-check failed: the seeds';
  end if;
  -- No row of audit.events, the identity tables, identity.sealed_qa_members, partner.members, partner.events or
  -- partner.commands inserted, updated or deleted.
  if (select array_agg(counter.value order by watched.position, counter.kind)
        from unnest(array['audit.events', 'identity.organizations', 'identity.facilities',
                          'identity.organization_applications', 'identity.sealed_qa_members', 'partner.members',
                          'partner.events', 'partner.commands']) with ordinality watched(name, position)
       cross join lateral (values (1, pg_stat_get_xact_tuples_inserted(watched.name::regclass)),
                                  (2, pg_stat_get_xact_tuples_updated(watched.name::regclass)),
                                  (3, pg_stat_get_xact_tuples_deleted(watched.name::regclass))) counter(kind, value))
     is distinct from shared_writes then
    raise exception using errcode = '55000', message = 'earn1c: post-check failed: a shared row was written';
  end if;
  -- Schema partner's owner and ACL as they were.
  if (select namespace.nspowner::text || ' ' || coalesce(namespace.nspacl::text, '')
        from pg_namespace namespace where namespace.nspname = 'partner') is distinct from schema_before then
    raise exception using errcode = '55000', message = 'earn1c: post-check failed: schema partner';
  end if;

  perform set_config('search_path', saved_path, true);
  raise notice 'earn1c: 6 partner tables (row level security forced, one owner policy each), 16 partner functions for '
    '% and 7 helpers; member_totals counts leads; 8 categories and 8 services seeded (no rates).',
    coalesce(nullif(array_to_string(granted_to, ' and '), ''), 'no runtime role yet');
end
$earn1c$;
