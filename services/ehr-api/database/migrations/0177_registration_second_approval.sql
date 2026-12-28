-- 0177: a second approver may register the person in a NIN registration case
-- under review as a new patient. Written on staging-novu-ci-20261005 at
-- 9d10eec7 (0001-0171 applied) as provisional 0226; numbered 0177 on 28
-- December 2026 (#258), after #430's 0172, SX-6's 0173, ID-8's 0174-0175 and
-- CHW-1's 0176. Nothing here reads or replaces what those files add. The owner
-- signs in config/production-schema-compatibility.json (reviewed_by).
--
-- Today a NIN case in review_required (0011) can only be linked to one of the
-- patients listed for it: identity-api offers nothing else, and the trigger
-- also lets it be rejected or cancelled. A registration without a NIN (0130)
-- can also be decided "a new patient", by an approver who did not start it and
-- with a written reason. This file gives a NIN case the same decision.
--
-- WHAT IT DOES (nothing else)
-- 1. identity.validate_registration_case_write() (0011, 0130): one more
--    transition for a NIN case, review_required -> approved_new_identity, only
--      when the reviewer's account is not the account that started the case,
--      when the case's patient is active, was registered with a NIN, and holds
--      this case's own checked NIN and no other identifier, and
--      when that patient is not one of the patients listed for the case.
--    Every other rule of the trigger stays (the reviewer is the caller, holds
--    identity.registration.approve at the case's facility, the version moves by
--    one, the person's details and the NIN evidence do not change), and so does
--    the table's own check that a review has a reason of 8 to 500 characters.
--    One exact replacement in the function's own text, its md5 pinned before
--    and after; CREATE OR REPLACE keeps its owner, ACL, SECURITY DEFINER and
--    search_path.
-- 2. The two insert policies that decision needs, each with the same rule (not
--    the account that started the case):
--      patients_registration_insert on identity.patients;
--      patient_identifiers_registration_insert on identity.patient_identifiers:
--      only the case's own NIN, on a patient registered with a NIN who has the
--      case's details.
--    The pending_new_identity_approval and link_existing parts are as before. So
--    the second policy still admits the case's NIN on a listed patient (0011, for
--    a link); the trigger refuses to decide "a new patient" with that patient.
--    The policies allow these rows while the case is under review; that a
--    decision makes one patient is held by Identity's transaction, as it has
--    been since 0011 for a case with nobody listed.
-- No table, column, index, permission or grant changes; runtime-grants.sql is
-- not touched. No row is written.
--
-- Locks: ACCESS SHARE on identity.registration_cases and
-- identity.registration_case_candidates (the policies read them) and, for ALTER
-- POLICY, ACCESS EXCLUSIVE on identity.patients and
-- identity.patient_identifiers, held to commit: a few milliseconds. NOWAIT, 50
-- attempts 100 ms apart (about 5 seconds), else 55P03 "...stayed busy for 5
-- seconds; nothing applied; run the release again at a quieter time". When this
-- transaction already holds an earlier migration's strong locks (the runner's
-- dry run), one attempt and 55P03 "...so it does not wait; ..." at once. Both
-- are the runner's retryable busy refusals.
--
-- Old services on this schema: today's identity-api refuses the decision itself
-- (409) before it writes, so nothing changes until the identity-api of this
-- release runs. The new identity-api on the old schema is refused by the
-- database (42501) and nothing is written.
--
-- Undo: the 0011 texts of the two policies and 0130's body of the trigger
-- function. Cases already decided keep their decision (the trigger checks
-- writes, not rows).

do $migration$
declare
  validate constant regprocedure := to_regprocedure('identity.validate_registration_case_write()');
  body_before constant text := '608b7518739c3abbba5bb88a10fed59d';
  body_after constant text := '5a97cdd4fe41c2842852658e97975ebe';
  old_part constant text := $old$or (old.status = 'review_required' and new.status in ('linked_existing', 'rejected', 'cancelled'))
     )$old$;
  new_part constant text := $new$or (old.status = 'review_required' and new.status in ('linked_existing', 'rejected', 'cancelled'))
       -- 0177: or a new patient, decided by someone other than the person who started the case: an active patient
       -- registered with a NIN, who holds this case's checked NIN and no identifier from anywhere else, and is not
       -- one of the patients listed for it.
       or (old.status = 'review_required' and new.status = 'approved_new_identity'
           and actor_account <> old.created_by_account_id
           and exists (select 1 from identity.patients patient
                         join identity.patient_identifiers identifier on identifier.patient_id = patient.id
                        where patient.id = new.resolved_patient_id and patient.status = 'active'
                          and patient.source_system = 'hid-nin-registration'
                          and identifier.registration_case_id = old.id
                          and identifier.identifier_type = 'nin' and identifier.lookup_hmac = old.nin_lookup_hmac
                          and identifier.verified and identifier.revoked_at is null)
           and not exists (select 1 from identity.patient_identifiers other
                            where other.patient_id = new.resolved_patient_id
                              and other.registration_case_id is distinct from old.id)
           and not exists (select 1 from identity.registration_case_candidates candidate
                            where candidate.case_id = old.id and candidate.patient_id = new.resolved_patient_id))
     )$new$;
  source text;
  attributes_before text;
  mismatch text;
  attempt integer := 0;
  holding constant boolean := exists (
    select 1 from pg_locks held
      join pg_class relation on relation.oid = held.relation
      join pg_namespace namespace on namespace.oid = relation.relnamespace
     where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
       and held.database = (select database_row.oid from pg_database database_row
                             where database_row.datname = current_database())
       and held.mode in ('ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock')
       and namespace.nspname <> 'migration');
begin
  -- 0. Preconditions (catalog reads only; 55000 and nothing applied).
  if validate is null or to_regclass('identity.unknown_patients') is null then
    raise exception using errcode = '55000', message = '0177: 0001-0171 must be applied first';
  end if;
  if (select md5(proc.prosrc) from pg_proc proc where proc.oid = validate) = body_after then
    raise exception using errcode = '55000', message = '0177: already applied';
  end if;
  if (select md5(proc.prosrc) from pg_proc proc where proc.oid = validate) <> body_before then
    raise exception using errcode = '55000',
      message = '0177: identity.validate_registration_case_write is not as 0130 left it; nothing applied';
  end if;
  if not exists (select 1 from pg_trigger trigger_row
                  where trigger_row.tgrelid = 'identity.registration_cases'::regclass and trigger_row.tgfoid = validate
                    and trigger_row.tgname = 'registration_cases_validate_write' and trigger_row.tgenabled = 'O') then
    raise exception using errcode = '55000', message = '0177: registration_cases_validate_write is not as 0011 made it';
  end if;
  select format('%s|%s|%s|%s|%s', proc.proowner, proc.proacl, proc.prosecdef, proc.provolatile, proc.proconfig)
    into attributes_before from pg_proc proc where proc.oid = validate;

  -- 0b. Locks (see Locks).
  loop
    attempt := attempt + 1;
    begin
      lock table identity.registration_cases, identity.registration_case_candidates in access share mode nowait;
      lock table identity.patients, identity.patient_identifiers in access exclusive mode nowait;
      exit;
    exception when lock_not_available then
      if holding then
        raise exception using errcode = '55P03',
          message = '0177: identity.patients, identity.patient_identifiers, identity.registration_cases or '
            || 'identity.registration_case_candidates is busy, and this transaction already holds an earlier '
            || 'migration''s locks, so it does not wait; nothing applied; run the release again at a quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0177: identity.patients, identity.patient_identifiers, identity.registration_cases or '
            || 'identity.registration_case_candidates stayed busy for 5 seconds; nothing applied; run the release again '
            || 'at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;

  -- 0c. The two policies, under the locks: printing them opens the tables they read.
  select string_agg(expected.policy_name, ', ') into mismatch
    from (values
      ('identity.patients'::regclass, 'patients_registration_insert', 'bfef38a6b4a4244c3788e3b4ae00a7a0'),
      ('identity.patient_identifiers'::regclass, 'patient_identifiers_registration_insert', 'f5324652ebdd25268ba49d53e12aeec2')
    ) expected(relation, policy_name, check_md5)
   where not exists (select 1 from pg_policy policy
                      where policy.polrelid = expected.relation and policy.polname = expected.policy_name
                        and policy.polcmd = 'a' and policy.polpermissive and policy.polroles = '{0}'
                        and md5(pg_get_expr(policy.polwithcheck, policy.polrelid)) = expected.check_md5);
  if mismatch is not null then
    raise exception using errcode = '55000', message = '0177: these policies are not as 0011 made them: ' || mismatch;
  end if;

  -- 1. The case trigger.
  source := pg_get_functiondef(validate);
  if length(source) - length(replace(source, old_part, '')) <> length(old_part) then
    raise exception using errcode = '55000',
      message = '0177: identity.validate_registration_case_write is not as 0130 wrote it; nothing applied';
  end if;
  execute replace(source, old_part, new_part);

  -- 2. The two insert policies.
  alter policy patients_registration_insert on identity.patients
    with check (
      source_system = 'hid-nin-registration'
      and account_id is null
      and phone_e164_ciphertext is null
      and phone_lookup_hmac is null
      and email_ciphertext is null
      and email_lookup_hmac is null
      and nin_last4 is null
      and nin_hash is null
      and nin_ciphertext is null
      and auth.membership_has_permission(
        platform.current_actor_subject(), platform.current_membership_id(),
        platform.current_facility_id(), 'identity.registration.approve'
      )
      and exists (
        select 1
        from identity.registration_cases registration
        where registration.facility_id = platform.current_facility_id()
          and registration.resolved_patient_id is null
          and registration.first_name = patients.first_name
          and registration.last_name = patients.last_name
          and registration.full_name = patients.full_name
          and registration.dob = patients.dob
          and coalesce(registration.gender, 'unknown') = coalesce(patients.gender, 'unknown')
          and (
            (
              registration.status = 'pending_new_identity_approval'
              and not exists (
                select 1
                from identity.registration_case_candidates candidate
                where candidate.case_id = registration.id
              )
            )
            -- 0177: decided by someone other than the person who started the case.
            or (
              registration.status = 'review_required'
              and registration.identity_evidence = 'nin_verified'
              and registration.created_by_account_id <> auth.account_id_for_subject(platform.current_actor_subject())
            )
          )
      )
    );
  alter policy patient_identifiers_registration_insert on identity.patient_identifiers
    with check (
      identifier_type = 'nin'
      and verified
      and registration_case_id is not null
      and exists (
        select 1
        from identity.registration_cases registration
        join identity.patients patient_row on patient_row.id = patient_identifiers.patient_id
        where registration.id = patient_identifiers.registration_case_id
          and registration.facility_id = platform.current_facility_id()
          and (
            (
              registration.resolved_patient_id is null
              and patient_row.source_system = 'hid-nin-registration'
              and patient_row.first_name = registration.first_name
              and patient_row.last_name = registration.last_name
              and patient_row.full_name = registration.full_name
              and patient_row.dob = registration.dob
              and coalesce(patient_row.gender, 'unknown') = coalesce(registration.gender, 'unknown')
              and (
                registration.status = 'pending_new_identity_approval'
                -- 0177: decided by someone other than the person who started the case.
                or (
                  registration.status = 'review_required'
                  and registration.created_by_account_id <> auth.account_id_for_subject(platform.current_actor_subject())
                  and patient_identifiers.lookup_hmac = registration.nin_lookup_hmac
                )
              )
            )
            or (
              registration.status = 'review_required'
              and exists (
                select 1
                from identity.registration_case_candidates candidate
                where candidate.case_id = registration.id
                  and candidate.patient_id = patient_identifiers.patient_id
              )
            )
          )
      )
      and auth.membership_has_permission(
        platform.current_actor_subject(), platform.current_membership_id(),
        platform.current_facility_id(), 'identity.registration.approve'
      )
    );

  -- 3. The post-check.
  if (select md5(proc.prosrc) from pg_proc proc where proc.oid = validate) <> body_after
     or attributes_before is distinct from (
       select format('%s|%s|%s|%s|%s', proc.proowner, proc.proacl, proc.prosecdef, proc.provolatile, proc.proconfig)
         from pg_proc proc where proc.oid = validate) then
    raise exception using errcode = '55000',
      message = '0177: the post-check of identity.validate_registration_case_write failed; nothing applied';
  end if;
end
$migration$;
