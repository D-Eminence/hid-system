-- 0180: a wrong age on an outreach registration can be corrected.
-- Written on 0179 (an organiser can end a volunteer's access). The owner signs
-- in config/production-schema-compatibility.json (reviewed_by).
--
-- Why. Ages were saved that are not what was typed, and nothing could put them
-- right: 0024's trigger refuses every change of a saved registration except
-- linking it to an existing patient. The age matters after registration too:
-- a Health ID is made only for a person of 18 or over (0119, 0120).
--
-- WHAT IT ADDS
-- A. outreach.registration_age_corrections, append-only: one row for each
--    correction, with the registration, the age before and after, the parent's
--    or guardian's name when one was given, who and when. No free text.
-- B. The row IS the correction. The Outreach service inserts it, and nothing
--    else: a trigger checks it (refusals below), and a second trigger then
--    changes the registration's age and row_version. So no age changes without
--    its row, and no row stands for a change that was not made.
-- C. outreach.validate_registration_case_write (0116's body) lets an age change
--    through only when the row for exactly this change is there: the same
--    registration, the version it makes, the age before and after, and the
--    account and membership in session, with nothing else changed. Every other
--    overwrite is refused as before, a bare change of the age included.
--
-- REFUSALS (SQLSTATE, message)
--   23514 OUTREACH_REGISTRATION_NOT_FOUND   no such registration at this facility
--   55000 OUTREACH_REGISTRATION_REDACTED    its details were removed (0116)
--   42501 OUTREACH_AGE_ACTOR_MISMATCH       not in the name of the session
--   23514 OUTREACH_AGE_CHANGED              previous_age_years is not the saved age
--   55000 OUTREACH_AGE_HEALTH_ID_EXISTS     to under 18, and a Health ID was made from it
--   23514 OUTREACH_GUARDIAN_REQUIRED        from 18 or over to under 18 without a name,
--         at an outreach group, or where the registration holds a consent record
--         (a community health worker's at a hospital, 0176): there a person under
--         18 is registered only with the name of the parent or guardian who agreed
--   55000 OUTREACH_AGE_CORRECTION_IMMUTABLE a change or deletion of a row
-- A suspended group (55000 OUTREACH_ORGANISER_SUSPENDED) and a session outside the
-- registration's campaign (42501) are refused by the registration's own triggers
-- and row-level security. Whether a campaign has ended is the service's rule, as
-- for the health checks.
--
-- WHO: whoever may write the registration's health checks (0118's policies):
-- outreach.registration.write at its facility, in its campaign.
--
-- WHEN THE REGISTRATION IS REDACTED (0116) the guardian's name in its rows is
-- set to '[redacted]' and the request hash to zeros, in the same transaction;
-- the ages stay, as the registration's own age does.
--
-- AT THE SAME MOMENT. A correction locks the registration (FOR NO KEY UPDATE),
-- so two corrections, a link or a redaction have one order. A correction to under
-- 18 also takes the lock 0119 takes to make a Health ID, before it looks for one:
-- either the Health ID is there and the correction is refused, or the Health ID
-- waits and then finds a person under 18. Making one takes no lock on the
-- registration that this one blocks, so the two cannot wait for each other.
--
-- PRECONDITIONS (55000 or 42501, nothing applied): 0179 applied; not applied yet;
-- validate_registration_case_write as 0116 wrote it (md5
-- 284b1cf8a649f7f782ba60c5c086c55d); one owner of the tables the new functions
-- read, whom the applier may SET ROLE to.
--
-- LOCKS: SHARE ROW EXCLUSIVE on outreach.registration_cases, for the foreign key
-- and one trigger; reading goes on, saving waits. NOWAIT, tried for 5 seconds. No
-- existing row is read, checked or changed. No audit row is written.
--
-- OLD SERVICES ON THIS SCHEMA work unchanged. The new route of outreach-api needs
-- this file and its lines in runtime-grants.sql first.
--
-- RENUMBERING: no function's body names a migration number.
--
-- UNDO: revoke insert on the table from hid_outreach_runtime and put back 0116's
-- body of validate_registration_case_write. Keep the table and its triggers: the
-- rows are the record of who changed which age, and a redaction must still reach
-- them.

do $$
declare
  table_owner oid;
  attempt integer := 0;
  -- An earlier migration of the same transaction (the dry run) holds locks: do not wait for more.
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
  -- a. Not applied yet.
  if to_regclass('outreach.registration_age_corrections') is not null then
    raise exception using errcode = '55000', message = '0180: already applied';
  end if;
  -- b. Prerequisites.
  if to_regprocedure('identity.end_outreach_team_membership(uuid,text)') is null
     or to_regclass('identity.outreach_registration_health_ids') is null then
    raise exception using errcode = '55000', message = '0180: 0001-0179 must be applied first';
  end if;
  if (select md5(proc.prosrc) from pg_proc proc
       where proc.oid = 'outreach.validate_registration_case_write()'::regprocedure)
     <> '284b1cf8a649f7f782ba60c5c086c55d' then
    raise exception using errcode = '55000',
      message = '0180: outreach.validate_registration_case_write is not as 0116 left it; nothing applied';
  end if;
  -- c. One owner of everything the functions read and write.
  table_owner := (select relation.relowner from pg_class relation where relation.oid = 'outreach.registration_cases'::regclass);
  if exists (select 1 from pg_class relation
              where relation.oid in ('outreach.registration_redactions'::regclass, 'outreach.registration_consents'::regclass,
                      'outreach.privileged_runs'::regclass, 'identity.outreach_organisations'::regclass,
                      'identity.outreach_registration_health_ids'::regclass)
                and relation.relowner <> table_owner)
     or not pg_has_role(current_user, table_owner, 'SET') then
    raise exception using errcode = '42501', message = format(
      '0180: the outreach tables and identity.outreach_registration_health_ids must have one owner (%s), whom the applier (%s) can SET ROLE to',
      pg_get_userbyid(table_owner), current_user);
  end if;
  -- d. Lock (see LOCKS).
  loop
    attempt := attempt + 1;
    begin
      lock table outreach.registration_cases in share row exclusive mode nowait;
      exit;
    exception when lock_not_available then
      if holding then
        raise exception using errcode = '55P03',
          message = '0180: outreach.registration_cases is busy, and this transaction already holds an earlier migration''s locks, so it does not wait; '
            || 'nothing applied; run the release again at a quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0180: outreach.registration_cases stayed busy for 5 seconds; nothing applied; run the release again at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
end
$$;

-- A. The corrections.
create table outreach.registration_age_corrections (
  registration_case_id uuid not null,
  registration_version bigint not null check (registration_version > 1),
  facility_id uuid not null,
  previous_age_years smallint not null check (previous_age_years between 0 and 130),
  new_age_years smallint not null check (new_age_years between 0 and 130),
  guardian_name text check (length(btrim(guardian_name)) between 2 and 120),
  corrected_by_account_id uuid not null,
  corrected_by_membership_id uuid not null,
  corrected_at timestamptz not null default clock_timestamp(),
  idempotency_key text not null check (idempotency_key ~ '^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$'),
  request_sha256 char(64) not null check (request_sha256 ~ '^[0-9a-f]{64}$'),
  constraint registration_age_corrections_pkey primary key (registration_case_id, registration_version),
  constraint registration_age_corrections_key_uq unique (facility_id, corrected_by_account_id, idempotency_key),
  constraint registration_age_corrections_case_fk foreign key (registration_case_id)
    references outreach.registration_cases(id) on delete restrict,
  constraint registration_age_corrections_change_ck check (new_age_years <> previous_age_years)
);

comment on table outreach.registration_age_corrections is
  'Append-only: each correction of a registration''s age. Inserting a row makes the correction. registration_version is the row_version the registration has after it. Row-level security as the registration''s; the guardian''s name is redacted with the registration.';

create function outreach.validate_registration_age_correction()
returns trigger language plpgsql security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  registration outreach.registration_cases%rowtype;
begin
  if tg_op <> 'INSERT' then
    -- A redaction (a retention run) removes the guardian's name and the request hash, and nothing else.
    if tg_op = 'UPDATE' and outreach.privileged_run_active('retention')
       and new.guardian_name is not distinct from (case when old.guardian_name is not null then '[redacted]' end)
       and new.request_sha256 = repeat('0', 64)
       and to_jsonb(new) - array['guardian_name', 'request_sha256'] = to_jsonb(old) - array['guardian_name', 'request_sha256'] then
      return new;
    end if;
    raise exception using errcode = '55000', message = 'OUTREACH_AGE_CORRECTION_IMMUTABLE';
  end if;

  select case_row.* into registration from outreach.registration_cases case_row
   where case_row.id = new.registration_case_id for no key update;
  if registration.id is null or registration.facility_id is distinct from new.facility_id
     or new.facility_id is distinct from platform.current_facility_id() then
    raise exception using errcode = '23514', message = 'OUTREACH_REGISTRATION_NOT_FOUND';
  end if;
  if exists (select 1 from outreach.registration_redactions redaction
              where redaction.registration_case_id = new.registration_case_id) then
    raise exception using errcode = '55000', message = 'OUTREACH_REGISTRATION_REDACTED';
  end if;
  if platform.current_account_id() is null or platform.current_membership_id() is null
     or new.corrected_by_account_id is distinct from platform.current_account_id()
     or new.corrected_by_membership_id is distinct from platform.current_membership_id() then
    raise exception using errcode = '42501', message = 'OUTREACH_AGE_ACTOR_MISMATCH';
  end if;
  if new.previous_age_years is distinct from registration.age_years then
    raise exception using errcode = '23514', message = 'OUTREACH_AGE_CHANGED';
  end if;
  if new.new_age_years < 18 then
    -- The lock a Health ID is made under: from here on one exists already, or will read the corrected age.
    perform pg_advisory_xact_lock(hashtextextended('outreach-health-id:' || new.registration_case_id::text, 0));
    if exists (select 1 from identity.outreach_registration_health_ids link
                where link.registration_case_id = new.registration_case_id) then
      raise exception using errcode = '55000', message = 'OUTREACH_AGE_HEALTH_ID_EXISTS';
    end if;
    if new.previous_age_years >= 18 and new.guardian_name is null
       and (outreach.organiser_tenant_state(new.facility_id) is not null
            or exists (select 1 from outreach.registration_consents consent
                        where consent.registration_case_id = new.registration_case_id)) then
      raise exception using errcode = '23514', message = 'OUTREACH_GUARDIAN_REQUIRED';
    end if;
  end if;
  new.registration_version := registration.row_version + 1;
  new.corrected_at := clock_timestamp();
  return new;
end
$$;

create function outreach.apply_registration_age_correction()
returns trigger language plpgsql security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  update outreach.registration_cases case_row
     set age_years = new.new_age_years, row_version = new.registration_version
   where case_row.id = new.registration_case_id and case_row.row_version = new.registration_version - 1;
  -- No row: the session may not write this registration (row-level security, for an owner it binds).
  if not found then
    raise exception using errcode = '42501', message = 'OUTREACH_REGISTRATION_NOT_FOUND';
  end if;
  return null;
end
$$;

create function outreach.registration_case_age_corrections_redact()
returns trigger language plpgsql security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  if outreach.privileged_run_active('retention') and new.full_name = '[redacted]' then
    update outreach.registration_age_corrections correction
       set guardian_name = case when correction.guardian_name is not null then '[redacted]' end,
           request_sha256 = repeat('0', 64)
     where correction.registration_case_id = new.id;
  end if;
  return null;
end
$$;

create trigger registration_age_corrections_validate
  before insert or update or delete on outreach.registration_age_corrections
  for each row execute function outreach.validate_registration_age_correction();
create trigger registration_age_corrections_apply
  after insert on outreach.registration_age_corrections
  for each row execute function outreach.apply_registration_age_correction();
create trigger outreach_registration_age_corrections_redact
  after update of full_name on outreach.registration_cases
  for each row execute function outreach.registration_case_age_corrections_redact();

-- C. 0116's body and the age correction.
create or replace function outreach.validate_registration_case_write()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, platform, auth, identity, outreach
as $$
declare
  actor_account uuid := platform.current_account_id();
  actor_membership uuid := platform.current_membership_id();
  actor_facility uuid := platform.current_facility_id();
begin
  -- A retention run redacts an unlinked registration and nothing else.
  if tg_op = 'UPDATE' and outreach.privileged_run_active('retention') then
    if old.status is distinct from 'identity_resolution_pending'
       or new.status is distinct from old.status
       or new.row_version is distinct from old.row_version + 1
       or new.full_name is distinct from '[redacted]'
       or new.phone is not null
       or new.operational_notes is not null
       or new.id is distinct from old.id
       or new.facility_id is distinct from old.facility_id
       or new.campaign_id is distinct from old.campaign_id
       or new.created_by_account_id is distinct from old.created_by_account_id
       or new.created_by_membership_id is distinct from old.created_by_membership_id
       or new.local_command_id is distinct from old.local_command_id
       or new.temporary_patient_id is distinct from old.temporary_patient_id
       or new.sex is distinct from old.sex
       or new.age_years is distinct from old.age_years
       or new.resolved_patient_id is not null
       or new.created_at is distinct from old.created_at then
      raise exception using errcode = '55000', message = 'Outreach registration history cannot be overwritten';
    end if;
    new.updated_at := clock_timestamp();
    return new;
  end if;

  if actor_account is null
     or actor_membership is null
     or actor_facility is null
     or platform.current_purpose_of_use() is distinct from 'direct-care'
     or new.facility_id is distinct from actor_facility then
    raise exception using errcode = '42501', message = 'Valid Outreach registration context is required';
  end if;

  if tg_op = 'INSERT' then
    if new.created_by_account_id is distinct from actor_account
       or new.created_by_membership_id is distinct from actor_membership
       or new.status is distinct from 'identity_resolution_pending'
       or new.row_version is distinct from 1 then
      raise exception using errcode = '42501', message = 'Outreach registration starts unresolved';
    end if;
    return new;
  end if;

  -- An age correction: the age and the version, as its row in
  -- outreach.registration_age_corrections says, and nothing else.
  if new.age_years is distinct from old.age_years
     and new.row_version = old.row_version + 1
     and to_jsonb(new) - array['age_years', 'row_version', 'updated_at']
       = to_jsonb(old) - array['age_years', 'row_version', 'updated_at']
     and exists (select 1 from outreach.registration_age_corrections correction
                  where correction.registration_case_id = old.id
                    and correction.registration_version = new.row_version
                    and correction.previous_age_years = old.age_years
                    and correction.new_age_years = new.age_years
                    and correction.corrected_by_account_id = actor_account
                    and correction.corrected_by_membership_id = actor_membership) then
    new.updated_at := clock_timestamp();
    return new;
  end if;

  if old.status is distinct from 'identity_resolution_pending'
     or new.status is distinct from 'identity_resolved'
     or new.row_version is distinct from old.row_version + 1
     or new.resolution_kind is distinct from 'linked_existing'
     or new.resolved_by_account_id is distinct from actor_account
     or new.resolved_by_membership_id is distinct from actor_membership
     or new.id is distinct from old.id
     or new.facility_id is distinct from old.facility_id
     or new.created_by_account_id is distinct from old.created_by_account_id
     or new.created_by_membership_id is distinct from old.created_by_membership_id
     or new.local_command_id is distinct from old.local_command_id
     or new.temporary_patient_id is distinct from old.temporary_patient_id
     or new.full_name is distinct from old.full_name
     or new.sex is distinct from old.sex
     or new.age_years is distinct from old.age_years
     or new.phone is distinct from old.phone
     or new.operational_notes is distinct from old.operational_notes
     or new.created_at is distinct from old.created_at then
    raise exception using errcode = '55000', message = 'Outreach registration history cannot be overwritten';
  end if;
  new.updated_at := clock_timestamp();
  return new;
end
$$;

-- Owners, policies, ACLs.
alter table outreach.registration_age_corrections enable row level security;
alter table outreach.registration_age_corrections force row level security;

do $$
declare
  outreach_owner name := (select pg_get_userbyid(relowner) from pg_class where oid = 'outreach.registration_cases'::regclass);
begin
  if outreach_owner <> current_user then
    execute format('alter table outreach.registration_age_corrections owner to %I', outreach_owner);
    execute format('alter function outreach.validate_registration_age_correction() owner to %I', outreach_owner);
    execute format('alter function outreach.apply_registration_age_correction() owner to %I', outreach_owner);
    execute format('alter function outreach.registration_case_age_corrections_redact() owner to %I', outreach_owner);
  end if;
  -- A redaction (a retention run: the sweep or support) reads and updates as the owner.
  execute format('create policy registration_age_corrections_redact_read on outreach.registration_age_corrections for select '
    || 'to %I using (outreach.privileged_run_active(''retention''))', outreach_owner);
  execute format('create policy registration_age_corrections_redact on outreach.registration_age_corrections for update to %I '
    || 'using (outreach.privileged_run_active(''retention'')) with check (outreach.privileged_run_active(''retention''))', outreach_owner);
end
$$;

create policy registration_age_corrections_read on outreach.registration_age_corrections for select
  using (outreach.context_allows(facility_id, 'outreach.registration.read'));
create policy registration_age_corrections_insert on outreach.registration_age_corrections for insert
  with check (outreach.context_allows(facility_id, 'outreach.registration.write'));
-- Only for a registration the session can see (its facility, and a campaign's members only).
create policy registration_age_corrections_case_visible on outreach.registration_age_corrections as restrictive for all
  using (outreach.privileged_run_active('retention')
         or exists (select 1 from outreach.registration_cases case_row
                     where case_row.id = registration_age_corrections.registration_case_id))
  with check (outreach.privileged_run_active('retention')
         or exists (select 1 from outreach.registration_cases case_row
                     where case_row.id = registration_age_corrections.registration_case_id));

revoke all on outreach.registration_age_corrections from public;
revoke all on function outreach.validate_registration_age_correction(), outreach.apply_registration_age_correction(),
  outreach.registration_case_age_corrections_redact() from public;

-- Grants (here and in runtime-grants.sql).
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'hid_outreach_runtime') then
    grant select, insert on outreach.registration_age_corrections to hid_outreach_runtime;
  end if;
end
$$;

-- Post-checks.
do $$
declare
  table_owner constant oid := (select relowner from pg_class where oid = 'outreach.registration_cases'::regclass);
begin
  if exists (select 1 from pg_roles role_row
              where role_row.rolname like 'hid\_%' and not role_row.rolsuper and role_row.oid <> table_owner
                and has_table_privilege(role_row.oid, 'outreach.registration_age_corrections', 'UPDATE,DELETE,TRUNCATE')) then
    raise exception using errcode = '55000', message = '0180: a runtime role may change or delete a correction';
  end if;
  if (select relowner from pg_class where oid = 'outreach.registration_age_corrections'::regclass) <> table_owner
     or (select count(*) from pg_proc proc
          where proc.oid in ('outreach.validate_registration_age_correction()'::regprocedure,
                             'outreach.apply_registration_age_correction()'::regprocedure,
                             'outreach.registration_case_age_corrections_redact()'::regprocedure,
                             'outreach.validate_registration_case_write()'::regprocedure)
            and proc.prosecdef and proc.proowner = table_owner) <> 4 then
    raise exception using errcode = '55000', message = '0180: a new object is not as written';
  end if;
end
$$;
