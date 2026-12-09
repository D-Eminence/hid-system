-- QA item 4 (provisional 0217): six more fictional patient logins in the
-- sealed QA tenant, patient3@ to patient8@healthidentitydirectory.com, each a
-- sealed QA patient with its account, seeded exactly as 0123 seeded
-- patient1@ and patient2@. Written on staging-novu-ci-20261005 at dc90a888
-- (0001-0169); it applies after #397's 0170, release J's 0171-0174 and QA
-- item 1's 0215, none of which changes anything this file reads (measured on
-- a copy at 0215: 0123's install, the five helpers below and the members
-- table are as 0164 leaves them). The number is provisional. This file
-- writes no function body, and the rows it writes (the correlation and the
-- audit details) carry no migration number, so renumbering changes only its
-- messages; they start with the number (the runner's dry run reads a busy
-- refusal by it), as 0174's do. The declaration in
-- config/production-schema-compatibility.json is not part of this file.
--
-- Why: the owner, through the coordinator on 5 December 2026 (hid-system
-- #258, comment 7427961297, item 4; assignment 7427965685 and 7480712086):
-- "make everything work on QAs. accross all apps", with the Demo tenant kept
-- sealed. The only QA patient logins are patient1@ and patient2@: a sign-up in
-- the app always makes a real patient (0123 D9: "app. sign-ups are
-- platform-wide, so they are real"). The class A option is a migration that
-- seeds more QA patient logins, the way 0151 and 0157 added staff logins.
-- This is that migration. A QA sign-up route (class B) is not.
--
-- WHAT IT DOES (nothing else), in 0123's order, as 0123's
-- identity.sealed_qa_install seeds its two patient logins:
-- P1 identity.sealed_qa_members  the six accounts ('account') and the six
--                                patients ('patient'), first, so that every
--                                seal sees them;
-- P2 auth.accounts               six fictional logins, subject
--                                patient:<account id>, pending_reset, no
--                                password (no password or hash is in this
--                                file), the email verified, source_system
--                                hid-sealed-qa, the display name the
--                                patient's full name;
-- P3 identity.patients           one active patient per login, linked to its
--                                account: first name QA, last name Patient
--                                Three to Patient Eight, the Health ID, the
--                                gender and date of birth below; no phone,
--                                email, NIN or address;
-- P4 identity.patient_identifiers  its Health ID (hid_code), verified;
-- P5 identity.patient_assurance_states  CONTACT_VERIFIED, contact verified
--                                now;
-- P6 audit.events                one row per login, as the system actor:
--                                identity.sealed-qa.patient-login-add,
--                                resource patient (its id), the patient id;
--                                no facility, organization, account,
--                                membership, address, name or Health ID;
--                                correlation qa-patient-logins, details the
--                                patient id and the decision.
-- No membership, role, share, consent or emergency contact, as patient2@.
--
--   Login                                 Health ID     Name              Gender  Born
--   patient3@healthidentitydirectory.com  HID-ZQAAAAA4  QA Patient Three  female  1985-01-20
--   patient4@healthidentitydirectory.com  HID-ZQAAAAA5  QA Patient Four   male    1970-06-05
--   patient5@healthidentitydirectory.com  HID-ZQAAAAA6  QA Patient Five   female  2001-11-30
--   patient6@healthidentitydirectory.com  HID-ZQAAAAA7  QA Patient Six    male    1962-03-08
--   patient7@healthidentitydirectory.com  HID-ZQAAAAA8  QA Patient Seven  female  1995-07-19
--   patient8@healthidentitydirectory.com  HID-ZQAAAAA9  QA Patient Eight  male    1958-12-01
--   For login N (3 to 8): account c0a00008-0000-4000-8000-00000000000N,
--   patient c0a00009-0000-4000-8000-00000000000N, identifier
--   c0a0000a-0000-4000-8000-00000000000N (0123's series, after patient1@
--   and patient2@).
-- The Health IDs keep 0123 D7's shape: 8 characters starting ZQA, which
-- Identity's generator never issues. The names, genders and dates of birth
-- are fictional (six adults).
--
-- What each login can do is what patient1@ and patient2@ can: everything a
-- patient does in the app, inside the seal (0123, unchanged). Each is a QA
-- account and a QA patient, so it shares and grants access to QA facilities
-- only, its email paths reach the owner's domain only, it holds no phone and
-- makes no QoreID check; only a QA facility's staff read it through the
-- registration read; the platform overview and 0170's counts leave it out.
--
-- Where: only where 0123 installed the sealed QA tenant, that is where QA
-- Hospital is a QA facility (0123 section 10 seeds it on Amazon RDS only:
-- production and staging), as 0151 and 0157. On every other database (CI,
-- acceptance, the staging upgrade rehearsal, throwaway clusters) nothing is
-- written, not even an audit row, and a NOTICE says so.
--
-- Activation (as patient1@ and patient2@): the owner sets each password
-- through the mailbox, with Forgot password on the app's sign-in page: the
-- address, the code from the reset email that arrives in that mailbox, a new
-- password. The live recovery hold (24 hours before patient approvals, new
-- shares, the PIN or emergency contacts) applies as for any login.
--
-- Refusals (55000, nothing written, the release stops):
--   0217: SEALED_QA_ADDRESS_TAKEN  an address belongs to a live account (not
--     deleted, any case) or a staff record, is the first administrator of an
--     open organization application (pending_verification or
--     ready_for_review) or the invitee of a pending staff invitation not yet
--     expired (0123's rule, word for word);
--   0217: SEALED_QA_ID_TAKEN  a fixed id of this file is held by a row that
--     is not exactly this file's (when every one is exactly this file's,
--     with its six audit rows: "0217: already applied");
--   0217: SEALED_QA_KEY_TAKEN  a Health ID is held by another patient or
--     another Health ID identifier (any case).
-- Before signing, the owner may run, read-only, on production (each count
-- must be 0 for every address, and health_ids 0):
--   with addresses(email) as (values ('patient3@healthidentitydirectory.com'),
--          ('patient4@healthidentitydirectory.com'), ('patient5@healthidentitydirectory.com'),
--          ('patient6@healthidentitydirectory.com'), ('patient7@healthidentitydirectory.com'),
--          ('patient8@healthidentitydirectory.com'))
--   select x.email,
--          (select count(*) from auth.accounts a where lower(a.email) = x.email
--            and a.status <> 'deleted') as accounts,
--          (select count(*) from identity.staff s where lower(s.email) = x.email) as staff,
--          (select count(*) from identity.organization_applications o
--            where lower(o.administrator_email) = x.email
--              and o.status in ('pending_verification', 'ready_for_review')) as open_applications,
--          (select count(*) from identity.staff_invitations i where lower(i.invitee_email) = x.email
--            and i.status = 'pending' and i.expires_at > clock_timestamp()) as pending_invitations,
--          (select count(*) from identity.patients p
--            where upper(p.hid_code) in ('HID-ZQAAAAA4', 'HID-ZQAAAAA5', 'HID-ZQAAAAA6', 'HID-ZQAAAAA7',
--                                        'HID-ZQAAAAA8', 'HID-ZQAAAAA9')) as health_ids
--     from addresses x order by x.email;
--
-- Locks, taken first, NOWAIT, in one attempt made up to 50 times 100 ms apart
-- (about 5 seconds), so the file never waits for one of its locks while
-- holding the others; then 55P03 "0217: ... stayed busy for 5 seconds;
-- nothing applied; run the release again at a quieter time". When this
-- transaction already holds an earlier migration's locks that stop other
-- sessions (the runner's dry run applies every pending file in one
-- transaction), one attempt, no sleep ("... so it does not wait; nothing
-- applied; run the release again at a quieter time"). Both are the busy
-- refusals the runner's dry run retries. Measured with pg_locks before commit
-- (qa-patient-logins-migration.integration.sql compares them):
--   ROW EXCLUSIVE: identity.sealed_qa_members, auth.accounts,
--     identity.patients, identity.patient_identifiers,
--     identity.patient_assurance_states, audit.events (the rows it writes);
--   SHARE: identity.staff, identity.staff_invitations,
--     identity.organization_applications (other writers wait, every reader
--     goes on), so no staff record, invitation or application can name an
--     address between the check and commit (a second account cannot either:
--     the unique index on lower(email) stops it, and those on the Health ID
--     stop a second patient or identifier with one);
--   ACCESS SHARE: identity.facilities (the test for the QA tenant reads QA
--     Hospital) and identity.sealed_demo_members (0123's demo-overlap trigger
--     reads it);
--   and 0123's sealed QA install lock (the transaction advisory lock
--     hid-sealed-qa-install, tried, not waited for).
-- The same locks are taken where the QA tenant is not installed and nothing
-- is written. The new rows' foreign keys name only the new accounts and
-- patients (the audit row names no facility, organization or membership, and
-- a key that is null opens no table), so no other table is locked. Besides
-- tables it locks only indexes and, where it writes, audit.events' identity
-- sequence. Those waits, and a catalog that maintenance holds, are not
-- NOWAIT: the runner's lock_timeout (5 s) ends each (55P03 lock timeout: not
-- a busy refusal; nothing applied).
--
-- No function, policy, grant, role or table changes, so runtime-grants.sql
-- is unchanged. Old services are unaffected: six more QA patients.
--
-- What waits: the owner confirms that patient3@ to patient8@ receive mail
-- (0151 asked the same for frontdesk@ and nurse@); the final number; the
-- declaration.
--
-- Undo (not in the ledger; by hand, only if the owner signs it): set the six
-- accounts' status to disabled, so that none can sign in. Their rows and the
-- seal stay (QA membership is permanent), as every login's do.
--
-- The whole file is one statement (do $qapatients$), so whatever raises in
-- it, however the file is run, applies nothing:
-- 0. The applier is the owner of identity.sealed_qa_members, or inherits from
--    it and may SET ROLE to it (42501); 0123's objects exist (55000); one
--    owner for the members table, the five tables written and 0123's
--    install and helpers (42501; the rows are written as that owner, under
--    `set local role` when the applier only inherits it, so the members
--    table's owner-only policy admits them); then the locks (above).
-- 1. Preconditions (55000; nothing applied):
--    a. every column it writes or reads, by name and type; the Health ID
--       check of identity.patients and the unique indexes on accounts'
--       lower(email), patients' upper(hid_code) and identifiers' public
--       values, as PostgreSQL prints them;
--    b. 0123's install and the helpers it relies on, byte for byte (md5 of
--       pg_proc.prosrc: identity.sealed_qa_install, sealed_qa_facility,
--       sealed_qa_account, sealed_qa_patient, sealed_qa_recipient,
--       sealed_qa_members_not_demo), the demo-overlap trigger present and
--       enabled; the six addresses are of the owner's domain
--       (identity.sealed_qa_recipient);
--    c. identity.sealed_qa_members as 0123 made it (as 0215 reads it): its
--       columns, primary key and kind check, row-level security enabled and
--       not forced, its one policy (the owner only, for every command), its
--       three triggers enabled, no privilege for any role but its owner;
--    d. not applied yet ("0217: already applied" when every fixed id is
--       exactly this file's and its six audit rows exist;
--       SEALED_QA_ID_TAKEN when any is held otherwise).
-- 2. Where the QA tenant is installed: SEALED_QA_ADDRESS_TAKEN,
--    SEALED_QA_KEY_TAKEN, then P1-P6; elsewhere a NOTICE and nothing.
-- 3. Post-checks: where installed, exactly P1-P6 (each login a QA account and
--    a QA patient, pending_reset, no password, its email verified, one
--    patient, one Health ID identifier, one assurance row; no other live
--    account and no staff record holds its address; six audit rows);
--    elsewhere no fixed id, no member and no audit row; the applier's role
--    back.

do $qapatients$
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
  qa_hospital_organization constant uuid := 'c0a00001-0000-4000-8000-000000000001';
  qa_hospital constant uuid := 'c0a00002-0000-4000-8000-000000000001';
  audit_reason constant text := 'QA item 4 (owner through the coordinator, 5 December 2026): a fictional patient '
    || 'login in the sealed QA tenant, sealed QA only';
  decision constant text := 'QA item 4 (5 December 2026)';
  correlation constant text := 'qa-patient-logins';
  logins constant jsonb := '[
    {"account": "c0a00008-0000-4000-8000-000000000003", "patient": "c0a00009-0000-4000-8000-000000000003",
     "identifier": "c0a0000a-0000-4000-8000-000000000003", "subject": "patient:c0a00008-0000-4000-8000-000000000003",
     "email": "patient3@healthidentitydirectory.com", "hid": "HID-ZQAAAAA4", "last": "Patient Three",
     "gender": "female", "dob": "1985-01-20"},
    {"account": "c0a00008-0000-4000-8000-000000000004", "patient": "c0a00009-0000-4000-8000-000000000004",
     "identifier": "c0a0000a-0000-4000-8000-000000000004", "subject": "patient:c0a00008-0000-4000-8000-000000000004",
     "email": "patient4@healthidentitydirectory.com", "hid": "HID-ZQAAAAA5", "last": "Patient Four",
     "gender": "male", "dob": "1970-06-05"},
    {"account": "c0a00008-0000-4000-8000-000000000005", "patient": "c0a00009-0000-4000-8000-000000000005",
     "identifier": "c0a0000a-0000-4000-8000-000000000005", "subject": "patient:c0a00008-0000-4000-8000-000000000005",
     "email": "patient5@healthidentitydirectory.com", "hid": "HID-ZQAAAAA6", "last": "Patient Five",
     "gender": "female", "dob": "2001-11-30"},
    {"account": "c0a00008-0000-4000-8000-000000000006", "patient": "c0a00009-0000-4000-8000-000000000006",
     "identifier": "c0a0000a-0000-4000-8000-000000000006", "subject": "patient:c0a00008-0000-4000-8000-000000000006",
     "email": "patient6@healthidentitydirectory.com", "hid": "HID-ZQAAAAA7", "last": "Patient Six",
     "gender": "male", "dob": "1962-03-08"},
    {"account": "c0a00008-0000-4000-8000-000000000007", "patient": "c0a00009-0000-4000-8000-000000000007",
     "identifier": "c0a0000a-0000-4000-8000-000000000007", "subject": "patient:c0a00008-0000-4000-8000-000000000007",
     "email": "patient7@healthidentitydirectory.com", "hid": "HID-ZQAAAAA8", "last": "Patient Seven",
     "gender": "female", "dob": "1995-07-19"},
    {"account": "c0a00008-0000-4000-8000-000000000008", "patient": "c0a00009-0000-4000-8000-000000000008",
     "identifier": "c0a0000a-0000-4000-8000-000000000008", "subject": "patient:c0a00008-0000-4000-8000-000000000008",
     "email": "patient8@healthidentitydirectory.com", "hid": "HID-ZQAAAAA9", "last": "Patient Eight",
     "gender": "male", "dob": "1958-12-01"}]';
  -- 0123's install and the helpers this file relies on: md5 of pg_proc.prosrc.
  helpers constant text[][] := array[
    ['identity.sealed_qa_install()', 'd449f784707328d9faa3608f3642a0c8'],
    ['identity.sealed_qa_facility(uuid)', 'fe9846d94cd744bf37c3f72053d9931f'],
    ['identity.sealed_qa_account(uuid)', '2c19c76bff02b394097724f99e09fc9d'],
    ['identity.sealed_qa_patient(uuid)', '1728c2ed495d2255accfba6260571a97'],
    ['identity.sealed_qa_recipient(text)', '7bb9434e607271d72c1e02f0961bce13'],
    ['identity.sealed_qa_members_not_demo()', 'b306df4f70f9d207467cedbf75a5c7aa']];
  members_now text;
  found_absent boolean;
  missing text;
  applier oid := (select role_row.oid from pg_roles role_row where role_row.rolname = current_user);
  owner_oid oid;
  saved_role text;
  installed boolean;
  exact integer;
  held integer;
  step bigint;
  written integer := 0;
begin
  -- 0. The applier: the owner of identity.sealed_qa_members (read from the catalogs by name, so an applier without
  -- access to these tables is refused in these words), or a role that inherits from it and may SET ROLE to it. Then
  -- 0123's objects, one owner, and the locks.
  owner_oid := (select relation.relowner from pg_class relation
                  join pg_namespace namespace on namespace.oid = relation.relnamespace
                 where namespace.nspname = 'identity' and relation.relname = 'sealed_qa_members'
                   and relation.relkind in ('r', 'p'));
  if owner_oid is null or to_regprocedure('identity.sealed_qa_install()') is null then
    raise exception using errcode = '55000', message = '0217: 0123 (the sealed QA tenant) must be applied first';
  end if;
  if not (applier = owner_oid
          or (pg_has_role(applier, owner_oid, 'USAGE') and pg_has_role(applier, owner_oid, 'SET'))) then
    raise exception using errcode = '42501',
      message = format('0217: %s must own, or inherit from and be able to SET ROLE to, %s, the owner of '
        || 'identity.sealed_qa_members and 0123''s sealed QA install', current_user, pg_get_userbyid(owner_oid));
  end if;
  with foreign_owned as (
         select expected.n, expected.table_name as what
           from (values (1, 'auth.accounts'), (2, 'identity.patients'), (3, 'identity.patient_identifiers'),
                        (4, 'identity.patient_assurance_states'), (5, 'audit.events')) expected(n, table_name)
          where exists (select 1 from pg_class relation
                         where relation.oid = to_regclass(expected.table_name) and relation.relowner <> owner_oid)
         union all
         select 5 + n, helpers[n][1]
           from generate_series(1, array_length(helpers, 1)) n
          where exists (select 1 from pg_proc proc
                         where proc.oid = to_regprocedure(helpers[n][1]) and proc.proowner <> owner_oid))
  select exists (select 1 from foreign_owned),
         (select string_agg(foreign_owned.what, ', ' order by foreign_owned.n) from foreign_owned)
    into found_absent, missing;
  if found_absent then
    raise exception using errcode = '42501',
      message = format('0217: these are not owned by %s, the owner of identity.sealed_qa_members: %s',
        pg_get_userbyid(owner_oid), missing);
  end if;

  loop
  attempt := attempt + 1;
  begin
  -- The locks, NOWAIT. (The attempt's block is not indented, so it reads as its own step.)
  lock table identity.sealed_qa_members, auth.accounts, identity.patients, identity.patient_identifiers,
             identity.patient_assurance_states, audit.events
    in row exclusive mode nowait;
  lock table identity.staff, identity.staff_invitations, identity.organization_applications
    in share mode nowait;
  lock table identity.facilities, identity.sealed_demo_members
    in access share mode nowait;
  if not pg_try_advisory_xact_lock(hashtextextended('hid-sealed-qa-install', 0)) then
    raise exception using errcode = '55P03', message = '0217: the sealed QA install lock is held';
  end if;
  exit;

  exception when lock_not_available then
    -- Only these NOWAIT locks are in the attempt, so only they are retried.
    if holding then
      raise exception using errcode = '55P03',
        message = '0217: a table 0217 writes or checks (the sealed QA members, accounts, patients, their '
          || 'identifiers and assurance states, audit events, staff records, staff invitations, organization '
          || 'applications, facilities and the sealed demo members) or the sealed QA install lock is busy, and this '
          || 'transaction already holds an earlier migration''s locks, so it does not wait; nothing applied; run the '
          || 'release again at a quieter time';
    end if;
    if attempt >= 50 then
      raise exception using errcode = '55P03',
        message = '0217: a table 0217 writes or checks (the sealed QA members, accounts, patients, their '
          || 'identifiers and assurance states, audit events, staff records, staff invitations, organization '
          || 'applications, facilities and the sealed demo members) or the sealed QA install lock stayed busy for 5 '
          || 'seconds; nothing applied; run the release again at a quieter time';
    end if;
    perform pg_sleep(0.1);
  end;
  end loop;

  -- 1. Preconditions.
  -- a. Every column it writes or reads, by name and type; the Health ID check and the three unique indexes.
  with expected(schema_name, relation_name, column_names) as (values
         ('auth', 'accounts', array['id uuid', 'subject text', 'email text', 'display_name text', 'status text',
           'email_verified_at timestamp with time zone', 'source_system text', 'password_hash text',
           'password_algorithm text']),
         ('identity', 'patients', array['id uuid', 'account_id uuid', 'hid_code text', 'first_name text',
           'last_name text', 'full_name text', 'gender text', 'dob date', 'status text', 'source_system text']),
         ('identity', 'patient_identifiers', array['id uuid', 'patient_id uuid', 'identifier_type text',
           'public_value text', 'verified boolean', 'source_system text']),
         ('identity', 'patient_assurance_states', array['patient_id uuid', 'account_id uuid', 'state text',
           'source_system text', 'contact_verified_at timestamp with time zone']),
         ('identity', 'staff', array['id uuid', 'email text']),
         ('identity', 'organization_applications', array['administrator_email text', 'status text']),
         ('identity', 'staff_invitations', array['invitee_email text', 'status text',
           'expires_at timestamp with time zone']),
         ('identity', 'facilities', array['id uuid', 'organization_id uuid']),
         ('audit', 'events', array['correlation_id text', 'actor_type text', 'actor_subject text',
           'actor_account_id uuid', 'actor_membership_id uuid', 'organization_id uuid', 'facility_id uuid',
           'patient_id uuid', 'action text', 'outcome text', 'resource_type text', 'resource_id text',
           'purpose_of_use text', 'reason text', 'provenance text', 'source_system text', 'details jsonb'])),
       absent as (
         select expected.schema_name, expected.relation_name, wanted.column_name
           from expected cross join unnest(expected.column_names) wanted(column_name)
          where not exists (
            select 1 from pg_attribute attribute_row
              join pg_class relation on relation.oid = attribute_row.attrelid
              join pg_namespace namespace on namespace.oid = relation.relnamespace
             where namespace.nspname = expected.schema_name and relation.relname = expected.relation_name
               and relation.relkind in ('r', 'p') and attribute_row.attnum > 0 and not attribute_row.attisdropped
               and attribute_row.attname || ' ' || format_type(attribute_row.atttypid, attribute_row.atttypmod)
                   = wanted.column_name))
  select exists (select 1 from absent),
         (select string_agg(format('%s.%s.%s', absent.schema_name, absent.relation_name, absent.column_name), '; ')
            from absent)
    into found_absent, missing;
  if found_absent then
    raise exception using errcode = '55000',
      message = format('0217: a column this migration relies on is missing or of another type: %s', missing);
  end if;
  select string_agg(expected.what, ', ' order by expected.what) into missing
    from (values
           ('identity.patients patients_hid_code_check',
            (select pg_get_constraintdef(constraint_row.oid) from pg_constraint constraint_row
              where constraint_row.conrelid = 'identity.patients'::regclass
                and constraint_row.conname = 'patients_hid_code_check' and constraint_row.convalidated),
            'CHECK ((hid_code ~ ''^HID-[A-HJ-NP-Z2-9]{6,32}$''::text))'),
           ('auth.accounts_email_ci_uq',
            (select pg_get_indexdef(index_row.indexrelid) from pg_index index_row
              where index_row.indexrelid = to_regclass('auth.accounts_email_ci_uq') and index_row.indisvalid),
            'CREATE UNIQUE INDEX accounts_email_ci_uq ON auth.accounts USING btree (lower(email)) WHERE ((email IS '
              || 'NOT NULL) AND (status <> ''deleted''::text))'),
           ('identity.patients_hid_code_ci_uq',
            (select pg_get_indexdef(index_row.indexrelid) from pg_index index_row
              where index_row.indexrelid = to_regclass('identity.patients_hid_code_ci_uq') and index_row.indisvalid),
            'CREATE UNIQUE INDEX patients_hid_code_ci_uq ON identity.patients USING btree (upper(hid_code))'),
           ('identity.patient_identifiers_public_uq',
            (select pg_get_indexdef(index_row.indexrelid) from pg_index index_row
              where index_row.indexrelid = to_regclass('identity.patient_identifiers_public_uq')
                and index_row.indisvalid),
            'CREATE UNIQUE INDEX patient_identifiers_public_uq ON identity.patient_identifiers USING btree '
              || '(identifier_type, upper(public_value)) WHERE (public_value IS NOT NULL)'))
           expected(what, printed, wanted)
   where expected.printed is distinct from expected.wanted;
  if missing is not null then
    raise exception using errcode = '55000',
      message = '0217: the Health ID check or a unique index this migration relies on differs: ' || missing
        || '; nothing applied';
  end if;

  -- b. 0123's install and the helpers, byte for byte; the demo-overlap trigger; the addresses.
  select string_agg(helpers[n][1], ', ' order by n) into missing
    from generate_series(1, array_length(helpers, 1)) n
   where not exists (select 1 from pg_proc proc
                      where proc.oid = to_regprocedure(helpers[n][1]) and md5(proc.prosrc) = helpers[n][2]);
  if missing is not null then
    raise exception using errcode = '55000',
      message = '0217: these functions differ from 0123''s or are missing: ' || missing || '; nothing applied';
  end if;
  if not exists (select 1 from pg_trigger trigger_row
                  where trigger_row.tgrelid = 'identity.sealed_qa_members'::regclass
                    and trigger_row.tgname = 'sealed_qa_members_not_demo' and not trigger_row.tgisinternal
                    and trigger_row.tgenabled = 'O'
                    and trigger_row.tgfoid = 'identity.sealed_qa_members_not_demo()'::regprocedure) then
    raise exception using errcode = '55000',
      message = '0217: the seal trigger sealed_qa_members_not_demo is missing, disabled or calls another function';
  end if;
  if exists (select 1 from jsonb_to_recordset(logins) login(email text)
              where not identity.sealed_qa_recipient(login.email)) then
    raise exception using errcode = '55000', message = '0217: an address is not of the owner''s domain';
  end if;

  -- c. identity.sealed_qa_members as 0123 made it.
  select concat_ws(' | ',
           (select string_agg(attribute.attname || ' ' || format_type(attribute.atttypid, attribute.atttypmod)
                              || case when attribute.attnotnull then ' not null' else '' end
                              || coalesce(' default ' || pg_get_expr(column_default.adbin, column_default.adrelid), '')
                              || coalesce(' acl ' || attribute.attacl::text, ''), ', ' order by attribute.attnum)
              from pg_attribute attribute
              left join pg_attrdef column_default on column_default.adrelid = attribute.attrelid
                                                 and column_default.adnum = attribute.attnum
             where attribute.attrelid = relation.oid and attribute.attnum > 0 and not attribute.attisdropped),
           (select string_agg(constraint_row.conname || ' ' || pg_get_constraintdef(constraint_row.oid), ', '
                              order by constraint_row.conname)
              from pg_constraint constraint_row where constraint_row.conrelid = relation.oid),
           'rls ' || relation.relrowsecurity::text || ', forced ' || relation.relforcerowsecurity::text,
           (select string_agg(policy.polname || ' ' || policy.polcmd::text || ' ' || policy.polpermissive::text || ' '
                              || policy.polroles::text || ' ' || coalesce(pg_get_expr(policy.polqual, policy.polrelid), '-')
                              || ' ' || coalesce(pg_get_expr(policy.polwithcheck, policy.polrelid), '-'), ', '
                              order by policy.polname)
              from pg_policy policy where policy.polrelid = relation.oid),
           (select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), ', '
                              order by trigger_row.tgname)
              from pg_trigger trigger_row where trigger_row.tgrelid = relation.oid and not trigger_row.tgisinternal),
           (select string_agg(case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end || ':'
                              || acl.privilege_type, ',' order by acl.grantee, acl.privilege_type)
              from aclexplode(coalesce(relation.relacl, acldefault('r', relation.relowner))) acl
             where acl.grantee <> relation.relowner))
    into members_now
    from pg_class relation where relation.oid = 'identity.sealed_qa_members'::regclass;
  if members_now is distinct from concat_ws(' | ',
       'member_kind text not null, member_id uuid not null, recorded_at timestamp with time zone not null default '
         || 'clock_timestamp()',
       'sealed_qa_members_member_kind_check CHECK ((member_kind = ANY (ARRAY[''organization''::text, '
         || '''facility''::text, ''account''::text, ''patient''::text]))), sealed_qa_members_pkey PRIMARY KEY '
         || '(member_kind, member_id)',
       'rls true, forced false',
       format('sealed_qa_members_owner * true {0} (CURRENT_USER = %1$L::name) (CURRENT_USER = %1$L::name)',
         pg_get_userbyid(owner_oid)),
       'O CREATE TRIGGER sealed_qa_members_immutable BEFORE DELETE OR UPDATE ON identity.sealed_qa_members FOR EACH '
         || 'ROW EXECUTE FUNCTION platform.reject_mutation(), O CREATE TRIGGER sealed_qa_members_no_truncate BEFORE '
         || 'TRUNCATE ON identity.sealed_qa_members FOR EACH STATEMENT EXECUTE FUNCTION platform.reject_mutation(), '
         || 'O CREATE TRIGGER sealed_qa_members_not_demo BEFORE INSERT ON identity.sealed_qa_members FOR EACH ROW '
         || 'EXECUTE FUNCTION identity.sealed_qa_members_not_demo()',
       null) then
    raise exception using errcode = '55000',
      message = '0217: identity.sealed_qa_members is not as 0123 made it (its columns, keys, row-level security, '
        || 'owner-only policy, triggers or privileges); nothing applied';
  end if;

  -- d. Not applied yet: no fixed id of this file is held. All of them exactly this file's, with its audit rows:
  -- already applied. Any other holder: refused.
  select count(*) into held
    from jsonb_to_recordset(logins) login(account uuid, patient uuid, identifier uuid)
   where exists (select 1 from auth.accounts account where account.id = login.account)
      or identity.sealed_qa_account(login.account)
      or exists (select 1 from identity.patients patient where patient.id = login.patient
                                                         or patient.account_id = login.account)
      or identity.sealed_qa_patient(login.patient)
      or exists (select 1 from identity.patient_identifiers identifier where identifier.id = login.identifier)
      or exists (select 1 from identity.patient_assurance_states assurance
                  where assurance.patient_id = login.patient or assurance.account_id = login.account);
  select count(*) into exact
    from jsonb_to_recordset(logins) login(account uuid, patient uuid, identifier uuid, subject text, email text,
           hid text)
    join auth.accounts account on account.id = login.account and account.subject = login.subject
     and lower(account.email) = login.email and account.status <> 'deleted'
    join identity.patients patient on patient.id = login.patient and patient.account_id = login.account
     and upper(patient.hid_code) = login.hid
    join identity.patient_identifiers identifier on identifier.id = login.identifier
     and identifier.patient_id = login.patient and identifier.identifier_type = 'hid_code'
     and upper(identifier.public_value) = login.hid
    join identity.patient_assurance_states assurance on assurance.patient_id = login.patient
     and assurance.account_id = login.account
   where identity.sealed_qa_account(login.account) and identity.sealed_qa_patient(login.patient);
  if held > 0 then
    if exact = 6 and (select count(*) from audit.events event_row where event_row.correlation_id = correlation) = 6 then
      raise exception using errcode = '55000', message = '0217: already applied';
    end if;
    raise exception using errcode = '55000', message = '0217: SEALED_QA_ID_TAKEN';
  end if;

  installed := exists (select 1 from identity.facilities facility
                        where facility.id = qa_hospital and facility.organization_id = qa_hospital_organization)
               and identity.sealed_qa_facility(qa_hospital);

  -- 2. The logins, where the QA tenant is installed.
  if not installed then
    raise notice '0217: the sealed QA tenant is not installed here (QA Hospital is not a QA facility): nothing written';
  else
    -- An address held elsewhere (0123's rule).
    if exists (select 1 from auth.accounts account
                 join jsonb_to_recordset(logins) login(account uuid, email text) on lower(account.email) = login.email
                where account.status <> 'deleted' and account.id <> login.account)
       or exists (select 1 from identity.staff staff_row
                    join jsonb_to_recordset(logins) login(email text) on lower(staff_row.email) = login.email)
       or exists (select 1 from identity.organization_applications application
                    join jsonb_to_recordset(logins) login(email text)
                      on lower(application.administrator_email) = login.email
                   where application.status in ('pending_verification', 'ready_for_review'))
       or exists (select 1 from identity.staff_invitations invitation
                    join jsonb_to_recordset(logins) login(email text) on lower(invitation.invitee_email) = login.email
                   where invitation.status = 'pending' and invitation.expires_at > clock_timestamp()) then
      raise exception using errcode = '55000', message = '0217: SEALED_QA_ADDRESS_TAKEN';
    end if;
    -- A Health ID held by another patient or identifier (0123's rule).
    if exists (select 1 from identity.patients patient
                 join jsonb_to_recordset(logins) login(patient uuid, hid text)
                   on upper(patient.hid_code) = login.hid and patient.id <> login.patient)
       or exists (select 1 from identity.patient_identifiers identifier
                    join jsonb_to_recordset(logins) login(identifier uuid, hid text)
                      on identifier.identifier_type = 'hid_code' and upper(identifier.public_value) = login.hid
                     and identifier.id <> login.identifier) then
      raise exception using errcode = '55000', message = '0217: SEALED_QA_KEY_TAKEN';
    end if;

    -- As the owner of identity.sealed_qa_members (its policy admits only its owner); the applier's role is set back
    -- below.
    saved_role := current_setting('role');
    if applier <> owner_oid then
      execute format('set local role %I', pg_get_userbyid(owner_oid));
    end if;

    -- Members first, so that every seal sees them; then the rows (0123's order).
    insert into identity.sealed_qa_members (member_kind, member_id)
    select 'account', login.account from jsonb_to_recordset(logins) login(account uuid)
    union all
    select 'patient', login.patient from jsonb_to_recordset(logins) login(patient uuid);
    get diagnostics step = row_count; written := written + step;

    insert into auth.accounts (id, subject, email, display_name, status, email_verified_at, source_system)
    select login.account, login.subject, login.email, 'QA ' || login.last, 'pending_reset', clock_timestamp(),
           'hid-sealed-qa'
      from jsonb_to_recordset(logins) login(account uuid, subject text, email text, last text);
    get diagnostics step = row_count; written := written + step;

    insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, gender, dob, status,
      source_system)
    select login.patient, login.account, login.hid, 'QA', login.last, 'QA ' || login.last, login.gender, login.dob,
           'active', 'hid-sealed-qa'
      from jsonb_to_recordset(logins) login(account uuid, patient uuid, hid text, last text, gender text, dob date);
    get diagnostics step = row_count; written := written + step;

    insert into identity.patient_identifiers (id, patient_id, identifier_type, public_value, verified, source_system)
    select login.identifier, login.patient, 'hid_code', login.hid, true, 'hid-sealed-qa'
      from jsonb_to_recordset(logins) login(patient uuid, identifier uuid, hid text);
    get diagnostics step = row_count; written := written + step;

    insert into identity.patient_assurance_states (patient_id, account_id, state, source_system, contact_verified_at)
    select login.patient, login.account, 'CONTACT_VERIFIED', 'hid-sealed-qa', clock_timestamp()
      from jsonb_to_recordset(logins) login(account uuid, patient uuid);
    get diagnostics step = row_count; written := written + step;

    -- One audit row per login: the patient only.
    insert into audit.events (correlation_id, actor_type, patient_id, action, outcome, resource_type, resource_id,
      purpose_of_use, reason, provenance, source_system, details)
    select correlation, 'system', login.patient, 'identity.sealed-qa.patient-login-add', 'success', 'patient',
           login.patient::text, 'healthcare-operations', audit_reason, 'migration', 'hid-sealed-qa',
           jsonb_build_object('patientId', login.patient, 'decision', decision)
      from jsonb_to_recordset(logins) login(patient uuid);
    get diagnostics step = row_count; written := written + step;

    perform set_config('role', saved_role, true);
  end if;

  -- 3. Post-checks.
  if installed then
    if written <> 42
       or (select count(*)
             from jsonb_to_recordset(logins) login(account uuid, patient uuid, identifier uuid, subject text,
                    email text, hid text, last text, gender text, dob date)
             join auth.accounts account on account.id = login.account and account.subject = login.subject
              and account.email = login.email and account.display_name = 'QA ' || login.last
              and account.status = 'pending_reset' and account.password_hash is null
              and account.password_algorithm is null and account.email_verified_at is not null
              and account.source_system = 'hid-sealed-qa'
             join identity.patients patient on patient.id = login.patient and patient.account_id = login.account
              and patient.hid_code = login.hid and patient.first_name = 'QA' and patient.last_name = login.last
              and patient.full_name = 'QA ' || login.last and patient.gender = login.gender
              and patient.dob = login.dob and patient.status = 'active' and patient.source_system = 'hid-sealed-qa'
             join identity.patient_identifiers identifier on identifier.id = login.identifier
              and identifier.patient_id = login.patient and identifier.identifier_type = 'hid_code'
              and identifier.public_value = login.hid and identifier.verified
              and identifier.source_system = 'hid-sealed-qa'
             join identity.patient_assurance_states assurance on assurance.patient_id = login.patient
              and assurance.account_id = login.account and assurance.state = 'CONTACT_VERIFIED'
              and assurance.contact_verified_at is not null and assurance.source_system = 'hid-sealed-qa'
            where identity.sealed_qa_account(login.account) and identity.sealed_qa_patient(login.patient)
              -- One patient for the account, one identifier for the patient.
              and (select count(*) from identity.patients other where other.account_id = login.account) = 1
              and (select count(*) from identity.patient_identifiers other where other.patient_id = login.patient) = 1
              -- No other live account and no staff record holds the address.
              and (select count(*) from auth.accounts other
                    where lower(other.email) = login.email and other.status <> 'deleted') = 1
              and not exists (select 1 from identity.staff other where lower(other.email) = login.email)) <> 6
       or (select count(*)
             from audit.events event_row
             join jsonb_to_recordset(logins) login(patient uuid) on event_row.patient_id = login.patient
              and event_row.resource_id = login.patient::text
            where event_row.correlation_id = correlation and event_row.actor_type = 'system'
              and event_row.action = 'identity.sealed-qa.patient-login-add' and event_row.outcome = 'success'
              and event_row.resource_type = 'patient' and event_row.facility_id is null
              and event_row.organization_id is null and event_row.actor_account_id is null
              and event_row.actor_membership_id is null and event_row.actor_subject is null
              and event_row.provenance = 'migration'
              and event_row.details = jsonb_build_object('patientId', login.patient, 'decision', decision)) <> 6
       or (select count(*) from audit.events event_row where event_row.correlation_id = correlation) <> 6 then
      raise exception using errcode = '55000', message = '0217: post-check failed: the six logins are not as written';
    end if;
  elsif exists (select 1 from jsonb_to_recordset(logins) login(account uuid, patient uuid, identifier uuid)
                 where exists (select 1 from auth.accounts account where account.id = login.account)
                    or identity.sealed_qa_account(login.account)
                    or exists (select 1 from identity.patients patient where patient.id = login.patient)
                    or identity.sealed_qa_patient(login.patient)
                    or exists (select 1 from identity.patient_identifiers identifier
                                where identifier.id = login.identifier)
                    or exists (select 1 from identity.patient_assurance_states assurance
                                where assurance.patient_id = login.patient))
        or exists (select 1 from audit.events event_row where event_row.correlation_id = correlation) then
    raise exception using errcode = '55000', message = '0217: post-check failed: rows written without the QA tenant';
  end if;
  if current_user <> (select role_row.rolname from pg_roles role_row where role_row.oid = applier) then
    raise exception using errcode = '55000', message = '0217: post-check failed: the applier''s role is not set back';
  end if;

  if installed then
    raise notice '0217: six QA patient logins (patient3@ to patient8@, QA Patient Three to Eight), sealed QA, pending_reset (the owner sets each password with Forgot password); six audit rows.';
  end if;
end
$qapatients$;
