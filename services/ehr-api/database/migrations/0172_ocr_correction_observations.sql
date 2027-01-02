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
-- HIV, TB, psychiatric, sickle cell, the six classes added in v4 and the four
-- added in v9 of ocr-api's versioned list: section 2).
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
--      (hid.ocr.sensitive/v9: generic names anywhere, brand and word patterns
--      as whole words, any case or accent), the database's own check behind
--      ocr-api's (review of 2026-11-12; v4: reviews of 2026-12-27; v7:
--      reviews of 2026-12-28; v9: four more classes, 2027-01-02).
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
-- hid.ocr.sensitive/v9: ARVs and HIV, TB, psychiatric, sickle cell, the
-- six classes added in v4 (agreed by the owner and the DPO, 28 December
-- 2026): hepatitis B and C; sexually transmitted infections;
-- pregnancy, pregnancy loss, fertility and contraception; sexual and domestic
-- violence; alcohol and drug dependence; suicide and self-harm; and the four
-- added in v9 (the owner's answer of 2 January 2027): cancer; genetic and
-- family illness; epilepsy; erectile dysfunction): one of the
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
    'fostemsavir', 'maraviroc', 'enfuvirtide', 'indinavir', 'saquinavir', 'nelfinavir', 'fosamprenavir',
    'elvitegravir', 'lenacapavir', 'islatravir', 'tipranavir', 'dapivirine', 'isoniazid', 'rifampicin', 'rifampin',
    'rifapentine', 'rifabutin', 'pyrazinamide', 'ethambutol', 'streptomycin', 'bedaquiline', 'delamanid',
    'pretomanid', 'cycloserine', 'terizidone', 'ethionamide', 'prothionamide', 'para-aminosalicylic acid',
    'aminosalicylic acid', 'capreomycin', 'kanamycin', 'clofazimine', 'thioacetazone', 'linezolid', 'haloperidol',
    'chlorpromazine', 'fluphenazine', 'olanzapine', 'risperidone', 'quetiapine', 'aripiprazole', 'clozapine',
    'trifluoperazine', 'flupentixol', 'zuclopenthixol', 'sulpiride', 'amisulpride', 'paliperidone', 'ziprasidone',
    'pimozide', 'perphenazine', 'thioridazine', 'lithium', 'lithium carbonate', 'diazepam', 'lorazepam', 'alprazolam',
    'bromazepam', 'chlordiazepoxide', 'clonazepam', 'nitrazepam', 'temazepam', 'zolpidem', 'zopiclone',
    'amitriptyline', 'imipramine', 'clomipramine', 'nortriptyline', 'fluoxetine', 'sertraline', 'paroxetine',
    'citalopram', 'escitalopram', 'fluvoxamine', 'mirtazapine', 'venlafaxine', 'duloxetine', 'trazodone',
    'methylphenidate', 'atomoxetine', 'benzhexol', 'trihexyphenidyl', 'donepezil', 'lamotrigine', 'carbamazepine',
    'valproate', 'valproic', 'valproex', 'midazolam', 'bupropion', 'buspirone', 'dosulepin', 'dothiepin', 'doxepin',
    'maprotiline', 'mianserin', 'vortioxetine', 'memantine', 'rivastigmine', 'galantamine', 'biperiden',
    'hydroxycarbamide', 'hydroxyurea', 'voxelotor', 'crizanlizumab', 'l-glutamine', 'entecavir', 'sofosbuvir',
    'daclatasvir', 'velpatasvir', 'ledipasvir', 'ribavirin', 'peginterferon', 'adefovir', 'telbivudine',
    'voxilaprevir', 'glecaprevir', 'pibrentasvir', 'elbasvir', 'grazoprevir', 'simeprevir', 'ravidasvir',
    'misoprostol', 'mifepristone', 'levonorgestrel', 'medroxyprogesterone', 'clomiphene', 'clomifene', 'oxytocin',
    'ergometrine', 'carbetocin', 'dinoprostone', 'letrozole', 'dydrogesterone', 'norethisterone', 'methadone',
    'buprenorphine', 'naltrexone', 'disulfiram', 'acamprosate', 'naloxone',
    'anastrozole', 'exemestane', 'fulvestrant', 'tamoxifen', 'bicalutamide', 'flutamide', 'nilutamide',
    'enzalutamide', 'apalutamide', 'abiraterone', 'degarelix', 'goserelin', 'leuprorelin', 'leuprolide',
    'triptorelin', 'buserelin', 'megestrol', 'diethylstilbestrol', 'stilboestrol', 'bleomycin', 'busulfan', 'busulphan', 'capecitabine',
    'carboplatin', 'cisplatin', 'oxaliplatin', 'chlorambucil', 'chlormethine', 'mechlorethamine', 'cyclophosphamide', 'ifosfamide',
    'melphalan', 'bendamustine', 'lomustine', 'carmustine', 'temozolomide', 'dacarbazine', 'procarbazine',
    'cytarabine', 'azacitidine', 'decitabine', 'gemcitabine', 'fludarabine', 'cladribine', 'fluorouracil',
    'mercaptopurine', 'tioguanine', 'thioguanine', 'methotrexate', 'pemetrexed', 'daunorubicin', 'doxorubicin', 'epirubicin',
    'idarubicin', 'mitoxantrone', 'mitomycin', 'actinomycin', 'asparaginase', 'pegaspargase', 'docetaxel',
    'paclitaxel', 'cabazitaxel', 'etoposide', 'irinotecan', 'topotecan', 'vinblastine', 'vincristine',
    'vinorelbine', 'eribulin', 'imatinib', 'nilotinib', 'dasatinib', 'erlotinib', 'gefitinib', 'osimertinib',
    'lapatinib', 'sorafenib', 'sunitinib', 'ibrutinib', 'palbociclib', 'ribociclib', 'olaparib', 'bortezomib',
    'lenalidomide', 'thalidomide', 'trastuzumab', 'pertuzumab', 'bevacizumab', 'rituximab', 'cetuximab',
    'pembrolizumab', 'nivolumab', 'atezolizumab', 'mitotane', 'mesna', 'filgrastim', 'zoledronic acid', 'phenytoin',
    'phenobarbital', 'phenobarbitone', 'primidone', 'ethosuximide', 'levetiracetam', 'brivaracetam', 'topiramate',
    'oxcarbazepine', 'eslicarbazepine', 'vigabatrin', 'lacosamide', 'clobazam', 'zonisamide', 'perampanel',
    'rufinamide', 'paraldehyde', 'sildenafil', 'tadalafil', 'vardenafil', 'avanafil', 'dapoxetine', 'alprostadil',
    'yohimbine', 'testosterone'
      ]::text[], '|')
    or plain.value ~ ('(^|[^a-z])(' || array_to_string(array[ -- words
    '(?:anti)?h[il1|]v(?:a[bg]|s|pos[a-z]*|neg[a-z]*)?', 'a[il1|]ds', 'plw?hiv', 'pvh', 'rvs',
    'r[ ./-]{0,2}v[ ./-]{0,2}d', 'haart', 'c?art(?! and (?:science|craft|design)s?(?![a-z]))', 'arvs?(?! vaccin)',
    'prep(?! (?:with (?:povidone|chlorhex|betadine|iodine|savlon|spirit)|done, drap|and drap|for (?:surgery|theatre|colonoscopy|endoscopy)))',
    'pep', 'tdf', '3tc', 'dtg', 'efv', 'nvp', 'azt', 'lpv', 'atv', 'tld', 'tle', 'ftc',
    '(?:anti)?tb(?![-: ]{0,3}[0-9.]+ ?(?:umol|μmol|mg/dl))', 'ptb', 'eptb', '(?:anti[- ]?)?tuberc[a-z]*', 'genexpert',
    'a?afb', 'acid[- ]fast', 'mantoux', 'rhze', 'rhz',
    'rh(?![-:;.,=(")'' ]{0,4}(?:(?:d[-:;.,=(")'' ]{0,4})?(?:pos|neg|[+-] ?ve|[+-](?! ?[a-z0-9]))|factor|typ|d(?![a-z0-9/])))',
    'inh(?![-: ]{0,3}(?:[0-9]+ ?puffs?|puffs?|[0-9/.]+ ?mcg|prn|(?:25|50|100|160|320)/(?:4[.]5|9|50|125|250|500)(?![0-9])))',
    'dots', 'psych[a-z]*', 'schizo[a-z]*', 'bipolar', 'depres[a-z]*', 'mania', 'manic', 'anxiety', 's[sn]ris?',
    'antipsychotic[a-z]*', 'sickle[a-z]*', 'scd', 'sca', 'electrophoresis', 'plwha', 'plwh', '(?:pm|em|m)tct',
    'koch''?s?', 'anti[- ]?koch[a-z'']*', 'akt[0-9]?', 'neuropsych[a-z]*',
    'mental(?:ly)? (?:ill|disorder|health)[a-z]*', 'hb ?s ?(?:beta|β)[a-z]*', 'h[ ./-]{1,2}[il1|][ ./-]{1,2}v',
    'immuno[- ]?deficien[a-z]*', '(?:anti[- ]?)?retrovir[a-z]*', 'cd[- ]?4', 'viral?[- ]?load', 'vl',
    'retro[-: ]{0,3}(?:[+](?: ?ve)?|- ?ve|pos[a-z]*|neg[a-z]*|(?:non[- ]?)?reactive|screen[a-z]*|test[a-z]*|status|clinic)',
    'sero[- ]{0,2}(?:[+](?: ?ve)?|- ?ve)', 'sero[- ]?(?:pos|neg|discordan|concordan|conver)[a-z]*', 'hts', 'htc',
    'vct', 'eid(?![- ](?:el|al|ul)[- ]|[- ](?:holiday|break|mubarak|fitr|adha|kabir))', 'determine', 'uni[- ]?gold',
    'western blot', 'kaposi[a-z'']*', 'cryptococc[a-z]*', 'k['' -]?anjamau',
    'ko[ -]{0,3}g[ -]{0,3}b[ -]{0,3}o[o -]{0,5}gun', 't\. b', '[mx]dr(?:[- ]?tb)?', '(?:dr|ds|rr)[- ]?tb', 'mtb',
    'ltbi', 'tpt', '[136]hp', 'pott''?s(?! johnson)', 'miliary', '[2-5][- ]?fdc', 'e?hrze?', 'rhe', 'ocd', 'ptsd',
    'adhd', 'autis[a-z]*', 'dementia', 'panic (?:disorder|attack)s?', 'low mood', 'delusion[a-z]*', 'ect',
    'hg?b[-:. ]{0,3}[asc] ?[/+]? ?[sc]', 'ha?emoglobinopath[a-z]*', 'vaso[- ]?occlu[a-z]*', 'voc',
    'bone pains? cris[ei]s', 'acute chest syndrome', 'sickling', 'hep[-. ]{0,3}[abcde]',
    '(?:anti[- ]?)?h[ .]?b[ .]?[sce][ .-]?a[gb]', '(?:anti[- ]?)?h[bc]v(?:[- ]?a[bg]|s)?', 'tpha', 'rpr',
    'gonor?rh?[a-z]*', 'gonococc[a-z]*', 'chlamyd[a-z]*', 'trichomon[a-z]*', 'st[id]s?',
    '(?:urethral|vaginal|penile) discharge', 'hpv', 'upt', '(?:beta|b|β)?[- ]?hcg', '(?:primi|multi)?gravid[a-z]*',
    'abort[a-z]*', 'miscarr[a-z]*', 'mva', 'evacuation(?! (?:enema|of (?:bowel|haematoma|abscess|pus)))',
    '(?:in|sub)?fertil[a-z]*',
    'ivf(?![-:; ]{0,3}(?:n/?s|r/?l|d/?s|d5(?! ?(?:et|transfer|embryo|blast))|fluids?|normal|ringer|dextrose|darrow|[0-9.]+ ?(?:%|mls?|l|lit(?:re|er)s?)(?![a-z])))',
    'contracept[a-z]*', 'family planning', 'iuc?d', 'cocp', 'rape[a-z]*',
    'sexual(?:ly)? (?:assault|abuse|violen|violat)[a-z]*', 'defile[a-z]*', 's?gbv',
    'ipv(?! ?[12](?![0-9]{3})(?! ?(?:ep|time|yr|year|x|case|w(?:ee)?k|month|day))|[,/ ]{1,3}(?:opv|penta|pcv|rota|vaccin))', 'fgm', 'alcoholi[a-z]*',
    'cocaine', 'heroin', 'opi(?:oid|ate)s? (?:use|dependen[a-z]*)', 'addict[a-z]*', 'substance (?:use|abuse|misuse)',
    'drug (?:abuse|misuse|dependen[a-z]*)', 'self[- ]?(?:harm|poison|inflict)[a-z]*', 'overdos[a-z]*', 'd4t', 'ddi',
    'taf', 'rtv', 't[ /]b(?! s(?![a-z]))', 'zn stain[a-z]*', 'ziehl[- ]?neelsen', 'ha?emoglobin[-: ]{1,3}[asc]?[sc]',
    'hb[-:. ]{0,3}type[-: ]{1,3}[asc][sc]', 's[sc] (?:disease|pts?|patients?)', '(?:anti[- ]?)?hb[sce]',
    'hsv(?:[- ]?[12])?', 'pid(?![-:# ]{0,3}(?!(?:19|20)[0-9]{2}(?![0-9/-]))[0-9]{3})',
    'anc(?![-: ]{0,3}[0-9]{1,4}(?:[.][0-9]{1,2})? ?(?:x ?10|[*] ?10|10(?![0-9a-z/. -])|10[39] ?/|cells|/(?:ul|mm)))',
    '(?:ante|post)[- ]?natal[a-z]*', 'cyesis', 'ega(?! (?:primary|phc|basic|health|clinic|ward|village|community))',
    'lmp', 'edd', 'ectopic[a-z]*', 'para ?[0-9]{1,2}(?: ?[+]|(?! ?[0-9a-z/-]|[.][0-9]))', 'depo(?![- ]?medrol)',
    '(?:ab|mis)us(?:e|ed|er|ers|ing|ive)', 'ivdus?', 'indian hemp', 'mari[jh]uana', 'dsh', 'mdd', 'bpad',
    'mood disorders?', 'deliri[a-z]*', 'gad', 'hg?b[-:. ]{0,3}s', 'si(?:ckel|cle|kle)[a-z]*', 'pelvic inflam[a-z]*',
    '(?:pre[- ]?)?eclamp[a-z]*', 'pph', 'aph', 'pih', 'gdm', 'p?prom', '(?:ante|post|peri|intra)[- ]?part(?:um|al)',
    'preterm (?:labou?r|deliver[a-z]*|birth)', 'premature rupture', 'ca?es[ae]r[a-z]*', 'lscs', 'svd',
    '(?:booked for|elective|emergency|previous|repeat) c/s', 'still[- ]?birth[a-z]*', 'iufd', 'gestation[a-z]*',
    'ga[-:=. ]{0,4}[0-9]{1,2}(?![0-9]* ?%)', 'fhr', 'fo?etal', 'multip(?:ar(?:a|ous|ity))?',
    'p[0-9]{1,2} ?[+] ?[0-9]', 'trimester', 'molest[a-z]*', 'beaten by(?! rain)',
    'hit by(?! (?:(?:an?|the|another|moving|speeding|commercial|on-?coming|unknown|articulated|heavy|stray) ){0,3}(?:car|vehicle|motor(?:cycle|cyclist|bike|car|ist)?|biker?|okada|keke|tricycle|truck|lorry|bus|trailer|train|taxi|ball|football|falling|stone|bullet|object|cow|tree|machine|plank|door)s?(?![a-z]))',
    '(?:slapped|punched|kicked|strangled|attacked) by(?! (?:(?:an?|the|his|her|their|another|stray|swarm of|neighbou?rs?|neighbou?r''s) ){0,3}(?:cow|bull|goat|ram|sheep|horse|donkey|camel|dog|cat|monkey|snake|animal|bee|wasp|insect|hen|cock)(?:s|es)?(?![a-z]))',
    'assault[a-z]*', 'alcohol(?![- ]?(?:swab|wipe|gel|rub|pad|based|free|spirit))', 'etoh', '(?:meth)?amphetamines?',
    '(?:took|drank|drunk|swallowed|ingested|ingestion of) (?:[a-z0-9]+ ){0,3}(?:poison|pesticide|insecticide|rodenticide|bleach|kerosene|petrol)',
    'sniper', 'exposed (?:infant|baby|babies|child)[a-z]*',
    'hei(?![-: ]{0,3}(?:[3-6] ?(?:ft|feet|'')|(?:1[0-9]{2}|2[0-4][0-9]|[4-9][0-9]|[0-2][.][0-9]+)(?![0-9]|[.][0-9]| ?(?:/|(?:months?|mths?|weeks?|wks?|days?|years?|yrs?|w|d)(?![a-z])))))',
    'dbs', 'pitc', 'msm(?![-: ]{0,3}(?:tab|cap|cream|gel|[0-9]+ ?m?g))', 'fsw', 'sex work[a-z]*',
    'smear[: ]{0,2}(?:[+](?! ?ve)|[+-] ?ve|pos[a-z]*|neg[a-z]*)(?! (?:for )?(?:mps?|malaria|plasmodium)(?! ?(?:[-:=+]|pos|neg|nil|not|,? ?(?:(?:blood|peripheral|thick|thin|and|&|/) ?){0,4}(?:smear|film)))(?![a-z]))',
    'sputum (?:smear[a-z]*|pos[a-z]*|neg[a-z]*|[+-] ?ve|for tb)', 'tar[iy]n fuka', 'hear(?:s|ing)? voices',
    'aro[ ,]{1,3}hosp[a-z]*',
    '(?:refer(?:red|ral)?|ref|transfer(?:red)?|admi(?:tted|ssion)|discharged|seen|treated|follow[- ]?up) (?:to|at|in|from) aro(?!,? (?:ward (?:[0-9]{1,2} )?)?(?:primary|phc|basic|health|clinic|village|community|market|road|street|ajakiri|ayedaade))',
    'chancr[a-z]*', 'lgv', 'candid[aio](?!t|cy)[a-z]*', 'partners? (?:to be )?(?:treat|notif|trac|test)[a-z]*',
    'p/?t[-:=]{0,2} ?(?:[+] ?ve|- ?ve|pos(?:itive)?|neg(?:ative)?)(?! (?:for(?! (?:[0-9]|repeat|review|booking|top(?![a-z])|confirm|gyn|obs(?![a-z])|(?:[a-z]+ )?(?:scan|uss)(?![a-z])))|to (?:the |all )?(?:mps?|malaria|plasmodium|typhoid|widal|m?rdts?|tests?)|on (?:(?:the |malaria )?m?rdts?|treatment|admission|arrival)|(?:mps?|m?rdts?)(?! ?(?:[-:=+]|pos|neg|nil|not|,? ?(?:(?:blood|peripheral|thick|thin|and|&|/) ?){0,4}(?:smear|film))))(?![a-z]))',
    'p/?t ?[+](?! ?(?:ve|(?:[0-9] |(?:his|her|the|both) )?(?:relatives?|relations?|family|husband|wife|mother|father|mum|dad|parents?|brother|sister|son|daughter|child(?:ren)?|carers?|care ?givers?|guardians?|escorts?|inr|a?ptt))(?![a-z]))',
    '(?<![0-9])(?:(?:1[3-9]|2[1-9]|3[0-9]|4[0-2])(?: ?[+] ?[0-6])?|20 ?[+] ?[0-6]) ?/ ?40(?![0-9]| ?(?:mgs?|mm|mm ?hg)(?![a-z0-9]))',
    '(?:(?<![0-9./])|(?:[a-z]+|(?<![0-9]))[./])(?:[4-9]|1[0-2])(?: ?[+] ?[0-6])? ?/ ?40(?![0-9]| ?(?:mgs?|mm|mm ?hg)(?![a-z0-9]))',
    '(?<![0-9])20 ?/ ?40 ?w(?:ee)?ks?', '(?:at|scan) 20 ?/ ?40(?![0-9]| ?(?:mgs?|mm|mm ?hg)(?![a-z0-9]))', 'c[- /.]?sections?',
    'e[ml]cs', 'lochia', 'amenorr[a-z]*', 'missed (?:[a-z]+ )?(?:periods?|menses)', '[a-z]*sperm(?!atic)[a-z]*',
    'semen', 'juna biyu', '(?:il|ab|l)?oyun(?!,? (?:lga|local|kwara|road|federal))',
    'forc(?:ed|ible|ibly) (?:sex[a-z]*|intercourse|penetrat[a-z]*)', 'nai', 'non[- ]?accidental',
    'inject(?:s|ing) drugs?(?! (?:slowly|over [0-9a-z-]+ ?(?:min|sec|hr|hour)))',
    'inject(?:ed drugs?| drugs)(?! (?:slowly|over [0-9a-z-]+ ?(?:min|sec|hr|hour)|(?:into|as|via|through)(?![a-z])))',
    'drug (?:users?|rehab[a-z]*|habit|seeking|screen[a-z]*|dependan[a-z]*)', 'meth(?! ?blue|[.] ?(?:blue|[0-9]|(?:pred(?:n[a-z]*)?|dopa)(?![a-z])))',
    '(?:rehab|rehabilitation) for drugs?', 'rehab cent(?:re|er)s?',
    'hanging(?! (?:drop|drip|scale|in ?situ|and running|well|on (?:drip|stand)|at [0-9])|,? ?[0-9]+ ?(?:dpm|drops|mls?))',
    'hanged(?! (?:up|on (?:a |the )?(?:drip|stand|iv|infusion)|at [0-9][0-9.:]*(?:[ap]m|hrs?)?|and running|in ?situ)(?![a-z]))',
    '(?:found|discovered|attempted|tried) hanging', 'want(?:s|ed)? to die', 'wish(?:es|ed)? to (?:die|be dead)',
    '(?:slit|slash[a-z]*) (?:[a-z]+[.]? ){0,2}wrists?',
    'cuts? (?:[a-z]+ ){0,2}wrists?(?! (?:(?:while )?at work|while (?:cooking|cutting|working|farming|opening|washing|peeling|playing|cleaning|weeding|slicing)|(?:on|by|against) (?:(?:a|an|the|some|broken|sharp|window|rusty|roofing|grinding) ){0,3}(?:glass|louvres?|metal|zinc|machine|nail))(?![a-z]))',
    'rat poison[a-z]*', 'organo[- ]?phosph[a-z]*',
    '(?:intentional|deliberate|op|pesticide|insecticide|drug) (?:self )?(?:poison|ingest|overdos)[a-z]*',
    'hiv(?!e)[a-z]*', '(?:rapid|unigold|statpak|oraquick)(?:hiv|hcv)[a-z]*', 'cd[ ./-]{1,3}4',
    'c[ .-]{1,2}d[ .-]{1,2}4', 'rv(?:i|t|st)', 'r[.-]v[.-](?:i|s|t|st)', 'rv[- ](?:screen[a-z]*|test[a-z]*|status)',
    'retro(?![- ]{0,3}[a-z])', 'retro[- ]{1,3}(?:n/?r|r|ve|pts?|patients?)', 'sero[- ]?status', 'vls',
    'determine(?:h[a-z]*|tb[a-z]*|tp|syph[a-z]*|r)',
    'determined[-:( ]{1,3}(?:(?:non|weak[a-z]*|strong[a-z]*)[- ]?)?(?:reactive|pos[a-z]*|neg[a-z]*|nr|r|[+-] ?ve|results?|1/2|rdt|rapid|test|kit|combo|strip)',
    'ora[- .]?quick', 'uni[.]gold', 'stat[- .]?pac?k', 'double check gold', 'recency', 'cd4[a-z]*',
    'pre[- ]?marital[a-z]*', 'pict', 'heart[- ]to[- ]heart(?! (?:primary|phc|basic|health|hosp))',
    'hct (?:unit|cent(?:re|er)|clinic|counsel[a-z]*|offered)', 'p(?:re|ost)[- ]?exposure', 'dna[- ]?pcr',
    'dried blood spots?', '(?:infants?|bab(?:y|ies))(?:''?s)? pcr', 'early infant diagnosis',
    'who[- ]?(?:clinical )?stage', 'immuno[- ]?(?:compromis|suppress(?:ed|ion))[a-z]*',
    'index (?:(?:case|client|contact) )?testing', 'enhanced adherence', 'eac sessions?', 'cr[- ]?ag(?! of)',
    'crypto(?:coccal)? ?(?:ag|antigen|mening[a-z]*)', 'india ink',
    'p[- ]?24 ?(?:ag|antigen|pos|neg|combo|reactive)[a-z]*',
    'pcp(?!:(?! ?(?:pos|neg|[+-]))| (?:dr|name|facility|code|hosp|provider|refer))', 'pjp', 'pneumocyst[a-z]*', 'ahd',
    '(?:septrin|co-?trimoxazole|ctx) prophyl[a-z]*', 'zdv', 'drv', 'rpv', 'pdtg', 'pald', 'cab[- ]?la',
    'lam[a-z]{0,2}v[a-z]{0,2}din[a-z]?', 'nascp', 'pepfar', 'karya garkuwa[a-z]*', 'mminwu',
    'obiri ?n[a'']{0,2} ?aja', 'ori nchekwa ahu', 'vir(?:al|ologic[a-z]*)[- ](?:suppress|fail|rebound)[a-z]*', 'npep',
    'slim disease', 'anti[- ]?tbs?', 'x-?pert', 'scroful[a-z]*', 'tbm', 'tb ?lam', 'lf[- ]?lam',
    '(?:urine|alere)[- ]?lam', 'lipoarabino[a-z]*', 'ppd', 'igra', 'quanti ?feron', 'heaf', 'line probe',
    'rif(?:ampicin)?[- ]resist[a-z]*', 'bpalm?', 'bdq', 'cfz',
    'contact tracing(?! for (?:lassa|covid|ebola|cholera|measles|mpox|diphtheria))', 'caseat[a-z]*',
    'cold abscess[a-z]*', 'ntblcp', 'lupus vulgaris', 'cutar fuka', 'tarin tibi', 'iko[- ](?:ife|awugbe)',
    'ukwara nta', 'truenat', '(?:r[/ ]h|h[/ ]r)[/ ]z(?:[/ ]e)?', '(?:intensive|continuation) phase',
    'lam[-: ]{1,3}(?:pos[a-z]*|neg[a-z]*|[+] ?ve|- ?ve|test)', 'scz',
    'talk(?:s|ing) to (?:him|her|them|one)?sel(?:f|ves)', 'irrational[a-z]*', 'paranoi[a-z]*', 'persecutory',
    'hypomani[a-z]*', 'elated', 'flight of ideas',
    'see(?:s|ing) things (?:others?|people|nobody|no(?: ?one)?|not|that(?! (?:are|is) (?:far|near|close|small|tiny|distant)(?![a-z])))',
    '(?:poor|no|partial) insight', 'insight[-: ]{1,3}(?:poor|absent|partial|nil)',
    'disorgani[sz]ed (?:speech|thought|behav)[a-z]*', 'sad mood', 'loss of interest', 'pressured? (?:of )?speech',
    'grandios[a-z]*', 'phq(?:[- ]?[29])?', 'hads', 'epds', 'mmse', 'mse',
    'mental(?:ly)?[- ](?:stat(?:e|us) exam[a-z]*|retard[a-z]*|patients?|unstable|challenged|subnormal[a-z]*|case|hospital|impair[a-z]*|behaviou?r[a-z]*|or behaviou?r[a-z]*)',
    'mental, behaviou?ral', 'obsessi[a-z]*', 'compulsi[a-z]*', 'post[- ]?traumatic stress',
    'attention[- ]deficit[a-z]*', 'asperger[a-z'']*', 'intellectual disab[a-z]*',
    'learning (?:disab|difficult)[a-z]*',
    '(?:personality|conduct|conversion|dissociative|adjustment|eating|behaviou?ral) disorders?', 'somatoform',
    'somati[sz]ation', 'hysteri(?:a|cal)', 'alzheimer[a-z'']*', 'nervous breakdown', 'insan(?:e|ity)', 'lunati[a-z]*',
    'anorexia nervosa', 'bulimi[a-z]*', 'cataton[a-z]*', 'neuros[ei]s', 'phobi[a-z]*', 'cbt',
    'cognitive behaviou?r[a-z]*', 'fnph', 'anti[- ]?depress[a-z]*', 'neuroleptic[a-z]*', 'benzodiazepin[a-z]*',
    'hypnotics?', 'mood stabili[sz][a-z]*', 'cpz', 'li[- ]level', 'serum li', 'p[- ]t[- ]s[- ]d',
    'am[iy]t?r[iy]p[a-z]*', 'f[0-9]{2}[.][0-9]', 'hauka', 'tabin hankali', 'arun opolo', 'isi mgbaka', 'craz(?:e|y)',
    'head no correct', 'mental(?:ly)? derang[a-z]*', 'madness', 'talk(?:s|ing) alone', 'hall?uc[a-z]*nat[a-z]*',
    'anhedoni[a-z]*', 'baby blues', '(?:bizarre|abnormal) behaviou?r', 'bromaz', 'diaz ?[0-9]{1,2} ?mg',
    'g[-/ .]?types?', 'geno(?:t[a-z]*)?', 'gen[.:]{0,2} ?(?:aa|as|ac|ss|sc|cc)',
    'phenotype[-: ]{1,3}(?:aa|as|ac|ss|sc|cc)', 'h(?:a?emoglobin|g?b)[- ]?(?:phenotype?s?|typing|variants?|hplc)',
    's[sc] (?:in cris[ei]s|lady|man|boy|girl|male|female|child|adult)', '(?:as|ac) (?:trait|carriers?)',
    'carrier ?[-:] ?(?:as|ac)', 'hg?b[-:. ]{0,3}aa', 'solubility (?:test|screen)[a-z]*',
    's[iy](?:c|k|ck)[a-z]{0,3}[- ]?cells?', 'cicle[- ]?cells?',
    '(?:hyper[- ]?)?(?:ha?emolytic|sequestration|aplastic|painful|infarctive) cris[ei]s', 'dactylit[a-z]*',
    'hand[- ](?:and[- ])?foot syndrome', 'drepanocyt[a-z]*', 'hu [0-9]+ ?mg', 'tcd velocit[a-z]*', 'steady state',
    'known ss', 'thalass[a-z]*', 'proguanil (?:[0-9]+ ?mg )?(?:od|daily|dly)', 'sikila', 'amosanin jini',
    'f?''?oniku ?-?f?''?ola ?-?dide', 's[sc] cris[ei]s', 'gt ?[-:=] ?(?:aa|as|ac|ss|sc|cc)', 'gt (?:aa|ac|ss|sc)',
    'h(?:a?emoglobin|g?b)[- ]?elec[a-z]*', 'bon(?:e|y) cris[ei]s', 'hepat(?!i[ck]|o)[a-z]*',
    'h[ae]?p[a-z]{0,3}tit[iy]s', 'viral hep', 'hep[-. ]{0,3}b[-. ]?[sce][-. ]?(?:a[bg])?', 'h[b8]s[ .-]?a[bgq69]?',
    'h[- ]b[- ]v', '(?:anti[- ]?)?h[ade]v(?:[- ]?(?:a[bg]|ig[gm]|rna))?', 'viral markers', 'hbig',
    'australia[- ]?(?:antigen|ag)', 'sof[/ +-]{1,3}(?:vel|dac|dcv|led|ldv)',
    'peg[- ]?(?:ylated )?(?:ifn|interferon|intron)[a-z]*', 'ciwon hanta', 'jedo ?jedo',
    'surface (?:antigen|antibod[a-z]*|ag|ab)', 'aust[.]? ?(?:antigen|ag)', 'vdrls?', 'vdr[i1]', 'treponem[a-z]*',
    'pallidum', 'fta[- ]?abs', 'tp[- .]?pa', 'syph[a-z]*', 's[iy](?:ph|f)[iy]l[a-z]*', 'gnid',
    'intracellular diplococc[a-z]*', 'gono', 'ct/ng', 'ng/ct', 'urethritis', 'cervicitis', 'k?c?lamyd[a-z]*',
    'clamid[a-z]*', '(?:c[ .]{0,2})?trachomatis', 't[ .]{0,2}vaginalis', 'tr?icomon[a-z]*',
    'tv[-: ]{0,3}(?:seen|[+]|pos[a-z]*|neg[a-z]*|nil|ag)', '(?:for|positive for) tv', 'sexually[- ]transmi[a-z]*',
    'vener(?!ab|at)[a-z]*', 'vd[.]? screen[a-z]*', 'tv wet (?:mount|prep)', 'wet (?:mount|prep) (?:for tv|[(]hvs)',
    '(?:ano)?(?:genital|penile|vulval?r?|vaginal|perianal)[- ](?:warts?|herpes|ulcers?|sores?|discharge|blisters?|d/c)',
    'gud', 'herpes genitalis', 'condylom[a-z]*', 'donovanosis', 'granuloma inguinale', 'buboe?s',
    '(?:inguinal|groin) bubo', 'salpingitis', 'tubo-?ovarian abscess[a-z]*',
    'discharge (?:p/?v|per (?:vagin|urethr)[a-z]*|from (?:the )?(?:penis|vagina|urethra))',
    '(?:p/?v|vag[.]?|urethral|penile) (?:d/c|discharge)', 'urethral (?:swabs?|smears?)',
    '(?:warts?|ulcers?|sores?|discharge|blisters?) (?:on|from|in|over) (?:the |her |his )?(?:penis|vulva|vagina|genital[a-z]*|labia|glans|scrotum|anus)',
    'treat (?:the )?partner', 'sexual partners?', 'unprotected (?:sex[a-z]*|intercourse|s/?i)', 'upsi',
    'toilet infection', 'pubic lice', 'ciwon sanyi', 'atosi', 'tunjere', 'gc (?:culture|infection|rx|treat)[a-z]*',
    'pus (?:from|per) (?:the |his )?(?:penis|urethra)', 'preg(?!ab|nen)[a-z]*', 'pr[ae]g?n?[ae]n?cy[a-z]*',
    'g ?[0-9]{1,2}[ ,/]{0,2}p ?[0-9]{1,2}[a-z0-9]*', 'g(?:i{1,3}|iv|vi{0,3})p(?:o|0|i{1,3}|iv|vi{0,3})',
    'p[0-9]{1,2}a[0-9]{1,2}', '(?:nulli|secundi|grand ?multi|primi)(?:p|par|grav)[a-z]*',
    'ga by (?:scan|dates|lmp|uss)', 'p/?t ?[(]urine', '(?:serum|urine)(?: for)? p/?t',
    'sfh[-:= ]{0,3}[0-9]{1,2} ?(?:cm|w|/)[a-z]*', 'fh[ht]', 'fo?etus(?:es)?(?! or newborn)',
    'fund(?:al|us) (?:height|ht)', '(?:pres|presentation)[-: ]{1,3}ceph[a-z]*', 'cephalic presentation', 'breech',
    'quickening', 'unbooked', 'booking ?(?:visit|bloods?|labs?|tests?|profile|bp|weight)',
    'booked (?:at|@) ?[0-9]{1,2}', 'labou?r(?! (?:party|union|congress|day|camp|office|abasawa)(?![a-z]))',
    '(?:cx|cervix|os)[-:= ]{0,3}[0-9]{1,2} ?cm', '(?:fully|cx|cervix) effaced', 'srom',
    'ruptured? (?:of )?(?:the )?(?:membranes?|uterus)', 'liquor', '(?:oligo|poly)[- ]?hydramnios',
    'chorio[- ]?amnion[a-z]*', 'iptp?', 'pre[- ]?natal[a-z]*', 'peri[- ]?natal[a-z]*',
    'obstetric (?:scan|hist|exam|uss|ultra|panel|profile|compl|emerg|patient)[a-z]*', 'obs (?:scan|uss|hx|history)',
    'sl?iu[fpg]', 'iup', 'intra[- ]?uterine', 'efw', 'bpd',
    'afi(?![-: ]{0,3}[0-9]+ ?/ ?(?:7|12|52)(?![0-9]))[-: ]{0,3}[0-9]', 'amnio[a-z]*', 'placenta[a-z]*',
    'abruptio[a-z]*', 'ctg', 'biophysical profile', 'cord (?:prolapse|round)', 'nuchal cord', 'hyperemesis', 'heg',
    'hellp', 'mgso4 (?:loading|maintenance)', 'nsvd',
    '(?:vaginal|vacuum|forceps|instrumental|assisted|breech|normal|post|abdominal)[- ]?deliver[a-z]*(?! of (?:drug|goods|item))',
    'delivered of', 'live (?:male|female|baby|birth)[a-z]*',
    '[0-9]{1,2} ?w(?:ee)?ks? (?:by (?:dates|lmp|scan|uss)|size)', 'apgar[a-z]*', 'e[ml]?lscs',
    '(?:post|prev(?:ious)?[.]?|emergency|elective) ?c[/.]?s', 'c/?s x ?[0-9](?! (?:sample|spec|bottle|day))',
    'c[ae]{1,3}s[ae]{1,2}r[aei]{1,3}ns?', 'episiotom[a-z]*', 'perineal tears?', 'vbac', 'iol at', 'partogra[a-z]*',
    'puerper[a-z]*', 'pnc', 'iugr', '[mf]sb', 'post[- ]?dates', 'anti[- ]d (?:ig|given|inj|immuno|prophyl)[a-z]*',
    '(?:missed|threatened|incomplete|inevitable|septic|induced) ab', '(?:previous|prior|[0-9]) tops?',
    'top (?:x ?[0-9]|at [0-9]{1,2} ?w[a-z]*)', 'termination x ?[0-9]', 'd ?& ?c', 'd and c (?:x|done|[0-9])',
    'curett?age', 'erpc', 'rpocs?', 'products of conception', 'blighted', 'anembryonic', 'embryo[a-z]*',
    'hydatidiform', 'nipt', '(?:urine|serum)hcg', 'papp-?a', '(?:triple|quad(?:ruple)?) (?:test|screen)',
    'malpresentation', '[0-9] ?(?:months?|/12) (?:gone|pregnant)', 'expectant mother', 'still[- ]?born[a-z]*',
    'cervical dilat[a-z]*', 'cx os', 'cephalo[- ]?pelvic',
    'c/?s (?:on account|o/a|for (?:cpd|fo?etal|fail|breech|prev))[a-z]*',
    '(?:had|by|via|through) c/?s(?! (?:done|result|sent))', 'edc[-: ]{0,3}[0-9]{1,2}/', 'yolk sac',
    'morning sickness', '(?:p/?v|vaginal|per vagin[a-z]*) bleed[a-z]*', 'bleed[a-z]* (?:p/?v|per vagin[a-z]*)',
    '(?:wants?|requests?|requesting|had) top(?![- ]?up)', 'ttc', 'conceiv[a-z]*',
    '(?:assisted|natural|spontaneous|delayed|desir[a-z]*|for|of|in|no|since|before|after) conception',
    'pre[- ]?conception[a-z]*', 'seminal', 'sfa', 'hsg', 'hysterosalping[a-z]*',
    'tubal (?:block|occlu|paten|factor|ligat)[a-z]*', 'follic[a-z]* (?:track|stud)[a-z]*', 'ovulat[a-z]*', 'pcos',
    'iui', 'icsi', 'clomi[a-z]*', '(?:chorio)?gonadotro[a-z]*', 'progest[a-z]*', 'miso',
    'fp(?::| (?:client|method|commod|counsel|clinic|unit|card)[a-z]*)', 'f/p', 'child[- ]spacing', 'dmpa',
    'copper[- ]?t', 'cu[- ]t', 'ius', 'coil (?:in situ|insert|remov|thread|check)[a-z]*',
    'ocps? (?:x|for|use|[0-9])[a-z]*', '(?:on|takes|taking|stopped|started) ocps?', 'combination[- ]?3',
    '(?:emergency|morning[- ]after) pills?', 'condoms?', 'btl done', '(?:for|post|had) btl', 'vasectom[a-z]*',
    'birth control', '(?:get|carry|carrying|commot|remove|removed) belle', '(?:mai|zubar da) ciki', '(?:di|afo) ime',
    'cocs', 'sarc', 'violence', 'mirabel cent(?:re|er)', 'non[- ]?consen[a-z]*', 'carnal[a-z]*', 'coerced?',
    'inappropriate(?:ly)? touch[a-z]*', 'touched inappropriately', 'incest[a-z]*', 'hymen[a-z]*',
    'forensic (?:swab|sample|exam|medical|nurs|evid)[a-z]*', '(?:wife|spousal|spouse|domestic) batter[a-z]*',
    'battered',
    '(?:slapped|punched|kicked|strangled|choked|beaten|beat|hit|pushed|stabbed|burnt|bitten|attacked|attack) (?:[a-z0-9]+ ){0,4}by (?:(?:her|his|ex)[- ]?)?(?:husband|(?:co-?)?wife|spouse|partner|boyfriend|girlfriend|step ?(?:mother|father)|in-?laws?)',
    '(?:husband|wife|spouse|partner|boyfriend) (?:beats?|has beaten|hits?|slaps?|slapped|punche[sd]|kick(?:s|ed)|dey beat|batters)',
    'child neglect', 'maltreat[a-z]*', 'female (?:genital )?(?:circumcis|mutilat|cutting)[a-z]*',
    'genital (?:mutilat|cutting)[a-z]*', 'traffick(?:ed|ers?)', '(?:human|sex|child) traffick[a-z]*', 'sodom[a-z]*',
    'anal penetrat[a-z]*', 'dv (?:case|survivor|desk)', 'sexual(?:ly)?[- ](?:harass|exploit|coerc|touch)[a-z]*',
    'harassed sexually', 'fyade', 'ifipabanilopo', 'idina n''? ?ike', 'forced marriage', 'neglected child',
    'circumci[sz]ed (?:female|woman|girl)', 'alch[a-z]*',
    '(?:heavy|chronic|binge|occasional|social|problem|habitual) drink(?:er|ers|ing)',
    'drinks? (?:heavily|gin|beer|stout|[0-9]+ (?:bottles?|shots?|sachets?|cans?)(?! of (?:pure )?(?:water|malt|coke|juice|milk|soft)))',
    'bottles? of (?:beer|stout|gin|spirits?|wine)', 'drunk(?:ard|en)?[a-z]*',
    'ogogoro(?! (?:primary|phc|basic|health|clinic|ward|village|community))', 'paraga', 'burukutu', 'local gin',
    'shan giya', 'ald', 'dts', 'wernicke[a-z'']*', 'korsakof[a-z]*', 'cage(?: score)?[: ]{1,2}[0-4]',
    'audit(?:-c)?(?: score)?[: ]{1,2}[0-9]{1,2}(?![0-9a-z])', 'aud', 'p?sud', 'weed',
    'smok(?:es?|ing|ed) (?:igbo|loud|skunk|colorado|kush|ganja|meth)', 'igbo smok[a-z]*', 'wee[- ]?wee', 'wiwi', 'skunk',
    'loud and colorado', 'ganja(?! (?:primary|phc|basic|health|clinic|ward|village|community))', 'thc',
    'cann?abi[a-z]*', 'mkpuru ?mmiri',
    '(?:tramadol|codeine|pentazocine|pethidine|morphine|fortwin|opi(?:oid|ate)s?|nicotine|tobacco|benzo[a-z]*) (?:depend|addict|withdraw|crav|seek|user)[a-z]*',
    'depend(?:ent|ant|ence) on (?:tramadol|codeine|pentazocine|pethidine|morphine|opi[a-z]*|drugs|alcohol|cannabis)',
    '(?:ab|mis)uses', 'substance[- ](?:induced|related)', 'ndlea',
    'get(?:s|ting)? high(?! (?:fever|bp|blood|temp[a-z]*|sugars?|glucose|readings?|grade|risk|after (?:meals?|food|eating))(?![a-z]))',
    'detox[a-z]*', '(?:iv|intravenous) drug (?:us|ab|mis)[a-z]*', 'pw[iu]ds?', 'idus',
    '(?:an|known|active|current|ex|hx of|h/o) idu', 'uds',
    '(?:opiates?|thc|cannabis|cocaine|benzo[a-z]*) (?:test|screen)[a-z]*', 'urine (?:drug|tox)[a-z]*',
    'toxicolog[a-z]*', 'intoxicat[a-z]*', 'sniff(?:s|ing|ed)? (?:glue|petrol|solution|gum)', 'shaye[- ]?shaye',
    'withdraw[a-z]* (?:symptoms?|seizures?|syndrome)', 'hard drugs?',
    'poly[- ]?(?:drug|substance) (?:use|abuse|misuse|user)[a-z]*', '(?:para ?)?s[ui]{1,2}cid[a-z]*', 'si/hi',
    'self[- ]?(?:inflict|injur|mutilat|immolat|hang|cut)[a-z]*', 'snipper', 'ddvp', 'dichlorvos', 'ota ?pia ?pia',
    'gammalin[a-z]*', 'paraquat', '(?:poisoning|ingestion)[-,:( ]{1,3}(?:intent|deliber)[a-z]*',
    '(?:drank|drunk|swallowed|ingested) (?:[a-z]+ ){0,2}(?:izal|hypo|jik|harpic|detergent|battery|kerosene|acid)',
    '(?:took|swallowed|ingested) [1-9][0-9] (?:tab|cap|pill)[a-z]*', 'over[- ]dos[a-z]*',
    'hang(?:ed)? (?:him|her|them|my)sel(?:f|ves)',
    '(?:kill|killed|killing|harm|harmed|harming|hurt|hurting|poisoned?|stabbed) (?:him|her|them|my)sel(?:f|ves)',
    'end(?:ing)? (?:his|her|my|their) (?:own )?life', 'death wish(?:es)?', 'life (?:is )?(?:not|no longer) worth',
    'tired of (?:life|living)', 'end it all',
    'jumped (?:off|from|into) (?:a |the )?(?:bridge|lagoon|balcony|roof|building|well|[0-9][a-z]{0,2} (?:floor|store?y))',
    'kashe kan(?:sa|ta)', 'igbu onwe', 'rat killer', 'od of (?:pcm|paracetamol|panadol|tabs?|tablets|pills?|drugs?)',
    'took (?:many|several|plenty|a lot of|handful of) (?:tab|pill|cap|drug|med)[a-z]*',
    'thoughts? of (?:death|dying|ending)', 'no (?:wish|desire|will) to live',
    '(?:not|no longer) want(?:s|ed)? to live',
    '(?:anti[- ]?)?cann?[cs]{1,2}[ae]r[a-z]*',
    'ca[.:/-]{0,2} ?(?:[(]?(?:of|in|the|l|r|lt|rt|left|right|b/l|urinary|small|large|head of)[)]? )*(?:breast|brst|cx|cvx|cervi[a-z]*|prost[a-z]*|colon|colorect[a-z]*|sigmoid|caecum|cecum|ascending|descending|rect[a-z]*|anal|anus|ano-?rect[a-z]*|bowel|stomach|gastric|duoden[a-z]*|liver|hepatic|biliary|bile|ampulla|lungs?|bronch[a-z]*|ovar[a-z]*|panc[a-z]*|bladder|kidney|renal|o?esoph[a-z]*|thyroid|laryn[a-z]*|(?:naso|oro|hypo)?phar[a-z]*|nasoph[a-z]*|tongue|lips?|palate|cheek|buccal|maxill[a-z]*|antrum|jaw|penis|penile|testi[a-z]*|scrot[a-z]*|vulva[a-z]*|vagin[a-z]*|endomet[a-z]*|uter[a-z]*|corpus|gall ?bladder|gb|ub|tonsil|parotid|skin|scalp|mouth|oral|eye|conjunctiva|bone|brain|head|[?] ?primary|unknown primary)(?! (?:function|enzyme|profile|panel|snip|scrap|glucose)[a-z]*)',
    '(?:breast|brst|br|cervical|cx|prost(?:r)?at(?:e|ic)|gastric|stomach|colon(?:ic)?|rectal|anal|colorectal|rectosigmoid|bladder|thyroid|tongue|oral|skin|renal|cell|ductal|ovarian|lung|hepatocellular|hepatic|pancreatic|laryngeal|o?esophageal|endometrial|vulval|penile|nasopharyngeal) ca(?! ?[:=0-9])',
    'ca[ -]{0,2}(?:125|15[-. ]?3|19[-. ]?9|27[.]29|72[-.]4)(?![0-9])', '[a-z]*carcin[a-z]*',
    '(?:adeno|chorio|cholangio)[- ]?ca', 'hepatoma[a-z]*', 'hcc', 'n?sclc', '[bs]cc', 'dcis',
    'cin[ -]?(?:[1-3]|i{1,3})(?![0-9/])',
    '(?:pre)?malig(?:nan[a-z]*)?(?! (?:hypertens|htn|hyperth|hyperpyr|malaria|tertian|otitis))',
    '(?:anti[- ]?)?neoplas[a-z]*', 'tumou?r[a-z]*(?! necro)', 'oncolog[a-z]*', 'onco', 'metasta[a-z]*',
    '(?:liver|lung|bone|brain|spin(?:e|al)|hepatic|pulmonary|nodal|distant|skeletal) mets?', '[a-z]*lymphoma[a-z]*',
    'leu[kc]a?emi[a-z]*', '[a-z]*sarcoma[a-z]*', '[a-z]*myeloma[a-z]*', 'melanoma[a-z]*', '[a-z]*blastoma[a-z]*',
    '[a-z]*gliomas?',
    '(?:astrocytom|meningiom|seminom|teratom|craniopharyngiom|mesotheliom|insulinom|thymom|ph?a?eochromocytom)a[a-z]*',
    'burkitt[a-z'']*', '(?:non[- ]?)?hodgkin(?:''?s)?', 'nhl', '[ac]ml', 'cll', 'myelodysplas[a-z]*',
    'myelofibro[a-z]*', 'polycyth[a-z]* (?:rubra )?vera', 'chemo(?:[- ]?rad[a-z]*|port|[- ]?thera?p[a-z]*)?',
    'radio[- ]?therap[a-z]*', 'brachytherap[a-z]*',
    '(?:radiation (?:therapy|treatment|oncology|done|at)|(?:on|had|for) radiations?)', 'mastectom[a-z]*',
    'lumpectom[a-z]*', 'orchid?ectom[a-z]*', 'breast (?:lump|mass|nodule|biops|ulcer|lesion)[a-z]*',
    '(?:lump|mass|nodule|growth|swelling)s? (?:[(]?(?:in|on|of|the|her|his|my|l|r|lt|rt|left|right)[)]? ){0,4}breasts?',
    'peau d(?:e|'')? ?orange', 'mamm?ogra[a-z]*', '(?:bi|pi)[- ]?rads?', 'gleason[a-z'']*',
    'pap(?:anicolaou)?''?s?[-. ]{0,2}(?:smear|test)[a-z]*', 'vili',
    'via[: ]{1,2}(?:[+-] ?ve|pos[a-z]*|neg[a-z]*|test|screen[a-z]*)', 'colposcop[a-z]*', 'll?etz',
    'leep(?! (?:primary|phc|basic|health|clinic|ward|village|community))', 'cervical (?:screen|smear|cytol)[a-z]*',
    'biops[a-z]*', 'histo(?:(?:log|path)[a-z]*)?', 'fna[bc]?', 'cytolog[a-z]*',
    'marrow (?:asp|biops|exam|transpl)[a-z]*', '[tf]?psa', 'prostat(?:e|ic)[- ]{0,3}specific', 'cea',
    'afp(?! (?:surveil|case|investig|polio|cholera|report|stool))', 'alpha[- ]?fo?eto[- ]?protein[a-z]*',
    'bence[- ]?jones', 'palliat[a-z]*', 'hospice', 'terminal(?:ly)? ill[a-z]*', '(?<![0-9])5[- ]?fu', 'mtx',
    'r[- ]?chop', 'chop (?:chemo[a-z]*|regimen|protocol|cycles?|x ?[0-9]|c ?[0-9]|#)',
    '(?:folfox|folfiri|folfirinox|capox|xelox|abvd|beacopp|cmf)',
    '[cpy]{0,2}t[0-4][a-d]?(?: ?n[0-3x][a-c]? ?m[01x]|n[0-3x][a-c]?)', 'figo',
    '(?:stage|stg) (?:i{1,3}|iv|[1-4])[abc]? (?:ca|disease|breast|cervi[a-z]*|prost[a-z]*)', 'fungating',
    'suspicious (?:mass|lesion|lump|node|nodule)[a-z]*', 'space[- ]?occupying', 'icsol',
    '[a-z]{3,}(?:tinib|ciclib|parib|rubicin|taxel|plas?tin)', 'jejere',
    '(?:ciwon|cutar) (?:dajin?|kansar?|sankarar?)', 'sankarar (?:mama|nono|jini|mahaifa)', 'oria kansa',
    'ca ?c(?:v|er)?x', 'mets? (?:to|in) (?:the )?(?:bones?|liver|lungs?|brain|spine|nodes?)',
    '(?:multiple|widespread|extensive|no|nil|for) mets(?! ?[0-9])', 'secondaries', 'secondary deposits?',
    'bx(?! of [0-9])', 'tru[- ]?cut', '(?:immuno[- ]?histo[a-z]*|ihc)', 'fine[- ]?needle[a-z]*', '[hl]g?sil',
    'asc-?us', 'aceto-?white', 'visual inspection with acetic', 'cervical (?:dysplas|intraepith)[a-z]*',
    'radical (?:hyster|prostat|nephrec|cystec|vulvec)[a-z]*', 'mrm', 'modified radical', 'wide local excision',
    'axillary (?:clearance|node dissection)', 'sentinel (?:lymph )?nodes?', 'her-?2(?:[/ ]{0,2}neu)?',
    'her 2[/ ]{0,2}(?:neu|pos[a-z]*|neg[a-z]*|[+-]ve|status)', 'er ?/ ?pr', 'triple[- ]neg[a-z]*', 'tnbc',
    'ema[-/ ]?co', '(?:bep|caf|fac|fec|tac|cvp|copp|cop|flot|vac|mac) (?:regimen|protocol|chemo[a-z]*)',
    '(?:cis|carbo|oxali)[- ]?plat[a-z]*', 'cyclophos[a-z]*', 'anastra?zol[a-z]*', 'zol[ae]n?dron[a-z]*',
    'tamox[iy]?(?:f|ph)[a-z]*', 'femara', 'honvan', 'androcur', 'cyproterone[a-z]*', 'g-?csf', 'xrt', 'ebrt',
    'linac', 'tele-?therapy', '(?:in )?[0-9]+ ?(?:fractions?|#) (?:of )?(?:rt|radi)[a-z]*',
    'rt [0-9]+ ?(?:fractions?|#|gy)', '[0-9]+ ?gy', 'onc[.]? (?:clinic|unit|ward|review|dept|team)',
    '(?:rad|med|medical|clinical|surg|surgical|gynae|paed|ha?em|ha?emato)[. -]{0,2}onc[a-z]*',
    'prostr?ate? (?:specific )?antigen', 'bcr[-/ ]?abl', 'blast (?:cells?|crisis)', '[0-9]+ ?% blasts',
    'bone marrow', 'all (?:in remission|on maintenance)', 'pre-?b all', 'dlbcl', 'plasma ?cytoma',
    'para-?protein[a-z]*', 'wilm''?s''?', 'ewing''?s', 'marjolin[a-z'']*',
    'paget''?s? disease of (?:the )?(?:nipple|breast)',
    '(?:intracranial|intra-cranial|brain|cerebral|nasopharyngeal) (?:sol|mass|lesion)[a-z]*',
    'sol (?:in |of )?(?:the )?(?:brain|liver|lung)', '[a-z]*adenoma[a-z]*', 'prolactinoma[a-z]*', 'phyll[a-z]des',
    'nipple (?:retract|invers)[a-z]*', 'retracted nipple', 'kansar (?:mama|nono|mahaifa|jini|huhu|hanta)',
    'dajin (?:mama|nono|mahaifa)', 'genetic[a-z]*', 'heredit[a-z]*', 'inherit[a-z]*', 'familial',
    'consanguin[a-z]*', 'congenital[a-z]*', 'inborn error[a-z]*', 'birth defects?', 'trisom[a-z]*',
    'chromosom[a-z]*', 'karyotyp[a-z]*',
    '(?:down|turner|edward|patau|noonan|angelman|klinefelter|marfan|lynch|li[- ]fraumeni|alport)(?:''?s)? (?:syndrome|synd|sy)',
    'mongol(?:ism|oid)', 'klinefelter[a-z'']*', 'marfan[a-z'']*', 'fragile[- ]x', 'prader[- ]willi',
    'huntington''?s? (?:disease|chorea)', 'wilson''?s? disease', 'ha?emophilia(?:c|cs)?', 'von ?willebrand[a-z'']*',
    'vwd', 'factor (?:viii|ix|8|9)', 'g[- ]?6[- ]?p[- ]?d[a-z]*', 'glucose[- ]6[- ]phos[a-z]*', 'favism',
    'spherocyt[a-z]*', 'cystic fibrosis', 'phenylketonuria', 'pku', 'galactosa?emia', 'ha?emochromatosis',
    'porphyri[a-z]*', 'gaucher[a-z'']*', 'tay[- ]sachs', 'albin(?:o|os|ism)', 'achondroplas[a-z]*', 'dwarfism',
    'osteogenesis imperfecta', 'ehlers[- ]?danlos', '(?:muscular|myotonic) dystroph[a-z]*', 'duchenne[a-z'']*',
    'spinal muscular atrophy', 'neurofibromatos[a-z]*', 'nf[- ]?[12]', 'tuberous sclerosis', 'retinitis pigmentosa',
    'polycystic kid[a-z]*', '(?:a[dr]?|ad|ar)?pc?kd', 'xeroderma', 'friedreich[a-z'']*', 'charcot[- ]marie',
    '(?:x|sex)[- ]linked', 'autosomal', 'brca[- ]?[12]?', 'mutat[a-z]*',
    'genes? (?:test|therap|mutat|defect|analys|panel|xpert sickle)[a-z]*', 'genom[a-z]*',
    'dna[: ]{1,2}(?:test|analys|result|profil|sequenc|match)[a-z]*',
    'paternity (?:test|dispute|result|issue)[a-z]*', '(?:dna|disputed|dna for) paternity',
    'carrier (?:status|test|screen|state)[a-z]*', 'dysmorph[a-z]*', 'syndromic', 'ambiguous genitalia',
    'intersex[a-z]*', 'f[./ ]{0,2}m?[./ ]{0,2}hx', 'f/?m?h[.]? ?[:=-]{1,2} ?[a-z]*',
    'f[&/ ]{0,2}m?[&/ ]{0,2}s[&/ ]{0,2}hx',
    'fam[a-z]{0,5}[.,:&/ -]{1,3}(?:(?:and|&|/|medical|med|social|soc|health|drug|past)[.&/ -]{1,3}){0,4}(?:hx|h/o|hist[a-z]*|background|illness[a-z]*|diseases?|traits?)',
    'family members? (?:(?:with|who|has|have|had|is|are|also|both|a|an|the|known|same|similar) )*(?:dm|htn|hypertens[a-z]*|diabet[a-z]*|asthma[a-z]*|strokes?|cva|scd|epilep[a-z]*|illness[a-z]*|diseases?|conditions?|complaints?|affected|sick|died|suffer[a-z]*|diagnos[a-z]*)',
    '(?:runs?|running|hx|history|h/o|common|known) in (?:the |her |his |their )?family',
    '(?:mother|father|mum|dad|brother|sister|sibling|twin|parent|uncle|aunt|cousin|grand ?(?:mother|father|parent|ma|pa))s?(?: ?[:=,-]{1,2})? (?:(?:is|was|are|were|has|have|had|both|also|a|an|the|known|k/c|kc|khx|late|with|who|on|suffer(?:s|ed)? from) ){0,5}(?:diabet[a-z]*|hypertens[a-z]*|k?dm|kht|k?htn|asthma[a-z]*|strokes?|cva|ckd|(?:kidney|heart|renal|liver) (?:disease|failure|problem)|(?:similar|same) (?:illness|condition|complaint|problem|disease|history)[a-z]*)',
    '(?:mother|father|mum|dad|brother|sister|sibling|twin|parent|uncle|aunt|cousin|grand ?(?:mother|father|parent|ma|pa))s? (?:[a-z]+ )?(?:died|dead|deceased)(?: [a-z0-9]+){0,3} (?:of|from|due to|following|after) [a-z]*',
    '(?:first|1st|second|2nd) cousins?', 'cousin marriage', 'arun idile', '(?:ciwon|cutar) (?:na )?gado', 'famhx',
    '(?:f/h|fh) ?(?:nil|nad|none|of|[+] ?ve|- ?ve|[+]|pos[a-z]*|neg[a-z]*|not|htn|dm|hypertens[a-z]*|diabet[a-z]*|asthma[a-z]*|sig[a-z]*|unremark[a-z]*)',
    '(?:no|nil|[+] ?ve|pos[a-z]*|neg[a-z]*|strong|known) f/?h', 'f/h/o',
    '(?:htn|dm|hypertens[a-z]*|diabet[a-z]*|asthma[a-z]*|atopy|scd|strokes?|cva|cancer|illness|diseases?|complaints?|condition|problem) in (?:the |her |his |their |both )?(?:family|parents?|siblings?)',
    'pedigree', 'genogram', 'down(?:''s|s)? (?:syn(?:d[a-z]{0,4})?|baby|child|pt|patient|phenotype|facies)',
    'down''s', '4[5-8][, ]{0,2}x[xyo]{1,3}', '(?:wilson|huntington|christmas)''?s? (?:dx|dz|disease)',
    'neurofibrom[a-z]*', 'fanconi[a-z'']*', 'vwf', 'g6dp', '(?:arun|aisan) (?:idile|iran|ajogunba|abinibi)',
    '(?:anti[- ]?)?epil[ei]p[a-z]*', 's(?:ei|ie|e)[sz]i?ures?', 'seizing', '(?:anti[- ]?)?convuls[a-z]*',
    '(?:post|inter)?[- ]?ictal', 'tonic[- /]{0,3}clonic', 'gtcs',
    'gtc (?:seiz|sz|conv|fit|epil|attack|x ?[0-9])[a-z]*', '(?:h/o|hx of|known) gtc', 'myoclon[a-z]*',
    'grand[- ]?mal', 'petit[- ]?mal', 'absence attacks?', 'todd''?s? pa[rl][a-z]*', 'eeg',
    'electro[- ]?encephalo[a-z]*',
    '(?:aeds|(?:on|started|start|commence|commenced|continue|stopped|stop|defaulted|not on|his|her|no|nil|current|dose of) aed|aed (?:levels?|compliance|dose))',
    '(?:had|has|having|have|h/o|hx of|history of|c/o|of|multiple|recurrent|several|frequent|nocturnal|febrile|further|more|[0-9]+x?) fits',
    'no fits', 'fits? (?:x ?[0-9]|since|disorder|attacks?|episodes?|last (?:night|week|month|year))',
    'had (?:a|an|another|one|first) (?:epileptic |single )?fit',
    'fitting (?:child|baby|episodes?|attacks?|x ?[0-9]|since|on arrival|actively|now|again|at home)',
    '(?:was|is|still|been|started|stopped|actively|child|baby|pt|patient) fitting(?! (?:well|snug|proper|him|her|in))',
    'jerking', 'jerky movements?',
    '(?:up[- ]?(?:ward )?roll(?:ed|ing)(?: of)?|rolling(?: up)?(?: of)?) (?:the |both |his |her )?eye(?:s|balls?)?',
    '(?:foam|froth)(?:ing|s|ed|y)? (?:at|from|in|dey) (?:the |his |her )?mouth', 'phen(?:o|or|ol) ?ba?r?b[a-z]*',
    'lev[a-z]*racetam', 'phen[iy]to[iy]n[a-z]*', 'luminal [0-9]+ ?m?g?', 'cbz', 'vpa', 'warapa',
    'far?fa[dƀ-ʯ]iy{0,2}a', 'oria akw?ukwu', 'aisan giri',
    '[?+]? ?fits(?! (?:well|snugly|properly|perfectly|tightly|loosely|comfortably|nicely|ok|good|him|her|his|the|in|into|criteria|all)(?![a-z])(?! contr))',
    '(?:last|previous|prior|nil|episodes? of|attacks? of|[0-9]+|had|another|eclamptic|epileptic|focal|febrile) fit(?! (?:for|and|to|note|cert|test|well)[a-z]*)',
    'no fit(?! ?[a-z])', 'fit[- ](?:free|charts?|frequen[a-z]*|lasted|lasting)', 'fitted (?:x ?[0-9]|twice|thrice)',
    '(?:child|baby|pt|patient) fitted(?! (?:with|for|w/)[a-z]*)',
    '(?:c/o|brought in|came in|noted|h/o|hx of|history of) fitting(?! (?:well|shoes|glasses|lens|denture)[a-z]*)',
    'szs?(?![: ]{0,2}[0-9])', '(?:feb|febrile|h/o|hx of|no|nil|multiple|recurrent|had|c/o)[.]? conv',
    'conv[.]? x ?[0-9]', 'infantile spasms?', 'lennox[- ]?gastaut', 'jacksonian', 'salaam attacks?',
    'drop attacks?', 'eyes? rolling', 'tongue[- ]bit[a-z]*', 'bit(?:ten|ing)? (?:his |her |the )?tongue',
    'phenob[a-z]*', 'pheno [0-9]+ ?mg', 'pht [0-9]+ ?mg', 'carba [0-9]+ ?mg', 'carba(?:maz|zep)[a-z]*',
    'sod[.]? val[a-z]*', 'depak[a-z]*', 'epival', 'valparin', 'lamictal', 'kepp?r+a', 'zeptol',
    '(?:giri mu|ni giri|giri x ?[0-9])', 'erectile[a-z]*', 'erections?', 'impoten[a-z]*',
    'sex(?:ual)?(?:ly)? (?:dysf|function|weak|perform|inadequ|satisf|debil|drive|desire|arous|problem|difficult|urge|enhanc|stimul|stamina|therap)[a-z]*',
    '[a-z]*ejac[a-z]*', 'libido', 'peyronie[a-z'']*', 'an?orgasm[a-z]*', 'orgasm[a-z]*',
    '(?:weak|small|bent|curved) penis', 'manhood',
    '(?:penis|penile) (?:weak|dysfunc|implant|prosthe|pump|inject|doppler|curv|fract|enlarg)[a-z]*',
    'pde[- ]?5[a-z]*', 'iief(?:-?5)?', 'hypogonad[a-z]*', 'androlog[a-z]*', '[a-z]+denafil[a-z]*',
    'aphrodisiac[a-z]*',
    '(?:c/o|known|dx|diagnosis|diagnosed|chronic|severe|mild|has|dm with|treat[a-z]*|drugs? for) ed(?! (?:visit|dept|department|attend|review|physician|doctor|nurse|admission|staff|team|triage|protocol|consultant|registrar|reg|card|follow|first)[a-z]*)',
    'ed (?:x ?[0-9]+ ?(?:/12|yr|year|month)[a-z]*|2 ?[°o]|2[a-z]{0,2} to (?:dm|diab|htn)[a-z]*|(?:secondary|sec|due) to (?:dm|diab|htn|hypert|drug|med)[a-z]*|drugs?|meds?)',
    'man[- ]?power (?:drugs?|medicines?|meds?|tabs?|tablets?|pills?|capsules?)', 'burantashi',
    '(?:karfin|raunin|mutuwar|maganin) (?:maza[a-z]*|gaba)',
    '(?:prick|preeq|preek|penis|manhood|my thing|it|e) (?:no|not|doesn''?t) (?:dey |de |gree |fit )?(?:stand|rise|rising|erect)[a-z]*(?! up)',
    '(?:dx|diagnosis|imp|impression|assessment)[.]? ?[:=-]{1,2} ?ed(?! (?:visit|dept|department|attend|review|physician|doctor|nurse|admission|staff|team|triage|protocol)[a-z]*)',
    '(?:dm|htn|hypertension|diabetes|bph|pe|luts)(?: ?[,/+&] ?| and )ed(?! (?:visit|dept|department|attend|review|physician|doctor|nurse|admission|staff|team|triage|protocol)[a-z]*)',
    'priapism', 'weak sexually', 'interest in sex',
    '(?:unable to|cannot|can''?t|not) satisfy (?:his |my |the )?(?:wife|partner|woman)',
    '(?:weak|strong|perform|performing|performance) in bed', 'testoviron', 'andriol', 'cenforce', 'suhagra',
    'silagra', 'tada(?:l[a-z]*|gra)', 'vigorex', 'vega ?100', '(?:black cobra|cobra 12[05])', 'max ?man',
    'sildena[a-z]*', 'bur[au]ntashi', 'saurin inzali', 'oko (?:mi |re |mi o |ko )?ko le'
      ]::text[], '|') || ')($|[^a-z])')
    or plain.value ~ ('(^|[^a-z])(' || replace(translate(array_to_string(array[ -- brands
    'atripla', 'truvada', 'descovy', 'kaletra', 'aluvia', 'biktarvy', 'triumeq', 'combivir', 'trizivir', 'symfi',
    'symfi lo', 'odefsey', 'genvoya', 'stribild', 'juluca', 'dovato', 'complera', 'eviplera', 'epzicom', 'kivexa',
    'epivir', 'retrovir', 'viread', 'vemlidy', 'emtriva', 'ziagen', 'sustiva', 'stocrin', 'viramune', 'isentress',
    'tivicay', 'prezista', 'prezcobix', 'reyataz', 'evotaz', 'norvir', 'intelence', 'edurant', 'selzentry',
    'celsentri', 'fuzeon', 'rukobia', 'cabenuva', 'vocabria', 'apretude', 'delstrigo', 'pifeltro', 'symtuza',
    'cimduo', 'temixys', 'triomune', 'duovir', 'duovir-n', 'lamivir', 'viraday', 'teevir', 'acriptega', 'avonza',
    'tenvir', 'tenvir-em', 'ricovir', 'ricovir-em', 'tenolam', 'tenolam-e', 'lazid', 'lazid-n', 'zidolam',
    'zidolam-n', 'nevimune', 'lopimune', 'synthivan', 'abamune', 'zidovir', 'efavir', 'telura', 'atroiza', 'odimune',
    'sunlenca', 'yeztugo', 'q-tib', 'rifinah', 'rifater', 'rimactane', 'rifadin', 'myambutol', 'sirturo', 'deltyba',
    'priftin', 'mycobutin', 'akurit', 'akurit-4', 'forecox', 'voractiv', 'rimstar', 'rifafour', 'dovprela',
    'lamprene', 'trecator', 'rimactazid', 'r-cinex', 'myrin', 'myrin-p', 'largactil', 'haldol', 'serenace',
    'modecate', 'zyprexa', 'risperdal', 'seroquel', 'abilify', 'clozaril', 'stelazine', 'depixol', 'fluanxol',
    'clopixol', 'invega', 'geodon', 'orap', 'melleril', 'priadel', 'camcolit', 'valium', 'ativan', 'xanax', 'lexotan',
    'librium', 'rivotril', 'klonopin', 'mogadon', 'restoril', 'stilnox', 'ambien', 'imovane', 'tryptizol', 'elavil',
    'tofranil', 'anafranil', 'prozac', 'zoloft', 'paxil', 'seroxat', 'celexa', 'cipramil', 'lexapro', 'cipralex',
    'luvox', 'faverin', 'remeron', 'effexor', 'cymbalta', 'desyrel', 'ritalin', 'concerta', 'strattera', 'artane',
    'tegretol', 'epilim', 'lexotanil', 'rohypnol', 'dormicum', 'oleanz', 'sizodon', 'nexito', 'prodep', 'qutipin',
    'lonazep', 'wellbutrin', 'aricept', 'exelon', 'ebixa', 'lexo', 'swinol', 'refnol', 'exol', 'exol-5', 'hydrea',
    'siklos', 'droxia', 'oxbryta', 'adakveo', 'endari', 'niprisan', 'nicosan', 'ciklavit', 'paludrine', 'baraclude',
    'zeffix', 'hepsera', 'sovaldi', 'harvoni', 'epclusa', 'maviret', 'mavyret', 'zepatier', 'vosevi', 'pegasys',
    'cytotec', 'implanon', 'jadelle', 'sayana', 'postinor', 'depo-provera', 'noristerat', 'microgynon', 'clomid',
    'pregnacare', 'pregnavit', 'elevit', 'syntocinon', 'syntometrine', 'pitocin', 'misoclear', 'miso-fem', 'mistol',
    'mifepack', 'mariprist', 'evabon', 'medabon', 'vanprazol', 'cyclogest', 'utrogestan', 'duphaston', 'nexplanon',
    'levoplant', 'norplant', 'mirena', 'primolut', 'levofem', 'microlut', 'postpill', 'rhogam', 'gravindex',
    'suboxone', 'subutex', 'antabuse', 'campral',
    'zoladex', 'casodex', 'nolvadex', 'arimidex', 'aromasin', 'xeloda', 'herceptin', 'glivec', 'gleevec', 'taxol',
    'taxotere', 'endoxan', 'cytoxan', 'adriamycin', 'adriblastina', 'lupron', 'eligard', 'decapeptyl', 'zometa',
    'avastin', 'zytiga', 'xtandi', 'mabthera', 'rituxan', 'faslodex', 'leukeran', 'myleran', 'alkeran', 'velcade',
    'revlimid', 'nexavar', 'sutent', 'tarceva', 'iressa', 'keytruda', 'opdivo', 'tecentriq', 'kadcyla', 'perjeta',
    'ibrance', 'tasigna', 'sprycel', 'eloxatin', 'gemzar', 'camptosar', 'campto', 'oncovin', 'hycamtin', 'temodal',
    'temodar', 'purinethol', 'imbruvica', 'lynparza', 'tagrisso', 'erleada', 'holoxan', 'navelbine', 'neupogen',
    'epanutin', 'dilantin', 'keppra', 'levipil', 'gardenal', 'topamax', 'trileptal', 'frisium', 'zarontin',
    'sabril', 'vimpat', 'mysoline', 'fycompa', 'briviact', 'viagra', 'cialis', 'levitra', 'kamagra', 'penegra',
    'vigora', 'caverta', 'caverject', 'spedra', 'priligy', 'sustanon', 'nebido'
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
  '0172: whether a value stands for a sensitive class (ocr-api''s list hid.ocr.sensitive/v9: generic names anywhere, brand and word patterns as whole words). record_correction_observations refuses such a suggestValue. Granted to no role.';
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
