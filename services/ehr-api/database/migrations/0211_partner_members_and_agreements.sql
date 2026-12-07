-- EARN-1 E2 (Partner Hub, provisional 0211): the members, invitations and
-- agreements of the partner network, the tables they live in, and the
-- functions identity-api calls for sessions, invitations, the partner's own
-- network and the admin console. Written on feature/earn1-e2-members on E1
-- (a66db3dd; 0001-0164 and E1 applied). The number is provisional: EARN-1
-- holds the block 0210-0214 for E1-E5 on #258 and is renumbered at
-- integration, in release order (docs/PARTNER_HUB_CONTRACT.md, section 16,
-- Q-R3). No number appears in this file's DO tag, refusals, pins or
-- preconditions; E1 is found by its objects. Renumbering renames the file and
-- changes only the comments that name its number (these first lines and the
-- undo note's file name), and so the sha256; no statement changes. The
-- declaration in config/production-schema-compatibility.json stays as it is
-- until the owner signs this file.
--
-- Decisions this file builds, verbatim from the contract (merged in #360):
-- the owner's Q-O2 A (Health ID staff manage partners in the admin console;
-- a platform admin with no member gets no partner session), Q-O6 A (v1.0 seeded inactive: no partner gets past the
-- agreement page until the owner activates a legally approved version), Q-O8 A
-- (7 Dec 2026: nothing is imported, so a member is always inserted under an
-- active master), Q-O9 A (the parent on a day comes from the member's parent
-- history), Q-O10 (sealed
-- QA logins: is_qa members) and Q-O11 A (a staff member who is also a partner
-- links the same login, signed in); Rahman's Q-R1 B (audit as the system actor for partner actions,
-- as the platform actor for admin actions; no audit constraint changes),
-- Q-R2 A (one owner-relative policy per table, scope inside the functions),
-- Q-R5 A (grants at the end of runtime-grants.sql, unguarded), Q-R6 (a member
-- and its account are on the same side) and Q-R7 A (the inline foreign key to
-- auth.accounts, under the lock below). PENDING, built at the recommended
-- option: Q-D5 (a master sees its agents' contact fields), Q-D7 (no IP address
-- or user agent on an acceptance), Q-D9 (a patient-only account cannot accept
-- an invitation signed in). PENDING the owner's three edits to agreement v1.0
-- (the seeds, below).
--
-- WHAT IT DOES (nothing else)
-- T1-T9 the nine tables of contract 5.2 in schema partner, owned by the
--    applier: settings (one row), members, member_parent_history,
--    invitations, role_grants, agreement_versions, agreement_acceptances,
--    events and commands. Each has row level security enabled and forced,
--    exactly one policy, partner_owner_rows (contract 5.1: owner-relative,
--    the same text everywhere, pinned by md5), nothing for PUBLIC and no
--    privilege for any runtime role; a no_truncate trigger; append_only
--    (member_parent_history, role_grants, agreement_acceptances, events,
--    commands) or no_delete (the other four) through platform.reject_mutation;
--    and the guards of 5.2 (members_guard, members_hierarchy,
--    invitations_guard, agreement_versions_guard, acceptances_guard). The one
--    foreign key that leaves the schema is members.account_id to
--    auth.accounts(id), declared in the CREATE TABLE (no validation scan).
--    agreement_versions.body_sha256 is generated from the body through
--    partner.body_sha256 (below), as convert_to is STABLE and a generated
--    column needs an IMMUTABLE expression.
-- F1 helpers, no grant: the 15 of contract 6.1 whose tables are here
--    (lagos_day, normalize_email, caller, admin_caller, visible_members,
--    finance_member, gate_open, audit, record_event, command_replay,
--    command_record, invitation_issue, override_beneficiary, member_totals,
--    validate_rates), the five trigger functions, and three internal ones:
--    body_sha256 (the generated column's expression), member_json (MemberRow
--    and AdminMemberRow, built in one place) and event_json (Event).
-- F2 entry points, EXECUTE for hid_identity_runtime and
--    hid_schema_test_runtime only, each where the role exists (runtime-grants.sql
--    gives the same at its end): 6.2 #1-#7, 6.3 #8, #9, #10, #12, #13, #14,
--    #15, #16, #27, #28, and 6.4 #31-#35 and #58-#64 (29).
-- Seeds: the 17 role_grants rows of 4.3; the settings row with every default;
--    agreement version 1.0 (sequence 1, "Aggregator Participation
--    Agreement", effective the Lagos day the file runs, requires
--    re-acceptance, inactive, published by nobody). Its body is the hub's
--    text, as contract 5.2 says: the body of the insert in D-Eminence/hid-earn
--    supabase/migrations/202610230006_agreement.sql, between its two
--    $AGREEMENT$ delimiters, placeholders included (12,261 bytes, sha256
--    5acabaa37c0c09971f31817cf546484a665532e38105b6e412e0d6e0e0229aa5). It is
--    stored without its final line break, nothing else changed (12,260 bytes,
--    sha256 a6881a5e94cdef20f9a94f43701b046cde27d761eaab4c0382df13399d3e4899,
--    pinned below as agreement_sha). PENDING the owner's three edits (the
--    legal entity name placeholder, the notice period in 12.1, "Draft for
--    Legal Review" on the version line): the text and agreement_sha are
--    provisional and change together.
-- No audit row and no partner event: this file changes no existing row.
--
-- Which file creates each function of contract section 6. Signatures never
-- change between files; a function that gains a dependency is replaced by
-- CREATE OR REPLACE with the same signature, pinning the body before it.
--   created here (52): every function named above.
--   E3: normalize_name_key, normalize_phone_digits, duplicate_matches,
--       identity_name_match; #17-#22, #36-#39, #43-#48. Replaces
--       member_totals (facilities, onboarded).
--   E4: resolve_rate, compute_commissions, commission_rules_guard; #24,
--       #40-#42, #49-#51; #52 when E4 has a commission_balance stand-in, else
--       E5. Replaces member_totals (earned), validate_rates (the real check)
--       and admin_member_create (initialRule).
--   E5: commission_balance (unless E4 makes it); #11, #23, #25, #26, #29,
--       #30, #53-#57, #65 (#66, the import, is removed: Q-O8 A); the sealed
--       QA step. Replaces member_totals
--       (paid, outstanding).
-- The stand-ins are exact at this stop point: member_totals answers zeros
-- (no lead, commission or payment table exists yet) and validate_rates
-- returns at once (without rules there is no override share, and a service
-- default is at most 10000 basis points). admin_member_create answers 503
-- PARTNER_UNAVAILABLE to an initialRule, with nothing written, until E4
-- replaces it (contract 16: a feature a later file brings).
--
-- Pins (measured on a copy of the live schema at 0164; confirm on live
-- e822557e before signing). md5 of pg_proc.prosrc, with SECURITY DEFINER,
-- volatility and the function's settings (auth.*: search_path=auth, pg_temp;
-- identity.*: search_path=pg_catalog, pg_temp; platform.*: none):
--   platform.reject_mutation()                398738f39f6eebed2c54da5009495def  invoker, volatile
--   platform.current_account_id()             b715ffe72856836d13ab16656fa6e94a  invoker, stable
--   platform.current_actor_subject()          cf14c2d4a16d44a79ea9dbef9dc79c2b  invoker, stable
--   platform.current_correlation_id()         48d3bf187101d33bfda51dac829aa223  invoker, stable
--   auth.account_id_for_subject(text)         4678770cf6a210034740f09422fdfbaa  definer, stable
--   auth.account_has_platform_permission(uuid,text)
--                                             2145c72b864abf1b69d23d96265e5ba7  definer, stable
--   identity.sealed_qa_account(uuid)          2c19c76bff02b394097724f99e09fc9d  definer, stable (0123)
--   identity.sealed_qa_ids(text)              9c981f879f71bd5c21768a49d5eeb8c0  definer, stable (0123)
--   identity.sealed_qa_recipient(text)        7bb9434e607271d72c1e02f0961bce13  invoker, immutable (0123; a CHECK calls it)
--   identity.sealed_qa_members_not_demo()     b306df4f70f9d207467cedbf75a5c7aa  definer, volatile (0123), and its
--                                             trigger on identity.sealed_qa_members, enabled
--   identity.demo_members_never_qa()          36d7fcc27e5c496a6b5dba46b4901386  definer, volatile (0123)
--   identity.sealed_demo_account(uuid)        16eae1d6c33b3bef793796cf66f1cdf6  definer, stable (0098)
-- The audit pins of contract 12.1, md5 of pg_get_constraintdef on
-- audit.events, each a validated CHECK:
--   audit_actor_type_ck      d630642d19ec60d7d0cfab2d90533dba
--   audit_actor_facility_ck  d74856f4b11b9e7e378d1a586f3a284b
--   audit_platform_scope_ck  bc5f610696515dc7475eadde912e0a30
--   the system/subject check, found by its definition (its name is
--   generated; events_check2 on live), exactly one:
--                            00e01007dbbeaae3cbdabec2d9602933
--   audit.authorize_platform_event() 41e4102669ab23df53ac4d73badc8a8c (definer,
--   search_path=audit, auth, pg_temp), and its trigger
--   audit_platform_authority (before insert, for each row, enabled).
-- The columns the functions read or write, by name and type: auth.accounts
-- (id, subject, email, status, disabled_until, created_at), the account_id of
-- auth.account_roles, identity.staff, identity.staff_facility_memberships and
-- identity.patients, identity.sealed_qa_members (member_kind, member_id) and
-- the audit.events columns partner.audit writes.
--
-- Locks, taken first, NOWAIT, in one attempt made up to 50 times 100 ms apart
-- (about 5 seconds), then 55P03 "earn1b: ... stayed busy for 5 seconds;
-- nothing applied; run the release again at a quieter time"; one attempt, no
-- sleep, when this transaction already holds an earlier migration's locks
-- (the dry run applies every pending file in one transaction: "... so it does
-- not wait; nothing applied; ..."):
--   SHARE ROW EXCLUSIVE on auth.accounts (the inline foreign key);
--   ACCESS SHARE on auth.permissions (E1's codes are read).
-- No other existing table is locked: every function that names an auth.*,
-- identity.* or audit.* table is plpgsql, whose body takes no lock when it is
-- created (a language sql body would take ACCESS SHARE on every table it
-- names). What waits on auth.accounts while this runs (contract 16, Q-R7):
-- not ordinary sign-in, refresh or logout (they write sessions and events,
-- not the account row); a legacy bcrypt account's first sign-in, password
-- resets, admin and platform-role changes, email changes and deletions, and
-- every account creation (patient sign-up and enrolment, staff and outreach
-- invitations, outreach Health ID confirms, organisation activation) wait.
-- Run it outside outreach events and onboarding peaks, with no vacuum or
-- analyze on auth.accounts (SHARE UPDATE EXCLUSIVE: the busy refusal). Waits
-- that are not NOWAIT (an index or catalog maintenance) end at the runner's
-- lock_timeout (nothing applied).
--
-- Old services on this schema: nothing they read changes. Release K's
-- identity-api calls nothing here. Once identity-api's probe finds
-- partner.session_member(uuid) and partner.account_is_partner(uuid), the admin
-- routes and the QA bypass are served with the flag off, and a route whose
-- function a later EARN file makes fails as a database failure and answers
-- 503 PARTNER_UNAVAILABLE (contract 16).
--
-- Undo (not in the ledger; docs/rollback/0211_partner_members_and_agreements.md;
-- by hand, only if the owner signs it, only after E3-E5 are undone): drop the
-- 52 functions and the nine tables in one transaction. Dropping
-- partner.members (or its foreign key) takes ACCESS EXCLUSIVE on
-- auth.accounts, so every sign-in waits while the undo runs: run it at a quiet
-- time behind its own NOWAIT lock. Restart identity-api after it. This file
-- writes no audit row, so after the undo it applies again as written.
--
-- The whole file is one statement (do $earn1b$), so whatever raises in it,
-- however the file is run, applies nothing:
-- 0. The locks (above).
-- 1. Preconditions (55000, or 42501 for ownership; nothing applied), read
--    under a fixed search_path (pg_catalog, pg_temp; the session's is put back
--    at the end):
--    a. E1, by its objects: schema partner, and platform.admin.access and the
--       three partner codes active; and the applier owns schema partner
--       (contract 5.1: equality, not membership);
--    b. not applied yet: "earn1b: already applied" when every table,
--       function and seed row of this file is there, whatever later files
--       added or replaced (no md5 here: E3-E5 replace three bodies); "earn1b:
--       schema partner is not in the reviewed state" when only part of it is,
--       or when none of it is and schema partner holds anything (E1 leaves it
--       empty);
--    c. the pins above, by family, each refusal naming what differs;
--    d. the database encoding is UTF8 (what makes body_sha256 immutable);
--    e. the applier owns identity.sealed_qa_members (invitation_accept writes
--       it as its own owner, and 0123's policy admits only that owner) and
--       identity.patients (row level security is enabled there and only its
--       owner reads every row, which the patient-only test needs), and may
--       read auth.accounts, auth.account_roles, identity.staff and
--       identity.staff_facility_memberships and insert into audit.events.
-- 2. T1-T9, F1, F2, the seeds and the grants.
-- 3. Post-checks: schema partner holds exactly the nine tables (their row and
--    array types, their indexes, whose names and definitions are pinned by one
--    md5) and the 52 functions; each table is a plain
--    table of the applier, row level security enabled and forced, every ACL
--    entry the owner's, exactly the one policy (permissive, for all, to
--    PUBLIC, USING equal to WITH CHECK, its md5); the constraints of the nine
--    tables as made (one md5 of their definitions), the foreign key to
--    auth.accounts among them and no other leaving the schema; exactly the 23
--    triggers; each function the applier's, SECURITY DEFINER, the fixed
--    search_path, its volatility and body md5; EXECUTE on the 29 entry points
--    for exactly the two runtimes that exist, on no helper, never to PUBLIC
--    or with grant option; the seeds exactly; no row of audit.events,
--    auth.accounts or identity.sealed_qa_members inserted, updated or deleted
--    (this transaction's own counters); schema partner's owner and ACL as E1
--    left them.

do $earn1b$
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
  -- Every function this file makes, as regprocedure prints it under the fixed search_path.
  e2_functions constant text[] := array[
    'partner.lagos_day(timestamp with time zone)', 'partner.normalize_email(text)', 'partner.body_sha256(text)',
    'partner.caller(text,boolean)', 'partner.admin_caller(text)', 'partner.visible_members(uuid)',
    'partner.finance_member(uuid)', 'partner.gate_open(uuid)', 'partner.audit(text,text,text,uuid,jsonb)',
    'partner.record_event(text,uuid,uuid,uuid,text,text,text,uuid,jsonb)', 'partner.command_replay(text,text,text)',
    'partner.command_record(text,text,text,uuid)', 'partner.invitation_issue(uuid,uuid,uuid,uuid,text,text,text)',
    'partner.override_beneficiary(uuid,date)', 'partner.member_totals(uuid)', 'partner.validate_rates()',
    'partner.member_json(uuid,boolean)', 'partner.event_json(partner.events,boolean)', 'partner.members_guard()',
    'partner.members_hierarchy()', 'partner.invitations_guard()', 'partner.agreement_versions_guard()',
    'partner.acceptances_guard()',
    'partner.session_member(uuid)', 'partner.account_is_partner(uuid)', 'partner.invitation_email(uuid)',
    'partner.invitation_open(uuid,text,text,text,text,boolean)', 'partner.invitation_accept(uuid,uuid,text,boolean)',
    'partner.invitation_send_result(uuid,boolean)', 'partner.audit_refusal(text,text,uuid)', 'partner.me()',
    'partner.agreement_current()', 'partner.agreement_accept(text,text,text,text)',
    'partner.members_list(jsonb,integer,integer)', 'partner.member_get(uuid)',
    'partner.member_invite(jsonb,uuid,text,text,text,text,text)', 'partner.member_update(uuid,jsonb,bigint,text,text)',
    'partner.invitation_resend(uuid,text,uuid,text,text,text,text,text)', 'partner.team_performance()',
    'partner.activity_list(integer,integer)', 'partner.admin_members_list(jsonb,integer,integer)',
    'partner.admin_member_get(uuid)', 'partner.admin_member_create(jsonb,uuid,text,text,text,boolean,text,text)',
    'partner.admin_member_update(uuid,jsonb,bigint,text,text)',
    'partner.admin_invitation_resend(uuid,text,uuid,text,text,text,boolean,text,text)',
    'partner.admin_agreements_list()', 'partner.admin_agreement_publish(text,text,date,text,boolean,text,text)',
    'partner.admin_agreement_activate(text,text,text)', 'partner.admin_acceptances_list(jsonb,integer,integer)',
    'partner.admin_settings_get()', 'partner.admin_settings_put(jsonb,bigint,text,text)',
    'partner.admin_events_list(jsonb,integer,integer)'];
  -- The 29 of them identity-api calls (the last 29 above).
  entry_points constant text[] := e2_functions[24:52];
  grant_rows constant text :=
    'field partner.agreement.accept,field partner.earnings.read,field partner.lead.read,field partner.lead.write,'
    || 'field partner.report.read,field partner.self.read,field partner.self.write,'
    || 'master partner.agreement.accept,master partner.earnings.read,master partner.lead.read,'
    || 'master partner.lead.write,master partner.report.read,master partner.self.read,master partner.self.write,'
    || 'master partner.team.invite,master partner.team.read,master partner.team.write';
  -- Agreement v1.0 (Q-O6 A): the hub's text as contract 5.2 says, placeholders included, without its final line break.
  -- PENDING the owner's three edits (the legal entity name placeholder, the notice period in 12.1, "Draft for Legal
  -- Review" on the version line): the text below and agreement_sha are provisional and change together. Its first and
  -- last characters are not spaces (the body CHECK). The text holds no dollar sign, so its quote tag cannot occur in it.
  agreement_body constant text := $agreement$# HEALTH ID AGGREGATOR PARTICIPATION AGREEMENT

**Version:** 1.0 — Draft for Legal Review
**Effective Date:** Date of electronic acceptance
**Platform:** Health ID Partner Hub

This Aggregator Participation Agreement ("Agreement") is entered into between **[Full Registered Legal Name of Health ID Operating Entity]**, referred to as "Health ID," and the individual or organization accepting this Agreement, referred to as the "Aggregator."

By accepting this Agreement, the Aggregator agrees to participate in the Health ID partner network subject to the terms below.

### 1. Purpose of the Agreement

Health ID operates a digital healthcare technology ecosystem providing services to healthcare institutions, professionals, organizations, and individuals.

The Aggregator is authorized to introduce prospective customers, support onboarding, promote approved Health ID services, and maintain accurate records of assigned activities through the Health ID Partner Hub.

The Aggregator's specific responsibilities and permissions depend on their assigned role.

### 2. Aggregator Categories

Health ID recognizes the following categories:

**Master Aggregator:** An approved partner authorized to recruit and manage field aggregators, register customers, monitor team performance, and receive applicable commissions.

**Field Aggregator:** A partner authorized to introduce and onboard customers, manage assigned leads, and earn applicable commissions.

**Independent Aggregator:** A partner operating directly under Health ID without a master aggregator.

Every aggregator, regardless of who invited them, must individually accept this Agreement before gaining operational access.

### 3. Appointment and Relationship

3.1. Aggregators participate as independent business partners and not as employees of Health ID, unless a separate written agreement expressly establishes another relationship.

3.2. This Agreement does not create a partnership, joint venture, employment relationship, or general agency relationship.

3.3. Aggregators cannot sign contracts, make binding commitments, guarantee product capabilities, or collect payments on behalf of Health ID unless expressly authorized in writing.

3.4. An invitation from a master aggregator establishes a reporting relationship but does not transfer ownership of the invited aggregator's account or records.

3.5. Health ID retains final authority over participation, account status, customer attribution, commission configuration, and network assignments, subject to this Agreement and applicable law.

### 4. Responsibilities of Aggregators

Aggregators agree to:

- Represent Health ID and its services accurately and professionally.
- Introduce genuine prospective customers.
- Register customers using accurate information.
- Obtain appropriate permission before submitting another person's contact details.
- Follow approved onboarding procedures.
- Maintain accurate and up-to-date records.
- Communicate professionally with customers and other aggregators.
- Respect assigned roles and reporting relationships.
- Report incorrect records, disputes, or suspicious activity promptly.
- Use Health ID branding and promotional materials only as authorized.

Aggregators must not submit fictitious customers, knowingly duplicate registrations, falsify transactions, misrepresent service capabilities, or engage in misleading marketing practices.

### 5. Master Aggregator Responsibilities

An approved master aggregator may invite and manage field aggregators within the permissions granted by Health ID.

The master aggregator agrees to:

- Provide accurate information when inviting agents.
- Explain the nature of the Health ID opportunity.
- Ensure invited agents complete their own onboarding and agreement acceptance.
- Support agents in understanding the products they promote.
- Monitor team performance and customer registration quality.
- Avoid unauthorized promises regarding commission rates or payment dates.
- Refer unresolved disputes to Health ID administration.

A master aggregator may not unilaterally modify another aggregator's official commission entitlement or remove an agent's accrued earnings.

Any reassignment, suspension, or termination of an agent's participation remains subject to Health ID's administrative procedures.

### 6. Customer Registration and Attribution

6.1. Customers registered through the platform must be genuine prospective or existing users of eligible Health ID services.

6.2. Each customer registration will be associated with an authorized aggregator for tracking and commission purposes.

6.3. Registering a customer does not automatically guarantee commission entitlement.

6.4. Where two or more aggregators claim the same customer, Health ID will review the registration history, supporting evidence, and applicable attribution rules.

6.5. Health ID may correct duplicate or inaccurate customer assignments after review and will communicate material changes to affected aggregators.

6.6. Customer relationships, platform records, and service agreements remain governed by Health ID's agreements with those customers. Aggregators do not acquire ownership of customer accounts through referral or onboarding.

### 7. Commissions and Earnings

7.1. Aggregators may earn commissions from eligible activities according to their assigned commission schedule.

7.2. Commission arrangements may include percentage-based commissions, fixed commissions, and approved master aggregator overrides.

7.3. The applicable commission rate and calculation basis will be displayed in the Partner Hub or communicated in a separate commission schedule.

7.4. A commission becomes earned when the eligibility conditions specified in the applicable commission schedule have been satisfied and the qualifying activity has been verified.

7.5. A customer's registration alone does not create an entitlement to payment unless the applicable commission schedule expressly provides otherwise.

7.6. Master aggregator override commissions are separate from field aggregator commissions unless the applicable commission schedule expressly provides for a shared commission allocation.

7.7. Health ID may change commission rates prospectively by providing notice of the updated terms. Such changes will not reduce commissions already earned under the previous terms.

7.8. Commission records will be maintained in the Partner Hub, including earned amounts, recorded payments, and outstanding balances.

7.9. Where a commission is disputed, Health ID will review the relevant records and provide a decision with reasons.

### 8. Commission Payments

8.1. Health ID will maintain records of commission payments made to aggregators.

8.2. Payment timing, methods, applicable thresholds, and any required documentation will be governed by the commission schedule provided to the aggregator.

8.3. The Partner Hub is initially a commission recordkeeping system and does not provide automatic withdrawals or bank transfers.

8.4. A displayed outstanding balance represents recorded unpaid commission entitlements and does not, by itself, establish that every amount is immediately due for payment.

8.5. Aggregators may report discrepancies between their earnings records and payments received.

8.6. Health ID will investigate reported discrepancies and correct confirmed errors.

### 9. Confidentiality and Data Protection

9.1. Aggregators must protect confidential business information and personal information accessed through the platform.

9.2. Aggregators may use customer contact information only for authorized Health ID activities.

9.3. Aggregators must not sell, disclose, export, or reuse customer information for unrelated purposes.

9.4. Aggregators must not request or access patient medical records, clinical histories, or other sensitive health information unless separately authorized under an appropriate lawful arrangement.

9.5. Suspected unauthorized disclosure or misuse of personal information must be reported promptly to Health ID.

9.6. The parties will comply with applicable Nigerian data protection requirements, including the Nigeria Data Protection Act 2023.

9.7. Where an aggregator processes personal information on Health ID's behalf in a manner requiring a separate data processing agreement, the parties will execute the necessary additional terms before that processing begins.

### 10. Account Access and Platform Usage

Each aggregator is responsible for maintaining the confidentiality of their login credentials.

Accounts must not be shared with unauthorized individuals.

Aggregators may access only the records and features made available to their assigned roles.

Health ID may temporarily restrict access where reasonably necessary to investigate suspected misuse or protect customers and platform records.

### 11. Professional Conduct

Aggregators must conduct themselves professionally and avoid:

- Misleading representations about Health ID.
- Fraudulent customer registrations.
- Unauthorized collection of customer payments.
- Harassment or intimidation.
- Misuse of customer information.
- Falsification of commissions or onboarding records.
- Misrepresentation of their authority.
- Unauthorized use of Health ID branding.

Material violations may result in suspension or termination, subject to applicable law and the circumstances of the violation.

### 12. Suspension and Termination

12.1. Either party may terminate participation by providing written notice of **[notice period to be approved]**, unless immediate termination is justified by a material breach or applicable law.

12.2. Health ID may suspend participation while investigating suspected fraud, serious misconduct, or unauthorized data access.

12.3. Upon termination, the aggregator's operational access may be withdrawn.

12.4. Termination does not automatically cancel valid commissions earned before the effective termination date.

12.5. Any continuing entitlement to commissions arising from later customer payments or renewals will be governed by the applicable commission schedule.

12.6. Outstanding payment obligations and disputes will be reviewed and resolved under the agreed terms.

12.7. Aggregators must cease unauthorized use of Health ID branding and confidential information following termination.

### 13. Agreement Updates

Health ID may update this Agreement to reflect operational, commercial, legal, or regulatory changes.

Material changes will be communicated to affected aggregators.

Where renewed acceptance is required, aggregators must review and accept the updated version before continuing affected activities.

Updates will not retroactively eliminate valid accrued commission entitlements.

### 14. Dispute Resolution

The parties agree to first attempt to resolve disputes through good-faith discussions.

An aggregator may submit a written complaint regarding commission calculations, customer attribution, team assignments, payments, or account restrictions.

Health ID will acknowledge and review complaints within reasonable periods specified in its published dispute procedure.

If a dispute cannot be resolved internally, the parties may pursue mediation or other remedies available under applicable Nigerian law.

### 15. Governing Law

This Agreement shall be governed by the laws of the Federal Republic of Nigeria.

The parties' rights to pursue lawful remedies are preserved.

### 16. Electronic Acceptance

By selecting **"I Agree and Continue,"** the Aggregator confirms that they:

- Have been provided with the complete Agreement.
- Have had an opportunity to read and understand its terms.
- Accept the responsibilities applicable to their assigned role.
- Understand that commission eligibility is governed by the applicable commission schedule.
- Agree to participate in the Health ID aggregator network under these terms.

The platform will record the agreement version, accepting user, date, and time of acceptance.

**Aggregator Name:** [Automatically populated]

**Aggregator Role:** [Automatically populated]

**Invited By:** [Health ID or Master Aggregator]

**Agreement Version:** [Version]

**Acceptance Date:** [Automatically recorded]

**Acceptance Status:** Accepted / Not Accepted$agreement$;
  agreement_sha constant text := 'a6881a5e94cdef20f9a94f43701b046cde27d761eaab4c0382df13399d3e4899';
  agreement_title constant text := 'Aggregator Participation Agreement';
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
  audit_inserts bigint;
  account_writes bigint[];
  sealed_writes bigint[];
  seed_day date;
begin
  -- 0. The locks, NOWAIT.
  loop
  attempt := attempt + 1;
  begin
  lock table auth.accounts in share row exclusive mode nowait;
  lock table auth.permissions in access share mode nowait;
  exit;
  exception when lock_not_available then
    if holding then
      raise exception using errcode = '55P03',
        message = 'earn1b: auth.accounts or auth.permissions is busy, and this transaction already holds an earlier '
          || 'migration''s locks, so it does not wait; nothing applied; run the release again at a quieter time';
    end if;
    if attempt >= 50 then
      raise exception using errcode = '55P03',
        message = 'earn1b: auth.accounts or auth.permissions stayed busy for 5 seconds; nothing applied; run the '
          || 'release again at a quieter time';
    end if;
    perform pg_sleep(0.1);
  end;
  end loop;

  -- 1. Preconditions, under the fixed search_path (so every definition and name below reads the same in any
  -- session); the session's own is put back at the end.
  perform set_config('search_path', 'pg_catalog, pg_temp', true);
  -- a. E1, by its objects, and the applier owns its schema.
  if to_regnamespace('partner') is null
     or (select count(*) from auth.permissions permission_row
          where permission_row.code in ('platform.admin.access', 'platform.partner.read', 'platform.partner.manage',
                                        'platform.partner.ledger')
            and permission_row.active) <> 4 then
    raise exception using errcode = '55000',
      message = 'earn1b: E1 is not applied (schema partner and the partner codes, active); nothing applied';
  end if;
  if (select namespace.nspowner from pg_namespace namespace where namespace.nspname = 'partner') <> applier then
    raise exception using errcode = '42501',
      message = format('earn1b: %s must own schema partner, which %s owns; nothing applied', current_user,
        pg_get_userbyid((select namespace.nspowner from pg_namespace namespace where namespace.nspname = 'partner')));
  end if;

  -- b. Not applied yet.
  select count(*) into present_tables from unnest(e2_tables) wanted(name) where to_regclass(wanted.name) is not null;
  select count(*) into present_functions
    from unnest(e2_functions) wanted(signature) where to_regprocedure(wanted.signature) is not null;
  if present_tables + present_functions > 0 then
    complete := false;
    if present_tables = cardinality(e2_tables) and present_functions = cardinality(e2_functions) then
      complete := (select string_agg(grant_row.member_type || ' ' || grant_row.code, ','
                                     order by grant_row.member_type collate "C", grant_row.code collate "C")
                     from partner.role_grants grant_row) is not distinct from grant_rows
                  and (select count(*) from partner.settings settings_row) = 1
                  and exists (select 1 from partner.agreement_versions version_row where version_row.version = '1.0');
    end if;
    if complete then
      raise exception using errcode = '55000', message = 'earn1b: already applied';
    end if;
    raise exception using errcode = '55000',
      message = 'earn1b: schema partner is not in the reviewed state (part of this file, or another object, is '
        || 'there); nothing applied';
  end if;
  if exists (select 1 from pg_class class_row where class_row.relnamespace = 'partner'::regnamespace)
     or exists (select 1 from pg_proc proc where proc.pronamespace = 'partner'::regnamespace)
     or exists (select 1 from pg_type type_row where type_row.typnamespace = 'partner'::regnamespace) then
    raise exception using errcode = '55000',
      message = 'earn1b: schema partner is not in the reviewed state (part of this file, or another object, is '
        || 'there); nothing applied';
  end if;

  -- c. The pins: each function's body, SECURITY DEFINER, volatility and settings (its search_path, or none).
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
      message = 'earn1b: these functions are missing or not as 0001-0164 left them (body, SECURITY DEFINER, volatility '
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
      message = 'earn1b: the audit constraints or the platform audit trigger are not as reviewed: ' || mismatch
        || '; nothing applied';
  end if;
  select string_agg(wanted.relation || '.' || wanted.column_name, ', ' order by wanted.relation, wanted.column_name)
    into mismatch
    from (values
      ('auth.accounts', 'id', 'uuid'), ('auth.accounts', 'subject', 'text'), ('auth.accounts', 'email', 'text'),
      ('auth.accounts', 'status', 'text'), ('auth.accounts', 'disabled_until', 'timestamp with time zone'),
      ('auth.accounts', 'created_at', 'timestamp with time zone'),
      ('auth.account_roles', 'account_id', 'uuid'), ('identity.staff', 'account_id', 'uuid'),
      ('identity.staff_facility_memberships', 'account_id', 'uuid'), ('identity.patients', 'account_id', 'uuid'),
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
      message = 'earn1b: these columns are missing or of another type: ' || mismatch || '; nothing applied';
  end if;

  -- d. UTF8.
  if (select pg_encoding_to_char(database_row.encoding) from pg_database database_row
       where database_row.datname = current_database()) <> 'UTF8' then
    raise exception using errcode = '55000', message = 'earn1b: the database encoding is not UTF8; nothing applied';
  end if;

  -- e. Ownership and privileges.
  foreach table_name in array array['identity.sealed_qa_members', 'identity.patients'] loop
    if (select class_row.relowner from pg_class class_row where class_row.oid = table_name::regclass) <> applier then
      raise exception using errcode = '42501',
        message = format('earn1b: %s must own %s, which %s owns (the partner functions read or write it as their '
          || 'owner); nothing applied', current_user, table_name,
          pg_get_userbyid((select class_row.relowner from pg_class class_row where class_row.oid = table_name::regclass)));
    end if;
  end loop;
  if not has_table_privilege(applier, 'auth.accounts', 'SELECT')
     or not has_table_privilege(applier, 'auth.account_roles', 'SELECT')
     or not has_table_privilege(applier, 'identity.staff', 'SELECT')
     or not has_table_privilege(applier, 'identity.staff_facility_memberships', 'SELECT')
     or not has_table_privilege(applier, 'audit.events', 'INSERT') then
    raise exception using errcode = '42501',
      message = format('earn1b: %s may not read auth.accounts, auth.account_roles, identity.staff or '
        || 'identity.staff_facility_memberships, or insert into audit.events; nothing applied', current_user);
  end if;

  -- What step 3 compares: schema partner as E1 left it, and this transaction's own row counters (inserted, updated,
  -- deleted; kept while track_counts is on, PostgreSQL's default) for the shared tables this file must not write.
  select namespace.nspowner::text || ' ' || coalesce(namespace.nspacl::text, '') into schema_before
    from pg_namespace namespace where namespace.nspname = 'partner';
  audit_inserts := pg_stat_get_xact_tuples_inserted('audit.events'::regclass);
  account_writes := array[pg_stat_get_xact_tuples_inserted('auth.accounts'::regclass),
                          pg_stat_get_xact_tuples_updated('auth.accounts'::regclass),
                          pg_stat_get_xact_tuples_deleted('auth.accounts'::regclass)];
  sealed_writes := array[pg_stat_get_xact_tuples_inserted('identity.sealed_qa_members'::regclass),
                         pg_stat_get_xact_tuples_updated('identity.sealed_qa_members'::regclass),
                         pg_stat_get_xact_tuples_deleted('identity.sealed_qa_members'::regclass)];

  -- 2. T1-T9, F1, F2, the seeds and the grants.
  -- Every statement runs under the fixed search_path set above and names its schema.
  -- The three helpers the tables use come first (lagos_day for the history's and acceptances' days, normalize_email
  -- for every comparison, body_sha256 for the agreement's generated column).
  create function partner.lagos_day(at_time timestamptz)
  returns date
  language sql
  immutable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select (at_time at time zone 'Africa/Lagos')::date
  $fn$;
  revoke all on function partner.lagos_day(timestamptz) from public;

  create function partner.normalize_email(text)
  returns text
  language sql
  immutable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select lower(btrim($1))
  $fn$;
  revoke all on function partner.normalize_email(text) from public;

  -- The agreement body's hash. convert_to is STABLE, so the contract's expression cannot be a generated column on its
  -- own; this function is that expression, IMMUTABLE, and the database encoding is held to UTF8 (step 1d), which is
  -- what makes it so.
  create function partner.body_sha256(body text)
  returns text
  language sql
  immutable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select encode(sha256(convert_to(body, 'UTF8')), 'hex')
  $fn$;
  revoke all on function partner.body_sha256(text) from public;

  -- T2 partner.members (made first: the other tables refer to it). The one foreign key that leaves the schema,
  -- account_id to auth.accounts, is declared here, in the CREATE TABLE, under the lock of step 0.
  create table partner.members (
    id uuid not null default gen_random_uuid(),
    account_id uuid,
    full_name text not null,
    email text not null,
    phone text not null default '',
    member_type text not null,
    parent_member_id uuid,
    state text not null default '',
    city text not null default '',
    address text not null default '',
    notes text not null default '',
    status text not null default 'active',
    joined_on date not null default ((clock_timestamp() at time zone 'Africa/Lagos')::date),
    is_qa boolean not null default false,
    source text not null default 'manual',
    created_by_account_id uuid,
    row_version bigint not null default 1,
    created_at timestamptz not null default clock_timestamp(),
    updated_at timestamptz not null default clock_timestamp(),
    constraint members_pkey primary key (id),
    constraint members_account_id_key unique (account_id),
    constraint members_account_id_fkey foreign key (account_id) references auth.accounts (id) on delete restrict,
    constraint members_email_key unique (email),
    constraint members_parent_member_id_fkey foreign key (parent_member_id)
      references partner.members (id) on delete restrict,
    constraint members_full_name_ck check (btrim(full_name) <> '' and full_name = btrim(full_name)
      and length(full_name) <= 200),
    constraint members_email_ck check (length(email) between 3 and 254 and email = lower(btrim(email))
      and email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'),
    constraint members_phone_ck check (phone = btrim(phone) and length(phone) <= 40),
    constraint members_member_type_ck check (member_type in ('master', 'field')),
    constraint members_state_ck check (state = btrim(state) and length(state) <= 100),
    constraint members_city_ck check (city = btrim(city) and length(city) <= 100),
    constraint members_address_ck check (address = btrim(address) and length(address) <= 500),
    constraint members_notes_ck check (notes = btrim(notes) and length(notes) <= 2000),
    constraint members_status_ck check (status in ('active', 'inactive')),
    constraint members_source_value_ck check (source in ('manual', 'qa_seed')),
    constraint members_row_version_ck check (row_version > 0),
    constraint members_parent_ck check (parent_member_id is null or (member_type = 'field' and parent_member_id <> id)),
    constraint members_qa_address_ck check (not is_qa or identity.sealed_qa_recipient(email)),
    constraint members_source_ck check ((source = 'manual') = (created_by_account_id is not null))
  );
  create index members_parent_idx on partner.members (parent_member_id);
  comment on table partner.members is
    'EARN-1 E2: one row per partner (a master or a field agent), its invitation address, its reporting master, its '
    'status and its link to an account. Only the partner functions read and write it, as its owner.';

  -- T1 partner.settings (one row, never deleted).
  create table partner.settings (
    id boolean not null default true,
    organization_name text not null default 'Health ID',
    support_email text not null default '',
    currency text not null default 'NGN',
    agreement_required boolean not null default true,
    row_version bigint not null default 1,
    updated_by_account_id uuid,
    updated_at timestamptz not null default clock_timestamp(),
    constraint settings_pkey primary key (id),
    constraint settings_singleton_ck check (id),
    constraint settings_organization_name_ck check (btrim(organization_name) <> ''
      and organization_name = btrim(organization_name) and length(organization_name) <= 200),
    constraint settings_support_email_ck check (support_email = '' or (length(support_email) between 3 and 254
      and support_email = lower(btrim(support_email))
      and support_email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$')),
    constraint settings_currency_ck check (currency = 'NGN'),
    constraint settings_row_version_ck check (row_version > 0)
  );
  comment on table partner.settings is
    'EARN-1 E2: the Partner Hub settings, one row. Only the partner functions read and write it, as its owner.';

  -- T3 partner.member_parent_history (append-only).
  create table partner.member_parent_history (
    id uuid not null default gen_random_uuid(),
    member_id uuid not null,
    parent_member_id uuid,
    valid_from date not null,
    recorded_by_account_id uuid,
    created_at timestamptz not null default clock_timestamp(),
    constraint member_parent_history_pkey primary key (id),
    constraint member_parent_history_member_id_fkey foreign key (member_id)
      references partner.members (id) on delete restrict,
    constraint member_parent_history_parent_member_id_fkey foreign key (parent_member_id)
      references partner.members (id) on delete restrict,
    constraint member_parent_history_self_ck check (parent_member_id is null or parent_member_id <> member_id)
  );
  create index member_parent_history_member_idx on partner.member_parent_history (member_id, valid_from);
  comment on table partner.member_parent_history is
    'EARN-1 E2: a member''s reporting master from a Lagos day on (one row at creation, one per change). Append-only. '
    'Only the partner functions read and write it, as its owner.';

  -- T4 partner.invitations (never deleted).
  create table partner.invitations (
    id uuid not null default gen_random_uuid(),
    member_id uuid not null,
    email text not null,
    token_hmac text not null,
    code_hmac text not null,
    hmac_key_version text not null,
    status text not null default 'pending',
    expires_at timestamptz not null,
    failed_attempts integer not null default 0,
    send_count integer not null,
    last_sent_at timestamptz,
    undeliverable_count integer not null default 0,
    created_by_account_id uuid not null,
    created_by_member_id uuid,
    accepted_account_id uuid,
    accepted_at timestamptz,
    row_version bigint not null default 1,
    created_at timestamptz not null default clock_timestamp(),
    constraint invitations_pkey primary key (id),
    constraint invitations_member_id_fkey foreign key (member_id) references partner.members (id) on delete restrict,
    constraint invitations_created_by_member_id_fkey foreign key (created_by_member_id)
      references partner.members (id) on delete restrict,
    constraint invitations_member_send_key unique (member_id, send_count),
    constraint invitations_email_ck check (length(email) between 3 and 254 and email = lower(btrim(email))
      and email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'),
    constraint invitations_token_hmac_ck check (token_hmac ~ '^[0-9a-f]{64}$'),
    constraint invitations_code_hmac_ck check (code_hmac ~ '^[0-9a-f]{64}$'),
    constraint invitations_key_version_ck check (length(hmac_key_version) between 1 and 64),
    constraint invitations_status_ck check (status in ('pending', 'accepted', 'cancelled', 'expired')),
    constraint invitations_expiry_ck check (expires_at = created_at + interval '24 hours'),
    constraint invitations_failed_attempts_ck check (failed_attempts between 0 and 5),
    constraint invitations_send_count_ck check (send_count >= 1),
    constraint invitations_undeliverable_ck check (undeliverable_count >= 0),
    constraint invitations_row_version_ck check (row_version > 0),
    constraint invitations_accepted_ck check ((status = 'accepted') = (accepted_account_id is not null)
      and (status = 'accepted') = (accepted_at is not null))
  );
  create unique index invitations_pending_member_uq on partner.invitations (member_id) where status = 'pending';
  create index invitations_created_by_account_idx on partner.invitations (created_by_account_id);
  create index invitations_created_by_member_idx on partner.invitations (created_by_member_id);
  create index invitations_email_idx on partner.invitations (email);
  comment on table partner.invitations is
    'EARN-1 E2: one row per invitation email: the HMACs of its link token and code (never the secrets), its status, '
    'attempts and send results. Only the partner functions read and write it, as its owner.';

  -- T5 partner.role_grants (append-only).
  create table partner.role_grants (
    member_type text not null,
    code text not null,
    constraint role_grants_pkey primary key (member_type, code),
    constraint role_grants_member_type_ck check (member_type in ('master', 'field')),
    constraint role_grants_code_ck check (code ~ '^partner\.[a-z]+\.[a-z]+$')
  );
  comment on table partner.role_grants is
    'EARN-1 E2: the partner codes each member type holds (contract 4.3). Append-only. Only the partner functions read '
    'it, as its owner.';

  -- T6 partner.agreement_versions (never deleted; activation is its one change).
  create table partner.agreement_versions (
    version text not null,
    sequence integer not null,
    title text not null,
    effective_on date not null,
    body_markdown text not null,
    body_sha256 text generated always as (partner.body_sha256(body_markdown)) stored,
    requires_reacceptance boolean not null default true,
    is_active boolean not null default false,
    published_by_account_id uuid,
    published_at timestamptz not null default clock_timestamp(),
    constraint agreement_versions_pkey primary key (version),
    constraint agreement_versions_sequence_key unique (sequence),
    constraint agreement_versions_version_ck check (btrim(version) <> '' and length(version) <= 20
      and version ~ '^[0-9A-Za-z][0-9A-Za-z.-]*$'),
    constraint agreement_versions_sequence_ck check (sequence > 0),
    constraint agreement_versions_title_ck check (btrim(title) <> '' and title = btrim(title) and length(title) <= 200),
    constraint agreement_versions_body_ck check (btrim(body_markdown) <> '' and body_markdown = btrim(body_markdown))
  );
  comment on table partner.agreement_versions is
    'EARN-1 E2: the published versions of the partner agreement and which are active. Only the partner functions read '
    'and write it, as its owner.';

  -- T7 partner.agreement_acceptances (append-only).
  create table partner.agreement_acceptances (
    id uuid not null default gen_random_uuid(),
    member_id uuid not null,
    account_id uuid not null,
    version text not null,
    body_sha256 text not null,
    accepted_at timestamptz not null default clock_timestamp(),
    member_type_at_acceptance text not null,
    reporting_master_member_id uuid,
    constraint agreement_acceptances_pkey primary key (id),
    constraint agreement_acceptances_member_id_fkey foreign key (member_id)
      references partner.members (id) on delete restrict,
    constraint agreement_acceptances_version_fkey foreign key (version)
      references partner.agreement_versions (version) on delete restrict,
    constraint agreement_acceptances_reporting_master_member_id_fkey foreign key (reporting_master_member_id)
      references partner.members (id) on delete restrict,
    constraint agreement_acceptances_member_version_key unique (member_id, version),
    constraint agreement_acceptances_sha_ck check (body_sha256 ~ '^[0-9a-f]{64}$'),
    constraint agreement_acceptances_member_type_ck check (member_type_at_acceptance in ('master', 'field'))
  );
  comment on table partner.agreement_acceptances is
    'EARN-1 E2: one row per member and agreement version accepted, with the body hash accepted. Append-only. Only the '
    'partner functions read and write it, as its owner.';

  -- T8 partner.events (append-only). Every action of contract 12.3, so no later file alters the CHECK.
  create table partner.events (
    id uuid not null default gen_random_uuid(),
    actor_kind text not null,
    actor_account_id uuid,
    actor_member_id uuid,
    scope_member_id uuid,
    scope_kind text not null,
    action text not null,
    entity_type text not null,
    entity_id uuid,
    details jsonb not null default '{}'::jsonb,
    correlation_id text,
    created_at timestamptz not null default clock_timestamp(),
    constraint events_pkey primary key (id),
    constraint events_actor_member_id_fkey foreign key (actor_member_id)
      references partner.members (id) on delete restrict,
    constraint events_scope_member_id_fkey foreign key (scope_member_id)
      references partner.members (id) on delete restrict,
    constraint events_actor_kind_ck check (actor_kind in ('platform', 'partner', 'system')),
    constraint events_scope_kind_ck check (scope_kind in ('team', 'finance')),
    constraint events_action_ck check (action in ('member.created', 'member.updated', 'member.parent-changed',
      'member.status-changed', 'invitation.issued', 'invitation.accepted', 'invitation.cancelled',
      'agreement.accepted', 'agreement.published', 'agreement.activated', 'settings.updated', 'service.saved',
      'category.saved', 'rule.saved', 'lead.created', 'lead.updated', 'lead.status-changed', 'lead.reassigned',
      'lead.linked', 'lead.unlinked', 'lead.duplicate-reviewed', 'transaction.recorded', 'commission.created',
      'adjustment.recorded', 'payment.recorded', 'allocation.recorded', 'payment.reversed')),
    constraint events_entity_type_ck check (entity_type ~ '^[a-z][a-z-]{2,39}$'),
    constraint events_details_ck check (jsonb_typeof(details) = 'object'),
    constraint events_correlation_ck check (correlation_id is null
      or correlation_id ~ '^[A-Za-z0-9][A-Za-z0-9._:-]{7,127}$'),
    constraint events_actor_ck check ((actor_kind = 'partner') = (actor_member_id is not null)
      and (actor_kind <> 'partner' or actor_account_id is not null)
      and (actor_kind <> 'platform' or actor_account_id is not null)),
    constraint events_scope_ck check ((scope_kind = 'finance') = (action in ('rule.saved', 'commission.created',
        'adjustment.recorded', 'payment.recorded', 'allocation.recorded', 'payment.reversed'))
      and (scope_member_id is null) = (action in ('agreement.published', 'agreement.activated', 'settings.updated',
        'service.saved', 'category.saved', 'rule.saved'))),
    constraint events_no_kobo_on_team_ck check (scope_kind = 'finance'
      or not jsonb_path_exists(details, '$.keyvalue() ? (@.key like_regex "Kobo$")'))
  );
  create index events_scope_idx on partner.events (scope_member_id, created_at desc);
  comment on table partner.events is
    'EARN-1 E2: the Partner Hub activity (contract 12.3): ids, statuses and, on finance events only, amounts; never '
    'names, contacts, references or free text. Append-only. Only the partner functions read and write it, as its '
    'owner.';

  -- T9 partner.commands (append-only): the idempotency keys of the partner and admin writes.
  create table partner.commands (
    id uuid not null default gen_random_uuid(),
    account_id uuid not null,
    idempotency_key text not null,
    request_sha256 text not null,
    command text not null,
    resource_id uuid,
    created_at timestamptz not null default clock_timestamp(),
    constraint commands_pkey primary key (id),
    constraint commands_account_key_key unique (account_id, idempotency_key),
    constraint commands_key_ck check (idempotency_key ~ '^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$'),
    constraint commands_sha_ck check (request_sha256 ~ '^[0-9a-f]{64}$'),
    constraint commands_command_ck check (command ~ '^[a-z][a-z.-]{2,79}$')
  );
  comment on table partner.commands is
    'EARN-1 E2: one row per partner or admin write (account, Idempotency-Key, request hash, command, resource id). '
    'Append-only. Only the partner functions read and write it, as its owner.';

  -- Row level security on every table: enabled and forced, the owner-relative policy of contract 5.1 (the owner's
  -- name is never written, so a reassigned owner still reads its rows; exact equality, so a member of the owner
  -- reads none), nothing for PUBLIC and no privilege for any other role; and TRUNCATE refused, even to the owner.
  foreach table_name in array e2_tables loop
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
  create trigger append_only before update or delete on partner.member_parent_history
    for each row execute function platform.reject_mutation();
  create trigger append_only before update or delete on partner.role_grants
    for each row execute function platform.reject_mutation();
  create trigger append_only before update or delete on partner.agreement_acceptances
    for each row execute function platform.reject_mutation();
  create trigger append_only before update or delete on partner.events
    for each row execute function platform.reject_mutation();
  create trigger append_only before update or delete on partner.commands
    for each row execute function platform.reject_mutation();
  create trigger no_delete before delete on partner.settings
    for each row execute function platform.reject_mutation();
  create trigger no_delete before delete on partner.members
    for each row execute function platform.reject_mutation();
  create trigger no_delete before delete on partner.invitations
    for each row execute function platform.reject_mutation();
  create trigger no_delete before delete on partner.agreement_versions
    for each row execute function platform.reject_mutation();

  -- The guards (contract 5.2). Each is a backstop: the functions refuse first, with the contract's codes. A breach
  -- the contract gives no code is 55000 with the guard's own name.
  -- members_guard: id, member_type, is_qa, source, created_by_account_id and created_at never change; account_id
  -- only from null to a value; email only while no account is linked, before and after; row_version by exactly 1.
  create function partner.members_guard()
  returns trigger
  language plpgsql
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  begin
    if new.id is distinct from old.id
       or new.member_type is distinct from old.member_type
       or new.is_qa is distinct from old.is_qa
       or new.source is distinct from old.source
       or new.created_by_account_id is distinct from old.created_by_account_id
       or new.created_at is distinct from old.created_at
       or (new.account_id is distinct from old.account_id
           and not (old.account_id is null and new.account_id is not null))
       or (new.email is distinct from old.email and not (old.account_id is null and new.account_id is null))
       or new.row_version is distinct from old.row_version + 1 then
      raise exception using errcode = '55000', message = 'PARTNER_MEMBER_IMMUTABLE';
    end if;
    return new;
  end
  $fn$;
  revoke all on function partner.members_guard() from public;

  -- members_hierarchy, on insert and on an update naming parent_member_id, member_type or status (it returns at once
  -- when none of the three changed). A parent is always a master on the member's side (is_qa); it must also be active
  -- on insert, on a parent change and when the member is set active. A master with active agents is never set
  -- inactive. The parent is read FOR SHARE, so a change of its status waits for this commit.
  create function partner.members_hierarchy()
  returns trigger
  language plpgsql
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_parent record;
  begin
    if tg_op = 'UPDATE' and new.parent_member_id is not distinct from old.parent_member_id
       and new.member_type is not distinct from old.member_type and new.status is not distinct from old.status then
      return new;
    end if;
    if new.parent_member_id is not null then
      select parent_row.member_type, parent_row.is_qa, parent_row.status into v_parent
        from partner.members parent_row where parent_row.id = new.parent_member_id for share;
      if not found or v_parent.member_type <> 'master' or v_parent.is_qa <> new.is_qa then
        raise exception using errcode = 'HP422', message = 'PARENT_NOT_ACTIVE_MASTER';
      end if;
      if v_parent.status <> 'active'
         and (tg_op = 'INSERT'
              or (tg_op = 'UPDATE' and (new.parent_member_id is distinct from old.parent_member_id
                                        or (new.status = 'active' and old.status <> 'active')))) then
        raise exception using errcode = 'HP422', message = 'PARENT_NOT_ACTIVE_MASTER';
      end if;
    end if;
    if tg_op = 'UPDATE' and new.member_type = 'master' and old.status = 'active' and new.status = 'inactive'
       and exists (select 1 from partner.members agent_row
                    where agent_row.parent_member_id = new.id and agent_row.status = 'active') then
      raise exception using errcode = 'HP409', message = 'MASTER_HAS_AGENTS';
    end if;
    return new;
  end
  $fn$;
  revoke all on function partner.members_hierarchy() from public;

  -- invitations_guard: the secrets, address, expiry, ordinal, creators and creation never change; status moves only
  -- from pending; failed_attempts only up by 1 while pending; the acceptance columns only in the update that accepts;
  -- once not pending only last_sent_at, undeliverable_count and row_version change; row_version by exactly 1.
  create function partner.invitations_guard()
  returns trigger
  language plpgsql
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  begin
    if new.id is distinct from old.id
       or new.member_id is distinct from old.member_id
       or new.email is distinct from old.email
       or new.token_hmac is distinct from old.token_hmac
       or new.code_hmac is distinct from old.code_hmac
       or new.hmac_key_version is distinct from old.hmac_key_version
       or new.expires_at is distinct from old.expires_at
       or new.send_count is distinct from old.send_count
       or new.created_by_account_id is distinct from old.created_by_account_id
       or new.created_by_member_id is distinct from old.created_by_member_id
       or new.created_at is distinct from old.created_at
       or new.row_version is distinct from old.row_version + 1
       or (old.status <> 'pending'
           and (new.status is distinct from old.status
                or new.failed_attempts is distinct from old.failed_attempts
                or new.accepted_account_id is distinct from old.accepted_account_id
                or new.accepted_at is distinct from old.accepted_at))
       or (old.status = 'pending'
           and ((new.failed_attempts is distinct from old.failed_attempts
                 and new.failed_attempts is distinct from old.failed_attempts + 1)
                or ((new.accepted_account_id is distinct from old.accepted_account_id
                     or new.accepted_at is distinct from old.accepted_at)
                    and new.status is distinct from 'accepted'))) then
      raise exception using errcode = '55000', message = 'PARTNER_INVITATION_IMMUTABLE';
    end if;
    return new;
  end
  $fn$;
  revoke all on function partner.invitations_guard() from public;

  -- agreement_versions_guard: a version is inserted inactive; its one change is is_active from false to true, with
  -- every other column as it was, and only while no other active version has the same or a greater sequence.
  create function partner.agreement_versions_guard()
  returns trigger
  language plpgsql
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  begin
    if tg_op = 'INSERT' then
      if new.is_active then
        raise exception using errcode = '55000', message = 'PARTNER_AGREEMENT_IMMUTABLE';
      end if;
      return new;
    end if;
    if new.version is distinct from old.version
       or new.sequence is distinct from old.sequence
       or new.title is distinct from old.title
       or new.effective_on is distinct from old.effective_on
       or new.body_markdown is distinct from old.body_markdown
       or new.requires_reacceptance is distinct from old.requires_reacceptance
       or new.published_by_account_id is distinct from old.published_by_account_id
       or new.published_at is distinct from old.published_at
       or old.is_active or not new.is_active then
      raise exception using errcode = '55000', message = 'PARTNER_AGREEMENT_IMMUTABLE';
    end if;
    if exists (select 1 from partner.agreement_versions version_row
                where version_row.is_active and version_row.version <> new.version
                  and version_row.sequence >= new.sequence) then
      raise exception using errcode = 'HP409', message = 'AGREEMENT_SEQUENCE';
    end if;
    return new;
  end
  $fn$;
  revoke all on function partner.agreement_versions_guard() from public;

  -- acceptances_guard: the hash accepted is the version's.
  create function partner.acceptances_guard()
  returns trigger
  language plpgsql
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  begin
    if new.body_sha256 is distinct from (select version_row.body_sha256 from partner.agreement_versions version_row
                                          where version_row.version = new.version) then
      raise exception using errcode = 'HP422', message = 'AGREEMENT_HASH_MISMATCH';
    end if;
    return new;
  end
  $fn$;
  revoke all on function partner.acceptances_guard() from public;

  create trigger members_guard before update on partner.members
    for each row execute function partner.members_guard();
  create trigger members_hierarchy before insert or update of parent_member_id, member_type, status on partner.members
    for each row execute function partner.members_hierarchy();
  create trigger invitations_guard before update on partner.invitations
    for each row execute function partner.invitations_guard();
  create trigger agreement_versions_guard before insert or update on partner.agreement_versions
    for each row execute function partner.agreement_versions_guard();
  create trigger acceptances_guard before insert on partner.agreement_acceptances
    for each row execute function partner.acceptances_guard();

  -- F1. The helpers of contract 6.1 that E2's tables are enough for, and two JSON builders (no grant on any).
  -- caller: the partner calling, by its account (platform.current_account_id: an active account that is not
  -- disabled), its active member and active parent, the code for its member type, then the agreement gate unless the
  -- function is one of the three gate-free ones. No row lock: a deactivation that commits mid-command does not undo
  -- the command; the next call is refused.
  create function partner.caller(required_code text, allow_without_agreement boolean default false)
  returns uuid
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_account uuid := platform.current_account_id();
    v_member partner.members%rowtype;
  begin
    if v_account is null then
      raise exception using errcode = 'HP403', message = 'PARTNER_NOT_ALLOWED';
    end if;
    select member_row.* into v_member from partner.members member_row where member_row.account_id = v_account;
    if not found or v_member.status <> 'active'
       or (v_member.parent_member_id is not null
           and not exists (select 1 from partner.members parent_row
                            where parent_row.id = v_member.parent_member_id and parent_row.status = 'active'))
       or not exists (select 1 from partner.role_grants grant_row
                       where grant_row.member_type = v_member.member_type and grant_row.code = caller.required_code) then
      raise exception using errcode = 'HP403', message = 'PARTNER_NOT_ALLOWED';
    end if;
    if not coalesce(caller.allow_without_agreement, false) and not partner.gate_open(v_member.id) then
      raise exception using errcode = 'HP428', message = 'PARTNER_AGREEMENT_REQUIRED',
        detail = case when exists (select 1 from partner.agreement_versions version_row where version_row.is_active)
                      then '{"reason": "NOT_ACCEPTED"}' else '{"reason": "NO_ACTIVE_AGREEMENT"}' end;
    end if;
    return v_member.id;
  end
  $fn$;
  revoke all on function partner.caller(text, boolean) from public;

  -- admin_caller: a platform account holding platform.admin.access and the one partner code asked for.
  create function partner.admin_caller(required_code text)
  returns uuid
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_account uuid;
  begin
    if admin_caller.required_code is null or admin_caller.required_code
       not in ('platform.partner.read', 'platform.partner.manage', 'platform.partner.ledger') then
      raise exception using errcode = '22023', message = 'PARTNER_ADMIN_CODE_UNKNOWN';
    end if;
    v_account := platform.current_account_id();
    if v_account is null
       or not auth.account_has_platform_permission(v_account, 'platform.admin.access')
       or not auth.account_has_platform_permission(v_account, admin_caller.required_code) then
      raise exception using errcode = 'HP403', message = 'PERMISSION_DENIED';
    end if;
    return v_account;
  end
  $fn$;
  revoke all on function partner.admin_caller(text) from public;

  -- visible_members: the caller and, for a master, its direct agents (any status). One level (contract 4.4).
  create function partner.visible_members(caller uuid)
  returns setof uuid
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select member_row.id from partner.members member_row
     where member_row.id = $1 or member_row.parent_member_id = $1
  $fn$;
  revoke all on function partner.visible_members(uuid) from public;

  -- finance_member: the caller's own member only (contract 4.4).
  create function partner.finance_member(caller uuid)
  returns uuid
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select member_row.id from partner.members member_row where member_row.id = $1
  $fn$;
  revoke all on function partner.finance_member(uuid) from public;

  -- gate_open (contract 13): open when the agreement is not required; else closed without an active version; else
  -- open when the member accepted a version whose sequence is at least R, the greatest active sequence among the
  -- versions that need re-acceptance and the first one activated.
  create function partner.gate_open(member uuid)
  returns boolean
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select coalesce((select not settings_row.agreement_required from partner.settings settings_row), false)
        or exists (
          select 1 from partner.agreement_acceptances acceptance_row
            join partner.agreement_versions accepted_row on accepted_row.version = acceptance_row.version
           where acceptance_row.member_id = $1
             and accepted_row.sequence >= (
               select max(active_row.sequence) from partner.agreement_versions active_row
                where active_row.is_active
                  and (active_row.requires_reacceptance
                       or active_row.sequence = (select min(first_row.sequence) from partner.agreement_versions first_row
                                                  where first_row.is_active))))
  $fn$;
  revoke all on function partner.gate_open(uuid) from public;

  -- audit (contract 12.1, "Who writes what"): partner.* actions as the system actor (no subject, no facility,
  -- membership, organization or patient; the account is the partner's, the accepting account for
  -- partner.invitation.accept, none for partner.invitation.open and partner.invitation.send-result); admin.partner.*
  -- actions as the platform actor with its subject and account, purpose healthcare-operations (0064's checks). The
  -- row carries the request's correlation id, the one record_event writes on the command's events; without one the
  -- command is refused (HP403 PARTNER_NOT_ALLOWED; identity-api always sets it), so the two never differ.
  create function partner.audit(action text, outcome text, resource_type text, resource_id uuid, details jsonb)
  returns void
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_action text := $1;
    v_details jsonb := coalesce($5, '{}'::jsonb);
    v_correlation text := platform.current_correlation_id();
    v_account uuid;
  begin
    if v_correlation is null then
      raise exception using errcode = 'HP403', message = 'PARTNER_NOT_ALLOWED';
    end if;
    if v_action is null or not (v_action like 'partner.%' or v_action like 'admin.partner.%')
       or $2 is null or $2 not in ('success', 'denied', 'failure')
       or $3 is null or $3 !~ '^[a-z][a-z-]{1,40}$' or jsonb_typeof(v_details) <> 'object' then
      raise exception using errcode = '22023', message = 'PARTNER_AUDIT_INVALID';
    end if;
    if v_action like 'partner.%' then
      v_account := case when v_action in ('partner.invitation.open', 'partner.invitation.send-result') then null
                        when v_action = 'partner.invitation.accept' then (v_details->>'accountId')::uuid
                        else platform.current_account_id() end;
      insert into audit.events (correlation_id, actor_type, actor_subject, actor_account_id, action, outcome,
        resource_type, resource_id, purpose_of_use, provenance, source_system, details)
      values (v_correlation, 'system', null, v_account, v_action, $2, $3, $4::text, 'healthcare-operations',
        'application', 'identity-api', v_details);
    else
      insert into audit.events (correlation_id, actor_type, actor_subject, actor_account_id, action, outcome,
        resource_type, resource_id, purpose_of_use, provenance, source_system, details)
      values (v_correlation, 'platform', platform.current_actor_subject(), platform.current_account_id(), v_action, $2,
        $3, $4::text, 'healthcare-operations', 'application', 'identity-api', v_details);
    end if;
  end
  $fn$;
  revoke all on function partner.audit(text, text, text, uuid, jsonb) from public;

  -- record_event: one partner.events row with the request's correlation id (without one the command is refused, as
  -- partner.audit refuses it). Details are flat (contract 9: strings, numbers, booleans and nulls) and a team event
  -- never carries a key ending in Kobo.
  create function partner.record_event(actor_kind text, actor_account_id uuid, actor_member_id uuid,
    scope_member_id uuid, scope_kind text, action text, entity_type text, entity_id uuid, details jsonb)
  returns uuid
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_details jsonb := coalesce($9, '{}'::jsonb);
    v_event uuid;
  begin
    if platform.current_correlation_id() is null then
      raise exception using errcode = 'HP403', message = 'PARTNER_NOT_ALLOWED';
    end if;
    if jsonb_typeof(v_details) <> 'object'
       or exists (select 1 from jsonb_each(v_details) entry where jsonb_typeof(entry.value) in ('object', 'array')) then
      raise exception using errcode = '22023', message = 'PARTNER_EVENT_DETAILS_NOT_FLAT';
    end if;
    if $5 = 'team' and exists (select 1 from jsonb_object_keys(v_details) entry_key where entry_key like '%Kobo') then
      raise exception using errcode = '22023', message = 'PARTNER_EVENT_KOBO_ON_TEAM';
    end if;
    insert into partner.events as event_row (actor_kind, actor_account_id, actor_member_id, scope_member_id,
      scope_kind, action, entity_type, entity_id, details, correlation_id)
    values ($1, $2, $3, $4, $5, $6, $7, $8, v_details, platform.current_correlation_id())
    returning event_row.id into v_event;
    return v_event;
  end
  $fn$;
  revoke all on function partner.record_event(text, uuid, uuid, uuid, text, text, text, uuid, jsonb) from public;

  -- command_replay: the resource of an earlier command with the same key and hash, or null for a first call. Two
  -- first calls with one key wait for each other (advisory lock on account and key).
  create function partner.command_replay(requested_key text, requested_sha256 text, requested_command text)
  returns uuid
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_account uuid;
    v_command record;
  begin
    if $1 is null or $1 !~ '^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$' or $2 is null or $2 !~ '^[0-9a-f]{64}$' then
      raise exception using errcode = 'HP400', message = 'IDEMPOTENCY_KEY_REQUIRED';
    end if;
    v_account := platform.current_account_id();
    if v_account is null then
      raise exception using errcode = 'HP403', message = 'PARTNER_NOT_ALLOWED';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-command:' || v_account::text || ':' || $1, 0));
    select command_row.request_sha256, command_row.command, command_row.resource_id into v_command
      from partner.commands command_row
     where command_row.account_id = v_account and command_row.idempotency_key = $1;
    if not found then
      return null;
    end if;
    if v_command.request_sha256 <> $2 or v_command.command <> $3 then
      raise exception using errcode = 'HP409', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    return v_command.resource_id;
  end
  $fn$;
  revoke all on function partner.command_replay(text, text, text) from public;

  -- command_record: the command's row, for the calling account.
  create function partner.command_record(requested_key text, requested_sha256 text, requested_command text,
    resource_id uuid)
  returns void
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  begin
    insert into partner.commands (account_id, idempotency_key, request_sha256, command, resource_id)
    values (platform.current_account_id(), $1, $2, $3, $4);
  end
  $fn$;
  revoke all on function partner.command_record(text, text, text, uuid) from public;

  -- invitation_issue: a new invitation for a member with no account, under the caps of contract 8.4, with the id and
  -- HMACs identity-api made; the member's pending invitation, if any, is cancelled. Callers hold the ledger lock.
  create function partner.invitation_issue(member uuid, invitation uuid, created_by_account uuid,
    created_by_member uuid, token_hmac text, code_hmac text, key_version text)
  returns partner.invitations
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_now timestamptz := clock_timestamp();
    v_actor_kind text := case when $4 is null then 'platform' else 'partner' end;
    v_member record;
    v_cancelled uuid;
    v_send_count integer;
    v_invitation partner.invitations;
  begin
    if $1 is null or $3 is null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED';
    end if;
    if $2 is null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "invitationId"}';
    end if;
    if $5 is null or $5 !~ '^[0-9a-f]{64}$' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "tokenHmac"}';
    end if;
    if $6 is null or $6 !~ '^[0-9a-f]{64}$' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "codeHmac"}';
    end if;
    if $7 is null or length($7) not between 1 and 64 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "hmacKeyVersion"}';
    end if;
    select member_row.email, member_row.account_id, member_row.parent_member_id into v_member
      from partner.members member_row where member_row.id = $1 for update;
    if not found then
      raise exception using errcode = 'HP404', message = 'MEMBER_NOT_FOUND';
    end if;
    if v_member.account_id is not null then
      raise exception using errcode = 'HP409', message = 'ALREADY_ACCEPTED';
    end if;
    if v_member.parent_member_id is not null
       and not exists (select 1 from partner.members parent_row
                        where parent_row.id = v_member.parent_member_id and parent_row.status = 'active') then
      raise exception using errcode = 'HP422', message = 'PARENT_NOT_ACTIVE_MASTER';
    end if;
    update partner.invitations invitation_row
       set status = 'expired', row_version = invitation_row.row_version + 1
     where invitation_row.member_id = $1 and invitation_row.status = 'pending' and invitation_row.expires_at <= v_now;
    -- Caps: 3 emails per address in 24 hours; per inviter (the master, or the admin account), 50 pending (not counting
    -- the member's own pending one, which this call cancels), 30 sent in 24 hours, and a pause after 10 undeliverable
    -- results over its invitations of the last 30 days.
    if (select count(*) from partner.invitations invitation_row
         where invitation_row.email = v_member.email and invitation_row.created_at > v_now - interval '24 hours') >= 3
       or (select count(*) from partner.invitations invitation_row
            where (($4 is not null and invitation_row.created_by_member_id = $4)
                   or ($4 is null and invitation_row.created_by_account_id = $3
                       and invitation_row.created_by_member_id is null))
              and invitation_row.status = 'pending' and invitation_row.expires_at > v_now
              and invitation_row.member_id <> $1) >= 50
       or (select count(*) from partner.invitations invitation_row
            where (($4 is not null and invitation_row.created_by_member_id = $4)
                   or ($4 is null and invitation_row.created_by_account_id = $3
                       and invitation_row.created_by_member_id is null))
              and invitation_row.created_at > v_now - interval '24 hours') >= 30
       or (select coalesce(sum(invitation_row.undeliverable_count), 0) from partner.invitations invitation_row
            where (($4 is not null and invitation_row.created_by_member_id = $4)
                   or ($4 is null and invitation_row.created_by_account_id = $3
                       and invitation_row.created_by_member_id is null))
              and invitation_row.created_at > v_now - interval '30 days') >= 10 then
      raise exception using errcode = 'HP429', message = 'INVITE_LIMIT';
    end if;
    update partner.invitations invitation_row
       set status = 'cancelled', row_version = invitation_row.row_version + 1
     where invitation_row.member_id = $1 and invitation_row.status = 'pending'
    returning invitation_row.id into v_cancelled;
    if v_cancelled is not null then
      perform partner.record_event(v_actor_kind, $3, $4, $1, 'team', 'invitation.cancelled', 'invitation', v_cancelled,
        jsonb_build_object('reason', 'resend'));
    end if;
    select coalesce(max(invitation_row.send_count), 0) + 1 into v_send_count
      from partner.invitations invitation_row where invitation_row.member_id = $1;
    insert into partner.invitations as invitation_row (id, member_id, email, token_hmac, code_hmac, hmac_key_version,
      status, expires_at, send_count, created_by_account_id, created_by_member_id, created_at)
    values ($2, $1, v_member.email, $5, $6, $7, 'pending', v_now + interval '24 hours', v_send_count, $3, $4, v_now)
    returning invitation_row.* into v_invitation;
    perform partner.record_event(v_actor_kind, $3, $4, $1, 'team', 'invitation.issued', 'invitation', $2,
      jsonb_build_object('sendCount', v_send_count));
    return v_invitation;
  end
  $fn$;
  revoke all on function partner.invitation_issue(uuid, uuid, uuid, uuid, text, text, text) from public;

  -- override_beneficiary (Q-O9 A): the member's parent on a day, from its history: the row with the greatest
  -- valid_from on or before the day, ties by the latest created_at, then id.
  create function partner.override_beneficiary(member uuid, on_day date)
  returns uuid
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select history_row.parent_member_id from partner.member_parent_history history_row
     where history_row.member_id = $1 and history_row.valid_from <= $2
     order by history_row.valid_from desc, history_row.created_at desc, history_row.id desc
     limit 1
  $fn$;
  revoke all on function partner.override_beneficiary(uuid, date) from public;

  -- member_totals: E2's stand-in, exact while no lead, commission or payment table exists. E3, E4 and E5 replace it
  -- (CREATE OR REPLACE, same signature and columns), each pinning the body before it.
  create function partner.member_totals(member uuid)
  returns table (earned_kobo bigint, paid_kobo bigint, outstanding_kobo bigint, facilities integer, onboarded integer)
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select 0::bigint, 0::bigint, 0::bigint, 0::integer, 0::integer
  $fn$;
  revoke all on function partner.member_totals(uuid) from public;

  -- validate_rates: E2's stand-in, exact while no commission rule exists (no override share, and a service default
  -- is at most 10000 basis points). E4 replaces it with the check of contract 6.1.
  create function partner.validate_rates()
  returns void
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  begin
    return;
  end
  $fn$;
  revoke all on function partner.validate_rates() from public;

  -- member_json: a member as MemberRow (contract 9), or as AdminMemberRow for the admin functions. The email shown is
  -- the linked account's once there is one, else the invitation address. The invitation status is the latest
  -- invitation's, a pending one past its expiry reading expired and one with five failed attempts locked.
  create function partner.member_json(member uuid, admin_view boolean)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_member jsonb;
  begin
    select jsonb_build_object(
             'id', member_row.id, 'fullName', member_row.full_name,
             'email', coalesce(lower(btrim(account_row.email)), member_row.email), 'phone', member_row.phone,
             'memberType', member_row.member_type, 'parentMemberId', member_row.parent_member_id,
             'status', member_row.status, 'state', member_row.state, 'city', member_row.city,
             'joinedOn', to_char(member_row.joined_on, 'YYYY-MM-DD'), 'facilities', totals.facilities,
             'onboarded', totals.onboarded, 'earnedKobo', totals.earned_kobo,
             'invitationStatus', coalesce((
               select case when invitation_row.status = 'pending' and invitation_row.expires_at <= clock_timestamp()
                             then 'expired'
                           when invitation_row.status = 'pending' and invitation_row.failed_attempts = 5 then 'locked'
                           else invitation_row.status end
                 from partner.invitations invitation_row where invitation_row.member_id = member_row.id
                order by invitation_row.send_count desc limit 1), 'none'),
             'agreementAccepted', partner.gate_open(member_row.id), 'rowVersion', member_row.row_version)
           || case when $2 then jsonb_build_object(
                'address', member_row.address, 'notes', member_row.notes, 'isQa', member_row.is_qa,
                'accountLinked', member_row.account_id is not null,
                'createdAt', to_char(member_row.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
                'finance', jsonb_build_object('earnedKobo', totals.earned_kobo, 'paidKobo', totals.paid_kobo,
                                              'outstandingKobo', totals.outstanding_kobo))
              else '{}'::jsonb end
      into v_member
      from partner.members member_row
      left join auth.accounts account_row on account_row.id = member_row.account_id
      cross join lateral partner.member_totals(member_row.id) totals
     where member_row.id = $1;
    return v_member;
  end
  $fn$;
  revoke all on function partner.member_json(uuid, boolean) from public;

  -- event_json: an event as Event (contract 9), with the actor account, scope member and correlation id for admins.
  create function partner.event_json(event_row partner.events, admin_view boolean)
  returns jsonb
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select jsonb_build_object(
             'id', ($1).id,
             'createdAt', to_char(($1).created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
             'action', ($1).action, 'entityType', ($1).entity_type, 'entityId', ($1).entity_id,
             'actorKind', ($1).actor_kind,
             'actorLabel', case ($1).actor_kind
                             when 'partner' then (select member_row.full_name from partner.members member_row
                                                   where member_row.id = ($1).actor_member_id)
                             when 'platform' then 'Health ID' else 'System' end,
             'scopeKind', ($1).scope_kind, 'details', ($1).details)
        || case when $2 then jsonb_build_object('actorAccountId', ($1).actor_account_id,
                                                'scopeMemberId', ($1).scope_member_id,
                                                'correlationId', ($1).correlation_id)
                else '{}'::jsonb end
  $fn$;
  revoke all on function partner.event_json(partner.events, boolean) from public;

  -- F2. The entry points, granted to the identity and schema test runtimes (step 2, grants).
  -- 6.2 #1 session_member: the partner actor of a session (contract 4.5), one row only when the account is active and
  -- not disabled and the member and its parent (if any) are active. It checks no actor and reads no app.* setting.
  create function partner.session_member(requested_account_id uuid)
  returns table (member_id uuid, member_type text, permissions text[], agreement_accepted boolean,
                 reporting_master_name text, is_qa boolean)
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  begin
    return query
      select member_row.id, member_row.member_type,
             array(select grant_row.code from partner.role_grants grant_row
                    where grant_row.member_type = member_row.member_type order by grant_row.code collate "C"),
             partner.gate_open(member_row.id), parent_row.full_name, member_row.is_qa
        from partner.members member_row
        join auth.accounts account_row on account_row.id = member_row.account_id
        left join partner.members parent_row on parent_row.id = member_row.parent_member_id
       where member_row.account_id = $1
         and account_row.status = 'active'
         and (account_row.disabled_until is null or account_row.disabled_until <= current_timestamp)
         and member_row.status = 'active'
         and (member_row.parent_member_id is null or parent_row.status = 'active');
  end
  $fn$;
  revoke all on function partner.session_member(uuid) from public;

  -- 6.2 #2 account_is_partner: a member has this account, whatever its status. No actor, no app.* setting (the patient
  -- login's email lookup calls it outside any transaction).
  create function partner.account_is_partner(requested_account_id uuid)
  returns boolean
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select exists (select 1 from partner.members member_row where member_row.account_id = $1)
  $fn$;
  revoke all on function partner.account_is_partner(uuid) from public;

  -- 6.2 #3 invitation_email: the invitation's address whatever its status, or null. Writes nothing.
  create function partner.invitation_email(requested_invitation_id uuid)
  returns text
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select invitation_row.email from partner.invitations invitation_row where invitation_row.id = $1
  $fn$;
  revoke all on function partner.invitation_email(uuid) from public;

  -- 6.2 #4 invitation_open, as system:auth: exactly one pair (link: id and token HMAC; code: address and code HMAC)
  -- with the key version. It answers an outcome and does not raise for it, so a counted attempt commits. A code that
  -- matches no row adds 1 to the address's pending, unexpired invitation (the fifth answers locked). A link whose
  -- token or key version differs answers not_found, uncounted (a 256-bit token cannot be guessed).
  create function partner.invitation_open(requested_invitation_id uuid, requested_token_hmac text,
    requested_email text, requested_code_hmac text, requested_hmac_key_version text, requested_qa_only boolean)
  returns table (outcome text, invitation_id uuid, member_type text, member_name text, inviter_name text, email text,
                 link_required boolean, expires_at timestamptz)
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_now timestamptz := clock_timestamp();
    v_link boolean := $1 is not null or $2 is not null;
    v_code boolean := $3 is not null or $4 is not null;
    v_invitation partner.invitations;
    v_matched boolean := false;
    v_counted boolean := false;
    v_outcome text;
    v_member record;
    v_details jsonb;
  begin
    if platform.current_actor_subject() is distinct from 'system:auth' or platform.current_correlation_id() is null then
      raise exception using errcode = 'HP403', message = 'PARTNER_NOT_ALLOWED';
    end if;
    if v_link = v_code or $6 is null or $5 is null or length($5) not between 1 and 64
       or (v_link and ($1 is null or $2 is null or $2 !~ '^[0-9a-f]{64}$'))
       or (v_code and ($3 is null or $4 is null or $4 !~ '^[0-9a-f]{64}$')) then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED';
    end if;
    if v_link then
      select invitation_row.* into v_invitation from partner.invitations invitation_row
       where invitation_row.id = $1 for update;
      v_matched := found and v_invitation.token_hmac = $2 and v_invitation.hmac_key_version = $5;
    else
      select invitation_row.* into v_invitation from partner.invitations invitation_row
       where invitation_row.email = partner.normalize_email($3) and invitation_row.code_hmac = $4
         and invitation_row.hmac_key_version = $5
       order by invitation_row.created_at desc, invitation_row.id desc limit 1 for update;
      v_matched := found;
      if not v_matched then
        -- The address's pending invitation (at most one), for the attempt count.
        select invitation_row.* into v_invitation from partner.invitations invitation_row
         where invitation_row.email = partner.normalize_email($3) and invitation_row.status = 'pending'
         order by invitation_row.created_at desc, invitation_row.id desc limit 1 for update;
      end if;
    end if;
    -- QA only (the flag off): a pair that matched an invitation that is not QA is 503, nothing written. A pair that
    -- matched nothing answers as for an unknown address (nothing counted, no member named), so the answer never tells
    -- whether an address has a pending invitation that is not QA.
    if v_invitation.id is not null then
      select member_row.member_type, member_row.full_name, member_row.is_qa into v_member
        from partner.members member_row where member_row.id = v_invitation.member_id;
      if $6 and not v_member.is_qa then
        if v_matched then
          raise exception using errcode = 'HP503', message = 'PARTNER_UNAVAILABLE';
        end if;
        v_invitation := null;
      end if;
    end if;
    if not v_matched then
      v_outcome := 'not_found';
      if v_code and v_invitation.id is not null and v_invitation.expires_at > v_now then
        if v_invitation.failed_attempts < 5 then
          update partner.invitations invitation_row
             set failed_attempts = invitation_row.failed_attempts + 1, row_version = invitation_row.row_version + 1
           where invitation_row.id = v_invitation.id
          returning invitation_row.* into v_invitation;
          v_counted := true;
        end if;
        if v_invitation.failed_attempts = 5 then
          v_outcome := 'locked';
        end if;
      end if;
    elsif v_invitation.status in ('accepted', 'cancelled') then
      v_outcome := 'used';
    elsif v_invitation.status = 'expired' or v_invitation.expires_at <= v_now then
      if v_invitation.status = 'pending' then
        update partner.invitations invitation_row
           set status = 'expired', row_version = invitation_row.row_version + 1
         where invitation_row.id = v_invitation.id;
      end if;
      v_outcome := 'expired';
    elsif v_invitation.failed_attempts = 5 then
      v_outcome := 'locked';
    else
      v_outcome := 'opened';
    end if;
    -- The audit row names the invitation and its member whenever this call reached one: it matched it, counted an
    -- attempt on it, or found the address's pending invitation locked (contract 12.1). Only not_found with nothing
    -- counted names none.
    v_details := jsonb_build_object('outcome', v_outcome, 'pair', case when v_link then 'link' else 'code' end);
    if v_counted or v_outcome <> 'not_found' then
      v_details := v_details || jsonb_build_object('partnerMemberId', v_invitation.member_id);
    end if;
    perform partner.audit('partner.invitation.open', case when v_outcome = 'opened' then 'success' else 'denied' end,
      'partner-invitation', case when v_counted or v_outcome <> 'not_found' then v_invitation.id end, v_details);
    if v_outcome <> 'opened' then
      return query select v_outcome, null::uuid, null::text, null::text, null::text, null::text, null::boolean,
                          null::timestamptz;
      return;
    end if;
    return query
      select v_outcome, v_invitation.id, v_member.member_type, v_member.full_name,
             coalesce((select inviter_row.full_name from partner.members inviter_row
                        where inviter_row.id = v_invitation.created_by_member_id),
                      (select settings_row.organization_name from partner.settings settings_row)),
             v_invitation.email,
             exists (select 1 from auth.accounts account_row
                      where lower(account_row.email) = v_invitation.email and account_row.status <> 'deleted'),
             v_invitation.expires_at;
  end
  $fn$;
  revoke all on function partner.invitation_open(uuid, text, text, text, text, boolean) from public;

  -- 6.2 #5 invitation_accept, as system:auth: links the account to the member. Every refusal comes before anything is
  -- written. signed_in: the account must not be patient-only (PENDING Q-D9) and must be on the member's side (Q-R6: a
  -- QA member takes only a QA account; another member neither a QA nor a demo account). new_account: identity-api
  -- made the account in this transaction, so it is checked to be new and bare (no role, staff record, membership or
  -- patient, neither QA nor demo); only then, and only for a QA member, is it sealed as QA (0123's table, written as
  -- its owner, which owns this function).
  create function partner.invitation_accept(requested_invitation_id uuid, requested_account_id uuid,
    requested_mode text, requested_qa_only boolean)
  returns table (member_id uuid, member_type text)
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_now timestamptz := clock_timestamp();
    v_invitation partner.invitations;
    v_member partner.members%rowtype;
    v_account record;
    v_workforce boolean;
    v_patient boolean;
  begin
    if platform.current_actor_subject() is distinct from 'system:auth' or platform.current_correlation_id() is null then
      raise exception using errcode = 'HP403', message = 'PARTNER_NOT_ALLOWED';
    end if;
    if $1 is null or $2 is null or $4 is null or $3 is null or $3 not in ('new_account', 'signed_in') then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-ledger', 0));
    select invitation_row.* into v_invitation from partner.invitations invitation_row
     where invitation_row.id = $1 for update;
    if not found then
      raise exception using errcode = 'HP404', message = 'INVITATION_NOT_FOUND';
    end if;
    select member_row.* into v_member from partner.members member_row
     where member_row.id = v_invitation.member_id for update;
    if $4 and not v_member.is_qa then
      raise exception using errcode = 'HP503', message = 'PARTNER_UNAVAILABLE';
    end if;
    if v_invitation.status in ('accepted', 'cancelled') then
      raise exception using errcode = 'HP409', message = 'INVITATION_USED';
    end if;
    if v_invitation.status = 'expired' or v_invitation.expires_at <= v_now then
      raise exception using errcode = 'HP410', message = 'INVITATION_EXPIRED';
    end if;
    if v_invitation.failed_attempts = 5 then
      raise exception using errcode = 'HP429', message = 'INVITATION_LOCKED';
    end if;
    select account_row.id, account_row.email, account_row.created_at into v_account
      from auth.accounts account_row where account_row.id = $2;
    if not found or lower(btrim(v_account.email)) is distinct from v_invitation.email then
      raise exception using errcode = 'HP403', message = 'INVITATION_EMAIL_MISMATCH';
    end if;
    if exists (select 1 from partner.members other_row where other_row.account_id = $2) then
      raise exception using errcode = 'HP409', message = 'ACCOUNT_ALREADY_PARTNER';
    end if;
    if v_member.account_id is not null then
      raise exception using errcode = 'HP409', message = 'INVITATION_USED';
    end if;
    if v_member.parent_member_id is not null
       and not exists (select 1 from partner.members parent_row
                        where parent_row.id = v_member.parent_member_id and parent_row.status = 'active') then
      raise exception using errcode = 'HP422', message = 'PARENT_NOT_ACTIVE_MASTER';
    end if;
    -- The workforce test of identity-api's workforceSql: a role, a staff record or a membership, in any state.
    v_workforce := exists (select 1 from auth.account_roles role_row where role_row.account_id = $2)
                or exists (select 1 from identity.staff staff_row where staff_row.account_id = $2)
                or exists (select 1 from identity.staff_facility_memberships membership_row
                            where membership_row.account_id = $2);
    v_patient := exists (select 1 from identity.patients patient_row where patient_row.account_id = $2);
    if $3 = 'signed_in' then
      if (v_patient and not v_workforce)
         or (v_member.is_qa and not identity.sealed_qa_account($2))
         or (not v_member.is_qa and (identity.sealed_qa_account($2) or identity.sealed_demo_account($2))) then
        raise exception using errcode = 'HP403', message = 'ACCOUNT_NOT_ELIGIBLE';
      end if;
    elsif v_workforce or v_patient or identity.sealed_qa_account($2) or identity.sealed_demo_account($2)
          or v_account.created_at < now() then
      raise exception using errcode = 'HP403', message = 'ACCOUNT_NOT_ELIGIBLE';
    end if;
    update partner.members member_row
       set account_id = $2, row_version = member_row.row_version + 1, updated_at = v_now
     where member_row.id = v_member.id;
    update partner.invitations invitation_row
       set status = 'accepted', accepted_account_id = $2, accepted_at = v_now,
           row_version = invitation_row.row_version + 1
     where invitation_row.id = v_invitation.id;
    if $3 = 'new_account' and v_member.is_qa then
      insert into identity.sealed_qa_members (member_kind, member_id) values ('account', $2);
    end if;
    perform partner.record_event('partner', $2, v_member.id, v_member.id, 'team', 'invitation.accepted', 'invitation',
      v_invitation.id, jsonb_build_object('mode', $3));
    perform partner.audit('partner.invitation.accept', 'success', 'partner-invitation', v_invitation.id,
      jsonb_build_object('partnerMemberId', v_member.id, 'mode', $3, 'accountId', $2));
    return query select v_member.id, v_member.member_type;
  end
  $fn$;
  revoke all on function partner.invitation_accept(uuid, uuid, text, boolean) from public;

  -- 6.2 #6 invitation_send_result, as system:auth: the outcome of an invitation email, on the row whatever its status
  -- (a result may land after a resend cancelled it).
  create function partner.invitation_send_result(requested_invitation_id uuid, requested_delivered boolean)
  returns void
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_member uuid;
  begin
    if platform.current_actor_subject() is distinct from 'system:auth' or platform.current_correlation_id() is null then
      raise exception using errcode = 'HP403', message = 'PARTNER_NOT_ALLOWED';
    end if;
    if $1 is null or $2 is null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED';
    end if;
    select invitation_row.member_id into v_member from partner.invitations invitation_row
     where invitation_row.id = $1 for update;
    if not found then
      raise exception using errcode = 'HP404', message = 'INVITATION_NOT_FOUND';
    end if;
    update partner.invitations invitation_row
       set last_sent_at = case when $2 then clock_timestamp() else invitation_row.last_sent_at end,
           undeliverable_count = invitation_row.undeliverable_count + case when $2 then 0 else 1 end,
           row_version = invitation_row.row_version + 1
     where invitation_row.id = $1;
    perform partner.audit('partner.invitation.send-result', 'success', 'partner-invitation', $1,
      jsonb_build_object('partnerMemberId', v_member, 'delivered', $2));
  end
  $fn$;
  revoke all on function partner.invitation_send_result(uuid, boolean) from public;

  -- 6.2 #7 audit_refusal: one denied row after a command rolled back, with the refused request's actor (no actor
  -- check). The action is one of the 29 command actions (12.2 and section 10), all listed here so no later file
  -- replaces this function; the resource type is partner- and the action's noun. partnerMemberId (contract 12.1): for
  -- the three invitation actions identity-api calls as system:auth (open, accept, send-result), the member of the
  -- invitation named as the resource; for another partner.* action, the acting partner's member; left out when there
  -- is none.
  create function partner.audit_refusal(requested_action text, requested_code text, requested_resource_id uuid)
  returns void
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_details jsonb := jsonb_build_object('code', $2);
    v_member uuid;
  begin
    if $1 is null or $1 not in ('partner.invitation.open', 'partner.invitation.accept', 'partner.invitation.send-result',
         'partner.agreement.accept', 'partner.member.invite', 'partner.member.update', 'partner.invitation.resend',
         'partner.lead.create', 'partner.lead.update', 'admin.partner.member.create', 'admin.partner.member.update',
         'admin.partner.invitation.resend', 'admin.partner.service.create', 'admin.partner.service.update',
         'admin.partner.category.create', 'admin.partner.category.update', 'admin.partner.rule.create',
         'admin.partner.rule.update', 'admin.partner.lead.create', 'admin.partner.lead.update',
         'admin.partner.lead.link', 'admin.partner.lead.unlink', 'admin.partner.transaction.record',
         'admin.partner.adjustment.record', 'admin.partner.payment.record', 'admin.partner.payment.reverse',
         'admin.partner.agreement.publish', 'admin.partner.agreement.activate', 'admin.partner.settings.update')
       or $2 is null or $2 !~ '^[A-Z][A-Z0-9_]{2,63}$' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED';
    end if;
    if $1 in ('partner.invitation.open', 'partner.invitation.accept', 'partner.invitation.send-result') then
      select invitation_row.member_id into v_member from partner.invitations invitation_row
       where invitation_row.id = $3;
    elsif $1 like 'partner.%' then
      select member_row.id into v_member from partner.members member_row
       where member_row.account_id = platform.current_account_id();
    end if;
    if v_member is not null then
      v_details := v_details || jsonb_build_object('partnerMemberId', v_member);
    end if;
    perform partner.audit($1, 'denied',
      'partner-' || split_part($1, '.', case when $1 like 'admin.%' then 3 else 2 end), $3, v_details);
  end
  $fn$;
  revoke all on function partner.audit_refusal(text, text, uuid) from public;

  -- 6.3 #8 me: the caller's own member, its reporting master, its codes and the agreement state. Gate-free.
  create function partner.me()
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.self.read', true);
    v_answer jsonb;
  begin
    select jsonb_build_object(
             'member', jsonb_build_object(
               'id', member_row.id, 'fullName', member_row.full_name,
               'email', coalesce(lower(btrim(account_row.email)), member_row.email), 'phone', member_row.phone,
               'memberType', member_row.member_type, 'state', member_row.state, 'city', member_row.city,
               'address', member_row.address, 'joinedOn', to_char(member_row.joined_on, 'YYYY-MM-DD'),
               'rowVersion', member_row.row_version),
             'reportingMaster', case when parent_row.id is null then null
                                     else jsonb_build_object('name', parent_row.full_name) end,
             'permissions', to_jsonb(array(select grant_row.code from partner.role_grants grant_row
                                            where grant_row.member_type = member_row.member_type
                                            order by grant_row.code collate "C")),
             'agreement', jsonb_build_object(
               'required', (select settings_row.agreement_required from partner.settings settings_row),
               'currentVersion', (select version_row.version from partner.agreement_versions version_row
                                   where version_row.is_active order by version_row.sequence desc limit 1),
               'acceptedVersion', (select version_row.version from partner.agreement_acceptances acceptance_row
                                     join partner.agreement_versions version_row
                                       on version_row.version = acceptance_row.version
                                    where acceptance_row.member_id = member_row.id
                                    order by version_row.sequence desc limit 1),
               'reason', case when partner.gate_open(member_row.id) then null
                              when exists (select 1 from partner.agreement_versions version_row
                                            where version_row.is_active) then 'NOT_ACCEPTED'
                              else 'NO_ACTIVE_AGREEMENT' end))
      into v_answer
      from partner.members member_row
      left join auth.accounts account_row on account_row.id = member_row.account_id
      left join partner.members parent_row on parent_row.id = member_row.parent_member_id
     where member_row.id = v_caller;
    return v_answer;
  end
  $fn$;
  revoke all on function partner.me() from public;

  -- 6.3 #9 agreement_current: the active version with the greatest sequence. Gate-free.
  create function partner.agreement_current()
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.agreement.accept', true);
    v_answer jsonb;
  begin
    select jsonb_build_object('version', version_row.version, 'title', version_row.title,
             'effectiveOn', to_char(version_row.effective_on, 'YYYY-MM-DD'), 'bodyMarkdown', version_row.body_markdown,
             'bodySha256', version_row.body_sha256)
      into v_answer
      from partner.agreement_versions version_row
     where version_row.is_active order by version_row.sequence desc limit 1;
    if v_answer is null then
      raise exception using errcode = 'HP404', message = 'NO_ACTIVE_AGREEMENT';
    end if;
    return v_answer;
  end
  $fn$;
  revoke all on function partner.agreement_current() from public;

  -- 6.3 #10 agreement_accept: the current version, with its hash, once per member and version. Gate-free. Returns the
  -- internal envelope; notify is rebuilt on a replay too (contract 6, "Returns").
  create function partner.agreement_accept(requested_version text, requested_body_sha256 text, requested_key text,
    requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.agreement.accept', true);
    v_account uuid := platform.current_account_id();
    v_acceptance uuid;
    v_replayed boolean;
    v_member partner.members%rowtype;
    v_current partner.agreement_versions%rowtype;
    v_answer jsonb;
  begin
    v_acceptance := partner.command_replay($3, $4, 'partner.agreement.accept');
    v_replayed := v_acceptance is not null;
    if not v_replayed then
      if $1 is null then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "version"}';
      end if;
      if $2 is null or $2 !~ '^[0-9a-f]{64}$' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "bodySha256"}';
      end if;
      select member_row.* into v_member from partner.members member_row where member_row.id = v_caller for update;
      select version_row.* into v_current from partner.agreement_versions version_row
       where version_row.is_active order by version_row.sequence desc limit 1;
      if v_current.version is null or v_current.version <> $1 then
        raise exception using errcode = 'HP409', message = 'AGREEMENT_NOT_CURRENT';
      end if;
      if v_current.body_sha256 <> $2 then
        raise exception using errcode = 'HP422', message = 'AGREEMENT_HASH_MISMATCH';
      end if;
      if exists (select 1 from partner.agreement_acceptances acceptance_row
                  where acceptance_row.member_id = v_caller and acceptance_row.version = v_current.version) then
        raise exception using errcode = 'HP409', message = 'AGREEMENT_ALREADY_ACCEPTED';
      end if;
      insert into partner.agreement_acceptances as acceptance_row (member_id, account_id, version, body_sha256,
        member_type_at_acceptance, reporting_master_member_id)
      values (v_caller, v_account, v_current.version, v_current.body_sha256, v_member.member_type,
        v_member.parent_member_id)
      returning acceptance_row.id into v_acceptance;
      perform partner.record_event('partner', v_account, v_caller, v_caller, 'team', 'agreement.accepted',
        'agreement-acceptance', v_acceptance, jsonb_build_object('version', v_current.version));
      perform partner.audit('partner.agreement.accept', 'success', 'partner-agreement', v_acceptance,
        jsonb_build_object('partnerMemberId', v_caller, 'acceptanceId', v_acceptance, 'version', v_current.version));
      perform partner.command_record($3, $4, 'partner.agreement.accept', v_acceptance);
    end if;
    select jsonb_build_object(
             'body', jsonb_build_object('acceptanceId', acceptance_row.id, 'version', acceptance_row.version,
               'acceptedAt', to_char(acceptance_row.accepted_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
               'replayed', v_replayed),
             'notify', jsonb_build_object(
               'partner', jsonb_build_object(
                 'recipient', (select lower(btrim(account_row.email)) from auth.accounts account_row
                                where account_row.id = acceptance_row.account_id),
                 'acceptanceId', acceptance_row.id, 'version', acceptance_row.version, 'title', version_row.title,
                 'effectiveOn', to_char(version_row.effective_on, 'YYYY-MM-DD'),
                 'bodySha256', acceptance_row.body_sha256,
                 'acceptedAt', to_char(acceptance_row.accepted_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')),
               'ops', jsonb_build_object('acceptanceId', acceptance_row.id, 'memberId', acceptance_row.member_id,
                 'version', acceptance_row.version,
                 'acceptedAt', to_char(acceptance_row.accepted_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'))))
      into v_answer
      from partner.agreement_acceptances acceptance_row
      join partner.agreement_versions version_row on version_row.version = acceptance_row.version
     where acceptance_row.id = v_acceptance;
    return v_answer;
  end
  $fn$;
  revoke all on function partner.agreement_accept(text, text, text, text) from public;

  -- 6.3 #12 members_list: the caller and, for a master, its direct agents (visible_members); filters status and q
  -- (name or shown email, by position, never LIKE); the caller's own row first, then by name.
  create function partner.members_list(requested_filters jsonb, requested_page integer, requested_page_size integer)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.self.read');
    v_filters jsonb := coalesce($1, '{}'::jsonb);
    v_field text;
    v_status text;
    v_q text;
    v_total bigint;
    v_items jsonb;
  begin
    if jsonb_typeof(v_filters) <> 'object' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "filters"}';
    end if;
    select filter_key into v_field from jsonb_object_keys(v_filters) filter_key
     where filter_key not in ('status', 'q') order by filter_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    if v_filters ? 'status' then
      if jsonb_typeof(v_filters->'status') <> 'string' or v_filters->>'status' not in ('active', 'inactive') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "status"}';
      end if;
      v_status := v_filters->>'status';
    end if;
    if v_filters ? 'q' then
      if jsonb_typeof(v_filters->'q') <> 'string' or length(v_filters->>'q') > 200 then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "q"}';
      end if;
      v_q := lower(btrim(v_filters->>'q'));
    end if;
    if $2 is null or $2 < 1 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "page"}';
    end if;
    if $3 is null or $3 not between 1 and 200 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "pageSize"}';
    end if;
    select count(*) into v_total
      from partner.members member_row
      left join auth.accounts account_row on account_row.id = member_row.account_id
     where member_row.id in (select partner.visible_members(v_caller))
       and (v_status is null or member_row.status = v_status)
       and (v_q is null or strpos(lower(member_row.full_name), v_q) > 0
            or strpos(coalesce(lower(btrim(account_row.email)), member_row.email), v_q) > 0);
    select coalesce(jsonb_agg(partner.member_json(page_row.id, false) order by page_row.ordinal), '[]'::jsonb)
      into v_items
      from (select member_row.id,
                   row_number() over (order by member_row.id <> v_caller, lower(member_row.full_name), member_row.id)
                     as ordinal
              from partner.members member_row
              left join auth.accounts account_row on account_row.id = member_row.account_id
             where member_row.id in (select partner.visible_members(v_caller))
               and (v_status is null or member_row.status = v_status)
               and (v_q is null or strpos(lower(member_row.full_name), v_q) > 0
                    or strpos(coalesce(lower(btrim(account_row.email)), member_row.email), v_q) > 0)
             order by member_row.id <> v_caller, lower(member_row.full_name), member_row.id
             limit $3 offset ($2::bigint - 1) * $3) page_row;
    return jsonb_build_object('items', v_items, 'page', $2, 'pageSize', $3, 'total', v_total);
  end
  $fn$;
  revoke all on function partner.members_list(jsonb, integer, integer) from public;

  -- 6.3 #13 member_get: one member in the caller's scope, else 404 (another member needs partner.team.read, which a
  -- master always holds). finance only on the caller's own row.
  create function partner.member_get(requested_member_id uuid)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.self.read');
    v_member partner.members%rowtype;
  begin
    select member_row.* into v_member from partner.members member_row where member_row.id = $1;
    if not found
       or (v_member.id <> v_caller
           and (v_member.parent_member_id is distinct from v_caller
                or not exists (select 1 from partner.role_grants grant_row
                                 join partner.members caller_row on caller_row.member_type = grant_row.member_type
                                where caller_row.id = v_caller and grant_row.code = 'partner.team.read'))) then
      raise exception using errcode = 'HP404', message = 'MEMBER_NOT_FOUND';
    end if;
    return partner.member_json(v_member.id, false)
      || jsonb_build_object('address', v_member.address,
           'finance', case when v_member.id = v_caller
                           then (select jsonb_build_object('earnedKobo', totals.earned_kobo,
                                          'paidKobo', totals.paid_kobo, 'outstandingKobo', totals.outstanding_kobo)
                                   from partner.member_totals(v_member.id) totals) end);
  end
  $fn$;
  revoke all on function partner.member_get(uuid) from public;

  -- 6.3 #14 member_invite: a master invites a field agent under itself, on its own side (is_qa). Returns the internal
  -- envelope; a replay sends nothing (notify null) and reports whether the first send was delivered.
  create function partner.member_invite(requested_member jsonb, requested_invitation_id uuid,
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
  revoke all on function partner.member_invite(jsonb, uuid, text, text, text, text, text) from public;

  -- 6.3 #15 member_update: the caller's own name, phone, state, city and address, or a direct agent's (with
  -- partner.team.write). PATCH: requested_row_version is the If-Match value. A replay answers only while the member
  -- is still in that scope (an agent moved to another master, or made independent, is 404 to its old master, as for
  -- a first call; contract 4.4).
  create function partner.member_update(requested_member_id uuid, requested_changes jsonb,
    requested_row_version bigint, requested_key text, requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.self.write');
    v_account uuid := platform.current_account_id();
    v_changes jsonb := $2;
    v_member partner.members%rowtype;
    v_replayed uuid;
    v_field text;
    v_limit integer;
  begin
    v_replayed := partner.command_replay($4, $5, 'partner.member.update');
    if v_replayed is not null then
      if not exists (select 1 from partner.members member_row
                      where member_row.id = v_replayed
                        and (member_row.id = v_caller
                             or (member_row.parent_member_id = v_caller
                                 and exists (select 1 from partner.role_grants grant_row
                                               join partner.members caller_row
                                                 on caller_row.member_type = grant_row.member_type
                                              where caller_row.id = v_caller
                                                and grant_row.code = 'partner.team.write')))) then
        raise exception using errcode = 'HP404', message = 'MEMBER_NOT_FOUND';
      end if;
      return partner.member_json(v_replayed, false)
        || jsonb_build_object('address', (select member_row.address from partner.members member_row
                                           where member_row.id = v_replayed), 'replayed', true);
    end if;
    select member_row.* into v_member from partner.members member_row where member_row.id = $1 for update;
    if not found
       or (v_member.id <> v_caller
           and (v_member.parent_member_id is distinct from v_caller
                or not exists (select 1 from partner.role_grants grant_row
                                 join partner.members caller_row on caller_row.member_type = grant_row.member_type
                                where caller_row.id = v_caller and grant_row.code = 'partner.team.write'))) then
      raise exception using errcode = 'HP404', message = 'MEMBER_NOT_FOUND';
    end if;
    if v_changes is null or jsonb_typeof(v_changes) <> 'object' or v_changes = '{}'::jsonb then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "changes"}';
    end if;
    select change_key into v_field from jsonb_object_keys(v_changes) change_key
     where change_key not in ('fullName', 'phone', 'state', 'city', 'address') order by change_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    for v_field, v_limit in
      select wanted.name, wanted.max_length
        from (values ('fullName', 200), ('phone', 40), ('state', 100), ('city', 100), ('address', 500))
             wanted(name, max_length)
    loop
      if v_changes ? v_field and (jsonb_typeof(v_changes->v_field) <> 'string'
                                  or length(btrim(v_changes->>v_field)) > v_limit
                                  or (v_field = 'fullName' and btrim(v_changes->>v_field) = '')) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    if $3 is null or $3 <> v_member.row_version then
      raise exception using errcode = 'HP412', message = 'VERSION_CONFLICT';
    end if;
    update partner.members member_row
       set full_name = coalesce(btrim(v_changes->>'fullName'), member_row.full_name),
           phone = coalesce(btrim(v_changes->>'phone'), member_row.phone),
           state = coalesce(btrim(v_changes->>'state'), member_row.state),
           city = coalesce(btrim(v_changes->>'city'), member_row.city),
           address = coalesce(btrim(v_changes->>'address'), member_row.address),
           row_version = member_row.row_version + 1, updated_at = clock_timestamp()
     where member_row.id = v_member.id;
    perform partner.record_event('partner', v_account, v_caller, v_member.id, 'team', 'member.updated', 'member',
      v_member.id, '{}'::jsonb);
    perform partner.audit('partner.member.update', 'success', 'partner-member', v_member.id,
      jsonb_build_object('partnerMemberId', v_caller, 'memberId', v_member.id));
    perform partner.command_record($4, $5, 'partner.member.update', v_member.id);
    return partner.member_json(v_member.id, false)
      || jsonb_build_object('address', (select member_row.address from partner.members member_row
                                         where member_row.id = v_member.id), 'replayed', false);
  end
  $fn$;
  revoke all on function partner.member_update(uuid, jsonb, bigint, text, text) from public;

  -- 6.3 #16 invitation_resend: a new invitation for one of the caller's direct agents with no account, to the address
  -- identity-api read first (requested_email; 412 when it has changed since). Returns the internal envelope.
  create function partner.invitation_resend(requested_member_id uuid, requested_email text,
    requested_invitation_id uuid, requested_token_hmac text, requested_code_hmac text,
    requested_hmac_key_version text, requested_key text, requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.team.invite');
    v_account uuid := platform.current_account_id();
    v_member partner.members%rowtype;
    v_invitation partner.invitations;
    v_replayed uuid;
  begin
    v_replayed := partner.command_replay($7, $8, 'partner.invitation.resend');
    if v_replayed is not null then
      select invitation_row.* into v_invitation from partner.invitations invitation_row
       where invitation_row.id = v_replayed;
      return jsonb_build_object('body', jsonb_build_object('invitationId', v_invitation.id,
        'invitationSent', v_invitation.last_sent_at is not null, 'replayed', true), 'notify', null);
    end if;
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-ledger', 0));
    select member_row.* into v_member from partner.members member_row where member_row.id = $1 for update;
    if not found or v_member.parent_member_id is distinct from v_caller then
      raise exception using errcode = 'HP404', message = 'MEMBER_NOT_FOUND';
    end if;
    if v_member.account_id is not null then
      raise exception using errcode = 'HP409', message = 'ALREADY_ACCEPTED';
    end if;
    if $2 is null or partner.normalize_email($2) <> v_member.email then
      raise exception using errcode = 'HP412', message = 'VERSION_CONFLICT', detail = '{"field": "email"}';
    end if;
    v_invitation := partner.invitation_issue(v_member.id, $3, v_account, v_caller, $4, $5, $6);
    perform partner.audit('partner.invitation.resend', 'success', 'partner-invitation', v_invitation.id,
      jsonb_build_object('partnerMemberId', v_caller, 'memberId', v_member.id, 'invitationId', v_invitation.id));
    perform partner.command_record($7, $8, 'partner.invitation.resend', v_invitation.id);
    return jsonb_build_object(
      'body', jsonb_build_object('invitationId', v_invitation.id, 'invitationSent', false, 'replayed', false),
      'notify', jsonb_build_object('invitationId', v_invitation.id, 'recipient', v_invitation.email,
        'memberType', v_member.member_type,
        'expiresAt', to_char(v_invitation.expires_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
        'sendCount', v_invitation.send_count));
  end
  $fn$;
  revoke all on function partner.invitation_resend(uuid, text, uuid, text, text, text, text, text) from public;

  -- 6.3 #27 team_performance: the caller and its direct agents with their figures (member_totals); totalPaidKobo only
  -- on the caller's own row.
  create function partner.team_performance()
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.self.read');
    v_items jsonb;
  begin
    select coalesce(jsonb_agg(jsonb_build_object('memberId', member_row.id, 'fullName', member_row.full_name,
             'memberType', member_row.member_type, 'facilities', totals.facilities, 'onboarded', totals.onboarded,
             'earnedKobo', totals.earned_kobo,
             'totalPaidKobo', case when member_row.id = v_caller then totals.paid_kobo end)
             order by member_row.id <> v_caller, lower(member_row.full_name), member_row.id), '[]'::jsonb)
      into v_items
      from partner.members member_row
      cross join lateral partner.member_totals(member_row.id) totals
     where member_row.id in (select partner.visible_members(v_caller));
    return jsonb_build_object('items', v_items);
  end
  $fn$;
  revoke all on function partner.team_performance() from public;

  -- 6.3 #28 activity_list: team events of the caller's visible members and finance events of the caller, newest
  -- first. Admin-only events (no scope member) are never shown here.
  create function partner.activity_list(requested_page integer, requested_page_size integer)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.self.read');
    v_total bigint;
    v_items jsonb;
  begin
    if $1 is null or $1 < 1 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "page"}';
    end if;
    if $2 is null or $2 not between 1 and 200 then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "pageSize"}';
    end if;
    select count(*) into v_total from partner.events event_row
     where (event_row.scope_kind = 'team' and event_row.scope_member_id in (select partner.visible_members(v_caller)))
        or (event_row.scope_kind = 'finance' and event_row.scope_member_id = v_caller);
    select coalesce(jsonb_agg(partner.event_json(page_row.event_value, false)
                              order by page_row.created_at desc, page_row.id desc), '[]'::jsonb)
      into v_items
      from (select event_row as event_value, event_row.created_at, event_row.id from partner.events event_row
             where (event_row.scope_kind = 'team'
                    and event_row.scope_member_id in (select partner.visible_members(v_caller)))
                or (event_row.scope_kind = 'finance' and event_row.scope_member_id = v_caller)
             order by event_row.created_at desc, event_row.id desc
             limit $2 offset ($1::bigint - 1) * $2) page_row;
    return jsonb_build_object('items', v_items, 'page', $1, 'pageSize', $2, 'total', v_total);
  end
  $fn$;
  revoke all on function partner.activity_list(integer, integer) from public;

  -- 6.4 #31 admin_members_list: every member, QA members left out unless includeQa; memberId (that member and its
  -- direct agents), status, q, and from and to on the joined day.
  create function partner.admin_members_list(requested_filters jsonb, requested_page integer,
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
     where filter_key not in ('includeQa', 'memberId', 'status', 'q', 'from', 'to') order by filter_key limit 1;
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
    if v_filters ? 'status' then
      if jsonb_typeof(v_filters->'status') <> 'string' or v_filters->>'status' not in ('active', 'inactive') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "status"}';
      end if;
      v_status := v_filters->>'status';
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
      from partner.members member_row
      left join auth.accounts account_row on account_row.id = member_row.account_id
     where (v_include_qa or not member_row.is_qa)
       and (v_member is null or member_row.id = v_member or member_row.parent_member_id = v_member)
       and (v_status is null or member_row.status = v_status)
       and (v_from is null or member_row.joined_on >= v_from)
       and (v_to is null or member_row.joined_on <= v_to)
       and (v_q is null or strpos(lower(member_row.full_name), v_q) > 0
            or strpos(coalesce(lower(btrim(account_row.email)), member_row.email), v_q) > 0);
    select coalesce(jsonb_agg(partner.member_json(page_row.id, true) order by page_row.ordinal), '[]'::jsonb)
      into v_items
      from (select member_row.id, row_number() over (order by lower(member_row.full_name), member_row.id) as ordinal
              from partner.members member_row
              left join auth.accounts account_row on account_row.id = member_row.account_id
             where (v_include_qa or not member_row.is_qa)
               and (v_member is null or member_row.id = v_member or member_row.parent_member_id = v_member)
               and (v_status is null or member_row.status = v_status)
               and (v_from is null or member_row.joined_on >= v_from)
               and (v_to is null or member_row.joined_on <= v_to)
               and (v_q is null or strpos(lower(member_row.full_name), v_q) > 0
                    or strpos(coalesce(lower(btrim(account_row.email)), member_row.email), v_q) > 0)
             order by lower(member_row.full_name), member_row.id
             limit $3 offset ($2::bigint - 1) * $3) page_row;
    return jsonb_build_object('items', v_items, 'page', $2, 'pageSize', $3, 'total', v_total);
  end
  $fn$;
  revoke all on function partner.admin_members_list(jsonb, integer, integer) from public;

  -- 6.4 #32 admin_member_get: any member by id, QA or not, with its parent history and acceptances.
  create function partner.admin_member_get(requested_member_id uuid)
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.read');
  begin
    if $1 is null or not exists (select 1 from partner.members member_row where member_row.id = $1) then
      raise exception using errcode = 'HP404', message = 'MEMBER_NOT_FOUND';
    end if;
    return partner.member_json($1, true)
      || jsonb_build_object(
           'parentHistory', coalesce((
             select jsonb_agg(jsonb_build_object('parentMemberId', history_row.parent_member_id,
                                                 'validFrom', to_char(history_row.valid_from, 'YYYY-MM-DD'))
                              order by history_row.valid_from, history_row.created_at, history_row.id)
               from partner.member_parent_history history_row where history_row.member_id = $1), '[]'::jsonb),
           'acceptances', coalesce((
             select jsonb_agg(jsonb_build_object('version', acceptance_row.version,
                                                 'acceptedAt', to_char(acceptance_row.accepted_at at time zone 'UTC',
                                                                       'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'))
                              order by acceptance_row.accepted_at, acceptance_row.id)
               from partner.agreement_acceptances acceptance_row where acceptance_row.member_id = $1), '[]'::jsonb));
  end
  $fn$;
  revoke all on function partner.admin_member_get(uuid) from public;

  -- 6.4 #33 admin_member_create: a master, or a field agent with or without a master on its side. initialRule needs
  -- E4's commission rules: until E4 replaces this function it answers 503 PARTNER_UNAVAILABLE (contract 16, a feature
  -- a later file brings) with nothing written. Returns the internal envelope.
  create function partner.admin_member_create(requested_member jsonb, requested_invitation_id uuid,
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
      raise exception using errcode = 'HP503', message = 'PARTNER_UNAVAILABLE';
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
    insert into partner.members as member_row (full_name, email, phone, member_type, parent_member_id, state, city,
      address, notes, is_qa, source, created_by_account_id)
    values (btrim(v_body->>'fullName'), v_email, btrim(coalesce(v_body->>'phone', '')), v_type, v_parent,
      btrim(coalesce(v_body->>'state', '')), btrim(coalesce(v_body->>'city', '')),
      btrim(coalesce(v_body->>'address', '')), btrim(coalesce(v_body->>'notes', '')), v_is_qa, 'manual', v_admin)
    returning member_row.id into v_member;
    insert into partner.member_parent_history (member_id, parent_member_id, valid_from, recorded_by_account_id)
    select member_row.id, member_row.parent_member_id, member_row.joined_on, v_admin
      from partner.members member_row where member_row.id = v_member;
    perform partner.validate_rates();
    perform partner.record_event('platform', v_admin, null, v_member, 'team', 'member.created', 'member', v_member,
      jsonb_build_object('memberType', v_type, 'parentMemberId', v_parent));
    v_invitation := partner.invitation_issue(v_member, $2, v_admin, null, $3, $4, $5);
    perform partner.audit('admin.partner.member.create', 'success', 'partner-member', v_member,
      jsonb_build_object('partnerMemberId', v_member, 'memberType', v_type, 'isQa', v_is_qa,
        'invitationId', v_invitation.id));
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
  revoke all on function partner.admin_member_create(jsonb, uuid, text, text, text, boolean, text, text) from public;

  -- 6.4 #34 admin_member_update: name, contact and notes; the invitation address of a member with no account (its
  -- pending invitation is cancelled); the master (history row valid from Lagos today); the status, with the master's
  -- active agents moved first when agentDisposition says how. Under the ledger lock; PATCH with If-Match.
  create function partner.admin_member_update(requested_member_id uuid, requested_changes jsonb,
    requested_row_version bigint, requested_key text, requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.manage');
    v_changes jsonb := $2;
    v_member partner.members%rowtype;
    v_replayed uuid;
    v_field text;
    v_limit integer;
    v_email text;
    v_parent uuid;
    v_status text;
    v_disposition jsonb;
    v_new_master uuid;
    v_agent record;
    v_cancelled uuid;
    v_email_changed boolean := false;
    v_parent_changed boolean := false;
    v_status_changed boolean := false;
    v_other_changed boolean := false;
    v_agents_moved integer := 0;
    v_today date := partner.lagos_day(clock_timestamp());
  begin
    v_replayed := partner.command_replay($4, $5, 'admin.partner.member.update');
    if v_replayed is not null then
      return partner.member_json(v_replayed, true) || jsonb_build_object('replayed', true);
    end if;
    if v_changes is null or jsonb_typeof(v_changes) <> 'object' or v_changes = '{}'::jsonb then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "changes"}';
    end if;
    select change_key into v_field from jsonb_object_keys(v_changes) change_key
     where change_key not in ('fullName', 'email', 'phone', 'state', 'city', 'address', 'notes', 'parentMemberId',
                              'status', 'agentDisposition')
     order by change_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    for v_field, v_limit in
      select wanted.name, wanted.max_length
        from (values ('fullName', 200), ('email', 254), ('phone', 40), ('state', 100), ('city', 100),
                     ('address', 500), ('notes', 2000)) wanted(name, max_length)
    loop
      if v_changes ? v_field and (jsonb_typeof(v_changes->v_field) <> 'string'
                                  or length(btrim(v_changes->>v_field)) > v_limit
                                  or (v_field = 'fullName' and btrim(v_changes->>v_field) = '')) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    if v_changes ? 'email' then
      v_email := partner.normalize_email(v_changes->>'email');
      if length(v_email) < 3 or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "email"}';
      end if;
    end if;
    if v_changes ? 'parentMemberId' and jsonb_typeof(v_changes->'parentMemberId') <> 'null' then
      if jsonb_typeof(v_changes->'parentMemberId') <> 'string'
         or v_changes->>'parentMemberId' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "parentMemberId"}';
      end if;
      v_parent := (v_changes->>'parentMemberId')::uuid;
    end if;
    if v_changes ? 'status' then
      if jsonb_typeof(v_changes->'status') <> 'string' or v_changes->>'status' not in ('active', 'inactive') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "status"}';
      end if;
      v_status := v_changes->>'status';
    end if;
    if v_changes ? 'agentDisposition' then
      v_disposition := v_changes->'agentDisposition';
      if jsonb_typeof(v_disposition) <> 'object'
         or not ((v_disposition = '{"action": "independent"}'::jsonb)
                 or (v_disposition->>'action' = 'reassign'
                     and (select count(*) from jsonb_object_keys(v_disposition)) = 2
                     and jsonb_typeof(v_disposition->'masterId') = 'string'
                     and v_disposition->>'masterId'
                         ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')) then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "agentDisposition"}';
      end if;
    end if;
    -- The member and (below) its agents are locked FOR NO KEY UPDATE, not FOR UPDATE: an agent's own write that holds
    -- its row (member_update, agreement_accept) checks its foreign keys to its master FOR KEY SHARE, which FOR UPDATE
    -- would block while this command waits for that agent: a deadlock. Writers still exclude each other, and the
    -- hierarchy trigger's FOR SHARE still waits.
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-ledger', 0));
    select member_row.* into v_member from partner.members member_row where member_row.id = $1 for no key update;
    if not found then
      raise exception using errcode = 'HP404', message = 'MEMBER_NOT_FOUND';
    end if;
    if $3 is null or $3 <> v_member.row_version then
      raise exception using errcode = 'HP412', message = 'VERSION_CONFLICT';
    end if;
    -- The invitation address (only while no account is linked).
    if v_changes ? 'email' and v_email <> v_member.email then
      if v_member.account_id is not null then
        raise exception using errcode = 'HP409', message = 'ALREADY_ACCEPTED';
      end if;
      if exists (select 1 from partner.members member_row
                   left join auth.accounts account_row on account_row.id = member_row.account_id
                  where member_row.id <> v_member.id
                    and (member_row.email = v_email or lower(btrim(account_row.email)) = v_email)) then
        raise exception using errcode = 'HP409', message = 'EMAIL_IN_USE';
      end if;
      if v_member.is_qa and not identity.sealed_qa_recipient(v_email) then
        raise exception using errcode = 'HP422', message = 'QA_ADDRESS_REQUIRED';
      end if;
      v_email_changed := true;
    elsif v_changes ? 'email' and v_member.account_id is not null then
      raise exception using errcode = 'HP409', message = 'ALREADY_ACCEPTED';
    end if;
    -- The master.
    if v_changes ? 'parentMemberId' then
      if v_member.member_type = 'master' and v_parent is not null then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "parentMemberId"}';
      end if;
      if v_parent is distinct from v_member.parent_member_id then
        if v_parent is not null
           and (v_parent = v_member.id
                or not exists (select 1 from partner.members parent_row
                                where parent_row.id = v_parent and parent_row.member_type = 'master'
                                  and parent_row.status = 'active' and parent_row.is_qa = v_member.is_qa)) then
          raise exception using errcode = 'HP422', message = 'PARENT_NOT_ACTIVE_MASTER';
        end if;
        v_parent_changed := true;
      end if;
    else
      v_parent := v_member.parent_member_id;
    end if;
    -- The status, and the agents of a master going inactive.
    v_status := coalesce(v_status, v_member.status);
    v_status_changed := v_status <> v_member.status;
    if v_member.member_type = 'master' and v_status = 'inactive' and v_member.status = 'active'
       and exists (select 1 from partner.members agent_row
                    where agent_row.parent_member_id = v_member.id and agent_row.status = 'active') then
      if v_disposition is null then
        raise exception using errcode = 'HP409', message = 'MASTER_HAS_AGENTS';
      end if;
      if v_disposition->>'action' = 'reassign' then
        v_new_master := (v_disposition->>'masterId')::uuid;
        if v_new_master = v_member.id
           or not exists (select 1 from partner.members master_row
                           where master_row.id = v_new_master and master_row.member_type = 'master'
                             and master_row.status = 'active' and master_row.is_qa = v_member.is_qa) then
          raise exception using errcode = 'HP422', message = 'PARENT_NOT_ACTIVE_MASTER';
        end if;
      end if;
      for v_agent in
        select agent_row.id from partner.members agent_row
         where agent_row.parent_member_id = v_member.id and agent_row.status = 'active'
         order by agent_row.id for no key update
      loop
        update partner.members agent_row
           set parent_member_id = v_new_master, row_version = agent_row.row_version + 1, updated_at = clock_timestamp()
         where agent_row.id = v_agent.id;
        insert into partner.member_parent_history (member_id, parent_member_id, valid_from, recorded_by_account_id)
        values (v_agent.id, v_new_master, v_today, v_admin);
        perform partner.record_event('platform', v_admin, null, v_agent.id, 'team', 'member.parent-changed', 'member',
          v_agent.id, jsonb_build_object('fromParentMemberId', v_member.id, 'toParentMemberId', v_new_master,
            'disposition', true));
        v_agents_moved := v_agents_moved + 1;
      end loop;
    elsif v_disposition is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "agentDisposition"}';
    end if;
    v_other_changed := (v_changes ? 'fullName' and btrim(v_changes->>'fullName') <> v_member.full_name)
      or (v_changes ? 'phone' and btrim(v_changes->>'phone') <> v_member.phone)
      or (v_changes ? 'state' and btrim(v_changes->>'state') <> v_member.state)
      or (v_changes ? 'city' and btrim(v_changes->>'city') <> v_member.city)
      or (v_changes ? 'address' and btrim(v_changes->>'address') <> v_member.address)
      or (v_changes ? 'notes' and btrim(v_changes->>'notes') <> v_member.notes);
    update partner.members member_row
       set full_name = coalesce(btrim(v_changes->>'fullName'), member_row.full_name),
           email = case when v_email_changed then v_email else member_row.email end,
           phone = coalesce(btrim(v_changes->>'phone'), member_row.phone),
           state = coalesce(btrim(v_changes->>'state'), member_row.state),
           city = coalesce(btrim(v_changes->>'city'), member_row.city),
           address = coalesce(btrim(v_changes->>'address'), member_row.address),
           notes = coalesce(btrim(v_changes->>'notes'), member_row.notes),
           parent_member_id = v_parent, status = v_status,
           row_version = member_row.row_version + 1, updated_at = clock_timestamp()
     where member_row.id = v_member.id;
    if v_email_changed then
      update partner.invitations invitation_row
         set status = 'cancelled', row_version = invitation_row.row_version + 1
       where invitation_row.member_id = v_member.id and invitation_row.status = 'pending'
      returning invitation_row.id into v_cancelled;
      if v_cancelled is not null then
        perform partner.record_event('platform', v_admin, null, v_member.id, 'team', 'invitation.cancelled',
          'invitation', v_cancelled, jsonb_build_object('reason', 'email_changed'));
      end if;
    end if;
    if v_parent_changed then
      insert into partner.member_parent_history (member_id, parent_member_id, valid_from, recorded_by_account_id)
      values (v_member.id, v_parent, v_today, v_admin);
      perform partner.record_event('platform', v_admin, null, v_member.id, 'team', 'member.parent-changed', 'member',
        v_member.id, jsonb_build_object('fromParentMemberId', v_member.parent_member_id, 'toParentMemberId', v_parent));
    end if;
    if v_status_changed then
      perform partner.record_event('platform', v_admin, null, v_member.id, 'team', 'member.status-changed', 'member',
        v_member.id, jsonb_build_object('status', v_status));
    end if;
    if v_email_changed or v_other_changed then
      perform partner.record_event('platform', v_admin, null, v_member.id, 'team', 'member.updated', 'member',
        v_member.id, case when v_email_changed then jsonb_build_object('emailChanged', true) else '{}'::jsonb end);
    end if;
    if v_parent_changed or v_status_changed then
      perform partner.validate_rates();
    end if;
    perform partner.audit('admin.partner.member.update', 'success', 'partner-member', v_member.id,
      jsonb_build_object('partnerMemberId', v_member.id, 'emailChanged', v_email_changed,
        'parentChanged', v_parent_changed, 'statusChanged', v_status_changed, 'agentsMoved', v_agents_moved));
    perform partner.command_record($4, $5, 'admin.partner.member.update', v_member.id);
    return partner.member_json(v_member.id, true) || jsonb_build_object('replayed', false);
  end
  $fn$;
  revoke all on function partner.admin_member_update(uuid, jsonb, bigint, text, text) from public;

  -- 6.4 #35 admin_invitation_resend: a new invitation for any member with no account, to the address the admin route
  -- read first. Returns the internal envelope.
  create function partner.admin_invitation_resend(requested_member_id uuid, requested_email text,
    requested_invitation_id uuid, requested_token_hmac text, requested_code_hmac text,
    requested_hmac_key_version text, requested_qa_only boolean, requested_key text, requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.manage');
    v_member partner.members%rowtype;
    v_invitation partner.invitations;
    v_replayed uuid;
  begin
    v_replayed := partner.command_replay($8, $9, 'admin.partner.invitation.resend');
    if v_replayed is not null then
      select invitation_row.* into v_invitation from partner.invitations invitation_row
       where invitation_row.id = v_replayed;
      return jsonb_build_object('body', jsonb_build_object('invitationId', v_invitation.id,
        'invitationSent', v_invitation.last_sent_at is not null, 'replayed', true), 'notify', null);
    end if;
    if $7 is null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-ledger', 0));
    select member_row.* into v_member from partner.members member_row where member_row.id = $1 for update;
    if not found then
      raise exception using errcode = 'HP404', message = 'MEMBER_NOT_FOUND';
    end if;
    if $7 and not v_member.is_qa then
      raise exception using errcode = 'HP503', message = 'PARTNER_UNAVAILABLE';
    end if;
    if v_member.account_id is not null then
      raise exception using errcode = 'HP409', message = 'ALREADY_ACCEPTED';
    end if;
    if $2 is null or partner.normalize_email($2) <> v_member.email then
      raise exception using errcode = 'HP412', message = 'VERSION_CONFLICT', detail = '{"field": "email"}';
    end if;
    v_invitation := partner.invitation_issue(v_member.id, $3, v_admin, null, $4, $5, $6);
    perform partner.audit('admin.partner.invitation.resend', 'success', 'partner-invitation', v_invitation.id,
      jsonb_build_object('partnerMemberId', v_member.id, 'invitationId', v_invitation.id));
    perform partner.command_record($8, $9, 'admin.partner.invitation.resend', v_invitation.id);
    return jsonb_build_object(
      'body', jsonb_build_object('invitationId', v_invitation.id, 'invitationSent', false, 'replayed', false),
      'notify', jsonb_build_object('invitationId', v_invitation.id, 'recipient', v_invitation.email,
        'memberType', v_member.member_type,
        'expiresAt', to_char(v_invitation.expires_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
        'sendCount', v_invitation.send_count));
  end
  $fn$;
  revoke all on function partner.admin_invitation_resend(uuid, text, uuid, text, text, text, boolean, text, text)
    from public;

  -- 6.4 #58 admin_agreements_list: every version by sequence, and the current one.
  create function partner.admin_agreements_list()
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.read');
  begin
    return jsonb_build_object(
      'items', coalesce((select jsonb_agg(jsonb_build_object('version', version_row.version,
                                   'sequence', version_row.sequence, 'title', version_row.title,
                                   'effectiveOn', to_char(version_row.effective_on, 'YYYY-MM-DD'),
                                   'bodySha256', version_row.body_sha256,
                                   'requiresReacceptance', version_row.requires_reacceptance,
                                   'isActive', version_row.is_active,
                                   'publishedAt', to_char(version_row.published_at at time zone 'UTC',
                                                          'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'))
                                 order by version_row.sequence)
                           from partner.agreement_versions version_row), '[]'::jsonb),
      'currentVersion', (select version_row.version from partner.agreement_versions version_row
                          where version_row.is_active order by version_row.sequence desc limit 1));
  end
  $fn$;
  revoke all on function partner.admin_agreements_list() from public;

  -- 6.4 #59 admin_agreement_publish: a new inactive version, its sequence the greatest plus one. The command's
  -- resource is the event it writes (an agreement version has no uuid): a replay reads the version from it.
  create function partner.admin_agreement_publish(requested_version text, requested_title text,
    requested_effective_on date, requested_body_markdown text, requested_requires_reacceptance boolean,
    requested_key text, requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.manage');
    v_event uuid;
    v_version text := $1;
    v_replayed boolean;
    v_sequence integer;
  begin
    v_event := partner.command_replay($6, $7, 'admin.partner.agreement.publish');
    v_replayed := v_event is not null;
    if v_replayed then
      if (select event_row.details->>'version' from partner.events event_row where event_row.id = v_event)
         is distinct from $1 then
        raise exception using errcode = 'HP409', message = 'IDEMPOTENCY_KEY_REUSED';
      end if;
    else
      if $1 is null or btrim($1) = '' or length($1) > 20 or $1 !~ '^[0-9A-Za-z][0-9A-Za-z.-]*$' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "version"}';
      end if;
      if $2 is null or btrim($2) = '' or length(btrim($2)) > 200 then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "title"}';
      end if;
      if $3 is null then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "effectiveOn"}';
      end if;
      if $4 is null or btrim($4) = '' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "bodyMarkdown"}';
      end if;
      if $5 is null then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = '{"field": "requiresReacceptance"}';
      end if;
      perform 1 from partner.agreement_versions version_row for update;
      if exists (select 1 from partner.agreement_versions version_row where version_row.version = $1) then
        raise exception using errcode = 'HP409', message = 'AGREEMENT_VERSION_EXISTS';
      end if;
      select coalesce(max(version_row.sequence), 0) + 1 into v_sequence from partner.agreement_versions version_row;
      insert into partner.agreement_versions (version, sequence, title, effective_on, body_markdown,
        requires_reacceptance, is_active, published_by_account_id)
      values ($1, v_sequence, btrim($2), $3, btrim($4), $5, false, v_admin);
      v_event := partner.record_event('platform', v_admin, null, null, 'team', 'agreement.published', 'agreement',
        null, jsonb_build_object('version', $1, 'sequence', v_sequence));
      perform partner.audit('admin.partner.agreement.publish', 'success', 'partner-agreement', null,
        jsonb_build_object('version', $1));
      perform partner.command_record($6, $7, 'admin.partner.agreement.publish', v_event);
    end if;
    return (select jsonb_build_object('version', version_row.version, 'sequence', version_row.sequence,
                     'bodySha256', version_row.body_sha256, 'isActive', version_row.is_active, 'replayed', v_replayed)
              from partner.agreement_versions version_row where version_row.version = v_version);
  end
  $fn$;
  revoke all on function partner.admin_agreement_publish(text, text, date, text, boolean, text, text) from public;

  -- 6.4 #60 admin_agreement_activate: one way, in sequence order. A replay answers before any state check (so a
  -- second activation with the same key replays rather than refusing AGREEMENT_ALREADY_ACTIVE).
  create function partner.admin_agreement_activate(requested_version text, requested_key text,
    requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.manage');
    v_event uuid;
    v_replayed boolean;
    v_target partner.agreement_versions%rowtype;
  begin
    v_event := partner.command_replay($2, $3, 'admin.partner.agreement.activate');
    v_replayed := v_event is not null;
    if v_replayed then
      if (select event_row.details->>'version' from partner.events event_row where event_row.id = v_event)
         is distinct from $1 then
        raise exception using errcode = 'HP409', message = 'IDEMPOTENCY_KEY_REUSED';
      end if;
    else
      perform 1 from partner.agreement_versions version_row for update;
      select version_row.* into v_target from partner.agreement_versions version_row where version_row.version = $1;
      if not found then
        raise exception using errcode = 'HP404', message = 'AGREEMENT_NOT_FOUND';
      end if;
      if v_target.is_active then
        raise exception using errcode = 'HP409', message = 'AGREEMENT_ALREADY_ACTIVE';
      end if;
      if exists (select 1 from partner.agreement_versions version_row
                  where version_row.is_active and version_row.sequence > v_target.sequence) then
        raise exception using errcode = 'HP409', message = 'AGREEMENT_SEQUENCE';
      end if;
      update partner.agreement_versions version_row set is_active = true where version_row.version = $1;
      v_event := partner.record_event('platform', v_admin, null, null, 'team', 'agreement.activated', 'agreement', null,
        jsonb_build_object('version', $1, 'sequence', v_target.sequence));
      perform partner.audit('admin.partner.agreement.activate', 'success', 'partner-agreement', null,
        jsonb_build_object('version', $1));
      perform partner.command_record($2, $3, 'admin.partner.agreement.activate', v_event);
    end if;
    return (select jsonb_build_object('version', version_row.version, 'sequence', version_row.sequence,
                     'isActive', version_row.is_active, 'replayed', v_replayed)
              from partner.agreement_versions version_row where version_row.version = $1);
  end
  $fn$;
  revoke all on function partner.admin_agreement_activate(text, text, text) from public;

  -- 6.4 #61 admin_acceptances_list: filters memberId, version, includeQa, and from and to on the Lagos day accepted.
  create function partner.admin_acceptances_list(requested_filters jsonb, requested_page integer,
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
    v_version text;
    v_from date;
    v_to date;
    v_total bigint;
    v_items jsonb;
  begin
    if jsonb_typeof(v_filters) <> 'object' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "filters"}';
    end if;
    select filter_key into v_field from jsonb_object_keys(v_filters) filter_key
     where filter_key not in ('includeQa', 'memberId', 'version', 'from', 'to') order by filter_key limit 1;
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
    if v_filters ? 'version' then
      if jsonb_typeof(v_filters->'version') <> 'string' or length(v_filters->>'version') > 20 then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "version"}';
      end if;
      v_version := v_filters->>'version';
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
      from partner.agreement_acceptances acceptance_row
      join partner.members member_row on member_row.id = acceptance_row.member_id
     where (v_include_qa or not member_row.is_qa)
       and (v_member is null or acceptance_row.member_id = v_member)
       and (v_version is null or acceptance_row.version = v_version)
       and (v_from is null or partner.lagos_day(acceptance_row.accepted_at) >= v_from)
       and (v_to is null or partner.lagos_day(acceptance_row.accepted_at) <= v_to);
    select coalesce(jsonb_agg(jsonb_build_object('id', page_row.id, 'memberId', page_row.member_id,
             'memberName', page_row.full_name, 'version', page_row.version, 'bodySha256', page_row.body_sha256,
             'acceptedAt', to_char(page_row.accepted_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
             'memberTypeAtAcceptance', page_row.member_type_at_acceptance,
             'reportingMasterMemberId', page_row.reporting_master_member_id)
             order by page_row.accepted_at desc, page_row.id desc), '[]'::jsonb)
      into v_items
      from (select acceptance_row.id, acceptance_row.member_id, member_row.full_name, acceptance_row.version,
                   acceptance_row.body_sha256, acceptance_row.accepted_at, acceptance_row.member_type_at_acceptance,
                   acceptance_row.reporting_master_member_id
              from partner.agreement_acceptances acceptance_row
              join partner.members member_row on member_row.id = acceptance_row.member_id
             where (v_include_qa or not member_row.is_qa)
               and (v_member is null or acceptance_row.member_id = v_member)
               and (v_version is null or acceptance_row.version = v_version)
               and (v_from is null or partner.lagos_day(acceptance_row.accepted_at) >= v_from)
               and (v_to is null or partner.lagos_day(acceptance_row.accepted_at) <= v_to)
             order by acceptance_row.accepted_at desc, acceptance_row.id desc
             limit $3 offset ($2::bigint - 1) * $3) page_row;
    return jsonb_build_object('items', v_items, 'page', $2, 'pageSize', $3, 'total', v_total);
  end
  $fn$;
  revoke all on function partner.admin_acceptances_list(jsonb, integer, integer) from public;

  -- 6.4 #62 admin_settings_get.
  create function partner.admin_settings_get()
  returns jsonb
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.read');
  begin
    return (select jsonb_build_object('organizationName', settings_row.organization_name,
                     'supportEmail', settings_row.support_email, 'currency', settings_row.currency,
                     'agreementRequired', settings_row.agreement_required, 'rowVersion', settings_row.row_version,
                     'updatedAt', to_char(settings_row.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'))
              from partner.settings settings_row);
  end
  $fn$;
  revoke all on function partner.admin_settings_get() from public;

  -- 6.4 #63 admin_settings_put: PUT of all three settings, with If-Match. The command's resource is its event.
  create function partner.admin_settings_put(requested_settings jsonb, requested_row_version bigint,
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
    v_event uuid;
    v_replayed boolean;
    v_field text;
    v_name text;
    v_support text;
    v_version bigint;
  begin
    v_event := partner.command_replay($3, $4, 'admin.partner.settings.update');
    v_replayed := v_event is not null;
    if not v_replayed then
      if v_body is null or jsonb_typeof(v_body) <> 'object' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "settings"}';
      end if;
      select body_key into v_field from jsonb_object_keys(v_body) body_key
       where body_key not in ('organizationName', 'supportEmail', 'agreementRequired') order by body_key limit 1;
      if v_field is not null then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
      if jsonb_typeof(v_body->'organizationName') is distinct from 'string'
         or btrim(v_body->>'organizationName') = '' or length(btrim(v_body->>'organizationName')) > 200 then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "organizationName"}';
      end if;
      v_name := btrim(v_body->>'organizationName');
      if jsonb_typeof(v_body->'supportEmail') is distinct from 'string' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "supportEmail"}';
      end if;
      v_support := partner.normalize_email(v_body->>'supportEmail');
      if v_support <> '' and (length(v_support) not between 3 and 254
                              or v_support !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "supportEmail"}';
      end if;
      if jsonb_typeof(v_body->'agreementRequired') is distinct from 'boolean' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = '{"field": "agreementRequired"}';
      end if;
      select settings_row.row_version into v_version from partner.settings settings_row for update;
      if $2 is null or $2 <> v_version then
        raise exception using errcode = 'HP412', message = 'VERSION_CONFLICT';
      end if;
      update partner.settings settings_row
         set organization_name = v_name, support_email = v_support,
             agreement_required = (v_body->>'agreementRequired')::boolean, updated_by_account_id = v_admin,
             updated_at = clock_timestamp(), row_version = settings_row.row_version + 1
       where settings_row.id;
      v_event := partner.record_event('platform', v_admin, null, null, 'team', 'settings.updated', 'settings', null,
        jsonb_build_object('agreementRequired', (v_body->>'agreementRequired')::boolean));
      perform partner.audit('admin.partner.settings.update', 'success', 'partner-settings', null,
        jsonb_build_object('agreementRequired', (v_body->>'agreementRequired')::boolean));
      perform partner.command_record($3, $4, 'admin.partner.settings.update', v_event);
    end if;
    return (select jsonb_build_object('organizationName', settings_row.organization_name,
                     'supportEmail', settings_row.support_email, 'currency', settings_row.currency,
                     'agreementRequired', settings_row.agreement_required, 'rowVersion', settings_row.row_version,
                     'updatedAt', to_char(settings_row.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
                     'replayed', v_replayed)
              from partner.settings settings_row);
  end
  $fn$;
  revoke all on function partner.admin_settings_put(jsonb, bigint, text, text) from public;

  -- 6.4 #64 admin_events_list: every event, newest first; filters memberId (the scope member), action, from and to on
  -- the Lagos day, and includeQa (an event whose scope or actor member is QA is left out unless it is true).
  create function partner.admin_events_list(requested_filters jsonb, requested_page integer,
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
    v_action text;
    v_from date;
    v_to date;
    v_total bigint;
    v_items jsonb;
  begin
    if jsonb_typeof(v_filters) <> 'object' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "filters"}';
    end if;
    select filter_key into v_field from jsonb_object_keys(v_filters) filter_key
     where filter_key not in ('includeQa', 'memberId', 'action', 'from', 'to') order by filter_key limit 1;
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
    if v_filters ? 'action' then
      if jsonb_typeof(v_filters->'action') <> 'string' or length(v_filters->>'action') > 40 then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "action"}';
      end if;
      v_action := v_filters->>'action';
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
      from partner.events event_row
      left join partner.members scope_row on scope_row.id = event_row.scope_member_id
      left join partner.members actor_row on actor_row.id = event_row.actor_member_id
     where (v_include_qa or (not coalesce(scope_row.is_qa, false) and not coalesce(actor_row.is_qa, false)))
       and (v_member is null or event_row.scope_member_id = v_member)
       and (v_action is null or event_row.action = v_action)
       and (v_from is null or partner.lagos_day(event_row.created_at) >= v_from)
       and (v_to is null or partner.lagos_day(event_row.created_at) <= v_to);
    select coalesce(jsonb_agg(partner.event_json(page_row.event_value, true)
                              order by page_row.created_at desc, page_row.id desc), '[]'::jsonb)
      into v_items
      from (select event_row as event_value, event_row.created_at, event_row.id
              from partner.events event_row
              left join partner.members scope_row on scope_row.id = event_row.scope_member_id
              left join partner.members actor_row on actor_row.id = event_row.actor_member_id
             where (v_include_qa or (not coalesce(scope_row.is_qa, false) and not coalesce(actor_row.is_qa, false)))
               and (v_member is null or event_row.scope_member_id = v_member)
               and (v_action is null or event_row.action = v_action)
               and (v_from is null or partner.lagos_day(event_row.created_at) >= v_from)
               and (v_to is null or partner.lagos_day(event_row.created_at) <= v_to)
             order by event_row.created_at desc, event_row.id desc
             limit $3 offset ($2::bigint - 1) * $3) page_row;
    return jsonb_build_object('items', v_items, 'page', $2, 'pageSize', $3, 'total', v_total);
  end
  $fn$;
  revoke all on function partner.admin_events_list(jsonb, integer, integer) from public;

  -- The seeds, after the guards: the 17 codes of contract 4.3, the settings row with every default, and agreement
  -- v1.0, inactive (the guard admits only an inactive insert).
  seed_day := (clock_timestamp() at time zone 'Africa/Lagos')::date;
  insert into partner.settings default values;
  insert into partner.role_grants (member_type, code)
  select split_part(grant_item.item, ' ', 1), split_part(grant_item.item, ' ', 2)
    from unnest(string_to_array(grant_rows, ',')) grant_item(item);
  insert into partner.agreement_versions (version, sequence, title, effective_on, body_markdown, requires_reacceptance,
    is_active, published_by_account_id)
  values ('1.0', 1, agreement_title, seed_day, agreement_body, true, false, null);

  -- The grants: EXECUTE on the 29 entry points to each of the two runtimes that exists (runtime-grants.sql gives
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
  -- Schema partner holds the nine tables, their indexes and row types (and those types' arrays), and nothing else
  -- but the functions checked below.
  if (select count(*) from pg_class class_row
       where class_row.relnamespace = 'partner'::regnamespace and class_row.relkind = 'r'
         and class_row.oid::regclass::text = any (e2_tables)) <> cardinality(e2_tables)
     or exists (select 1 from pg_class class_row
                 where class_row.relnamespace = 'partner'::regnamespace
                   and not (class_row.relkind = 'r' and class_row.oid::regclass::text = any (e2_tables))
                   and not (class_row.relkind = 'i'
                            and exists (select 1 from pg_index index_row
                                         where index_row.indexrelid = class_row.oid
                                           and index_row.indrelid::regclass::text = any (e2_tables))))
     or exists (select 1 from pg_type type_row
                 where type_row.typnamespace = 'partner'::regnamespace
                   and not (type_row.typrelid <> 0 and type_row.typrelid::regclass::text = any (e2_tables))
                   and not exists (select 1 from pg_type element_row
                                    where element_row.oid = type_row.typelem and element_row.typrelid <> 0
                                      and element_row.typrelid::regclass::text = any (e2_tables))) then
    raise exception using errcode = '55000', message = 'earn1b: post-check failed: schema partner holds other objects';
  end if;
  -- Each table: the applier's, row level security enabled and forced, every ACL entry the owner's, exactly one
  -- policy, partner_owner_rows, permissive, for all, to PUBLIC, USING equal to WITH CHECK, its expression's md5.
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
  if mismatch is not null or (select count(*) from pg_class class_row
                               where class_row.relnamespace = 'partner'::regnamespace
                                 and class_row.relkind = 'r') <> cardinality(e2_tables) then
    raise exception using errcode = '55000',
      message = 'earn1b: post-check failed: row level security, the policy or the privileges of ' || coalesce(mismatch, 'a table');
  end if;
  -- The constraints of the nine tables exactly as made (one md5 of their definitions), each validated; the one
  -- foreign key leaving the schema is members_account_id_fkey to auth.accounts(id), ON DELETE RESTRICT.
  if (select md5(string_agg(constraint_row.conrelid::regclass::text || ' ' || constraint_row.conname || ' '
                            || pg_get_constraintdef(constraint_row.oid), chr(10)
                            order by constraint_row.conrelid::regclass::text collate "C",
                                     constraint_row.conname collate "C"))
        from pg_constraint constraint_row
       where constraint_row.conrelid::regclass::text = any (e2_tables)) is distinct from '9ad201d3a8e21824abc3125848bdae50'
     or exists (select 1 from pg_constraint constraint_row
                 where constraint_row.conrelid::regclass::text = any (e2_tables) and not constraint_row.convalidated)
     or (select string_agg(constraint_row.conname || ' ' || constraint_row.confrelid::regclass::text || ' '
                           || constraint_row.confdeltype::text, ',')
           from pg_constraint constraint_row
          where constraint_row.conrelid::regclass::text = any (e2_tables) and constraint_row.contype = 'f'
            and constraint_row.confrelid::regclass::text <> all (e2_tables))
        is distinct from 'members_account_id_fkey auth.accounts r' then
    raise exception using errcode = '55000', message = 'earn1b: post-check failed: the constraints';
  end if;
  -- The indexes of the nine tables exactly as made (one md5 of their names and definitions), each valid: the unique
  -- ones are the backstops of contract 5.2's uniqueness rules, the partial one on a member's pending invitation
  -- among them.
  if (select md5(string_agg(index_row.indexrelid::regclass::text || ' ' || pg_get_indexdef(index_row.indexrelid),
                            chr(10) order by index_row.indexrelid::regclass::text collate "C"))
        from pg_index index_row
       where index_row.indrelid::regclass::text = any (e2_tables)) is distinct from 'c8d55e4d3348a3e1cd80a30f0d12f75e'
     or exists (select 1 from pg_index index_row
                 where index_row.indrelid::regclass::text = any (e2_tables)
                   and not (index_row.indisvalid and index_row.indisready)) then
    raise exception using errcode = '55000', message = 'earn1b: post-check failed: the indexes';
  end if;
  -- Exactly the 23 triggers (pg_trigger.tgtype: 1 for each row, 2 before, 4 insert, 8 delete, 16 update,
  -- 32 truncate), each with its function, its UPDATE OF columns (members_hierarchy only), no WHEN condition and no
  -- arguments, enabled in origin mode, not internal.
  select string_agg(coalesce(expected.relation || ' ' || expected.name, made.relation || ' ' || made.name), ', ')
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
                      trigger_row.tgtype::integer as trigger_type, trigger_row.tgfoid::regprocedure::text as function_signature,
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
    raise exception using errcode = '55000', message = 'earn1b: post-check failed: the triggers (' || mismatch || ')';
  end if;
  -- The 52 functions: each the applier's, a plain function, SECURITY DEFINER, the fixed search_path, its volatility
  -- and its body (md5 of prosrc) as made above. E3-E5 pin member_totals, validate_rates and admin_member_create at
  -- these md5s before they replace them.
  select string_agg(coalesce(expected.signature, made.signature), ', '
                    order by coalesce(expected.signature, made.signature))
    into mismatch
    from (values
      ('partner.acceptances_guard()', 'v', '5cdce7dab224de510bd6f68c9a393f45'),
      ('partner.account_is_partner(uuid)', 's', '93e315fe0cf219700f57d0316407aa19'),
      ('partner.activity_list(integer,integer)', 's', 'c87632a798863cb5ceebcf725437622f'),
      ('partner.admin_acceptances_list(jsonb,integer,integer)', 's', '7a44adcb2580a48c368f52f3980bf259'),
      ('partner.admin_agreement_activate(text,text,text)', 'v', '8f843c03aa10a8f348a7cab4c81393b2'),
      ('partner.admin_agreement_publish(text,text,date,text,boolean,text,text)', 'v', '244ffe1d56f76191f9308023b795e2b7'),
      ('partner.admin_agreements_list()', 's', '6844a6c358e3f559c8182369d77941a5'),
      ('partner.admin_caller(text)', 's', 'dac4e3e5d8d8b2db69fb367753fbb0fb'),
      ('partner.admin_events_list(jsonb,integer,integer)', 's', '9f04e1a9239e48faeb6fc8bb6621a914'),
      ('partner.admin_invitation_resend(uuid,text,uuid,text,text,text,boolean,text,text)', 'v', 'd6cb2c548d35855fb0ce9dfa101b02df'),
      ('partner.admin_member_create(jsonb,uuid,text,text,text,boolean,text,text)', 'v', '01f33f75ca79b5a088ef6a87bd45ce56'),
      ('partner.admin_member_get(uuid)', 's', 'c01c6c0ea3f5b73fb556df24a1640889'),
      ('partner.admin_member_update(uuid,jsonb,bigint,text,text)', 'v', 'd5f409fd6609017153b0d63cbbf8c88a'),
      ('partner.admin_members_list(jsonb,integer,integer)', 's', 'ee88355ce9c9ae6eab900e8da66b68af'),
      ('partner.admin_settings_get()', 's', 'ed447518c19d87cc31138ec30b005c8a'),
      ('partner.admin_settings_put(jsonb,bigint,text,text)', 'v', '4cdf0a7572a23e209b006d78883c05fb'),
      ('partner.agreement_accept(text,text,text,text)', 'v', 'f749251ead0004126a50e914a0f1c5e0'),
      ('partner.agreement_current()', 's', '23820ff08e105ca1555a0cdb7b61d4aa'),
      ('partner.agreement_versions_guard()', 'v', '19bc4b8aacb5d92a5440739d943b5553'),
      ('partner.audit(text,text,text,uuid,jsonb)', 'v', '35b0d86063ec83427be95fb7598d6e46'),
      ('partner.audit_refusal(text,text,uuid)', 'v', '6ffb7048a95ddd606406f4913798a376'),
      ('partner.body_sha256(text)', 'i', '4b096d5d002ab8eecf1f112f3e2034f4'),
      ('partner.caller(text,boolean)', 's', 'bf32e01680b2491773ff67dd7d419652'),
      ('partner.command_record(text,text,text,uuid)', 'v', '30bcdd4ff9c7b87aed402e682926e01d'),
      ('partner.command_replay(text,text,text)', 'v', 'db1969574d6c05a81347e2cab0fda25a'),
      ('partner.event_json(partner.events,boolean)', 's', '67e136a12fa40c098981d6093a1b5b70'),
      ('partner.finance_member(uuid)', 's', '3b03bdee56718de2159bd9eea43a65f7'),
      ('partner.gate_open(uuid)', 's', 'cf7960bb11d90fdcde6038c3fe7fc723'),
      ('partner.invitation_accept(uuid,uuid,text,boolean)', 'v', 'bb2ae87cd98d9e4a5d8e088d3ea2ee2a'),
      ('partner.invitation_email(uuid)', 's', '6ea8723adc1bb29e45461ddd531b193e'),
      ('partner.invitation_issue(uuid,uuid,uuid,uuid,text,text,text)', 'v', '9a2fd15fb757b172b51934548fe4d594'),
      ('partner.invitation_open(uuid,text,text,text,text,boolean)', 'v', 'd5876bc473926f238ab6a8ea9ce076fd'),
      ('partner.invitation_resend(uuid,text,uuid,text,text,text,text,text)', 'v', '8cb6c9aea5273b667b2f83e1d03f7887'),
      ('partner.invitation_send_result(uuid,boolean)', 'v', '81c61ab76c2edfff1b8484eb5f7991db'),
      ('partner.invitations_guard()', 'v', '6446782c564ad6f75c6a65af7866bf1d'),
      ('partner.lagos_day(timestamp with time zone)', 'i', '3e0bdd4e1e1ff5574f11292f3c79d91b'),
      ('partner.me()', 's', '1f4eea92a9ac6fc141b32cc72d5a9881'),
      ('partner.member_get(uuid)', 's', 'e7d5cb93674f1422b9710079b7139fc4'),
      ('partner.member_invite(jsonb,uuid,text,text,text,text,text)', 'v', 'c2e42096c62fb5b3509e30c5634cd7c5'),
      ('partner.member_json(uuid,boolean)', 's', '43714a648ed4eafa2ca31cee9d732e04'),
      ('partner.member_totals(uuid)', 's', '9693c2a083a9cecc34ff5c2543f2fa18'),
      ('partner.member_update(uuid,jsonb,bigint,text,text)', 'v', '13591e7184ff325ef7b74f15229188b9'),
      ('partner.members_guard()', 'v', 'c5fbe2da2efeaefda3e715dafd7f357c'),
      ('partner.members_hierarchy()', 'v', '1234f8de54acd85f60974ddf13c7f54a'),
      ('partner.members_list(jsonb,integer,integer)', 's', '890f7a791514e48cb879a06031332458'),
      ('partner.normalize_email(text)', 'i', 'c3ccb6e31143fba0db04c695576824b8'),
      ('partner.override_beneficiary(uuid,date)', 's', 'c07231aa86dbfec2b4d84928231a6090'),
      ('partner.record_event(text,uuid,uuid,uuid,text,text,text,uuid,jsonb)', 'v', '9407a03d161fbd30a9fe4a09af65024e'),
      ('partner.session_member(uuid)', 's', '78053a9842337d0b3f541c0fb4355268'),
      ('partner.team_performance()', 's', 'ccde6f7b8dc25ba0ba4c21c209f219fc'),
      ('partner.validate_rates()', 's', 'b100756ba6861f6cccbb57d0b4f3ffa9'),
      ('partner.visible_members(uuid)', 's', '72bd6d9061e0cfa68d6d54205887fff9')
    ) expected(signature, volatility, body_md5)
    full join (select proc.oid::regprocedure::text as signature, proc.provolatile::text as volatility,
                      md5(proc.prosrc) as body_md5, proc.proowner, proc.prosecdef, proc.proconfig, proc.prokind
                 from pg_proc proc where proc.pronamespace = 'partner'::regnamespace) made
      on made.signature = expected.signature
   where made.signature is null or expected.signature is null
      or made.volatility is distinct from expected.volatility
      or made.body_md5 is distinct from expected.body_md5
      or made.proowner <> applier or not made.prosecdef or made.prokind <> 'f'
      or made.proconfig is distinct from array['search_path=pg_catalog, pg_temp'];
  if mismatch is not null or cardinality(e2_functions) <> 52 then
    raise exception using errcode = '55000',
      message = 'earn1b: post-check failed: these functions are not as made: ' || coalesce(mismatch, 'the list');
  end if;
  -- EXECUTE: on each of the 29 entry points exactly the two runtimes that exist, never with grant option; on no
  -- helper anyone; PUBLIC on none.
  if exists (select 1 from pg_proc proc,
                    lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
              where proc.pronamespace = 'partner'::regnamespace and acl.grantee <> proc.proowner
                and (acl.grantee = 0 or acl.is_grantable or acl.privilege_type <> 'EXECUTE'
                     or pg_get_userbyid(acl.grantee) <> all (granted_to)
                     or proc.oid::regprocedure::text <> all (entry_points)))
     or (select count(*) from pg_proc proc, lateral aclexplode(proc.proacl) acl
          where proc.pronamespace = 'partner'::regnamespace and acl.grantee <> proc.proowner
            and acl.privilege_type = 'EXECUTE')
        <> cardinality(entry_points) * cardinality(granted_to) then
    raise exception using errcode = '55000', message = 'earn1b: post-check failed: the functions'' grants';
  end if;
  -- The seeds, and every other table empty.
  if (select string_agg(grant_row.member_type || ' ' || grant_row.code, ','
                        order by grant_row.member_type collate "C", grant_row.code collate "C")
        from partner.role_grants grant_row) is distinct from grant_rows
     or (select count(*) from partner.settings settings_row
          where settings_row.id and settings_row.organization_name = 'Health ID' and settings_row.support_email = ''
            and settings_row.currency = 'NGN' and settings_row.agreement_required and settings_row.row_version = 1
            and settings_row.updated_by_account_id is null) <> 1
     or (select count(*) from partner.settings settings_row) <> 1
     or (select string_agg(version_row.version || ' ' || version_row.sequence || ' ' || version_row.title || ' '
                           || version_row.effective_on || ' ' || version_row.body_sha256 || ' '
                           || version_row.requires_reacceptance || ' ' || version_row.is_active || ' '
                           || coalesce(version_row.published_by_account_id::text, 'nobody'), ',')
           from partner.agreement_versions version_row)
        is distinct from '1.0 1 ' || agreement_title || ' ' || seed_day || ' ' || agreement_sha || ' true false nobody'
     or exists (select 1 from partner.members) or exists (select 1 from partner.member_parent_history)
     or exists (select 1 from partner.invitations) or exists (select 1 from partner.agreement_acceptances)
     or exists (select 1 from partner.events) or exists (select 1 from partner.commands) then
    raise exception using errcode = '55000', message = 'earn1b: post-check failed: the seeds';
  end if;
  -- No audit row, and no row of auth.accounts or identity.sealed_qa_members inserted, updated or deleted.
  if pg_stat_get_xact_tuples_inserted('audit.events'::regclass) <> audit_inserts
     or array[pg_stat_get_xact_tuples_inserted('auth.accounts'::regclass),
              pg_stat_get_xact_tuples_updated('auth.accounts'::regclass),
              pg_stat_get_xact_tuples_deleted('auth.accounts'::regclass)] is distinct from account_writes
     or array[pg_stat_get_xact_tuples_inserted('identity.sealed_qa_members'::regclass),
              pg_stat_get_xact_tuples_updated('identity.sealed_qa_members'::regclass),
              pg_stat_get_xact_tuples_deleted('identity.sealed_qa_members'::regclass)] is distinct from sealed_writes then
    raise exception using errcode = '55000', message = 'earn1b: post-check failed: a shared row was written';
  end if;
  -- Schema partner's owner and ACL as E1 left them.
  if (select namespace.nspowner::text || ' ' || coalesce(namespace.nspacl::text, '')
        from pg_namespace namespace where namespace.nspname = 'partner') is distinct from schema_before then
    raise exception using errcode = '55000', message = 'earn1b: post-check failed: schema partner';
  end if;

  perform set_config('search_path', saved_path, true);
  raise notice 'earn1b: 9 partner tables (row level security forced, one owner policy each), 29 partner functions for '
    '% and 23 helpers; 17 partner codes; agreement 1.0 seeded inactive.',
    coalesce(nullif(array_to_string(granted_to, ' and '), ''), 'no runtime role yet');
end
$earn1b$;
