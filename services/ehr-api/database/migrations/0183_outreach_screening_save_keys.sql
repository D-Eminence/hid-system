-- 0183: Outreach remembers the Idempotency-Key of every health-check save.
-- Written on 0181; it needs nothing of 0182. The owner signs in
-- config/production-schema-compatibility.json (reviewed_by).
--
-- WHY. A save's key and digest stood only on the screening's row (0118), so
-- only the last save could be repeated safely. A volunteer's save that arrives
-- while its answer is lost is repeated by the phone; if somebody else has saved
-- in between, the repeat was refused as a version conflict, and nothing told
-- the phone that its own save had arrived before that one.
--
-- WHAT IT ADDS
-- 1. outreach.command_idempotency (0024) accepts a third operation,
--    registration_screening_save. outreach-api writes one row with each
--    health-check save, in the same transaction: the key, the digest, whose
--    account and membership, which registration, and when. No value of a check.
--    Also for a save that is accepted and changes nothing.
-- 2. An index on the registration. A redaction (0116) blanks the digests of a
--    registration's commands and had to read the whole table to find them,
--    which now gets one row for each save.
--
-- WHAT STAYS AS IT IS, and holds for these rows too
-- - Row-level security (0024, forced): an account reads only its own commands,
--   at its own facility, with outreach.registration.read, and adds only its
--   own, with outreach.registration.write. So a repeat is recognised for the
--   account that sent the save, and for nobody else.
-- - One row per account, facility, operation and key (0024).
-- - No row is changed or deleted, except that a redaction, by the retention
--   sweep or by support, sets the digest to zeros (0116).
-- - The last save's key and digest stay on the screening's row. Rows saved
--   before this file have theirs only there, and keep working.
-- - No grant changes: the Outreach runtime has SELECT and INSERT (0024).
--
-- PRECONDITIONS (55000 or 42501, nothing applied): 0181 applied; not applied
-- yet; the operation check as 0024 made it; 0116's guard on the table; the
-- applier may SET ROLE to the table's owner.
--
-- LOCKS: ACCESS EXCLUSIVE on outreach.command_idempotency (NOWAIT, tried for 5
-- seconds, else 55P03) while its rows are checked against the new list and the
-- index is built. No row is written.
--
-- OLD SERVICES ON THIS SCHEMA work unchanged. The new outreach-api needs this
-- file first: without it every health-check save is refused (23514).
--
-- RENUMBERING: no function is made or changed; only this file names its number.
--
-- UNDO: go back to the old outreach-api. The wider list and the index may stay.
-- The old list can be put back only without rows of the new operation, and
-- those rows are not deleted.

do $$
declare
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
  table_owner oid := (select relation.relowner from pg_class relation
                       where relation.oid = to_regclass('outreach.command_idempotency'));
  operations text := (select pg_get_constraintdef(rule.oid) from pg_constraint rule
                       where rule.conrelid = to_regclass('outreach.command_idempotency')
                         and rule.conname = 'command_idempotency_operation_check' and rule.contype = 'c');
begin
  if to_regclass('identity.outreach_health_id_ages') is null
     or to_regclass('outreach.registration_screenings') is null then
    raise exception using errcode = '55000', message = '0183: 0001-0181 must be applied first';
  end if;
  if operations like '%registration_screening_save%'
     or to_regclass('outreach.outreach_command_idempotency_case_idx') is not null then
    raise exception using errcode = '55000', message = '0183: already applied';
  end if;
  if operations is distinct from 'CHECK ((operation = ANY (ARRAY[''registration_case_create''::text, '
       || '''registration_case_link_existing''::text])))' then
    raise exception using errcode = '55000', message = '0183: the operations are not as 0024 made them; nothing applied';
  end if;
  if not exists (select 1 from pg_trigger guard
                  where guard.tgrelid = 'outreach.command_idempotency'::regclass
                    and guard.tgname = 'outreach_command_idempotency_no_mutation' and guard.tgenabled = 'O'
                    and guard.tgfoid = to_regprocedure('outreach.guard_command_idempotency_mutation()'))
     or not exists (select 1 from pg_class relation where relation.oid = 'outreach.command_idempotency'::regclass
                     and relation.relrowsecurity and relation.relforcerowsecurity) then
    raise exception using errcode = '55000',
      message = '0183: outreach.command_idempotency is not guarded as 0024 and 0116 left it; nothing applied';
  end if;
  if not pg_has_role(current_user, table_owner, 'SET') then
    raise exception using errcode = '42501', message = format(
      '0183: the applier (%s) must be able to SET ROLE to the owner of outreach.command_idempotency (%s)',
      current_user, pg_get_userbyid(table_owner));
  end if;
  loop
    attempt := attempt + 1;
    begin
      lock table outreach.command_idempotency in access exclusive mode nowait;
      exit;
    exception when lock_not_available then
      if holding then
        raise exception using errcode = '55P03',
          message = '0183: outreach.command_idempotency is busy, and this transaction already holds an earlier migration''s locks, so it does not wait; '
            || 'nothing applied; run the release again at a quieter time';
      end if;
      if attempt >= 500 then
        raise exception using errcode = '55P03',
          message = '0183: outreach.command_idempotency stayed busy for 5 seconds; nothing applied; run the release again at a quieter time';
      end if;
      perform pg_sleep(0.01);
    end;
  end loop;
end
$$;

alter table outreach.command_idempotency
  drop constraint command_idempotency_operation_check,
  add constraint command_idempotency_operation_check check (operation in (
    'registration_case_create', 'registration_case_link_existing', 'registration_screening_save'));

create index outreach_command_idempotency_case_idx on outreach.command_idempotency (registration_case_id);

comment on table outreach.command_idempotency is
  '0024, 0183: which commands of an account have arrived (a registration, a link to an existing person, a save of the health checks): the key, the digest, who, which registration and when; never a value. Append-only; a redaction blanks the digest (0116).';

-- Post-checks.
do $$
begin
  if (select count(*) from pg_constraint rule
       where rule.conrelid = 'outreach.command_idempotency'::regclass and rule.contype = 'c' and rule.convalidated
         and rule.conname = 'command_idempotency_operation_check'
         and pg_get_constraintdef(rule.oid) = 'CHECK ((operation = ANY (ARRAY[''registration_case_create''::text, '
           || '''registration_case_link_existing''::text, ''registration_screening_save''::text])))') <> 1
     or not exists (select 1 from pg_index index_row
                     where index_row.indexrelid = to_regclass('outreach.outreach_command_idempotency_case_idx')
                       and index_row.indrelid = 'outreach.command_idempotency'::regclass
                       and index_row.indisvalid and not index_row.indisunique) then
    raise exception using errcode = '55000', message = '0183: not as this file makes it';
  end if;
end
$$;
