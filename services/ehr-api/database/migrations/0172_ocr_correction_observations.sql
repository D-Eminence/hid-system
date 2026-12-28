-- 0172 OCR correction observations (learning phase 2, part 1 of 2; Session B).
-- Owner decision Q43 of 2026-11-11, relayed by the coordinator: the reading
-- learns from the corrections staff already make, with no extra work for
-- them; a correction rule switches on by itself only after at least 5
-- identical corrections from at least 3 different staff with no conflicting
-- correction; suggestions only; sensitive classes are never covered;
-- retention and "no AI training" unchanged. Coordinator answers of the same
-- day: an item saved unchanged is neither support nor conflict; 180 days for
-- both the evidence window and the purge; the staff key is an HMAC made with a
-- key the migration creates inside the database (no new deployment secret).
-- 0173 adds the rules, their showings, the kill switches and the
-- platform-wide quality summary. The declaration is signed separately
-- (reviewed_by is empty until the owner signs). Provisional number: it gets
-- the next free number at merge.
--
-- What it adds. One row per corrected field of a linked reading item, written
-- by ocr-api after the validation committed, in its own transaction. Nothing read from the paper
-- is stored:
--   - the rule key is (field_class, read_digest): ocr-api computes the
--     SHA-256 of 'hid.ocr.learning/v1|' || field || '|' || the normalised
--     value the reading gave (the text itself never reaches the database),
--     and the database stores HMAC-SHA-256 of that digest under the key below,
--     so a stored digest cannot be checked against guessed text without the
--     key;
--   - a strength, a frequency or a lab unit means nothing apart from the
--     medicine or the test it was written for ("50mg" is right for one
--     medicine and a misreading for another), so for those three fields the
--     HMAC is of two digests: the value's and, after it, the context digest,
--     which is the same SHA-256 of the item's own medicine name (field name)
--     with the dosage form and the route it was read with, or of its test
--     (field test), as read. A correction of one medicine's strength
--     is therefore never evidence, a conflict or a suggestion for another's
--     (review of 2026-12-27). An item whose name or test was not read sends
--     nothing for these fields, and a value the reader marked as unread
--     ("[dose?]", "[unreadable]") is no value: it is never a key;
--   - suggest_value is the value the reviewer saved, and only when it is a
--     value of a closed list (the drug list's generic or brand spelling, a
--     strength in number-and-unit form, a frequency code, a lab test name or
--     unit of the lab list); otherwise the row is a conflict (suggest_value
--     NULL: the reviewer saved something else);
--   - staff_key is HMAC-SHA-256(account id, a 32-byte key made here with
--     gen_random_bytes and readable only by the OCR functions' owner): enough
--     to count distinct staff, never who; validation_key is the HMAC of the
--     validation id;
--   - observed_on is the day (UTC) only, and id is random: neither says when
--     in the day, nor in which order, a row was written.
-- What that protects. No runtime role can read a row, and a row names no
-- person, validation or patient. It is pseudonymous, not anonymous: whoever
-- can read these tables as their owner, or holds a dump, has the key too and
-- can recompute which account and which validation a row belongs to. Nor does
-- the owner need the key: one review's rows here, its mark in
-- ocr.learning_checked_reviews and 0174's corrections, which name the
-- validation, are written in one transaction, and PostgreSQL keeps that
-- transaction's number (xmin) on each. The keyed digests are against a
-- reader of these columns, not against the owner. And at a facility with few
-- reviews on a day, the facility and the day alone narrow it down.
--
-- What may teach (reviews of 2026-12-28). A changed value is evidence of a
-- misreading only where the reviewer said the reading was wrong: an item
-- teaches only when a correction of it says changeReason misread and none
-- gives another reason, and only the fields its corrections name: a strength
-- that differs from the reading, but that nobody said was misread, teaches
-- nothing. Nor does a strength saved beside a dose: the reader has one amount
-- for the two, and nobody can say which it read. A value changed because the paper is out of date
-- (clinical_update), or for a reason nobody gave, teaches nothing. And a
-- strength, frequency or unit of an item whose medicine or test name was
-- itself corrected teaches nothing: it was read beside a name that is not on
-- the paper, so a rule from it would show on the wrong medicine. ocr-api
-- sends no such observation; ocr.learning_item_teaches is the database's own
-- check, against the stored review and its reading.
--
-- Checked reviews. Nothing of a review is recorded unless its document was
-- found free of the sensitive classes first (0174's
-- ocr.learning_review_check, which writes the mark in
-- ocr.learning_checked_reviews). A mark says only that somebody looked, never
-- what was found. So a document that has a mark and a review without one was
-- not looked at in full (ocr-api stopped, the database was busy, the switch
-- was turned off), and 0174's sweep deletes what it has: a deletion that
-- could not be made is never forgotten. Until 0174 is applied nothing marks a
-- review, so nothing is recorded.
-- ocr-api writes nothing for an item saved unchanged, an unlinked item, an
-- EHR note, or any document whose reading holds a sensitive item (ARVs and
-- HIV, TB, psychiatric, sickle cell, and the six classes added in v4 of
-- ocr-api's versioned list: section 2).
--
-- 1. Tables (no runtime role has any privilege on them; row-level security is
--    on and forced with one policy for the OCR functions' owner, as 0107):
--    - ocr.learning_key (one row: id 1, key bytea of 32 bytes, created_at);
--    - ocr.correction_observations (id, facility_id -> identity.facilities,
--      field_class name | strength | frequency | test | unit | diagnosis,
--      read_digest bytea of 32 bytes (the HMAC above, with the context for
--      strength, frequency and unit), suggest_value NULL or 1-120 characters
--      of ^[A-Za-z0-9][A-Za-z0-9 .,+/%()'-]*$, staff_key bytea of 32 bytes,
--      validation_key bytea of 32 bytes (the validation id's HMAC; no
--      foreign key: the purge of 0112 and this one stay independent),
--      observed_on date); unique (validation_key, field_class, read_digest),
--      so a replay adds nothing; indexed by (field_class, read_digest,
--      observed_on) for 0173's evaluation and by observed_on for the purge;
--    - ocr.learning_checked_reviews (validation_id, facility_id ->
--      identity.facilities, document_id, checked_at, reading_unchecked; ids,
--      a time and a flag only, no foreign key to the review or its document,
--      as 0174's rows): the reviews whose document was found free of the
--      sensitive classes. reading_unchecked says that the document had a
--      reading nobody looked at when its content was deleted, so 0174's sweep
--      still deletes what it has. Indexed by document_id. A document's marks
--      go when its content is deleted after 7 days, or when it is found
--      sensitive or not looked at in full.
-- 2. Functions (SECURITY DEFINER, search_path pinned, owned by the OCR
--    functions' owner, EXECUTE revoked from PUBLIC):
--    - ocr.record_correction_observations(validation, observations jsonb)
--      -> integer (rows added), for ocr-api (hid_ocr_runtime): a session
--      naming a facility and an active membership there holding
--      ocr.validation.write; the validation is an accepted one (disposition
--      validated) of that facility, made by that membership and account in
--      the last 10 minutes (the same request; else P0002) and marked as
--      checked (else 55000); the
--      observations a JSON array of at most 200 objects with exactly
--      contextDigest (64 hex digits for strength, frequency and unit; NULL
--      for name, test and diagnosis), field, itemId (the reading item it came
--      from, checked and not stored), readDigest (64 hex digits) and
--      suggestValue (NULL or as the column) (else 22023, nothing written). An
--      observation of an item that may not teach is left out, not refused.
--      The digests and the validation id are stored as HMACs under the key.
--      It also deletes up to 1000 rows older than 180 days (any facility).
--      A suggestValue that ocr.learning_value_sensitive marks is refused
--      (22023) too.
--    - ocr.learning_value_sensitive(value) -> boolean (immutable SQL,
--      SECURITY INVOKER, granted to no role): ocr-api's sensitive-class list
--      (hid.ocr.sensitive/v7: generic names anywhere, brand and word patterns
--      as whole words, any case or accent), the database's own check behind
--      ocr-api's (review of 2026-11-12; v4: reviews of 2026-12-27; v7:
--      reviews of 2026-12-28).
--    - ocr.learning_plain_value(value) -> text (immutable SQL, SECURITY
--      INVOKER, granted to no role): a value as it is compared to see whether
--      it was changed: no case, no white space but between two digits, no
--      full stop, comma, colon or semicolon at the end.
--    - ocr.learning_item_teaches(validation, item id, field) -> boolean
--      (SECURITY INVOKER, granted to no role): the rule under "What may
--      teach" above.
--    - ocr.learning_review_document(validation) -> uuid (SECURITY INVOKER,
--      granted to no role): the document of a checked review, holding that
--      document's lock (a transaction advisory lock, taken before any other
--      learning lock) to the end of the transaction, so a deletion of the
--      document's rows and a recording of them never pass each other; NULL
--      for a review without a mark.
--    - ocr.purge_correction_observations(limit 1-100000) -> integer, for the
--      OCR worker (hid_ocr_worker), which calls it with its 7-day source
--      sweep: deletes up to that many rows older than 180 days, oldest first.
--
-- 0. Preconditions (catalog reads only; each failure raises 55000 or 42501
--    and nothing is applied): ocr.jobs, ocr.validations, identity.facilities
--    and auth.accounts present; public.hmac(bytea, bytea, text) and
--    public.gen_random_bytes(integer) (pgcrypto, 0001); not applied yet; md5
--    of the session helpers, auth.membership_has_permission,
--    auth.account_id_for_subject and auth.account_has_active_role as 0107
--    pins them; the permission ocr.validation.write and the role ocr_worker; the runtime roles
--    hid_ocr_runtime, hid_ocr_api_runtime (a member of it) and hid_ocr_worker,
--    where they exist, neither superuser nor BYPASSRLS; ocr.jobs and
--    ocr.validations share one owner, which may create in schema ocr, and the
--    applier is it or a member that inherits it and may SET ROLE to it.
-- 0b. The lock (NOWAIT, at most 5 seconds; one attempt when this transaction
--    already holds an earlier migration's locks, as in a dry run): SHARE ROW
--    EXCLUSIVE on identity.facilities, which the foreign key needs.
-- 3. Owners, policies (each compares the running role with the table's owner
--    as it is now, so it still holds after a change of owner), REVOKE FROM
--    PUBLIC and grants (here when the roles
--    exist, and in runtime-grants.sql, which gains the same 0172 block).
-- 4. Post-checks: attributes, owners, ACLs, row-level security (the key row
--    is not counted here: an applier acting for the owner sees no row of a
--    table whose only policy is the owner's).
--
-- Locks: beyond ACCESS SHARE, only the three new tables and their indexes and
-- SHARE ROW EXCLUSIVE on identity.facilities, taken in section 0b and held to
-- the end of this migration's transaction (readers are not held up; writers
-- of a facility wait for it); no row of an existing table is read or written.
-- While another session keeps that table busy the file refuses with 55P03
-- and one of the two endings the dry run retries, with nothing applied.
--
-- Old services on this schema: nothing existing changes; today's ocr-api,
-- ocr-worker and identity-api images never call the new functions.
-- Applied migrations are immutable.

do $$
declare
  mismatch text;
  applier oid := (select oid from pg_roles where rolname = current_user);
  ocr_owner oid;
begin
  -- a. Prerequisites.
  if to_regclass('ocr.jobs') is null
     or to_regclass('ocr.validations') is null
     or to_regclass('identity.facilities') is null
     or to_regclass('auth.accounts') is null
     or to_regprocedure('public.hmac(bytea,bytea,text)') is null
     or to_regprocedure('public.gen_random_bytes(integer)') is null
     or current_setting('server_encoding') <> 'UTF8' then
    raise exception using errcode = '55000',
      message = '0172: ocr.validations, identity.facilities and pgcrypto (0001) must be present first, in a UTF8 database';
  end if;
  -- b. Not applied yet (nor partly present).
  if to_regclass('ocr.learning_key') is not null
     or to_regclass('ocr.correction_observations') is not null
     or to_regprocedure('ocr.record_correction_observations(uuid,jsonb)') is not null
     or to_regprocedure('ocr.purge_correction_observations(integer)') is not null
     or to_regclass('ocr.learning_checked_reviews') is not null
     or to_regprocedure('ocr.learning_value_sensitive(text)') is not null
     or to_regprocedure('ocr.learning_plain_value(text)') is not null
     or to_regprocedure('ocr.learning_item_teaches(uuid,text,text)') is not null
     or to_regprocedure('ocr.learning_review_document(uuid)') is not null then
    raise exception using errcode = '55000', message = '0172: already applied';
  end if;
  -- c. The bodies relied on (as 0107 pins them).
  select string_agg(format('%s md5 %s', expected.proc, coalesce(md5(proc.prosrc), 'none (missing)')), '; ')
    into mismatch
    from (values
      ('platform.current_account_id()', 'b715ffe72856836d13ab16656fa6e94a'),
      ('platform.current_actor_subject()', 'cf14c2d4a16d44a79ea9dbef9dc79c2b'),
      ('platform.current_facility_id()', 'c4a7c2989e83d9cedbf1f7b785a5aaed'),
      ('platform.current_membership_id()', '641989704fea95f885fbc38c6feb5aa5'),
      ('auth.membership_has_permission(text,uuid,uuid,text)', '65e3eaff93fe729fd5c5b986b80c9dd6'),
      ('auth.account_id_for_subject(text)', '4678770cf6a210034740f09422fdfbaa'),
      ('auth.account_has_active_role(uuid,text)', 'a3310b48da6ff8bcd3ecb9d7dbef900a'))
         expected(proc, digest)
    left join pg_proc proc on proc.oid = to_regprocedure(expected.proc)
   where md5(proc.prosrc) is distinct from expected.digest;
  if mismatch is null and (not exists (select 1 from auth.permissions where code = 'ocr.validation.write')
       or not exists (select 1 from auth.roles where code = 'ocr_worker')) then
    mismatch := 'the permission ocr.validation.write or the role ocr_worker';
  end if;
  if mismatch is null then
    select string_agg(role_row.rolname, ', ') into mismatch
      from pg_roles role_row
     where role_row.rolname in ('hid_ocr_worker', 'hid_ocr_runtime', 'hid_ocr_api_runtime')
       and (role_row.rolsuper or role_row.rolbypassrls);
    if mismatch is not null then mismatch := 'the runtime roles (superuser or BYPASSRLS) ' || mismatch; end if;
  end if;
  if mismatch is null
     and exists (select 1 from pg_roles where rolname = 'hid_ocr_api_runtime')
     and exists (select 1 from pg_roles where rolname = 'hid_ocr_runtime')
     and not pg_has_role('hid_ocr_api_runtime', 'hid_ocr_runtime', 'USAGE') then
    mismatch := 'hid_ocr_api_runtime must inherit hid_ocr_runtime';
  end if;
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = format('0172: an object this migration relies on differs from what it expects: %s', mismatch);
  end if;
  -- d. One owner for ocr.jobs and ocr.validations; it may create in schema
  -- ocr; the applier is it, or a member that inherits it and may SET ROLE to
  -- it (never a superuser's bypass alone).
  ocr_owner := (select relowner from pg_class where oid = 'ocr.jobs'::regclass);
  if (select relowner from pg_class where oid = 'ocr.validations'::regclass) <> ocr_owner then
    raise exception using errcode = '55000', message = '0172: ocr.jobs and ocr.validations must share one owner';
  end if;
  if not has_schema_privilege(ocr_owner, 'ocr', 'CREATE') then
    raise exception using errcode = '55000',
      message = format('0172: %s may not create in schema ocr', pg_get_userbyid(ocr_owner));
  end if;
  if applier <> ocr_owner
     and not (pg_has_role(applier, ocr_owner, 'USAGE') and pg_has_role(applier, ocr_owner, 'SET')) then
    raise exception using errcode = '42501',
      message = format('0172: %s is not %s and may not act as it (INHERIT and SET)', current_user,
        pg_get_userbyid(ocr_owner));
  end if;
  raise notice '0172: owners checked: ocr.jobs=%, applier=%', pg_get_userbyid(ocr_owner), current_user;
end;
$$;

-- 0b. The lock.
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
      lock table identity.facilities in share row exclusive mode nowait;
      exit;
    exception when lock_not_available then
      -- Both endings are the runner's busy refusal (dry-run-attempts.mjs), so a dry run tries again.
      if holding then
        raise exception using errcode = '55P03',
          message = '0172: identity.facilities is busy, and this transaction '
            || 'already holds an earlier migration''s locks, so it does not wait; nothing applied; run the release '
            || 'again at a quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0172: identity.facilities stayed busy for 5 seconds; '
            || 'nothing applied; run the release again at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
end
$locks$;

-- 1. Tables.
create table ocr.learning_key (
  id smallint primary key check (id = 1),
  key bytea not null check (octet_length(key) = 32),
  created_at timestamptz not null default clock_timestamp()
);
insert into ocr.learning_key (id, key) values (1, public.gen_random_bytes(32));

create table ocr.correction_observations (
  id uuid primary key default gen_random_uuid(),
  facility_id uuid not null references identity.facilities(id) on delete restrict,
  field_class text not null check (field_class in ('name', 'strength', 'frequency', 'test', 'unit', 'diagnosis')),
  read_digest bytea not null check (octet_length(read_digest) = 32),
  suggest_value text check (suggest_value is null or (length(suggest_value) between 1 and 120
    and suggest_value ~ '^[A-Za-z0-9][A-Za-z0-9 .,+/%()''-]*$')),
  staff_key bytea not null check (octet_length(staff_key) = 32),
  validation_key bytea not null check (octet_length(validation_key) = 32),
  observed_on date not null default (clock_timestamp() at time zone 'UTC')::date,
  -- No amount and no how often through a name: a name, test or diagnosis holds no digit (but for HbA1c) and no such word.
  constraint ocr_correction_observations_no_dose_ck check (field_class not in ('name', 'test', 'diagnosis') or lower(suggest_value) = 'hba1c'
    or suggest_value !~* '[0-9]|\m(od|bd|bid|tds|tid|qds|qid|nocte|mane|stat|prn|daily|hourly|hrly|nightly|weekly|once|twice|thrice|times)\M'),
  unique (validation_key, field_class, read_digest)
);
create index ocr_correction_observations_key_idx
  on ocr.correction_observations (field_class, read_digest, observed_on);
create index ocr_correction_observations_observed_idx on ocr.correction_observations (observed_on);

create table ocr.learning_checked_reviews (
  validation_id uuid primary key,
  facility_id uuid not null references identity.facilities(id) on delete restrict,
  document_id uuid not null,
  checked_at timestamptz not null default clock_timestamp(),
  reading_unchecked boolean not null default false
);
create index ocr_learning_checked_reviews_document_idx on ocr.learning_checked_reviews (document_id);

alter table ocr.learning_key enable row level security;
alter table ocr.learning_key force row level security;
alter table ocr.correction_observations enable row level security;
alter table ocr.correction_observations force row level security;
alter table ocr.learning_checked_reviews enable row level security;
alter table ocr.learning_checked_reviews force row level security;
revoke all on ocr.learning_key, ocr.correction_observations, ocr.learning_checked_reviews from public;

comment on table ocr.learning_key is
  '0172: the 32-byte key of the staff HMAC (made here with gen_random_bytes; no deployment secret). It only pseudonymises counts. Read only by the OCR functions'' owner.';
comment on table ocr.correction_observations is
  '0172: one corrected field of a linked OCR reading item: a keyed digest of the value read (never the text; for a strength, frequency or unit, together with its medicine or test), the closed-list value saved (NULL: something else was saved, a conflict), an HMAC of the staff account and the day. Pseudonymous, not anonymous: the key is in ocr.learning_key. Kept 180 days. Only the 0172/0173 SECURITY DEFINER functions touch it.';
comment on table ocr.learning_checked_reviews is
  '0172: the reviews whose document was found free of the sensitive classes (0174''s ocr.learning_review_check): ids, a time and whether its document had a reading nobody looked at (reading_unchecked), never what was found. Nothing of a review without a row here is recorded, and 0174''s sweep deletes what a document has when one of its reviews has none. Gone with the document''s content.';

-- 2. Functions.
-- Whether a value stands for a sensitive class (ocr-api's
-- hid.ocr.sensitive/v7: ARVs and HIV, TB, psychiatric, sickle cell, and the
-- six classes added in v4 (agreed by the owner and the DPO, 28 December
-- 2026): hepatitis B and C; sexually transmitted infections;
-- pregnancy, pregnancy loss, fertility and contraception; sexual and domestic
-- violence; alcohol and drug dependence; suicide and self-harm): one of the
-- generic names anywhere in it, or a brand or word pattern as a whole word (no
-- letter touches it; a digit may). The value is first written one plain way:
-- no accents, invisible characters or typographic dashes and apostrophes,
-- ASCII lower case whatever the locale, one space for white space, and no full
-- stops inside an abbreviation. An id on its own is not text. The three lists
-- and these steps are ocr-api's (services/ocr-api/src/ocr/learning/
-- sensitive-classes.ts: comparable, textIsSensitive); specs there check that
-- the lists are the same and run this file's suite's terms against its copy.
-- ocr-api already sends no such value; this is the database's own check.
-- ocr-api's also finds a medicine or listed diagnosis one letter out, which
-- needs its lists and is not done here. Granted to no role.
create function ocr.learning_value_sensitive(requested_value text)
returns boolean
language sql immutable
set search_path = pg_catalog, pg_temp
as $$
  select coalesce(
    plain.value !~ '^(it-[0-9a-f]{16}(-[0-9]+)?|[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|[0-9a-f]{32,})$'
    and (plain.value ~ array_to_string(array[ -- generics
    'abacavir', 'atazanavir', 'bictegravir', 'cabotegravir', 'darunavir', 'didanosine', 'dolutegravir', 'efavirenz',
    'emtricitabine', 'etravirine', 'lamivudine', 'lopinavir', 'nevirapine', 'raltegravir', 'rilpivirine', 'ritonavir',
    'stavudine', 'tenofovir', 'tenofovir disoproxil', 'tenofovir alafenamide', 'zidovudine', 'doravirine',
    'fostemsavir', 'maraviroc', 'enfuvirtide', 'indinavir', 'saquinavir', 'nelfinavir', 'fosamprenavir', 'isoniazid',
    'rifampicin', 'rifampin', 'rifapentine', 'rifabutin', 'pyrazinamide', 'ethambutol', 'streptomycin', 'bedaquiline',
    'delamanid', 'pretomanid', 'cycloserine', 'terizidone', 'ethionamide', 'prothionamide',
    'para-aminosalicylic acid', 'aminosalicylic acid', 'capreomycin', 'kanamycin', 'clofazimine', 'thioacetazone',
    'linezolid', 'haloperidol', 'chlorpromazine', 'fluphenazine', 'olanzapine', 'risperidone', 'quetiapine',
    'aripiprazole', 'clozapine', 'trifluoperazine', 'flupentixol', 'zuclopenthixol', 'sulpiride', 'amisulpride',
    'paliperidone', 'ziprasidone', 'pimozide', 'perphenazine', 'thioridazine', 'lithium', 'lithium carbonate',
    'diazepam', 'lorazepam', 'alprazolam', 'bromazepam', 'chlordiazepoxide', 'clonazepam', 'nitrazepam', 'temazepam',
    'zolpidem', 'zopiclone', 'amitriptyline', 'imipramine', 'clomipramine', 'nortriptyline', 'fluoxetine',
    'sertraline', 'paroxetine', 'citalopram', 'escitalopram', 'fluvoxamine', 'mirtazapine', 'venlafaxine',
    'duloxetine', 'trazodone', 'methylphenidate', 'atomoxetine', 'benzhexol', 'trihexyphenidyl', 'donepezil',
    'lamotrigine', 'carbamazepine', 'valproate', 'valproic', 'valproex', 'hydroxycarbamide', 'hydroxyurea',
    'voxelotor', 'crizanlizumab', 'l-glutamine', 'entecavir', 'sofosbuvir', 'daclatasvir', 'velpatasvir',
    'ledipasvir', 'ribavirin', 'peginterferon', 'misoprostol', 'mifepristone', 'levonorgestrel',
    'medroxyprogesterone', 'clomiphene', 'clomifene', 'oxytocin', 'ergometrine', 'carbetocin', 'dinoprostone',
    'methadone', 'buprenorphine', 'naltrexone', 'disulfiram'
      ]::text[], '|')
    or plain.value ~ ('(^|[^a-z])(' || array_to_string(array[ -- words
    '(?:anti)?h[il1|]v(?:a[bg]|s|pos[a-z]*|neg[a-z]*)?', 'a[il1|]ds', 'plw?hiv', 'pvh', 'retroviral', 'rvs',
    'r[ ./-]{0,2}v[ ./-]{0,2}d', 'haart', 'c?art', 'arvs?', 'cd4', 'viral load', 'prep', 'pep', 'pre-exposure',
    'post-exposure', 'tdf', '3tc', 'dtg', 'efv', 'nvp', 'azt', 'lpv', 'atv', 'tld', 'tle', 'ftc', '(?:anti)?tb',
    'ptb', 'eptb', '(?:anti[- ]?)?tuberc[a-z]*', 'genexpert', 'gene xpert', 'a?afb', 'acid[- ]fast', 'mantoux',
    'rhze', 'rhz', 'rh', 'inh', 'dots', 'psych[a-z]*', 'schizo[a-z]*', 'bipolar', 'depres[a-z]*', 'mania', 'manic',
    'anxiety', 's[sn]ris?', 'antipsychotic[a-z]*', 'sickle[a-z]*', 'scd', 'sca', 'hbss', 'hb ss', 'genotype',
    'electrophoresis', 'plwha', 'plwh', '(?:pm|em|m)tct', 'koch''?s?', 'anti[- ]?koch[a-z'']*', 'akt[0-9]?',
    'neuropsych[a-z]*', 'mental(?:ly)? (?:ill|disorder|health)[a-z]*', 'hb ?sc', 'hb ?s ?(?:beta|β)[a-z]*',
    'h[ ./-]{1,2}[il1|][ ./-]{1,2}v', 'immuno[- ]?deficien[a-z]*', '(?:anti[- ]?)?retrovir[a-z]*', 'cd[- ]?4',
    'viral?[- ]?load', 'vl',
    'retro[-: ]{0,3}(?:[+](?: ?ve)?|- ?ve|pos[a-z]*|neg[a-z]*|(?:non[- ]?)?reactive|screen[a-z]*|test[a-z]*|status|clinic)',
    'sero[- ]{0,2}(?:[+](?: ?ve)?|- ?ve)', 'sero[- ]?(?:pos|neg|discordan|concordan|convers)[a-z]*', 'hts', 'htc',
    'vct', 'eid', 'determine', 'uni[- ]?gold', 'stat[- ]?pak', 'western blot', 'kaposi[a-z'']*', 'cryptococc[a-z]*',
    'k''?anjamau', 'ko[ -]?gbo+[ -]?o*gun', 't\. b', '[mx]dr(?:[- ]?tb)?', '(?:dr|ds|rr)[- ]?tb', 'mtb', 'ltbi',
    'tpt', 'ipt', '[136]hp', 'pott''?s', 'scrofula', 'miliary', '[2-5][- ]?fdc', 'e?hrze?', 'rhe', 'ocd', 'ptsd',
    'adhd', 'autis[a-z]*', 'dementia', 'panic (?:disorder|attack)s?', 'low mood', 'hallucinat[a-z]*',
    'delusion[a-z]*', 'ect', 'hg?b[-:. ]{0,3}[asc] ?[/+]? ?[sc]', 'ha?emoglobinopath[a-z]*', 'vaso[- ]?occlu[a-z]*',
    'voc', 'bone pains? cris[ei]s', 'acute chest syndrome', 'sickling', 'hepatit[a-z]*', 'hep[-. ]{0,3}[abcde]',
    '(?:anti[- ]?)?h[ .]?b[ .]?[sce][ .-]?a[gb]', '(?:anti[- ]?)?h[bc]v(?:[- ]?a[bg]|s)?', 'vdrl', 'tpha', 'rpr',
    'syphil[a-z]*', 'gonor?rh?[a-z]*', 'gonococc[a-z]*', 'chlamyd[a-z]*', 'trichomon[a-z]*', 'st[id]s?',
    'genital (?:warts?|herpes|ulcers?|discharge)', '(?:urethral|vaginal|penile) discharge', 'hpv', 'pregnan[a-z]*',
    'upt', '(?:beta|b|β)?[- ]?hcg', '(?:primi|multi)?gravid[a-z]*', 'g[0-9]{1,2} ?p[0-9]{1,2}', 'abort[a-z]*',
    'miscarr[a-z]*', 'mva', 'evacuation', '(?:in|sub)?fertil[a-z]*', 'ivf', 'contracept[a-z]*', 'family planning',
    'iuc?d', 'cocp', 'rape[a-z]*', 'sexual(?:ly)? (?:assault|abuse|violen|violat)[a-z]*', 'defile[a-z]*',
    'domestic violence', 's?gbv', 'ipv', 'child abuse', 'fgm', 'alcoholi[a-z]*',
    'alcohol (?:use|abuse|dependen[a-z]*|misuse|withdrawal)', 'cocaine', 'cannabis', 'heroin',
    'opi(?:oid|ate)s? (?:use|dependen[a-z]*)', 'addict[a-z]*', 'substance (?:use|abuse|misuse)',
    'drug (?:abuse|misuse|dependen[a-z]*)', '(?:para ?)?suicid[a-z]*', 'self[- ]?(?:harm|poison|inflict)[a-z]*',
    'overdos[a-z]*', 'd4t', 'ddi', 'taf', 'rtv', 't[ /]b', 'zn stain[a-z]*', 'ziehl[- ]?neelsen',
    'ha?emoglobin[-: ]{1,3}[asc]?[sc]', 'hb[-:. ]{0,3}type[-: ]{1,3}[asc][sc]', 's[sc] (?:disease|pts?|patients?)',
    '(?:anti[- ]?)?hb[sce]', 'venereal[a-z]*', 'hsv(?:[- ]?[12])?', 'pid', 'anc', '(?:ante|post)[- ]?natal[a-z]*',
    'cyesis', 'preg(?:[- ]?test)?', 'ega', 'lmp', 'edd', 'ectopic[a-z]*',
    'para ?[0-9]{1,2}(?: ?[+]|(?! ?[0-9a-z/-]|[.][0-9]))', 'depo(?![- ]?medrol)', 'intimate partner violence',
    'gender[- ]?based violence', '(?:ab|mis)us(?:e|ed|er|ers|ing|ive)', 'ivdus?', 'indian hemp', 'mari[jh]uana',
    'dsh', 'mdd', 'bpad', 'mood disorders?', 'deliri[a-z]*', 'gad', 'hg?b[-:. ]{0,3}s', 'si(?:ckel|cle|kle)[a-z]*',
    'pelvic inflam[a-z]*', '(?:pre[- ]?)?eclamp[a-z]*', 'pph', 'aph', 'pih', 'gdm', 'p?prom',
    '(?:ante|post|peri|intra)[- ]?part(?:um|al)', 'preterm (?:labou?r|deliver[a-z]*|birth)', 'premature rupture',
    'ca?es[ae]r[a-z]*', 'lscs', 'svd', '(?:booked for|elective|emergency|previous|repeat) c/s',
    'still[- ]?birth[a-z]*', 'iufd', 'gestation[a-z]*', 'ga[: ]{0,2}[0-9]{1,2}', 'fhr', 'fo?etal', 'primip[a-z]*',
    'multip(?:ar(?:a|ous|ity))?', 'p[0-9]{1,2} ?[+] ?[0-9]', 'trimester', 'labou?r (?:ward|room|pains?)',
    'molest[a-z]*', '(?:beaten|battered|hit|slapped|punched|kicked|strangled|attacked) by', 'assault[a-z]*',
    'alcohol(?![- ]?(?:swab|wipe|gel|rub|pad|based|free|spirit))', 'etoh', '(?:meth)?amphetamines?',
    '(?:took|drank|drunk|swallowed|ingested|ingestion of) (?:[a-z0-9]+ ){0,3}(?:poison|pesticide|insecticide|rodenticide|bleach|kerosene|petrol)',
    'sniper', 'exposed (?:infant|baby|babies|child)[a-z]*', 'hei', 'dbs', 'pitc', 'msm', 'fsw', 'pwid',
    'sex work[a-z]*', '(?:sputum )?smear[: ]{0,2}(?:[+](?: ?ve)?|- ?ve|pos[a-z]*|neg[a-z]*)', 'sputum smear[a-z]*',
    'tar[iy]n fuka', 'hear(?:s|ing)? voices', 'aro', 'chancr[a-z]*', 'lgv', 'candid[ai][a-z]*',
    'partners? (?:to be )?(?:treat|notif|trac)[a-z]*', 'pt ?(?:[+](?: ?ve)?|- ?ve|pos(?:itive)?|neg(?:ative)?)',
    '(?:[4-9]|[123][0-9]|4[0-2]) ?/ ?40(?![0-9])', 'c[- ]?sections?', 'e[ml]cs', 'lochia', 'amenorr[a-z]*',
    'missed (?:[a-z]+ )?periods?', 'sperm[a-z]*', 'semen', 'juna biyu', 'oyun', 'forced sex[a-z]*', 'nai',
    'non[- ]?accidental', 'inject(?:s|ed|ing)? drugs?', 'drug users?', 'crystal meth', 'rehab', 'hang(?:ed|ing)',
    '(?:want(?:s|ed)?|wish(?:es|ed)?) to die', '(?:cuts?|slit|slashed) (?:[a-z]+ )?wrists?', 'rat poison',
    'organo[- ]?phosph[a-z]*', 'op poison[a-z]*'
      ]::text[], '|') || '|' || replace(translate(array_to_string(array[ -- brands
    'atripla', 'truvada', 'descovy', 'kaletra', 'aluvia', 'biktarvy', 'triumeq', 'combivir', 'trizivir', 'symfi',
    'symfi lo', 'odefsey', 'genvoya', 'stribild', 'juluca', 'dovato', 'complera', 'eviplera', 'epzicom', 'kivexa',
    'epivir', 'retrovir', 'viread', 'vemlidy', 'emtriva', 'ziagen', 'sustiva', 'stocrin', 'viramune', 'isentress',
    'tivicay', 'prezista', 'prezcobix', 'reyataz', 'evotaz', 'norvir', 'intelence', 'edurant', 'selzentry',
    'celsentri', 'fuzeon', 'rukobia', 'cabenuva', 'vocabria', 'apretude', 'delstrigo', 'pifeltro', 'symtuza',
    'cimduo', 'temixys', 'triomune', 'duovir', 'duovir-n', 'lamivir', 'viraday', 'teevir', 'acriptega', 'avonza',
    'tenvir', 'tenvir-em', 'ricovir', 'ricovir-em', 'rifinah', 'rifater', 'rimactane', 'rifadin', 'myambutol',
    'sirturo', 'deltyba', 'priftin', 'mycobutin', 'akurit', 'akurit-4', 'forecox', 'voractiv', 'rimstar', 'rifafour',
    'dovprela', 'lamprene', 'trecator', 'largactil', 'haldol', 'serenace', 'modecate', 'zyprexa', 'risperdal',
    'seroquel', 'abilify', 'clozaril', 'stelazine', 'depixol', 'fluanxol', 'clopixol', 'invega', 'geodon', 'orap',
    'melleril', 'priadel', 'camcolit', 'valium', 'ativan', 'xanax', 'lexotan', 'librium', 'rivotril', 'klonopin',
    'mogadon', 'restoril', 'stilnox', 'ambien', 'imovane', 'tryptizol', 'elavil', 'tofranil', 'anafranil', 'prozac',
    'zoloft', 'paxil', 'seroxat', 'celexa', 'cipramil', 'lexapro', 'cipralex', 'luvox', 'faverin', 'remeron',
    'effexor', 'cymbalta', 'desyrel', 'ritalin', 'concerta', 'strattera', 'artane', 'tegretol', 'epilim', 'hydrea',
    'siklos', 'droxia', 'oxbryta', 'adakveo', 'endari', 'niprisan', 'nicosan', 'ciklavit', 'cytotec', 'implanon',
    'jadelle', 'sayana', 'postinor', 'depo-provera', 'noristerat', 'microgynon', 'clomid'
      ]::text[], '|'), ' ', '-'), '-', '[ -]?') || ')($|[^a-z])')), false)
    from (select regexp_replace(regexp_replace(translate(regexp_replace(
           normalize(translate(requested_value, E'\u00b4\u0060\u02bc\u2018\u2019\u0198\u0199', '''''''''''kk'), NFKD),
           '[\u0300-\u036f\u00ad\u200b-\u200d\u2060\ufeff]', '', 'g'),
           E'\u2010\u2011\u2012\u2013\u2014\u2015\u2212\u0392ABCDEFGHIJKLMNOPQRSTUVWXYZ',
           E'-------\u03b2abcdefghijklmnopqrstuvwxyz'),
           '[ \t\n\r\f\v]+', ' ', 'g'),
           '(?<![a-z0-9])([a-z])\.(?=[a-z](?![a-z]))', '\1', 'g') as value) plain
$$;

-- A value as it is compared to see whether the reviewer changed it
-- (ocr-api's plainValue): "5mg", "5 mg" and "5 mg." are one value, "1 1/2"
-- and "11/2" are two. Granted to no role.
create function ocr.learning_plain_value(requested_value text)
returns text
language sql immutable
set search_path = pg_catalog, pg_temp
as $$
  select regexp_replace(rtrim(ltrim(lower(
           regexp_replace(coalesce(requested_value, ''), '[ \t\n\r\f\v\u00a0]+', ' ', 'g'))),
           ' .,;:'), '(?<![0-9]) | (?![0-9])', '', 'g')
$$;

-- Whether what a review changed on one item may teach the field: the
-- reviewer said the reading was wrong and gave no other reason, a correction
-- of the item names that field (as the website's field, or as a field class),
-- for a strength, frequency or unit the medicine's or test's name was kept as
-- it was read, and for a strength no dose was saved beside it. Granted to no
-- role.
create function ocr.learning_item_teaches(requested_validation_id uuid, requested_item_id text, requested_field text)
returns boolean
language sql stable
set search_path = pg_catalog, ocr, pg_temp
as $$
  select coalesce((
    select coalesce(said.misread and not said.otherwise and said.corrected, false)
           and (requested_field not in ('strength', 'frequency', 'unit')
             or (not said.renamed and coalesce(named.kept, false)))
           and (requested_field <> 'strength' or not coalesce(named.dosed, false))
      from ocr.validations validation
      join ocr.extractions extraction on extraction.id = validation.extraction_id
       and extraction.job_id = validation.job_id and extraction.facility_id = validation.facility_id
      cross join lateral (
        select bool_or(coalesce(correction ->> 'changeReason', '') = 'misread') as misread,
               bool_or(coalesce(jsonb_typeof(correction -> 'changeReason'), 'null') <> 'null'
                 and correction ->> 'changeReason' <> 'misread') as otherwise,
               coalesce(bool_or(coalesce(correction ->> 'field', '') in ('medicationText', 'test')
                 or correction -> 'fields' @> '["name"]'::jsonb), false) as renamed,
               bool_or(coalesce(correction ->> 'field' = case requested_field when 'name' then 'medicationText'
                   when 'strength' then 'strengthText' when 'frequency' then 'frequencyText' when 'test' then 'test'
                   when 'unit' then 'result' end, false)
                 or coalesce(correction -> 'fields' @> to_jsonb(array[case requested_field when 'test' then 'name'
                   else requested_field end]), false)) as corrected
          from jsonb_array_elements(case when jsonb_typeof(validation.corrections) = 'array'
                 then validation.corrections else '[]'::jsonb end) correction
         where jsonb_typeof(correction) = 'object' and correction ->> 'itemId' = requested_item_id) said
      cross join lateral (
        -- Every entry saved for the item under the name that was read.
        select bool_and(ocr.learning_plain_value(entry ->> kind.saved_name)
                 = ocr.learning_plain_value(item -> 'fields' ->> kind.read_name)) as kept,
               bool_or(coalesce(btrim(entry ->> 'doseText'), '') <> '') as dosed
          from (select case when requested_field = 'unit' then 'observations' else 'medications' end as entries,
                       case when requested_field = 'unit' then 'testName' else 'medicationText' end as saved_name,
                       case when requested_field = 'unit' then 'test' else 'name' end as read_name) kind
          cross join lateral jsonb_array_elements(
            case when jsonb_typeof(validation.accepted_fields -> kind.entries) = 'array'
              then validation.accepted_fields -> kind.entries else '[]'::jsonb end) entry
          cross join lateral jsonb_array_elements(
            case when jsonb_typeof(extraction.structured_payload -> 'items') = 'array'
              then extraction.structured_payload -> 'items' else '[]'::jsonb end) item
         where jsonb_typeof(entry) = 'object' and entry ->> 'itemId' = requested_item_id
           and jsonb_typeof(item) = 'object' and item ->> 'id' = requested_item_id
           and jsonb_typeof(item -> 'fields' -> kind.read_name) = 'string') named
     where validation.id = requested_validation_id), false)
$$;

-- The document of a checked review, holding the document's lock to the end
-- of the transaction; NULL for a review without a mark. The mark is read
-- again under the lock: a deletion that held it has taken the mark away.
-- Granted to no role.
create function ocr.learning_review_document(requested_validation_id uuid)
returns uuid
language plpgsql volatile
set search_path = pg_catalog, ocr, pg_temp
as $$
declare
  marked uuid := (select mark.document_id from ocr.learning_checked_reviews mark
                   where mark.validation_id = requested_validation_id);
begin
  if marked is null then
    return null;
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('hid.ocr.learning.document:' || marked, 0));
  return (select mark.document_id from ocr.learning_checked_reviews mark
           where mark.validation_id = requested_validation_id);
end
$$;

create function ocr.record_correction_observations(requested_validation_id uuid, requested_observations jsonb)
returns integer
language plpgsql volatile security definer
set search_path = pg_catalog, ocr, auth, platform, pg_temp
as $$
declare
  actor_subject text := platform.current_actor_subject();
  actor_account uuid := platform.current_account_id();
  session_facility uuid := platform.current_facility_id();
  session_membership uuid := platform.current_membership_id();
  learning_key bytea;
  added integer;
begin
  if requested_validation_id is null or actor_account is null or session_facility is null
     or session_membership is null
     or not coalesce(auth.membership_has_permission(actor_subject, session_membership, session_facility,
       'ocr.validation.write'), false) then
    raise exception using errcode = '42501', message = 'OCR validation access is required';
  end if;
  if not exists (
       select 1 from ocr.validations validation
        where validation.id = requested_validation_id and validation.facility_id = session_facility
          and validation.validated_by_membership_id = session_membership
          and validation.validated_by = actor_account and validation.disposition = 'validated'
          and validation.created_at > clock_timestamp() - interval '10 minutes') then
    raise exception using errcode = 'P0002', message = 'Validation not found';
  end if;
  if ocr.learning_review_document(requested_validation_id) is null then
    raise exception using errcode = '55000', message = 'The OCR review was not checked for sensitive classes';
  end if;
  if requested_observations is null or jsonb_typeof(requested_observations) <> 'array'
     or jsonb_array_length(requested_observations) > 200
     or exists (
       select 1 from jsonb_array_elements(requested_observations) entry
        where jsonb_typeof(entry) <> 'object'
           or (select array_agg(key order by key collate "C") from jsonb_object_keys(entry) key)
              is distinct from array['contextDigest', 'field', 'itemId', 'readDigest', 'suggestValue']
           or jsonb_typeof(entry -> 'itemId') <> 'string'
           or jsonb_typeof(entry -> 'field') <> 'string'
           or entry ->> 'field' not in ('name', 'strength', 'frequency', 'test', 'unit', 'diagnosis')
           or jsonb_typeof(entry -> 'readDigest') <> 'string'
           or entry ->> 'readDigest' !~ '^[0-9a-f]{64}$'
           -- A strength, frequency or unit names the medicine or test it was read beside; nothing else does.
           or case when entry ->> 'field' in ('strength', 'frequency', 'unit')
                then coalesce(jsonb_typeof(entry -> 'contextDigest') <> 'string'
                  or entry ->> 'contextDigest' !~ '^[0-9a-f]{64}$', true)
                else coalesce(jsonb_typeof(entry -> 'contextDigest') <> 'null', true) end
           or jsonb_typeof(entry -> 'suggestValue') not in ('string', 'null')
           or (jsonb_typeof(entry -> 'suggestValue') = 'string'
               and (length(entry ->> 'suggestValue') not between 1 and 120
                    or entry ->> 'suggestValue' !~ '^[A-Za-z0-9][A-Za-z0-9 .,+/%()''-]*$'
                    or ocr.learning_value_sensitive(entry ->> 'suggestValue')))) then
    raise exception using errcode = '22023', message = 'Invalid OCR correction observations';
  end if;
  select key_row.key into strict learning_key from ocr.learning_key key_row where key_row.id = 1;
  insert into ocr.correction_observations
    (facility_id, field_class, read_digest, suggest_value, staff_key, validation_key)
  select session_facility, entry ->> 'field',
         public.hmac(decode(entry ->> 'readDigest', 'hex')
           || coalesce(decode(entry ->> 'contextDigest', 'hex'), ''::bytea), learning_key, 'sha256'),
         entry ->> 'suggestValue',
         public.hmac(convert_to(actor_account::text, 'UTF8'), learning_key, 'sha256'),
         public.hmac(convert_to(requested_validation_id::text, 'UTF8'), learning_key, 'sha256')
    from jsonb_array_elements(requested_observations) entry
   where ocr.learning_item_teaches(requested_validation_id, entry ->> 'itemId', entry ->> 'field')
  on conflict (validation_key, field_class, read_digest) do nothing;
  get diagnostics added = row_count;
  -- Retention: 180 days (the evidence window). The worker's sweep purges too.
  delete from ocr.correction_observations old_row
   where old_row.id in (select candidate.id from ocr.correction_observations candidate
                         where candidate.observed_on < (clock_timestamp() at time zone 'UTC')::date - 180
                         order by candidate.observed_on limit 1000);
  return added;
end
$$;

create function ocr.purge_correction_observations(requested_limit integer)
returns integer
language plpgsql volatile security definer
set search_path = pg_catalog, ocr, auth, platform, pg_temp
as $$
declare
  actor_account uuid := auth.account_id_for_subject(platform.current_actor_subject());
  removed integer;
begin
  if actor_account is null or not auth.account_has_active_role(actor_account, 'ocr_worker') then
    raise exception using errcode = '42501', message = 'Authorized OCR workload context is required';
  end if;
  if requested_limit is null or requested_limit not between 1 and 100000 then
    raise exception using errcode = '22023', message = 'Invalid purge limit';
  end if;
  delete from ocr.correction_observations old_row
   where old_row.id in (select candidate.id from ocr.correction_observations candidate
                         where candidate.observed_on < (clock_timestamp() at time zone 'UTC')::date - 180
                         order by candidate.observed_on limit requested_limit);
  get diagnostics removed = row_count;
  return removed;
end
$$;

-- 3. Owners, policies, ACLs. New objects belong to the OCR functions' owner
-- (the applier, or the owner it acts as), whose policy is the tables' only one.
do $$
declare
  ocr_owner name := (select pg_get_userbyid(relowner) from pg_class where oid = 'ocr.jobs'::regclass);
begin
  if ocr_owner <> current_user then
    execute format('alter table ocr.learning_key owner to %I', ocr_owner);
    execute format('alter table ocr.correction_observations owner to %I', ocr_owner);
    execute format('alter table ocr.learning_checked_reviews owner to %I', ocr_owner);
    execute format('alter function ocr.learning_plain_value(text) owner to %I', ocr_owner);
    execute format('alter function ocr.learning_item_teaches(uuid,text,text) owner to %I', ocr_owner);
    execute format('alter function ocr.learning_review_document(uuid) owner to %I', ocr_owner);
    execute format('alter function ocr.record_correction_observations(uuid,jsonb) owner to %I', ocr_owner);
    execute format('alter function ocr.purge_correction_observations(integer) owner to %I', ocr_owner);
    execute format('alter function ocr.learning_value_sensitive(text) owner to %I', ocr_owner);
  end if;
end
$$;

-- The owner's policies compare the running role with the table's owner, not
-- with a name written here.
create policy learning_key_owner on ocr.learning_key for all
  using (current_user = (select pg_get_userbyid(relation.relowner) from pg_class relation
                          where relation.oid = 'ocr.learning_key'::regclass))
  with check (current_user = (select pg_get_userbyid(relation.relowner) from pg_class relation
                               where relation.oid = 'ocr.learning_key'::regclass));
create policy correction_observations_owner on ocr.correction_observations for all
  using (current_user = (select pg_get_userbyid(relation.relowner) from pg_class relation
                          where relation.oid = 'ocr.correction_observations'::regclass))
  with check (current_user = (select pg_get_userbyid(relation.relowner) from pg_class relation
                               where relation.oid = 'ocr.correction_observations'::regclass));
create policy learning_checked_reviews_owner on ocr.learning_checked_reviews for all
  using (current_user = (select pg_get_userbyid(relation.relowner) from pg_class relation
                          where relation.oid = 'ocr.learning_checked_reviews'::regclass))
  with check (current_user = (select pg_get_userbyid(relation.relowner) from pg_class relation
                               where relation.oid = 'ocr.learning_checked_reviews'::regclass));

revoke all on function ocr.record_correction_observations(uuid,jsonb),
  ocr.purge_correction_observations(integer), ocr.learning_value_sensitive(text), ocr.learning_plain_value(text),
  ocr.learning_item_teaches(uuid,text,text), ocr.learning_review_document(uuid) from public;

comment on function ocr.record_correction_observations(uuid,jsonb) is
  '0172: ocr-api records the corrected fields of one validation (digest of the value read, with its medicine''s, form''s and route''s or its test''s for a strength, frequency or unit; closed-list value saved or NULL; staff HMAC; the day), after the validation committed, in its own transaction; only of a review marked as checked, and only what ocr.learning_item_teaches allows; purges rows older than 180 days.';
comment on function ocr.learning_plain_value(text) is
  '0172: a value as it is compared to see whether it was changed (no case, no white space but between two digits, no full stop at the end). Granted to no role.';
comment on function ocr.learning_item_teaches(uuid,text,text) is
  '0172: whether what a review changed on one reading item may teach a field: the reviewer said misread and nothing else, a correction names that field, for a strength, frequency or unit the medicine or test name was kept as read, and for a strength no dose was saved beside it. Granted to no role.';
comment on function ocr.learning_review_document(uuid) is
  '0172: the document of a review marked as checked, holding that document''s advisory lock to the end of the transaction; NULL without a mark. Granted to no role.';
comment on function ocr.learning_value_sensitive(text) is
  '0172: whether a value stands for a sensitive class (ocr-api''s list hid.ocr.sensitive/v7: generic names anywhere, brand and word patterns as whole words). record_correction_observations refuses such a suggestValue. Granted to no role.';
comment on function ocr.purge_correction_observations(integer) is
  '0172: the OCR worker deletes correction observations older than 180 days, oldest first, up to the limit.';

-- Grants (the same in runtime-grants.sql's 0172 block). A release applies only
-- migrations, so the roles that already exist get them here; on a fresh
-- database the role bootstrap makes them.
do $$
declare
  wanted record;
begin
  for wanted in
    select * from (values
      ('hid_ocr_runtime', 'usage on schema ocr'),
      ('hid_ocr_worker', 'usage on schema ocr'),
      ('hid_ocr_runtime', 'execute on function ocr.record_correction_observations(uuid,jsonb)'),
      ('hid_ocr_worker', 'execute on function ocr.purge_correction_observations(integer)'))
      grant_row(grantee, privilege)
     where exists (select 1 from pg_roles where rolname = grant_row.grantee)
  loop
    execute format('grant %s to %I', wanted.privilege, wanted.grantee);
  end loop;
end
$$;

-- 4. Post-checks.
do $$
declare
  mismatch text;
  ocr_owner oid := (select relowner from pg_class where oid = 'ocr.jobs'::regclass);
begin
  select string_agg(proc.oid::regprocedure::text, ', ') into mismatch
    from pg_proc proc
   where proc.oid in ('ocr.record_correction_observations(uuid,jsonb)'::regprocedure,
       'ocr.purge_correction_observations(integer)'::regprocedure)
     and (not proc.prosecdef or proc.proowner <> ocr_owner or proc.proconfig is null
          or proc.proconfig[1] not like 'search_path=pg_catalog, ocr, %');
  if mismatch is not null then mismatch := 'attributes of ' || mismatch; end if;
  if mismatch is null and not exists (
       select 1 from pg_proc proc where proc.oid = 'ocr.learning_value_sensitive(text)'::regprocedure
          and not proc.prosecdef and proc.proowner = ocr_owner and proc.provolatile = 'i'
          and proc.proconfig = array['search_path=pg_catalog, pg_temp']) then
    mismatch := 'attributes of ocr.learning_value_sensitive(text)';
  end if;
  if mismatch is null and (select count(*) from pg_proc proc
        where proc.oid in ('ocr.learning_plain_value(text)'::regprocedure,
            'ocr.learning_item_teaches(uuid,text,text)'::regprocedure,
            'ocr.learning_review_document(uuid)'::regprocedure)
          and not proc.prosecdef and proc.proowner = ocr_owner and proc.proconfig is not null) <> 3 then
    mismatch := 'attributes of ocr.learning_plain_value(text), ocr.learning_item_teaches(uuid,text,text) or '
      || 'ocr.learning_review_document(uuid)';
  end if;
  if mismatch is null then
    select string_agg(format('%s to %s', proc.oid::regprocedure, coalesce(grantee.rolname, 'PUBLIC')), '; ')
      into mismatch
      from pg_proc proc, aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) privilege
      left join pg_roles grantee on grantee.oid = privilege.grantee
     where proc.pronamespace = 'ocr'::regnamespace
       and proc.proname in ('record_correction_observations', 'purge_correction_observations',
         'learning_value_sensitive', 'learning_plain_value', 'learning_item_teaches', 'learning_review_document')
       and privilege.grantee <> proc.proowner
       and (proc.proname, coalesce(grantee.rolname, 'PUBLIC')) not in (
         ('record_correction_observations', 'hid_ocr_runtime'),
         ('purge_correction_observations', 'hid_ocr_worker'));
    if mismatch is not null then mismatch := 'unexpected EXECUTE: ' || mismatch; end if;
  end if;
  if mismatch is null and (select count(*) from pg_class class_row
        where class_row.oid in ('ocr.learning_key'::regclass, 'ocr.correction_observations'::regclass,
                                'ocr.learning_checked_reviews'::regclass)
          and class_row.relowner = ocr_owner and class_row.relrowsecurity and class_row.relforcerowsecurity
          and (select count(*) from pg_policy policy_row where policy_row.polrelid = class_row.oid) = 1
          and not exists (select 1 from aclexplode(coalesce(class_row.relacl, acldefault('r', class_row.relowner))) privilege
                           where privilege.grantee <> class_row.relowner)) <> 3 then
    mismatch := 'the owner, row-level security, policy or ACL of the 0172 tables';
  end if;
  if mismatch is not null then
    raise exception using errcode = '55000', message = format('0172: post-check failed: %s', mismatch);
  end if;
end;
$$;
