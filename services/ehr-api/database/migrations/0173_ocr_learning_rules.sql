-- 0173 OCR learning rules (learning phase 2, part 2 of 2; Session B). Owner
-- decision Q43 of 2026-11-11 and the coordinator's answers of the same day
-- (see 0172): a correction rule switches on by itself, with no approver, only
-- after at least 5 identical corrections from at least 3 different staff and
-- no conflicting correction (a facility rule: at that facility; a platform
-- rule: across facilities combined, from at least 2 facilities); it is shown
-- as a suggestion only ("Possibly X? Check the paper"), the saved value never
-- changes, and never for a strength or a frequency (review of 2026-12-28:
-- such a rule is only counted, because the same "5mg" may be right on the
-- next paper; whether that ever changes is the owner's to decide); it retires
-- itself when staff did not take it in 3 of its last 10 showings, or as soon
-- as a correction of its key saves anything else, and re-arms only from
-- evidence of a day after its retirement; each
-- rule set (the platform's, and each facility's) has an owner kill switch, on
-- by default; an item saved unchanged is neither support nor conflict. Also
-- the platform-wide review-outcome summary that phase 1 left for this
-- migration (aggregate only, suppressed in SQL). It needs 0172. The
-- declaration is signed separately (reviewed_by is empty until the owner
-- signs). Provisional number: it gets the next free number at merge.
--
-- 1. Tables (no runtime role has any privilege on them; row-level security is
--    on and forced with one policy for the OCR functions' owner, as 0107;
--    nothing from a page: a digest, a closed-list value, codes, counts and
--    days, never a time of day):
--    - ocr.learning_rules (id; scope facility | platform; facility_id (NULL
--      exactly for platform); field_class and read_digest as 0172 (so a
--      strength, frequency or unit rule belongs to one medicine or test);
--      suggest_value (0172's constraint, NOT NULL); status active | retired;
--      activated_on; retired_on (NULL exactly while active); the evidence at
--      activation: supporting_corrections, supporting_staff,
--      supporting_facilities). At most one active rule per scope, facility
--      and key (a partial unique index).
--    - ocr.learning_rule_showings (rule_id -> learning_rules, validation_key
--      (the validation id's HMAC under 0172's key), facility_id ->
--      identity.facilities, outcome accepted | rejected, shown_on (the day,
--      UTC), showing_no (the rule's own count, which orders its showings, as
--      a day cannot); unique (rule_id, validation_key) and (rule_id,
--      showing_no)). Kept 180 days.
--    - ocr.learning_switches (scope facility | platform, facility_id (NULL
--      exactly for platform), enabled, reason, set_by_account_id, set_at;
--      unique per scope and facility). No row: on.
--    - ocr.quality_summary_runs (transaction_id xid8 primary key,
--      started_at): a platform quality-summary read in progress. Only
--      ocr.review_outcome_summary writes it, one row for its own transaction,
--      inserted just before its read of ocr.validations and deleted just
--      after; so no row outlives that read (a rollback removes it too).
--    And one SELECT policy on ocr.validations,
--    ocr_validations_quality_summary, for the OCR functions' owner only
--    (TO that role): a row is visible while this transaction holds a summary
--    run. ocr.validations forces row-level security and its staff policy
--    admits only the session facility's rows, so without it the platform
--    summary, which runs as that owner in a platform session (no facility),
--    would read nothing where the owner is neither superuser nor BYPASSRLS
--    (review of 2026-11-12, the same class as 0110). Whether production's
--    owner is one of the two is not verified here: the interface contract's
--    section 41 expects that it bypasses row-level security and gives the
--    read-only query that settles it. The policy is right either way. Every
--    other function of that owner still reads only the session facility's
--    rows: no other function writes a run row. This policy and the run
--    table's name the owner role (TO), where every other policy here compares
--    the running role with the table's owner: a policy read by the runtime
--    roles too would need them to read the run table. A change of owner of
--    ocr.validations must move the two policies with it.
-- 2. Functions (SECURITY DEFINER, search_path pinned, owned by the OCR
--    functions' owner, EXECUTE revoked from PUBLIC):
--    - ocr.learning_evaluate(field, digest): the switch-on reckoning for one
--      key, facility rules then the platform rule (SECURITY INVOKER, granted
--      to no role; called only by learning_after_validation as the owner).
--      Evidence: the key's 0172 observations of the last 180 days and of a
--      day after the latest retirement of a rule of that scope (and facility)
--      and key. A rule is made when there is no active one, the evidence has
--      no conflict (no NULL suggest_value, one value only), at least 5
--      corrections, at least 3 staff keys and, for the platform, at least 2
--      facilities. The platform's evidence leaves out every sealed demo and
--      sealed QA facility: made-up corrections neither support a platform
--      rule nor stand in its way (review of 2026-12-27). Such a facility's own
--      rules work there as anywhere. A facility's corrections up to the day
--      its own rule for the key retired count against a platform rule, where
--      they saved another value, but never for one (review of 2026-12-28).
--    - ocr.learning_retire_contradicted(field, digest) -> integer (how many):
--      retires each active rule of the key, a facility's or the platform's,
--      once a correction since its last retirement saved another value, or
--      one of no list (SECURITY INVOKER, granted to no role; called before
--      each evaluation, under the same locks). Support that only grew older
--      than 180 days retires nothing.
--    - ocr.learning_sealed_facility(facility) -> boolean: whether it is a
--      facility of the sealed demo (0098) or sealed QA (0123) tenant
--      (SECURITY INVOKER, granted to no role).
--    - ocr.learning_rejudge(rule, evidence taken away) -> boolean (retired):
--      judges an active rule again after something it stood on was deleted
--      because its document is sensitive (0174). It retires a rule with 3 of
--      its last 10 showings not taken and, where evidence was taken away, one
--      whose corrections, as they are now, would not switch it on (the terms
--      above, for the rule's own value); a rule that still stands keeps its id
--      and takes the counts as they are now. SECURITY INVOKER, granted to no
--      role; the caller holds the rule's and the key's locks.
--    - ocr.learning_after_validation(validation, showings jsonb) -> jsonb
--      ({showings, retired, activated}), for ocr-api (hid_ocr_runtime): the
--      record command's session and validation checks and its mark (0172: a
--      review nobody checked is refused, 55000); showings a JSON
--      array of at most 200 {ruleId, savedValue (the list value saved, as
--      0172's suggest_value, or NULL), countsIfTaken, field (name, test or
--      diagnosis), readDigest, contextDigest (NULL)}, each a rule of this facility or,
--      except at a sealed facility, of the platform, whose own key is that
--      field, read digest and context (the item it was shown on, which
--      ocr-api computes from the reviewed reading; else 22023, nothing
--      written), so no showing can name a rule the reading never had. The
--      database itself decides whether a suggestion was taken: the value
--      saved is the rule's own. One taken with countsIfTaken false (the paper
--      is out of date) is not recorded, and the observation (0172) of a
--      correction that saved the shown rule's own value is deleted: a
--      suggestion taken is never new evidence for its rule. Records
--      the others (a replay adds nothing), retires each rule shown whose last 10
--      showings hold at least 3 rejected (a platform rule's without those of
--      sealed facilities), then, for each key the validation observed (0172),
--      retires the rules it speaks against and evaluates the key, under a transaction advisory lock per key
--      (and per rule for the showings, so concurrent showings count in turn).
--      ocr-api calls it in its own READ COMMITTED transaction after the
--      validation committed. Deletes up to 1000 showings older than 180 days.
--    - ocr.purge_learning_showings(limit 1-100000) -> integer, for the OCR
--      worker (an account holding ocr_worker): showings older than 180 days,
--      with the 7-day sweep.
--    - ocr.reading_suggestions(keys jsonb) -> table (field_class,
--      read_digest and context_digest hex as the caller sent them (rules are
--      stored under their HMAC, 0172), rule_id, scope, suggest_value), for
--      ocr-api (hid_ocr_runtime): a session naming a facility and an active
--      membership there holding ocr.job.read; keys a JSON array of at most
--      500 {field, readDigest, contextDigest (as 0172)} (else 22023). For
--      each key the facility's active rule, else the platform's; at a sealed
--      facility the platform's never, nor where the facility's own rule of
--      the same key and value has retired. Nothing is answered for a strength,
--      a frequency or a unit, and no rule for a name, test or diagnosis can
--      hold an amount or a how often (a check of the table). The capture setting
--      (OCR_CORRECTION_CAPTURE) is ocr-api's and not known here: ocr-api
--      asks for suggestions only where it also records what staff do with
--      them, so a rule can always retire. The platform switch off hides the
--      platform's rules
--      everywhere; a facility's switch off hides every suggestion at that
--      facility, the platform's included (coordinator, 2026-11-11: off means
--      off for the people there). A switch stops suggestions only: evidence
--      still accrues and rules still switch on.
--    - ocr.set_learning_switch(scope, facility, enabled, reason) -> void, for
--      the Identity API (hid_identity_runtime): a platform super admin in a
--      platform session with a correlation id and healthcare-operations, as
--      0107's ocr.set_facility_page_limit; reason 1-240 characters; one
--      platform audit row admin.ocr.learning-switch.set.
--    - ocr.learning_overview() -> table (scope, facility_id, enabled,
--      active_rules, retired_rules, showings_180d, rejected_180d), for the
--      Identity API: platform.admin.access in a platform session. Counts
--      only, every facility with a rule or a switch, and the platform.
--    - ocr.review_outcome_summary(from, to) -> table (group_type, week,
--      facility_id, kind, prompt_version, measure, value), for the Identity
--      API: platform.admin.access and platform.operations.read in a platform
--      session with a correlation id; from <= to, at most 104 days (the 92 a
--      caller may ask for, widened to whole ISO weeks). Sums the stored
--      phase-1 review outcomes (ocr.validations.provenance.reviewOutcome,
--      schema hid.ocr.review-outcome/v1) of at most 50000 validations: item
--      rows per ISO week, facility, kind, prompt version and decision; review
--      rows (reviews, validated, rejected, estimated, summary_failed) per ISO
--      week, facility and prompt version. kept_changed counts every item a
--      reviewer changed; changed_clinical_update says how many of those were
--      changed because the paper was out of date, which is no misreading and
--      must be taken off before the reader is judged by it (review of
--      2026-12-28). A group under 20 items (reviews)
--      is one row with measure 'suppressed' and value 0. Codes outside
--      ^[a-z][a-z0-9_]{0,63}$ count as 'other'. One platform audit row
--      admin.ocr.quality-summary.read with the range and counts. It reads
--      every facility's validations inside a summary run (section 1).
--
-- 0. Preconditions (catalog reads only; each failure raises 55000 or 42501
--    and nothing is applied): not applied yet (asked first, so a second run
--    says so); 0172 applied (its two command bodies by md5); md5 of the
--    bodies relied on (session helpers, auth.membership_has_permission,
--    auth.account_has_platform_permission, audit.authorize_platform_event, as
--    0107 pins them; identity.sealed_demo_facility and
--    identity.sealed_qa_facility, which the OCR functions' owner may
--    execute); 0064's three audit constraints and its authority trigger (as
--    0107 checks them) and ocr.validations' two policies, both read under
--    the locks of section 0b; the
--    permissions ocr.job.read, ocr.validation.write, platform.admin.access,
--    platform.operations.read and the role platform_super_admin; the runtime
--    roles hid_ocr_runtime, hid_ocr_api_runtime (a member of it) and
--    hid_identity_runtime and hid_ocr_worker, where they exist, neither
--    superuser nor BYPASSRLS;
--    the 0172 tables and ocr.jobs share one owner, which may create in schema
--    ocr; the applier is it or a member that inherits it and may SET ROLE.
-- 0b. The locks (NOWAIT, at most 5 seconds; one attempt when this
--    transaction already holds an earlier migration's locks, as in a dry
--    run), all in one step per attempt: ACCESS SHARE on audit.events (its
--    constraints are printed), SHARE ROW EXCLUSIVE on identity.facilities (the
--    foreign keys) and ACCESS EXCLUSIVE on ocr.validations (the new policy).
-- 3. Owners, policies, REVOKE FROM PUBLIC and grants (here when the roles
--    exist, and in runtime-grants.sql, which gains the same 0173 block).
-- 4. Post-checks: attributes, owners, ACLs, row-level security.
--
-- Locks: beyond ACCESS SHARE, the four new tables and their indexes and the
-- two of section 0b, held to the end of this migration's transaction, which
-- reads the catalog only: no row of an existing table is read or written.
-- While another session keeps one of the tables busy the file refuses with
-- 55P03 and one of the two endings the dry run retries, with nothing
-- applied.
--
-- Old services on this schema: nothing existing changes; today's ocr-api and
-- identity-api images never call the new functions (no suggestion is shown,
-- no rule is evaluated). Applied migrations are immutable.

do $$
declare
  mismatch text;
  applier oid := (select oid from pg_roles where rolname = current_user);
  ocr_owner oid;
begin
  -- a. Not applied yet (nor partly present); asked before the bodies below.
  if to_regclass('ocr.learning_rules') is not null
     or to_regclass('ocr.learning_rule_showings') is not null
     or to_regclass('ocr.learning_switches') is not null
     or to_regclass('ocr.quality_summary_runs') is not null
     or to_regprocedure('ocr.learning_sealed_facility(uuid)') is not null
     or to_regprocedure('ocr.learning_evaluate(text,bytea)') is not null
     or to_regprocedure('ocr.learning_rejudge(uuid,boolean)') is not null
     or to_regprocedure('ocr.learning_retire_contradicted(text,bytea)') is not null
     or to_regprocedure('ocr.learning_after_validation(uuid,jsonb)') is not null
     or to_regprocedure('ocr.reading_suggestions(jsonb)') is not null
     or to_regprocedure('ocr.set_learning_switch(text,uuid,boolean,text)') is not null
     or to_regprocedure('ocr.learning_overview()') is not null
     or to_regprocedure('ocr.review_outcome_summary(date,date)') is not null
     or to_regprocedure('ocr.purge_learning_showings(integer)') is not null then
    raise exception using errcode = '55000', message = '0173: already applied';
  end if;
  -- b. 0172 applied (its two command bodies are the marker).
  if to_regclass('ocr.correction_observations') is null or to_regclass('ocr.learning_key') is null
     or to_regclass('ocr.learning_checked_reviews') is null
     or to_regprocedure('ocr.learning_review_document(uuid)') is null
     or (select md5(prosrc) from pg_proc
          where oid = to_regprocedure('ocr.record_correction_observations(uuid,jsonb)'))
        is distinct from '6e8a1d048b4c8ca6afb687bc9e696e60'
     or (select md5(prosrc) from pg_proc
          where oid = to_regprocedure('ocr.purge_correction_observations(integer)'))
        is distinct from '69844277637dd3dbce13dbccab4744d0'
     or to_regclass('audit.events') is null then
    raise exception using errcode = '55000', message = '0173: 0172 must be applied first';
  end if;
  -- c. The bodies relied on.
  select string_agg(format('%s md5 %s', expected.proc, coalesce(md5(proc.prosrc), 'none (missing)')), '; ')
    into mismatch
    from (values
      ('platform.current_account_id()', 'b715ffe72856836d13ab16656fa6e94a'),
      ('platform.current_actor_subject()', 'cf14c2d4a16d44a79ea9dbef9dc79c2b'),
      ('platform.current_facility_id()', 'c4a7c2989e83d9cedbf1f7b785a5aaed'),
      ('platform.current_membership_id()', '641989704fea95f885fbc38c6feb5aa5'),
      ('platform.current_correlation_id()', '48d3bf187101d33bfda51dac829aa223'),
      ('platform.current_purpose_of_use()', '74f7f2ea17dbbe825f7cfe543ad3e83f'),
      ('auth.membership_has_permission(text,uuid,uuid,text)', '65e3eaff93fe729fd5c5b986b80c9dd6'),
      ('auth.account_has_platform_permission(uuid,text)', '2145c72b864abf1b69d23d96265e5ba7'),
      ('auth.account_id_for_subject(text)', '4678770cf6a210034740f09422fdfbaa'),
      ('auth.account_has_active_role(uuid,text)', 'a3310b48da6ff8bcd3ecb9d7dbef900a'),
      ('audit.authorize_platform_event()', '41e4102669ab23df53ac4d73badc8a8c'),
      ('identity.sealed_demo_facility(uuid)', 'd91d91c1d3e1a455e49c5960f313a6e7'),
      ('identity.sealed_qa_facility(uuid)', 'fe9846d94cd744bf37c3f72053d9931f'))
         expected(proc, digest)
    left join pg_proc proc on proc.oid = to_regprocedure(expected.proc)
   where md5(proc.prosrc) is distinct from expected.digest;
  if mismatch is null
     and ((select count(*) from auth.permissions where code in ('ocr.job.read', 'ocr.validation.write',
            'platform.admin.access', 'platform.operations.read')) <> 4
       or not exists (select 1 from auth.roles where code = 'platform_super_admin')) then
    mismatch := 'the permissions ocr.job.read, ocr.validation.write, platform.admin.access, '
      || 'platform.operations.read or the role platform_super_admin';
  end if;
  if mismatch is null then
    select string_agg(role_row.rolname, ', ') into mismatch
      from pg_roles role_row
     where role_row.rolname in ('hid_ocr_runtime', 'hid_ocr_api_runtime', 'hid_identity_runtime', 'hid_ocr_worker')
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
      message = format('0173: an object this migration relies on differs from what it expects: %s', mismatch);
  end if;
  -- d. One owner for ocr.jobs, ocr.validations and the 0172 tables.
  ocr_owner := (select relowner from pg_class where oid = 'ocr.jobs'::regclass);
  if exists (select 1 from pg_class where oid in ('ocr.validations'::regclass,
               'ocr.correction_observations'::regclass, 'ocr.learning_key'::regclass) and relowner <> ocr_owner) then
    raise exception using errcode = '55000',
      message = '0173: ocr.jobs, ocr.validations and the 0172 tables must share one owner';
  end if;
  if not has_schema_privilege(ocr_owner, 'ocr', 'CREATE') then
    raise exception using errcode = '55000',
      message = format('0173: %s may not create in schema ocr', pg_get_userbyid(ocr_owner));
  end if;
  if not has_schema_privilege(ocr_owner, 'identity', 'USAGE')
     or not has_function_privilege(ocr_owner, 'identity.sealed_demo_facility(uuid)', 'EXECUTE')
     or not has_function_privilege(ocr_owner, 'identity.sealed_qa_facility(uuid)', 'EXECUTE') then
    raise exception using errcode = '55000',
      message = format('0173: %s may not execute identity.sealed_demo_facility and identity.sealed_qa_facility',
        pg_get_userbyid(ocr_owner));
  end if;
  if applier <> ocr_owner
     and not (pg_has_role(applier, ocr_owner, 'USAGE') and pg_has_role(applier, ocr_owner, 'SET')) then
    raise exception using errcode = '42501',
      message = format('0173: %s is not %s and may not act as it (INHERIT and SET)', current_user,
        pg_get_userbyid(ocr_owner));
  end if;
  raise notice '0173: owners checked: ocr.jobs=%, applier=%', pg_get_userbyid(ocr_owner), current_user;
end;
$$;

-- 0b. The locks.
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
      lock table audit.events in access share mode nowait;
      lock table identity.facilities in share row exclusive mode nowait;
      lock table ocr.validations in access exclusive mode nowait;
      exit;
    exception when lock_not_available then
      -- Both endings are the runner's busy refusal (dry-run-attempts.mjs), so a dry run tries again.
      if holding then
        raise exception using errcode = '55P03',
          message = '0173: identity.facilities, ocr.validations or audit.events is busy, and this transaction '
            || 'already holds an earlier migration''s locks, so it does not wait; nothing applied; run the release '
            || 'again at a quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0173: identity.facilities, ocr.validations or audit.events stayed busy for 5 seconds; '
            || 'nothing applied; run the release again at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
end
$locks$;

-- 0c. Under the locks: what prints a definition (pg_get_constraintdef,
-- pg_get_triggerdef and pg_get_expr open the table they print for).
do $$
declare
  mismatch text;
begin
  -- 0064's audit rules the platform rows must satisfy (as 0107).
  if mismatch is null
     and (select count(*) from pg_constraint constraint_row
           where constraint_row.conrelid = 'audit.events'::regclass and constraint_row.contype = 'c'
             and constraint_row.convalidated
             and (constraint_row.conname, md5(pg_get_constraintdef(constraint_row.oid))) in (
               ('audit_actor_type_ck', 'd630642d19ec60d7d0cfab2d90533dba'),
               ('audit_actor_facility_ck', 'd74856f4b11b9e7e378d1a586f3a284b'),
               ('audit_platform_scope_ck', 'bc5f610696515dc7475eadde912e0a30'))) <> 3 then
    mismatch := 'the audit.events constraints audit_actor_type_ck, audit_actor_facility_ck, audit_platform_scope_ck';
  end if;
  if mismatch is null
     and (select count(*) from pg_trigger trigger_row
           where trigger_row.tgrelid = 'audit.events'::regclass
             and trigger_row.tgname = 'audit_platform_authority' and trigger_row.tgenabled = 'O'
             and pg_get_triggerdef(trigger_row.oid) =
               'CREATE TRIGGER audit_platform_authority BEFORE INSERT ON audit.events '
               || 'FOR EACH ROW EXECUTE FUNCTION audit.authorize_platform_event()') <> 1 then
    mismatch := 'the trigger audit_platform_authority';
  end if;
  if mismatch is not null then
    raise exception using errcode = '55000',
      message = format('0173: an object this migration relies on differs from what it expects: %s', mismatch);
  end if;
  -- ocr.validations' row-level security is 0013's: forced, and exactly its staff
  -- read and insert policies (the summary's policy is added beside them).
  if not (select relrowsecurity and relforcerowsecurity from pg_class where oid = 'ocr.validations'::regclass)
     or (select array_agg(policy_row.polname::text || ':' || policy_row.polcmd::text || ':'
                          || policy_row.polpermissive::text || ':' || policy_row.polroles::text || ':'
                          || coalesce(pg_get_expr(policy_row.polqual, policy_row.polrelid), '')
                          || ':' || coalesce(pg_get_expr(policy_row.polwithcheck, policy_row.polrelid), '')
                          order by policy_row.polname)
           from pg_policy policy_row where policy_row.polrelid = 'ocr.validations'::regclass)
        is distinct from array[
          'ocr_validations_staff:r:true:{0}:(facility_id = platform.current_facility_id()):',
          'ocr_validations_staff_insert:a:true:{0}::(facility_id = platform.current_facility_id())'] then
    raise exception using errcode = '55000',
      message = '0173: ocr.validations'' row-level security is not 0013''s';
  end if;
end;
$$;

-- 1. Tables.
create table ocr.learning_rules (
  id uuid primary key default gen_random_uuid(),
  scope text not null check (scope in ('facility', 'platform')),
  facility_id uuid references identity.facilities(id) on delete restrict,
  field_class text not null check (field_class in ('name', 'strength', 'frequency', 'test', 'unit', 'diagnosis')),
  read_digest bytea not null check (octet_length(read_digest) = 32),
  suggest_value text not null check (length(suggest_value) between 1 and 120
    and suggest_value ~ '^[A-Za-z0-9][A-Za-z0-9 .,+/%()''-]*$'),
  status text not null default 'active' check (status in ('active', 'retired')),
  activated_on date not null default (clock_timestamp() at time zone 'UTC')::date,
  retired_on date,
  supporting_corrections integer not null check (supporting_corrections >= 5),
  supporting_staff integer not null check (supporting_staff >= 3),
  supporting_facilities integer not null check (supporting_facilities >= 1),
  -- No amount and no how often through a name: a name, test or diagnosis holds no digit (but for HbA1c) and no such word.
  constraint ocr_learning_rules_no_dose_ck check (field_class not in ('name', 'test', 'diagnosis') or lower(suggest_value) = 'hba1c'
    or suggest_value !~* '[0-9]|\m(od|bd|bid|tds|tid|qds|qid|nocte|mane|stat|prn|daily|hourly|hrly|nightly|weekly|once|twice|thrice|times)\M'),
  check ((scope = 'facility') = (facility_id is not null)),
  check ((status = 'retired') = (retired_on is not null)),
  check (scope = 'facility' or supporting_facilities >= 2)
);
create unique index ocr_learning_rules_active_key on ocr.learning_rules
  (scope, coalesce(facility_id, '00000000-0000-0000-0000-000000000000'::uuid), field_class, read_digest)
  where status = 'active';
create index ocr_learning_rules_key_idx on ocr.learning_rules (field_class, read_digest);

create table ocr.learning_rule_showings (
  rule_id uuid not null references ocr.learning_rules(id) on delete restrict,
  validation_key bytea not null check (octet_length(validation_key) = 32),
  facility_id uuid not null references identity.facilities(id) on delete restrict,
  outcome text not null check (outcome in ('accepted', 'rejected')),
  shown_on date not null default (clock_timestamp() at time zone 'UTC')::date,
  showing_no integer not null check (showing_no >= 1),
  primary key (rule_id, validation_key),
  unique (rule_id, showing_no)
);
create index ocr_learning_rule_showings_shown_idx on ocr.learning_rule_showings (shown_on);
create index ocr_learning_rule_showings_validation_idx on ocr.learning_rule_showings (validation_key);

create table ocr.learning_switches (
  scope text not null check (scope in ('facility', 'platform')),
  facility_id uuid references identity.facilities(id) on delete restrict,
  enabled boolean not null,
  reason text not null check (length(btrim(reason)) between 1 and 240 and length(reason) <= 240),
  set_by_account_id uuid not null,
  set_at timestamptz not null default clock_timestamp(),
  check ((scope = 'facility') = (facility_id is not null))
);
create unique index ocr_learning_switches_key on ocr.learning_switches
  (scope, coalesce(facility_id, '00000000-0000-0000-0000-000000000000'::uuid));

-- A platform quality-summary read in progress (one row per transaction, for
-- the length of that read only).
create table ocr.quality_summary_runs (
  transaction_id xid8 primary key,
  started_at timestamptz not null default clock_timestamp()
);

alter table ocr.quality_summary_runs enable row level security;
alter table ocr.quality_summary_runs force row level security;
alter table ocr.learning_rules enable row level security;
alter table ocr.learning_rules force row level security;
alter table ocr.learning_rule_showings enable row level security;
alter table ocr.learning_rule_showings force row level security;
alter table ocr.learning_switches enable row level security;
alter table ocr.learning_switches force row level security;
revoke all on ocr.learning_rules, ocr.learning_rule_showings, ocr.learning_switches, ocr.quality_summary_runs
  from public;

comment on table ocr.learning_rules is
  '0173: an OCR correction rule (key: field class and a digest of the value read; suggestion: a closed-list value). Switched on by learning_evaluate only (>= 5 identical corrections, >= 3 staff, no conflict; platform: >= 2 facilities, none of them sealed); retired after 3 of its last 10 showings were not taken, or once a correction speaks against it.';
comment on table ocr.learning_rule_showings is
  '0173: whether staff took a rule''s suggestion (saved value = the rule''s) on one validation, by the day and the rule''s own count. Pseudonymous, not anonymous, as ocr.correction_observations. Kept 180 days.';
comment on table ocr.quality_summary_runs is
  '0173: a platform quality-summary read in progress, one row for its transaction, written by ocr.review_outcome_summary just before its read of ocr.validations and deleted just after. The policy ocr_validations_quality_summary admits the OCR owner to every facility''s validations only while such a row exists.';
comment on table ocr.learning_switches is
  '0173: the owner kill switch of each rule set (the platform''s, each facility''s). No row: on.';

-- 2. Functions.
-- Whether a facility belongs to the sealed demo or the sealed QA tenant,
-- which hold made-up records only. Granted to no role.
create function ocr.learning_sealed_facility(requested_facility_id uuid)
returns boolean
language sql stable
set search_path = pg_catalog, pg_temp
as $$
  select coalesce(identity.sealed_demo_facility(requested_facility_id)
    or identity.sealed_qa_facility(requested_facility_id), false)
$$;

-- The switch-on reckoning for one key. Granted to no role.
create function ocr.learning_evaluate(requested_field text, requested_digest bytea)
returns integer
language plpgsql volatile
set search_path = pg_catalog, ocr, pg_temp
as $$
declare
  -- Evidence counts from the day after this one (or after a rule's retirement).
  before_window date := (clock_timestamp() at time zone 'UTC')::date - 181;
  candidate record;
  activated integer := 0;
begin
  -- Facility rules.
  for candidate in
    with evidence as (
      select observation.facility_id, observation.suggest_value, observation.staff_key
        from ocr.correction_observations observation
       where observation.field_class = requested_field and observation.read_digest = requested_digest
         and observation.observed_on > greatest(before_window, coalesce((
               select max(rule.retired_on) from ocr.learning_rules rule
                where rule.scope = 'facility' and rule.facility_id = observation.facility_id
                  and rule.field_class = requested_field and rule.read_digest = requested_digest),
               '-infinity'::date))
    )
    select evidence.facility_id, min(evidence.suggest_value) as suggest_value, count(*)::integer as corrections,
           count(distinct evidence.staff_key)::integer as staff
      from evidence
     group by evidence.facility_id
    having count(*) filter (where evidence.suggest_value is null) = 0
       and count(distinct evidence.suggest_value) = 1
       and count(*) >= 5 and count(distinct evidence.staff_key) >= 3
  loop
    if not exists (select 1 from ocr.learning_rules rule
                    where rule.status = 'active' and rule.scope = 'facility' and rule.facility_id = candidate.facility_id
                      and rule.field_class = requested_field and rule.read_digest = requested_digest) then
      insert into ocr.learning_rules (scope, facility_id, field_class, read_digest, suggest_value,
        supporting_corrections, supporting_staff, supporting_facilities)
      values ('facility', candidate.facility_id, requested_field, requested_digest, candidate.suggest_value,
        candidate.corrections, candidate.staff, 1);
      activated := activated + 1;
    end if;
  end loop;
  -- The platform rule: every facility combined, but for the sealed ones,
  -- whose made-up corrections are neither evidence nor a conflict. Every other
  -- value counts against it, but corrections of a facility made up to the day
  -- its own rule for the key retired do not count for it: staff there refused
  -- what those corrections taught.
  select min(evidence.suggest_value) as suggest_value,
         count(*) filter (where evidence.supports)::integer as corrections,
         count(distinct evidence.staff_key) filter (where evidence.supports)::integer as staff,
         count(distinct evidence.facility_id) filter (where evidence.supports)::integer as facilities,
         count(*) filter (where evidence.suggest_value is null) as conflicts,
         count(distinct evidence.suggest_value) as values_seen
    into candidate
    from (
      select observation.suggest_value, observation.staff_key, observation.facility_id,
             observation.observed_on > coalesce((
               select max(refused.retired_on) from ocr.learning_rules refused
                where refused.scope = 'facility' and refused.facility_id = observation.facility_id
                  and refused.field_class = requested_field and refused.read_digest = requested_digest),
               '-infinity'::date) as supports
        from ocr.correction_observations observation
       where observation.field_class = requested_field and observation.read_digest = requested_digest
         and not ocr.learning_sealed_facility(observation.facility_id)
         and observation.observed_on > greatest(before_window, coalesce((
               select max(rule.retired_on) from ocr.learning_rules rule
                where rule.scope = 'platform' and rule.field_class = requested_field
                  and rule.read_digest = requested_digest), '-infinity'::date))) evidence;
  if candidate.conflicts = 0 and candidate.values_seen = 1 and candidate.corrections >= 5 and candidate.staff >= 3
     and candidate.facilities >= 2
     and not exists (select 1 from ocr.learning_rules rule
                      where rule.status = 'active' and rule.scope = 'platform'
                        and rule.field_class = requested_field and rule.read_digest = requested_digest) then
    insert into ocr.learning_rules (scope, facility_id, field_class, read_digest, suggest_value,
      supporting_corrections, supporting_staff, supporting_facilities)
    values ('platform', null, requested_field, requested_digest, candidate.suggest_value,
      candidate.corrections, candidate.staff, candidate.facilities);
    activated := activated + 1;
  end if;
  return activated;
end
$$;

-- The active rules of one key that a correction speaks against: another value
-- (or none of a list) saved for it since the key's last retirement. Any one is
-- enough, as it would have been before the rule switched on; support that only
-- grew old retires no rule. Answers how many. Granted to no role.
create function ocr.learning_retire_contradicted(requested_field text, requested_digest bytea)
returns integer
language plpgsql volatile
set search_path = pg_catalog, ocr, pg_temp
as $$
declare
  contradicted record;
  retired integer := 0;
begin
  for contradicted in
    select rule.id from ocr.learning_rules rule
     where rule.status = 'active' and rule.field_class = requested_field and rule.read_digest = requested_digest
       and exists (
         select 1 from ocr.correction_observations observation
          where observation.field_class = requested_field and observation.read_digest = requested_digest
            and observation.suggest_value is distinct from rule.suggest_value
            and case rule.scope when 'facility' then observation.facility_id = rule.facility_id
                  else not ocr.learning_sealed_facility(observation.facility_id) end
            and observation.observed_on > greatest((clock_timestamp() at time zone 'UTC')::date - 181, coalesce((
                  select max(earlier.retired_on) from ocr.learning_rules earlier
                   where earlier.scope = rule.scope and earlier.facility_id is not distinct from rule.facility_id
                     and earlier.field_class = requested_field and earlier.read_digest = requested_digest),
                  '-infinity'::date)))
     order by rule.id
  loop
    -- The caller holds the lock of every rule that was active before it took the key's; one switched on in between
    -- is left to the key's next correction where another session is judging it.
    if pg_catalog.pg_try_advisory_xact_lock(
         pg_catalog.hashtextextended('hid.ocr.learning.rule:' || contradicted.id, 0)) then
      update ocr.learning_rules rule set status = 'retired', retired_on = (clock_timestamp() at time zone 'UTC')::date
       where rule.id = contradicted.id and rule.status = 'active';
      if found then retired := retired + 1; end if;
    end if;
  end loop;
  return retired;
end
$$;

-- An active rule judged again after a sensitive document's rows were deleted.
-- Granted to no role.
create function ocr.learning_rejudge(requested_rule_id uuid, requested_evidence_removed boolean)
returns boolean
language plpgsql volatile
set search_path = pg_catalog, ocr, pg_temp
as $$
declare
  rule_row record;
  now_holds record;
begin
  select rule.scope, rule.facility_id, rule.field_class, rule.read_digest, rule.suggest_value into rule_row
    from ocr.learning_rules rule where rule.id = requested_rule_id and rule.status = 'active';
  if rule_row.scope is null then
    return false;
  end if;
  if (select count(*) filter (where recent.outcome = 'rejected')
        from (select showing.outcome from ocr.learning_rule_showings showing
               where showing.rule_id = requested_rule_id
                 and (rule_row.scope = 'facility' or not ocr.learning_sealed_facility(showing.facility_id))
               order by showing.showing_no desc limit 10) recent) < 3 then
    if not coalesce(requested_evidence_removed, true) then
      return false;
    end if;
    -- The switch-on terms (ocr.learning_evaluate), for this rule's own value.
    select count(*) filter (where supports.counts)::integer as corrections,
           count(distinct observation.staff_key) filter (where supports.counts)::integer as staff,
           count(distinct observation.facility_id) filter (where supports.counts)::integer as facilities,
           count(*) filter (where observation.suggest_value is distinct from rule_row.suggest_value) as others
      into now_holds
      from ocr.correction_observations observation
     cross join lateral (
       select rule_row.scope = 'facility' or observation.observed_on > coalesce((
                select max(refused.retired_on) from ocr.learning_rules refused
                 where refused.scope = 'facility' and refused.facility_id = observation.facility_id
                   and refused.field_class = rule_row.field_class and refused.read_digest = rule_row.read_digest),
                '-infinity'::date) as counts) supports
     where observation.field_class = rule_row.field_class and observation.read_digest = rule_row.read_digest
       and case rule_row.scope when 'facility' then observation.facility_id = rule_row.facility_id
             else not ocr.learning_sealed_facility(observation.facility_id) end
       and observation.observed_on > greatest((clock_timestamp() at time zone 'UTC')::date - 181, coalesce((
             select max(earlier.retired_on) from ocr.learning_rules earlier
              where earlier.scope = rule_row.scope and earlier.facility_id is not distinct from rule_row.facility_id
                and earlier.field_class = rule_row.field_class and earlier.read_digest = rule_row.read_digest),
             '-infinity'::date));
    if now_holds.corrections >= 5 and now_holds.staff >= 3 and now_holds.others = 0
       and now_holds.facilities >= (case rule_row.scope when 'platform' then 2 else 1 end) then
      update ocr.learning_rules rule
         set supporting_corrections = now_holds.corrections, supporting_staff = now_holds.staff,
             supporting_facilities = now_holds.facilities
       where rule.id = requested_rule_id;
      return false;
    end if;
  end if;
  update ocr.learning_rules rule set status = 'retired', retired_on = (clock_timestamp() at time zone 'UTC')::date
   where rule.id = requested_rule_id;
  return true;
end
$$;

create function ocr.learning_after_validation(requested_validation_id uuid, requested_showings jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = pg_catalog, ocr, auth, platform, pg_temp
as $$
declare
  actor_subject text := platform.current_actor_subject();
  actor_account uuid := platform.current_account_id();
  session_facility uuid := platform.current_facility_id();
  session_membership uuid := platform.current_membership_id();
  recorded integer := 0;
  retired integer := 0;
  activated integer := 0;
  judged record;
  shown record;
  observed record;
  keyed_validation bytea;
  learning_key bytea;
  sealed_session boolean;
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
  select key_row.key into strict learning_key from ocr.learning_key key_row where key_row.id = 1;
  sealed_session := ocr.learning_sealed_facility(session_facility);
  -- Each showing names its rule and that rule's own key (the field and the
  -- digests of the reading's item it was shown on, which ocr-api computes
  -- from the reviewed reading): a showing of any other rule is refused, so a
  -- caller cannot record showings, nor retire, a rule its reading never had.
  -- Nor has a sealed facility a say in a platform rule: none is shown there.
  if requested_showings is null or jsonb_typeof(requested_showings) <> 'array'
     or jsonb_array_length(requested_showings) > 200
     or exists (
       select 1 from jsonb_array_elements(requested_showings) entry
        where jsonb_typeof(entry) <> 'object'
           or (select array_agg(key order by key collate "C") from jsonb_object_keys(entry) key)
              is distinct from array['contextDigest', 'countsIfTaken', 'field', 'readDigest', 'ruleId', 'savedValue']
           or jsonb_typeof(entry -> 'ruleId') <> 'string'
           or entry ->> 'ruleId' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
           or jsonb_typeof(entry -> 'countsIfTaken') <> 'boolean'
           or jsonb_typeof(entry -> 'savedValue') not in ('string', 'null')
           or (jsonb_typeof(entry -> 'savedValue') = 'string'
               and (length(entry ->> 'savedValue') not between 1 and 120
                    or entry ->> 'savedValue' !~ '^[A-Za-z0-9][A-Za-z0-9 .,+/%()''-]*$'))
           or jsonb_typeof(entry -> 'field') <> 'string'
           -- A strength, a frequency or a unit is never shown (ocr.reading_suggestions).
           or entry ->> 'field' not in ('name', 'test', 'diagnosis')
           or jsonb_typeof(entry -> 'readDigest') <> 'string'
           or entry ->> 'readDigest' !~ '^[0-9a-f]{64}$'
           or coalesce(jsonb_typeof(entry -> 'contextDigest') <> 'null', true)
           or not exists (select 1 from ocr.learning_rules rule
                           where rule.id = (entry ->> 'ruleId')::uuid
                             and ((rule.scope = 'platform' and not sealed_session)
                               or rule.facility_id = session_facility)
                             and rule.field_class = entry ->> 'field'
                             and rule.read_digest
                                 = public.hmac(decode(entry ->> 'readDigest', 'hex'), learning_key, 'sha256'))) then
    raise exception using errcode = '22023', message = 'Invalid OCR suggestion showings';
  end if;
  keyed_validation := public.hmac(convert_to(requested_validation_id::text, 'UTF8'), learning_key, 'sha256');
  -- One rule at a time (concurrent showings of the same rule count in turn), and each in one order for everybody:
  -- the rules shown and the active ones of a key this validation observed, then, below, those keys.
  for judged in
    select rule.id from ocr.learning_rules rule
     where rule.id in (select (entry ->> 'ruleId')::uuid from jsonb_array_elements(requested_showings) entry)
        or (rule.status = 'active' and exists (
             select 1 from ocr.correction_observations observation
              where observation.validation_key = keyed_validation and observation.field_class = rule.field_class
                and observation.read_digest = rule.read_digest))
     order by rule.id
  loop
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hid.ocr.learning.rule:' || judged.id, 0));
  end loop;
  -- Showings, then retirement of each rule shown (3 of its last 10 not taken). A suggestion was taken where the value
  -- saved is the rule's own, whatever the caller says it showed; one taken where the reviewer said the paper is out of
  -- date (countsIfTaken false) is no word for the rule.
  for shown in
    select showing.rule_id, case when showing.refused then 'rejected' else 'accepted' end as outcome
      from (select rule.id as rule_id,
                   bool_or(entry ->> 'savedValue' is distinct from rule.suggest_value) as refused,
                   bool_or((entry ->> 'countsIfTaken')::boolean) as counts
              from jsonb_array_elements(requested_showings) entry
              join ocr.learning_rules rule on rule.id = (entry ->> 'ruleId')::uuid
             group by rule.id) showing
     where showing.refused or showing.counts
     order by showing.rule_id
  loop
    insert into ocr.learning_rule_showings (rule_id, validation_key, facility_id, outcome, showing_no)
    values (shown.rule_id, keyed_validation, session_facility, shown.outcome,
      (select coalesce(max(earlier.showing_no), 0) + 1 from ocr.learning_rule_showings earlier
        where earlier.rule_id = shown.rule_id))
    on conflict (rule_id, validation_key) do nothing;
    if found then recorded := recorded + 1; end if;
    update ocr.learning_rules rule set status = 'retired',
           retired_on = (clock_timestamp() at time zone 'UTC')::date
     where rule.id = shown.rule_id and rule.status = 'active'
       and (select count(*) filter (where recent.outcome = 'rejected')
              from (select showing.outcome from ocr.learning_rule_showings showing
                     where showing.rule_id = shown.rule_id
                       and (rule.scope = 'facility' or not ocr.learning_sealed_facility(showing.facility_id))
                     order by showing.showing_no desc limit 10) recent) >= 3;
    if found then retired := retired + 1; end if;
  end loop;
  -- A suggestion taken is a showing and never new evidence for its own rule: the correction that saved the shown rule's
  -- own value for its own key goes, whatever the caller said it showed.
  delete from ocr.correction_observations taken
   using ocr.learning_rules rule
   where taken.validation_key = keyed_validation
     and rule.id in (select (entry ->> 'ruleId')::uuid from jsonb_array_elements(requested_showings) entry)
     and taken.field_class = rule.field_class and taken.read_digest = rule.read_digest
     and taken.suggest_value = rule.suggest_value;
  -- Each key this validation observed: the rules it speaks against, then the switch-on reckoning.
  for observed in
    select distinct observation.field_class, observation.read_digest
      from ocr.correction_observations observation
     where observation.validation_key = keyed_validation
     order by observation.field_class, observation.read_digest
  loop
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
      'hid.ocr.learning:' || observed.field_class || ':' || encode(observed.read_digest, 'hex'), 0));
    retired := retired + ocr.learning_retire_contradicted(observed.field_class, observed.read_digest);
    activated := activated + ocr.learning_evaluate(observed.field_class, observed.read_digest);
  end loop;
  -- Retention: 180 days.
  delete from ocr.learning_rule_showings old_row
   where (old_row.rule_id, old_row.validation_key) in (
     select candidate.rule_id, candidate.validation_key from ocr.learning_rule_showings candidate
      where candidate.shown_on < (clock_timestamp() at time zone 'UTC')::date - 180
      order by candidate.shown_on limit 1000);
  return jsonb_build_object('showings', recorded, 'retired', retired, 'activated', activated);
end
$$;

create function ocr.reading_suggestions(requested_keys jsonb)
returns table (field_class text, read_digest text, context_digest text, rule_id uuid, scope text,
  suggest_value text)
language plpgsql stable security definer
set search_path = pg_catalog, ocr, auth, platform, pg_temp
as $$
declare
  actor_subject text := platform.current_actor_subject();
  session_facility uuid := platform.current_facility_id();
  session_membership uuid := platform.current_membership_id();
  sealed_session boolean;
begin
  if session_facility is null or session_membership is null
     or not coalesce(auth.membership_has_permission(actor_subject, session_membership, session_facility,
       'ocr.job.read'), false) then
    raise exception using errcode = '42501', message = 'OCR job access is required';
  end if;
  if requested_keys is null or jsonb_typeof(requested_keys) <> 'array' or jsonb_array_length(requested_keys) > 500
     or exists (
       select 1 from jsonb_array_elements(requested_keys) entry
        where jsonb_typeof(entry) <> 'object'
           or (select array_agg(key order by key collate "C") from jsonb_object_keys(entry) key)
              is distinct from array['contextDigest', 'field', 'readDigest']
           or jsonb_typeof(entry -> 'field') <> 'string'
           or entry ->> 'field' not in ('name', 'strength', 'frequency', 'test', 'unit', 'diagnosis')
           or jsonb_typeof(entry -> 'readDigest') <> 'string'
           or entry ->> 'readDigest' !~ '^[0-9a-f]{64}$'
           or case when entry ->> 'field' in ('strength', 'frequency', 'unit')
                then coalesce(jsonb_typeof(entry -> 'contextDigest') <> 'string'
                  or entry ->> 'contextDigest' !~ '^[0-9a-f]{64}$', true)
                else coalesce(jsonb_typeof(entry -> 'contextDigest') <> 'null', true) end) then
    raise exception using errcode = '22023', message = 'Invalid OCR suggestion keys';
  end if;
  -- No platform rule crosses the seal: a sealed facility sees only its own. Nor does one come back to a facility whose
  -- staff refused the same value for the same key. And a strength, a frequency or a unit is never answered: a right "5mg"
  -- and a misread one are the same key, so a rule would question a right dose (reviews of 2026-12-28).
  sealed_session := ocr.learning_sealed_facility(session_facility);
  return query
    with learning_key as (
      select key_row.key from ocr.learning_key key_row where key_row.id = 1
    ), wanted as (
      -- The caller's digests, and the keyed digest the rules are stored under.
      select distinct entry ->> 'field' as field, entry ->> 'readDigest' as digest,
             entry ->> 'contextDigest' as context,
             public.hmac(decode(entry ->> 'readDigest', 'hex')
                 || coalesce(decode(entry ->> 'contextDigest', 'hex'), ''::bytea),
               (select learning_key.key from learning_key), 'sha256') as keyed_digest
        from jsonb_array_elements(requested_keys) entry
    ), facility_on as (
      select coalesce((select switch.enabled from ocr.learning_switches switch
                        where switch.scope = 'facility' and switch.facility_id = session_facility), true) as enabled
    ), platform_on as (
      select coalesce((select switch.enabled from ocr.learning_switches switch
                        where switch.scope = 'platform'), true) as enabled
    ), candidates as (
      select wanted.field, wanted.digest, wanted.context, rule.id, rule.scope, rule.suggest_value,
             row_number() over (partition by wanted.field, wanted.keyed_digest
                                order by case rule.scope when 'facility' then 0 else 1 end) as preference
        from wanted
        join ocr.learning_rules rule
          on rule.field_class = wanted.field and rule.read_digest = wanted.keyed_digest and rule.status = 'active'
       where rule.field_class in ('name', 'test', 'diagnosis')
         and (select facility_on.enabled from facility_on)
         and ((rule.scope = 'facility' and rule.facility_id = session_facility)
          or (rule.scope = 'platform' and not sealed_session and (select platform_on.enabled from platform_on)
              and not exists (
                select 1 from ocr.learning_rules refused
                 where refused.scope = 'facility' and refused.facility_id = session_facility
                   and refused.status = 'retired' and refused.field_class = rule.field_class
                   and refused.read_digest = rule.read_digest and refused.suggest_value = rule.suggest_value)))
    )
    select candidates.field, candidates.digest, candidates.context, candidates.id, candidates.scope,
           candidates.suggest_value
      from candidates where candidates.preference = 1;
end
$$;

-- The owner kill switch: a platform super admin turns a rule set off or on.
create function ocr.set_learning_switch(
  requested_scope text, requested_facility_id uuid, requested_enabled boolean, requested_reason text
) returns void
language plpgsql volatile security definer
set search_path = pg_catalog, ocr, audit, auth, identity, platform, pg_temp
as $$
declare
  actor_subject text := platform.current_actor_subject();
  actor_account uuid := platform.current_account_id();
  correlation text := platform.current_correlation_id();
  previous boolean;
begin
  if actor_account is null or correlation is null
     or platform.current_purpose_of_use() is distinct from 'healthcare-operations'
     or platform.current_facility_id() is not null or platform.current_membership_id() is not null
     or not auth.account_has_platform_permission(actor_account, 'platform.admin.access')
     or not exists (
       select 1 from auth.account_roles assignment
         join auth.roles role_row on role_row.code = assignment.role_code and role_row.active
        where assignment.account_id = actor_account and assignment.scope_type = 'platform'
          and assignment.revoked_at is null
          and assignment.role_code = 'platform_super_admin') then
    raise exception using errcode = '42501', message = 'Platform super admin is required';
  end if;
  if requested_scope is null or requested_scope not in ('facility', 'platform')
     or (requested_scope = 'facility') <> (requested_facility_id is not null)
     or requested_enabled is null
     or requested_reason is null or length(btrim(requested_reason)) not between 1 and 240
     or length(requested_reason) > 240 then
    raise exception using errcode = '22023', message = 'Invalid OCR learning switch';
  end if;
  if requested_facility_id is not null then
    perform 1 from identity.facilities facility where facility.id = requested_facility_id for share;
    if not found then
      raise exception using errcode = 'P0002', message = 'Facility not found';
    end if;
  end if;
  select switch.enabled into previous from ocr.learning_switches switch
   where switch.scope = requested_scope and switch.facility_id is not distinct from requested_facility_id
   for update;
  if found then
    update ocr.learning_switches switch
       set enabled = requested_enabled, reason = btrim(requested_reason), set_by_account_id = actor_account,
           set_at = clock_timestamp()
     where switch.scope = requested_scope and switch.facility_id is not distinct from requested_facility_id;
  else
    insert into ocr.learning_switches (scope, facility_id, enabled, reason, set_by_account_id)
    values (requested_scope, requested_facility_id, requested_enabled, btrim(requested_reason), actor_account);
  end if;
  insert into audit.events (
    correlation_id, actor_type, actor_subject, actor_account_id, actor_membership_id,
    facility_id, action, outcome, resource_type, resource_id, purpose_of_use,
    reason, provenance, source_system, details
  ) values (
    correlation, 'platform', actor_subject, actor_account, null, null,
    'admin.ocr.learning-switch.set', 'success',
    case requested_scope when 'facility' then 'facility' else 'ocr-learning' end,
    coalesce(requested_facility_id::text, 'platform'),
    'healthcare-operations', btrim(requested_reason), 'application', 'identity-api',
    jsonb_build_object('scope', requested_scope, 'enabled', requested_enabled,
      'previousEnabled', coalesce(previous, true))
  );
end
$$;

create function ocr.learning_overview()
returns table (scope text, facility_id uuid, enabled boolean, active_rules integer, retired_rules integer,
  showings_180d integer, rejected_180d integer)
language plpgsql stable security definer
set search_path = pg_catalog, ocr, auth, platform, pg_temp
as $$
declare
  actor_account uuid := platform.current_account_id();
begin
  if actor_account is null or platform.current_facility_id() is not null
     or platform.current_membership_id() is not null
     or not auth.account_has_platform_permission(actor_account, 'platform.admin.access') then
    raise exception using errcode = '42501', message = 'Platform administration authority is required';
  end if;
  return query
    with sets as (
      select 'platform'::text as scope, null::uuid as facility_id
      union
      select rule.scope, rule.facility_id from ocr.learning_rules rule where rule.scope = 'facility'
      union
      select switch.scope, switch.facility_id from ocr.learning_switches switch where switch.scope = 'facility'
    )
    select sets.scope, sets.facility_id,
           coalesce((select switch.enabled from ocr.learning_switches switch
                      where switch.scope = sets.scope and switch.facility_id is not distinct from sets.facility_id), true),
           (select count(*)::integer from ocr.learning_rules rule
             where rule.scope = sets.scope and rule.facility_id is not distinct from sets.facility_id
               and rule.status = 'active'),
           (select count(*)::integer from ocr.learning_rules rule
             where rule.scope = sets.scope and rule.facility_id is not distinct from sets.facility_id
               and rule.status = 'retired'),
           (select count(*)::integer from ocr.learning_rule_showings showing
              join ocr.learning_rules rule on rule.id = showing.rule_id
             where rule.scope = sets.scope and rule.facility_id is not distinct from sets.facility_id
               and showing.shown_on >= (clock_timestamp() at time zone 'UTC')::date - 180),
           (select count(*)::integer from ocr.learning_rule_showings showing
              join ocr.learning_rules rule on rule.id = showing.rule_id
             where rule.scope = sets.scope and rule.facility_id is not distinct from sets.facility_id
               and showing.outcome = 'rejected' and showing.shown_on >= (clock_timestamp() at time zone 'UTC')::date - 180)
      from sets
     order by sets.scope desc, sets.facility_id;
end
$$;

-- The platform-wide review-outcome summary (phase 1's outcomes, every
-- facility), aggregate only, suppressed here.
create function ocr.review_outcome_summary(requested_from date, requested_to date)
returns table (group_type text, week text, facility_id uuid, kind text, prompt_version text, measure text,
  value bigint)
language plpgsql volatile security definer
set search_path = pg_catalog, ocr, audit, auth, platform, pg_temp
as $$
declare
  actor_subject text := platform.current_actor_subject();
  actor_account uuid := platform.current_account_id();
  correlation text := platform.current_correlation_id();
  reviews_read integer;
  truncated boolean;
begin
  if actor_account is null or correlation is null
     or platform.current_facility_id() is not null or platform.current_membership_id() is not null
     or not auth.account_has_platform_permission(actor_account, 'platform.admin.access')
     or not auth.account_has_platform_permission(actor_account, 'platform.operations.read') then
    raise exception using errcode = '42501', message = 'Platform administration authority is required';
  end if;
  if requested_from is null or requested_to is null or requested_to < requested_from
     or requested_to - requested_from + 1 > 104 then
    raise exception using errcode = '22023', message = 'Invalid OCR quality summary range';
  end if;
  -- A second read in the same transaction starts again.
  if to_regclass('pg_temp.review_outcome_rows') is not null then drop table pg_temp.review_outcome_rows; end if;
  if to_regclass('pg_temp.review_outcome_summary_rows') is not null then
    drop table pg_temp.review_outcome_summary_rows;
  end if;
  -- The read of every facility's validations happens inside a summary run
  -- (the policy ocr_validations_quality_summary), ended right after it.
  insert into ocr.quality_summary_runs (transaction_id) values (pg_current_xact_id());
  create temporary table review_outcome_rows on commit drop as
    select to_char(validation.created_at at time zone 'UTC', 'IYYY-"W"IW') as week, validation.facility_id,
           validation.provenance -> 'reviewOutcome' as outcome
      from ocr.validations validation
     where validation.created_at >= requested_from::timestamp at time zone 'UTC'
       and validation.created_at < (requested_to + 1)::timestamp at time zone 'UTC'
       and validation.provenance -> 'reviewOutcome' ->> 'schema' = 'hid.ocr.review-outcome/v1'
     order by validation.created_at limit 50001;
  delete from ocr.quality_summary_runs run where run.transaction_id = pg_current_xact_id();
  select count(*) into reviews_read from review_outcome_rows;
  truncated := reviews_read > 50000;
  if truncated then
    delete from review_outcome_rows where ctid = (select max(ctid) from review_outcome_rows);
    reviews_read := 50000;
  end if;
  create temporary table review_outcome_summary_rows on commit drop as
    with outcomes as (
      select review_outcome_rows.week, review_outcome_rows.facility_id, review_outcome_rows.outcome,
             case when review_outcome_rows.outcome ->> 'promptVersion' ~ '^[A-Za-z0-9][A-Za-z0-9._+:-]{0,119}$'
                  then review_outcome_rows.outcome ->> 'promptVersion' end as prompt_version
        from review_outcome_rows
    ), items as (
      select outcomes.week, outcomes.facility_id, outcomes.prompt_version,
             case when bucket ->> 'kind' ~ '^[a-z][a-z0-9_]{0,63}$' then bucket ->> 'kind' else 'other' end as kind,
             case when bucket ->> 'decision' ~ '^[a-z][a-z0-9_]{0,63}$' then bucket ->> 'decision' else 'other' end
               as decision,
             (bucket ->> 'items')::bigint as items,
             case when jsonb_typeof(bucket -> 'changeReasons' -> 'clinical_update') = 'number'
                   and bucket -> 'changeReasons' ->> 'clinical_update' ~ '^[0-9]{1,6}$'
                   and bucket ->> 'decision' = 'kept_changed'
                  then least((bucket -> 'changeReasons' ->> 'clinical_update')::bigint, (bucket ->> 'items')::bigint)
                  else 0 end as clinical_updates
        from outcomes
        cross join lateral jsonb_array_elements(case when jsonb_typeof(outcomes.outcome -> 'buckets') = 'array'
                                                     then outcomes.outcome -> 'buckets' else '[]'::jsonb end) bucket
       where jsonb_typeof(bucket) = 'object' and jsonb_typeof(bucket -> 'items') = 'number'
         and (bucket ->> 'items') ~ '^[0-9]{1,6}$'
    ), item_groups as (
      select items.week, items.facility_id, items.kind, items.prompt_version, items.decision,
             sum(items.items)::bigint as items, sum(items.clinical_updates)::bigint as clinical_updates,
             sum(sum(items.items)) over (partition by items.week, items.facility_id, items.kind, items.prompt_version)
               as group_items
        from items group by items.week, items.facility_id, items.kind, items.prompt_version, items.decision
    ), review_groups as (
      select outcomes.week, outcomes.facility_id, outcomes.prompt_version,
             count(*) as reviews,
             count(*) filter (where outcomes.outcome ->> 'disposition' = 'validated'
                                and not outcomes.outcome ? 'error') as validated,
             count(*) filter (where outcomes.outcome ->> 'disposition' = 'rejected'
                                and not outcomes.outcome ? 'error') as rejected,
             count(*) filter (where outcomes.outcome -> 'estimated' = 'true'::jsonb) as estimated,
             count(*) filter (where outcomes.outcome ? 'error') as summary_failed
        from outcomes group by outcomes.week, outcomes.facility_id, outcomes.prompt_version
    )
    select 'item'::text as group_type, item_groups.week, item_groups.facility_id, item_groups.kind,
           item_groups.prompt_version, item_groups.decision as measure, item_groups.items as value
      from item_groups where item_groups.group_items >= 20
    union all
    select 'item', item_groups.week, item_groups.facility_id, item_groups.kind, item_groups.prompt_version,
           'changed_clinical_update', item_groups.clinical_updates
      from item_groups
     where item_groups.group_items >= 20 and item_groups.decision = 'kept_changed' and item_groups.clinical_updates > 0
    union all
    select distinct 'item', item_groups.week, item_groups.facility_id, item_groups.kind, item_groups.prompt_version,
           'suppressed', 0::bigint
      from item_groups where item_groups.group_items < 20
    union all
    select 'review', review_groups.week, review_groups.facility_id, null, review_groups.prompt_version, metric.name,
           metric.value
      from review_groups
      cross join lateral (values ('reviews', review_groups.reviews), ('validated', review_groups.validated),
                                 ('rejected', review_groups.rejected), ('estimated', review_groups.estimated),
                                 ('summary_failed', review_groups.summary_failed)) metric(name, value)
     where review_groups.reviews >= 20
    union all
    select 'review', review_groups.week, review_groups.facility_id, null, review_groups.prompt_version,
           'suppressed', 0::bigint
      from review_groups where review_groups.reviews < 20;
  insert into audit.events (
    correlation_id, actor_type, actor_subject, actor_account_id, actor_membership_id,
    facility_id, action, outcome, resource_type, resource_id, purpose_of_use,
    reason, provenance, source_system, details
  ) values (
    correlation, 'platform', actor_subject, actor_account, null, null,
    'admin.ocr.quality-summary.read', 'success', 'ocr-quality-summary', 'platform',
    'healthcare-operations', null, 'application', 'identity-api',
    jsonb_build_object('from', requested_from, 'to', requested_to, 'reviews', reviews_read, 'truncated', truncated,
      'rows', (select count(*) from review_outcome_summary_rows),
      'suppressedGroups', (select count(*) from review_outcome_summary_rows summary_row
                            where summary_row.measure = 'suppressed'))
  );
  return query
    select summary_row.group_type, summary_row.week, summary_row.facility_id, summary_row.kind,
           summary_row.prompt_version, summary_row.measure, summary_row.value
      from review_outcome_summary_rows summary_row
     order by summary_row.week, summary_row.facility_id, summary_row.group_type, summary_row.kind,
              summary_row.prompt_version, summary_row.measure;
end
$$;

-- The OCR worker deletes showings older than 180 days with its 7-day sweep (as
-- ocr.purge_correction_observations does for 0172's rows), so they go even
-- where nobody validates any more.
create function ocr.purge_learning_showings(requested_limit integer)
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
  delete from ocr.learning_rule_showings old_row
   where (old_row.rule_id, old_row.validation_key) in (
     select candidate.rule_id, candidate.validation_key from ocr.learning_rule_showings candidate
      where candidate.shown_on < (clock_timestamp() at time zone 'UTC')::date - 180
      order by candidate.shown_on limit requested_limit);
  get diagnostics removed = row_count;
  return removed;
end
$$;

-- 3. Owners, policies, ACLs.
do $$
declare
  ocr_owner name := (select pg_get_userbyid(relowner) from pg_class where oid = 'ocr.jobs'::regclass);
begin
  if ocr_owner <> current_user then
    execute format('alter table ocr.learning_rules owner to %I', ocr_owner);
    execute format('alter table ocr.learning_rule_showings owner to %I', ocr_owner);
    execute format('alter table ocr.learning_switches owner to %I', ocr_owner);
    execute format('alter table ocr.quality_summary_runs owner to %I', ocr_owner);
    execute format('alter function ocr.learning_sealed_facility(uuid) owner to %I', ocr_owner);
    execute format('alter function ocr.learning_evaluate(text,bytea) owner to %I', ocr_owner);
    execute format('alter function ocr.learning_rejudge(uuid,boolean) owner to %I', ocr_owner);
    execute format('alter function ocr.learning_retire_contradicted(text,bytea) owner to %I', ocr_owner);
    execute format('alter function ocr.learning_after_validation(uuid,jsonb) owner to %I', ocr_owner);
    execute format('alter function ocr.reading_suggestions(jsonb) owner to %I', ocr_owner);
    execute format('alter function ocr.set_learning_switch(text,uuid,boolean,text) owner to %I', ocr_owner);
    execute format('alter function ocr.learning_overview() owner to %I', ocr_owner);
    execute format('alter function ocr.review_outcome_summary(date,date) owner to %I', ocr_owner);
    execute format('alter function ocr.purge_learning_showings(integer) owner to %I', ocr_owner);
  end if;
  execute format('create policy quality_summary_runs_owner on ocr.quality_summary_runs for all to %I '
    || 'using (true) with check (true)', ocr_owner);
end
$$;

-- The other owner policies compare the running role with the table's owner,
-- not with a name written here.
create policy learning_rules_owner on ocr.learning_rules for all
  using (current_user = (select pg_get_userbyid(relation.relowner) from pg_class relation
                          where relation.oid = 'ocr.learning_rules'::regclass))
  with check (current_user = (select pg_get_userbyid(relation.relowner) from pg_class relation
                               where relation.oid = 'ocr.learning_rules'::regclass));
create policy learning_rule_showings_owner on ocr.learning_rule_showings for all
  using (current_user = (select pg_get_userbyid(relation.relowner) from pg_class relation
                          where relation.oid = 'ocr.learning_rule_showings'::regclass))
  with check (current_user = (select pg_get_userbyid(relation.relowner) from pg_class relation
                               where relation.oid = 'ocr.learning_rule_showings'::regclass));
create policy learning_switches_owner on ocr.learning_switches for all
  using (current_user = (select pg_get_userbyid(relation.relowner) from pg_class relation
                          where relation.oid = 'ocr.learning_switches'::regclass))
  with check (current_user = (select pg_get_userbyid(relation.relowner) from pg_class relation
                               where relation.oid = 'ocr.learning_switches'::regclass));

-- The summary's read of ocr.validations: for the OCR owner only, while this
-- transaction holds a summary run (ACCESS EXCLUSIVE, held since section 0b).
do $$
declare
  ocr_owner name := (select pg_get_userbyid(relowner) from pg_class where oid = 'ocr.jobs'::regclass);
begin
  execute format('create policy ocr_validations_quality_summary on ocr.validations for select to %I '
    || 'using (exists (select 1 from ocr.quality_summary_runs run '
    || 'where run.transaction_id = pg_current_xact_id_if_assigned()))', ocr_owner);
end
$$;
comment on policy ocr_validations_quality_summary on ocr.validations is
  '0173: the OCR functions'' owner reads every facility''s validations only while this transaction holds a row in ocr.quality_summary_runs, which only ocr.review_outcome_summary writes, for its read alone.';

revoke all on function ocr.learning_sealed_facility(uuid), ocr.learning_evaluate(text,bytea),
  ocr.learning_rejudge(uuid,boolean), ocr.learning_retire_contradicted(text,bytea),
  ocr.learning_after_validation(uuid,jsonb), ocr.reading_suggestions(jsonb),
  ocr.set_learning_switch(text,uuid,boolean,text), ocr.learning_overview(),
  ocr.review_outcome_summary(date,date), ocr.purge_learning_showings(integer) from public;

comment on function ocr.purge_learning_showings(integer) is
  '0173: the OCR worker deletes suggestion showings older than 180 days, oldest first, up to the limit.';
comment on function ocr.learning_sealed_facility(uuid) is
  '0173: whether a facility is a sealed demo (0098) or sealed QA (0123) one, whose made-up corrections never count for a platform rule and which sees none. Granted to no role.';
comment on function ocr.learning_evaluate(text,bytea) is
  '0173: switches a correction rule on for one key (facility, then platform) when its evidence of the last 180 days, after any retirement, is >= 5 identical corrections from >= 3 staff with no conflict (platform: >= 2 facilities, sealed facilities left out altogether, and a facility''s corrections up to the day its own rule for the key retired no support). Granted to no role.';
comment on function ocr.learning_rejudge(uuid,boolean) is
  '0173: judges an active rule again after a sensitive document''s showings or observations were deleted (0174): retires it when 3 of its last 10 showings were not taken or its corrections no longer reach the switch-on terms, else takes the counts as they are now. Granted to no role.';
comment on function ocr.learning_retire_contradicted(text,bytea) is
  '0173: retires each active rule of one key that a correction since its last retirement speaks against (another value saved, or none of a list). Granted to no role.';
comment on function ocr.learning_after_validation(uuid,jsonb) is
  '0173: ocr-api says what was saved where a suggestion was shown; taken means the rule''s own value, and its correction is then no new evidence. Retires a rule not taken in 3 of its last 10 showings and each one a correction speaks against, and evaluates the keys the validation observed (0172).';
comment on function ocr.reading_suggestions(jsonb) is
  '0173: the active rule (facility first, then platform; no platform rule at a sealed facility; a rule set switched off is left out, as is a platform rule whose value the facility''s own retired rule had; never a strength, a frequency or a unit) for each key of a reading, for staff holding ocr.job.read at the session facility.';
comment on function ocr.set_learning_switch(text,uuid,boolean,text) is
  '0173: a platform super admin turns the platform''s or a facility''s OCR suggestion rules off or on (the owner kill switch; on without a row). Audited.';
comment on function ocr.learning_overview() is
  '0173: counts of OCR learning rules, switches and showings per rule set, for platform administrators.';
comment on function ocr.review_outcome_summary(date,date) is
  '0173: the phase-1 review outcomes of every facility summed by ISO week, facility, kind, prompt version (and decision, with the items changed because the paper was out of date counted apart); groups under 20 suppressed; for platform administrators holding platform.operations.read. Audited.';

-- Grants (the same in runtime-grants.sql's 0173 block).
do $$
declare
  wanted record;
begin
  for wanted in
    select * from (values
      ('hid_ocr_runtime', 'usage on schema ocr'),
      ('hid_identity_runtime', 'usage on schema ocr'),
      ('hid_ocr_worker', 'usage on schema ocr'),
      ('hid_ocr_worker', 'execute on function ocr.purge_learning_showings(integer)'),
      ('hid_ocr_runtime', 'execute on function ocr.learning_after_validation(uuid,jsonb), '
        || 'ocr.reading_suggestions(jsonb)'),
      ('hid_identity_runtime', 'execute on function ocr.set_learning_switch(text,uuid,boolean,text), '
        || 'ocr.learning_overview(), ocr.review_outcome_summary(date,date)'))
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
   where proc.oid in ('ocr.learning_after_validation(uuid,jsonb)'::regprocedure,
       'ocr.reading_suggestions(jsonb)'::regprocedure,
       'ocr.set_learning_switch(text,uuid,boolean,text)'::regprocedure,
       'ocr.learning_overview()'::regprocedure,
       'ocr.review_outcome_summary(date,date)'::regprocedure,
       'ocr.purge_learning_showings(integer)'::regprocedure)
     and (not proc.prosecdef or proc.proowner <> ocr_owner or proc.proconfig is null
          or proc.proconfig[1] not like 'search_path=pg_catalog, ocr, %');
  if mismatch is not null then mismatch := 'attributes of ' || mismatch; end if;
  if mismatch is null and exists (
       select 1 from pg_proc proc
        where proc.oid in ('ocr.learning_evaluate(text,bytea)'::regprocedure,
            'ocr.learning_rejudge(uuid,boolean)'::regprocedure,
            'ocr.learning_retire_contradicted(text,bytea)'::regprocedure,
            'ocr.learning_sealed_facility(uuid)'::regprocedure)
          and (proc.prosecdef or proc.proowner <> ocr_owner or proc.proconfig is null)) then
    mismatch := 'attributes of ocr.learning_evaluate(text,bytea), ocr.learning_rejudge(uuid,boolean), '
      || 'ocr.learning_retire_contradicted(text,bytea) or '
      || 'ocr.learning_sealed_facility(uuid)';
  end if;
  if mismatch is null then
    select string_agg(format('%s to %s', proc.oid::regprocedure, coalesce(grantee.rolname, 'PUBLIC')), '; ')
      into mismatch
      from pg_proc proc, aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) privilege
      left join pg_roles grantee on grantee.oid = privilege.grantee
     where proc.pronamespace = 'ocr'::regnamespace
       and proc.proname in ('learning_sealed_facility', 'learning_evaluate', 'learning_rejudge',
         'learning_retire_contradicted',
         'learning_after_validation', 'reading_suggestions',
         'set_learning_switch', 'learning_overview', 'review_outcome_summary', 'purge_learning_showings')
       and privilege.grantee <> proc.proowner
       and (proc.proname, coalesce(grantee.rolname, 'PUBLIC')) not in (
         ('learning_after_validation', 'hid_ocr_runtime'), ('reading_suggestions', 'hid_ocr_runtime'),
         ('set_learning_switch', 'hid_identity_runtime'), ('learning_overview', 'hid_identity_runtime'),
         ('review_outcome_summary', 'hid_identity_runtime'), ('purge_learning_showings', 'hid_ocr_worker'));
    if mismatch is not null then mismatch := 'unexpected EXECUTE: ' || mismatch; end if;
  end if;
  if mismatch is null and (select count(*) from pg_class class_row
        where class_row.oid in ('ocr.learning_rules'::regclass, 'ocr.learning_rule_showings'::regclass,
                                'ocr.learning_switches'::regclass, 'ocr.quality_summary_runs'::regclass)
          and class_row.relowner = ocr_owner and class_row.relrowsecurity and class_row.relforcerowsecurity
          and (select count(*) from pg_policy policy_row where policy_row.polrelid = class_row.oid) = 1
          and not exists (select 1 from aclexplode(coalesce(class_row.relacl, acldefault('r', class_row.relowner))) privilege
                           where privilege.grantee <> class_row.relowner)) <> 4 then
    mismatch := 'the owner, row-level security, policy or ACL of the 0173 tables';
  end if;
  if mismatch is null and (
       (select count(*) from pg_policy policy_row where policy_row.polrelid = 'ocr.validations'::regclass) <> 3
       or not exists (select 1 from pg_policy policy_row
                       where policy_row.polrelid = 'ocr.validations'::regclass
                         and policy_row.polname = 'ocr_validations_quality_summary'
                         and policy_row.polcmd = 'r' and policy_row.polpermissive
                         and policy_row.polroles = array[ocr_owner] and policy_row.polwithcheck is null
                         and pg_get_expr(policy_row.polqual, policy_row.polrelid) =
                           '(EXISTS ( SELECT 1
   FROM ocr.quality_summary_runs run
  WHERE (run.transaction_id = pg_current_xact_id_if_assigned())))')
       or not exists (select 1 from pg_policy policy_row
                       where policy_row.polrelid = 'ocr.quality_summary_runs'::regclass
                         and policy_row.polname = 'quality_summary_runs_owner' and policy_row.polcmd = '*'
                         and policy_row.polroles = array[ocr_owner])) then
    mismatch := 'the policy ocr_validations_quality_summary or quality_summary_runs_owner';
  end if;
  if mismatch is not null then
    raise exception using errcode = '55000', message = format('0173: post-check failed: %s', mismatch);
  end if;
end;
$$;
