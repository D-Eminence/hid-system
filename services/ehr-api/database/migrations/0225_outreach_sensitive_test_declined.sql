-- 0225 Outreach: "declined" for a sensitive test (0171). The person refused
-- this one test. MUST NOT BE RELEASED before the DPO has agreed the
-- registration notice's wording for recording that a person refused a test;
-- until then the declaration stays unsigned and the release is held.
-- Written on staging-novu-ci-20261005 at 88183f58 (0001-0171 applied).
-- 0225 is a provisional number, above every number an open pull request had
-- booked on 27 December 2026: at integration it is renumbered to follow
-- staging's last file, as 0170 and 0171 were (the release contract needs
-- every prefix up to the last, with no gap). The renumber rewrites the number
-- everywhere it appears here (the file name, this header, the refusal and
-- notice texts, the column's comment and the dollar-quote tags) and changes
-- the sha256, and with it the ledger (scripts/verify-migration-ledger.mjs),
-- release/config/components.json, the staging ledger test and the
-- declaration. This file writes no audit row and no function. The declaration
-- in config/production-schema-compatibility.json is signed separately: its
-- reviewed_by stays empty until the owner signs this file under its final
-- number.
--
-- WHY. One of the clinical lead's three outreach extras (hid-system#258). A
-- person may refuse one test and take the others. Until this file that could
-- only be saved as 'not_done', which reads as "still to do". Nothing blocks a
-- save (the owner's decision of 17 December 2026, 0171's header): 'declined'
-- needs no other field, like every other value.
--
-- WHAT IT CHANGES (one check, nothing else)
--   outreach.registration_sensitive_tests, registration_sensitive_tests_result_ck
--   (same name): each of the seven tests (hiv, hbsag, anti_hcv, anti_hav_igm,
--   syphilis, pregnancy, genotype) also takes the result 'declined'. Every
--   (test, result) pair 0171's check admits is still admitted, so every stored
--   row is; the seven new pairs are the only ones added. 'not_done' keeps its
--   meaning (the test was not done; a stored result withdrawn).
-- 'declined' is as sensitive as a result: it is kept in the same rows, read
-- and written with the same two permissions, deleted with the registration
-- when it is redacted, and never exported, logged, put in a refusal or shown
-- in a list. A correction overwrites the row (0171: no history), so a result
-- saved before a refusal, or a refusal saved before a result, is not kept. A
-- declined test never needs follow-up (0171's follow-up is a reactive or
-- positive result's).
-- Not changed: 0171's other checks, keys, trigger, policies, grants, OFF list
-- and permissions. So a stored result of a test the owner switched off at a
-- facility is still only withdrawn as 'not_done' (0171's trigger refuses
-- 'declined' there like any other value, 55000 OUTREACH_SENSITIVE_TEST_OFF),
-- and a pregnancy test for a registration recorded as male is still refused,
-- 'declined' included (23514 OUTREACH_PREGNANCY_TEST_NOT_APPLICABLE).
-- runtime-grants.sql is unchanged.
--
-- Release order (the declaration repeats it), once the DPO has agreed:
--   1. a website build that can show 'declined', and that shows any result
--      word it does not know as "Unknown result, reload the page", never as
--      one of the test's results;
--   2. only then this file and the outreach-api that saves 'declined' and
--      answers offers.declined true (INTERFACE_CONTRACT §48.8).
-- That outreach-api answers 'declined' only to a client that says it can show
-- it (declined=true in the request's query), and 'not_done' to any other.
-- Older code: an outreach-api from before this file never writes 'declined'
-- and refuses it with 400, but answers a stored one as it stands to every
-- client, so it is not put back while a row holds one.
--
-- Locks: ACCESS EXCLUSIVE on outreach.registration_sensitive_tests only (the
-- replaced check scans the table once, which is small; that scan sees every
-- row, past row-level security), taken first with NOWAIT: 50 attempts 100 ms
-- apart (about 5 seconds), else 55P03 "...stayed busy for 5 seconds; nothing
-- applied; run the release again at a quieter time". When the transaction
-- already holds an earlier migration's strong locks (the runner's dry run of
-- every pending file), one attempt and 55P03 "...so it does not wait; nothing
-- applied; run the release again at a quieter time" at once. Both are the
-- runner's retryable busy refusals.
--
-- Undo (not in the ledger; a migration only if the owner signs it): each row
-- holding 'declined' is saved again as 'not_done'; an outreach-api from before
-- this file goes back; any 'declined' written in between is saved again the
-- same way; then 0171's check is put back.
--
-- 0. Precondition (55000, nothing applied): 0171 is applied.
-- 1. The lock.
-- 2. The rest of the preconditions (55000, nothing applied), read once the
--    table is locked, as printing a check opens its table (a session holding
--    it then gets the busy refusal above, never a wait):
--    registration_sensitive_tests_result_ck is exactly 0171's ("0225: already
--    applied" when it is exactly this file's; anything else: "not 0171's"),
--    and 0171's trigger still withdraws a switched-off test's stored result
--    as 'not_done' only (that rule alone is read, not the whole body, so
--    another outreach file may go before or after this one). Then the check,
--    replaced and compared with the one before it.
-- 3. Post-check.

do $pre0225$
begin
  if to_regclass('outreach.registration_sensitive_tests') is null
     or to_regprocedure('outreach.validate_registration_sensitive_tests()') is null then
    raise exception using errcode = '55000', message = '0225: 0171 (outreach sensitive tests) must be applied first';
  end if;
end
$pre0225$;

-- 1. The lock, NOWAIT.
do $lock0225$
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
      lock table outreach.registration_sensitive_tests in access exclusive mode nowait;
      exit;
    exception when lock_not_available then
      if holding then
        raise exception using errcode = '55P03',
          message = '0225: outreach.registration_sensitive_tests is busy, and this transaction already holds an '
            || 'earlier migration''s locks, so it does not wait; nothing applied; run the release again at a quieter '
            || 'time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0225: outreach.registration_sensitive_tests stayed busy for 5 seconds; nothing applied; run the '
            || 'release again at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
end
$lock0225$;

-- 2. The check, replaced in one statement, then compared with the one before it over every test and every result word:
-- no pair 0171 admits is lost, and the seven new pairs are the seven tests' 'declined'.
do $declined0225$
declare
  check_before text := (select pg_get_constraintdef(constraint_row.oid) from pg_constraint constraint_row
                         where constraint_row.conrelid = 'outreach.registration_sensitive_tests'::regclass
                           and constraint_row.conname = 'registration_sensitive_tests_result_ck'
                           and constraint_row.contype = 'c' and constraint_row.convalidated);
  check_0171 constant text := 'CHECK ((((test = ''pregnancy''::text) AND (result = ANY (ARRAY[''positive''::text, '
    || '''negative''::text, ''invalid''::text, ''not_done''::text]))) OR ((test = ''genotype''::text) AND (result = '
    || 'ANY (ARRAY[''AA''::text, ''AS''::text, ''AC''::text, ''SS''::text, ''SC''::text, ''CC''::text, '
    || '''invalid''::text, ''not_done''::text]))) OR ((test <> ALL (ARRAY[''pregnancy''::text, ''genotype''::text])) '
    || 'AND (result = ANY (ARRAY[''non_reactive''::text, ''reactive''::text, ''invalid''::text, '
    || '''not_done''::text])))))';
  check_0225 constant text := replace(check_0171, '''not_done''::text]', '''not_done''::text, ''declined''::text]');
  others_before text := (
    select string_agg(constraint_row.conname || '=' || pg_get_constraintdef(constraint_row.oid), '|'
                      order by constraint_row.conname collate "C") from pg_constraint constraint_row
     where constraint_row.conrelid = 'outreach.registration_sensitive_tests'::regclass
       and constraint_row.conname <> 'registration_sensitive_tests_result_ck');
  check_after text;
  changed_pairs text;
begin
  if check_before = check_0225 then
    raise exception using errcode = '55000', message = '0225: already applied';
  end if;
  if check_before is distinct from check_0171 then
    raise exception using errcode = '55000',
      message = '0225: outreach.registration_sensitive_tests'' result check is not 0171''s; nothing applied';
  end if;
  if (select proc.prosrc from pg_proc proc
       where proc.oid = 'outreach.validate_registration_sensitive_tests()'::regprocedure)
     !~ 'and \(tg_op = ''INSERT'' or new\.result <> ''not_done''\) then' then
    raise exception using errcode = '55000',
      message = '0225: the sensitive tests'' trigger no longer withdraws a switched-off test''s result as not_done '
        || 'only; nothing applied';
  end if;
  alter table outreach.registration_sensitive_tests
    drop constraint registration_sensitive_tests_result_ck,
    add constraint registration_sensitive_tests_result_ck check (
      (test = 'pregnancy' and result in ('positive', 'negative', 'invalid', 'not_done', 'declined'))
      or (test = 'genotype' and result in ('AA', 'AS', 'AC', 'SS', 'SC', 'CC', 'invalid', 'not_done', 'declined'))
      or (test not in ('pregnancy', 'genotype')
          and result in ('non_reactive', 'reactive', 'invalid', 'not_done', 'declined')));
  select pg_get_constraintdef(constraint_row.oid) into check_after from pg_constraint constraint_row
   where constraint_row.conrelid = 'outreach.registration_sensitive_tests'::regclass
     and constraint_row.conname = 'registration_sensitive_tests_result_ck' and constraint_row.contype = 'c'
     and constraint_row.convalidated;
  execute format($pairs$
    select string_agg(test || '/' || result || case when admitted_after then '+' else '-' end, ','
                      order by position, result)
      from (select test, position, result, (%s) as admitted_before, (%s) as admitted_after
              from unnest(array['hiv', 'hbsag', 'anti_hcv', 'anti_hav_igm', 'syphilis', 'pregnancy', 'genotype'])
                   with ordinality tests(test, position)
             cross join unnest(array['non_reactive', 'reactive', 'positive', 'negative', 'AA', 'AS', 'AC', 'SS', 'SC',
                                     'CC', 'invalid', 'not_done', 'declined', 'Declined', 'refused', ''])
                   results(result)) pairs
     where admitted_before is distinct from admitted_after$pairs$,
    substr(check_before, length('CHECK ') + 1), substr(check_after, length('CHECK ') + 1)) into changed_pairs;
  if changed_pairs is distinct from 'hiv/declined+,hbsag/declined+,anti_hcv/declined+,anti_hav_igm/declined+,'
       || 'syphilis/declined+,pregnancy/declined+,genotype/declined+' then
    raise exception using errcode = '55000',
      message = '0225: post-check failed: the new result check does not add exactly "declined" to each test';
  end if;
  if (select string_agg(constraint_row.conname || '=' || pg_get_constraintdef(constraint_row.oid), '|'
                        order by constraint_row.conname collate "C") from pg_constraint constraint_row
       where constraint_row.conrelid = 'outreach.registration_sensitive_tests'::regclass
         and constraint_row.conname <> 'registration_sensitive_tests_result_ck') is distinct from others_before then
    raise exception using errcode = '55000',
      message = '0225: post-check failed: another constraint of the table changed';
  end if;
end
$declined0225$;

comment on column outreach.registration_sensitive_tests.result is
  '0171, 0225: the test''s result (rapid tests non_reactive, reactive; pregnancy positive, negative; genotype AA, AS, AC, SS, SC, CC), or invalid, not_done (the test was not done, or a stored result was withdrawn) or declined (the person refused this test: 0225; never needs follow-up). declined is as sensitive as a result.';

-- 3. Post-check: the check as written and validated, the rows still under forced row-level security.
do $post0225$
begin
  if (select pg_get_constraintdef(constraint_row.oid) from pg_constraint constraint_row
       where constraint_row.conrelid = 'outreach.registration_sensitive_tests'::regclass
         and constraint_row.conname = 'registration_sensitive_tests_result_ck' and constraint_row.contype = 'c'
         and constraint_row.convalidated)
     is distinct from 'CHECK ((((test = ''pregnancy''::text) AND (result = ANY (ARRAY[''positive''::text, '
       || '''negative''::text, ''invalid''::text, ''not_done''::text, ''declined''::text]))) OR ((test = '
       || '''genotype''::text) AND (result = ANY (ARRAY[''AA''::text, ''AS''::text, ''AC''::text, ''SS''::text, '
       || '''SC''::text, ''CC''::text, ''invalid''::text, ''not_done''::text, ''declined''::text]))) OR ((test <> ALL '
       || '(ARRAY[''pregnancy''::text, ''genotype''::text])) AND (result = ANY (ARRAY[''non_reactive''::text, '
       || '''reactive''::text, ''invalid''::text, ''not_done''::text, ''declined''::text])))))'
     or not exists (select 1 from pg_class class_row
                     where class_row.oid = 'outreach.registration_sensitive_tests'::regclass
                       and class_row.relrowsecurity and class_row.relforcerowsecurity) then
    raise exception using errcode = '55000',
      message = '0225: post-check failed: the result check or the table''s row-level security is not as written';
  end if;
  raise notice '0225: an outreach sensitive test takes "declined" (the person refused this test) for all seven tests; every result taken before is still taken; no grant, policy, trigger or other check changed.';
end
$post0225$;
