-- 0187 Billing: a test that is done again because it gave no result is not
-- charged a second time.
--
-- TODAY. Each lab work item makes its own charge (0162, 0186). When the
-- laboratory rejects the sample, or withdraws the result, no result comes from
-- that request: a test still needed takes a new request, a new work item and so
-- a second charge, while the first one stands.
--
-- WHAT THIS DOES. When a lab work item arrives, the laboratory's billing first
-- looks for a charge of the same test, for the same patient, at the same
-- laboratory, whose work item gave no result. It finds one: that charge goes
-- over to the new work item and no second one is made. What was paid, covered by
-- an HMO or waived on it stays with it, so a test that was paid for may go ahead
-- where payment comes first. A charge that wasn't paid is still owed, once, on
-- the bill it stands on. None is found: a charge as before.
--
-- "Gave no result" (commercial.lab_work_without_result): a sample was rejected
-- or a result was withdrawn, no other result of the request was released, and
-- nothing of it is still on its way: no sample that is waited for, taken or
-- received, but one whose every test was withdrawn. lab-api shows a request the
-- same way (its progress), except that it doesn't look at a second test on the
-- sample of a withdrawn one; here such a test keeps the charge where it is.
-- Whoever made the mistake: the patient has no result.
--
-- LIMITS, each in one place (commercial.lab_repeat_line):
--   - the same national code, and a charge of the last 90 days;
--   - a test of this facility's own repeats an own one; a referred test repeats
--     one of the same referring facility (each has its own payer);
--   - a charge that staff took off, or whose bill was cancelled, is gone: the
--     repeat is charged;
--   - one charge, one repeat: the charge has left the first work item. When the
--     repeat gives no result either, it goes on to the next one.
-- A test without a national code is never charged by itself (0162), so neither is
-- its repeat.
--
-- The bill's history says it ("test-repeated": the line, both work items and
-- why), and so does one audit row by the system. The line's note says it where
-- the line has no note yet.
--
-- WHAT CHANGES: three new functions that no service may call, one trigger on
-- lab.work_items that runs just before 0162's (triggers of one kind run in the
-- order of their names), and one more kind of bill event. 0162's and 0186's hook
-- stays as it is: it makes no charge for a work item that has one (0162), so
-- where a charge went over it has nothing left to do. No row, grant, policy or
-- permission. The release before works on it as it is.
--
-- LOCKS: commercial.bill_events ACCESS EXCLUSIVE, for the list of kinds, and
-- lab.work_items SHARE ROW EXCLUSIVE, for the trigger; at most 5 seconds of
-- waiting; else "busy", nothing applied.
--
-- UNDO: drop trigger zy_billing_repeat_test on lab.work_items. The functions are
-- then called by nobody. Keep the kind: rows may have it.

do $pre$
declare
  owner_oid oid;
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
  if to_regprocedure('commercial.hook_lab_repeat_test()') is not null then
    raise exception using errcode = '55000', message = '0187: already applied';
  end if;
  if (select md5(proc.prosrc) from pg_proc proc where proc.oid = to_regprocedure('commercial.hook_lab_work_item()'))
       is distinct from '1ef7fc74a525b9283f670bda5496f42e'
     or (select count(*) from pg_trigger hook
          where hook.tgrelid = 'lab.work_items'::regclass and hook.tgname = 'zz_billing_lab_work_item'
            and hook.tgenabled = 'O' and hook.tgfoid = 'commercial.hook_lab_work_item()'::regprocedure) <> 1
     or to_regclass('lab.result_invalidations') is null then
    raise exception using errcode = '55000',
      message = '0187: the billing of referred tests (0186) must be applied first, as it was reviewed; nothing applied';
  end if;
  -- One owner, whom the applier is or may become: the hook reads and writes as the owner.
  owner_oid := (select relation.relowner from pg_class relation where relation.oid = 'commercial.bills'::regclass);
  if owner_oid <> current_user::regrole::oid
     or exists (select 1 from pg_class relation
                 where relation.oid in ('commercial.bill_lines'::regclass, 'commercial.bill_events'::regclass,
                         'commercial.catalogue_items'::regclass, 'ehr.order_routes'::regclass, 'lab.work_items'::regclass,
                         'lab.specimens'::regclass)
                   and relation.relowner <> owner_oid) then
    raise exception using errcode = '42501', message = format(
      '0187: the billing, order route and laboratory tables must have one owner (%s), who applies this file (now %s)',
      pg_get_userbyid(owner_oid), current_user);
  end if;
  loop
    attempt := attempt + 1;
    begin
      lock table commercial.bill_events in access exclusive mode nowait;
      lock table lab.work_items in share row exclusive mode nowait;
      exit;
    exception when lock_not_available then
      if holding then
        raise exception using errcode = '55P03',
          message = '0187: the bills'' history or the laboratory''s work list is busy, and this transaction already holds an earlier migration''s locks, so it does not wait; '
            || 'nothing applied; run the release again at a quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0187: the bills'' history or the laboratory''s work list stayed busy for 5 seconds; nothing applied; run the release again at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
end
$pre$;

-- 1. The bill's event kinds: every kind there is now, and one more.
do $kinds$
declare
  listed text := (select pg_get_constraintdef(constraint_row.oid) from pg_constraint constraint_row
                   where constraint_row.conrelid = 'commercial.bill_events'::regclass
                     and constraint_row.conname = 'bill_events_kind_check');
  kinds text[];
begin
  select array_agg(found.kind[1] order by found.place) into kinds
    from regexp_matches(listed, '''([a-z-]+)''::text', 'g') with ordinality found(kind, place);
  if kinds is null or not kinds @> array['create', 'line-add', 'line-cancel', 'dispensing-reversed'] then
    raise exception using errcode = '55000', message = '0187: the bill event list is not as expected, nothing applied';
  end if;
  if not kinds @> array['test-repeated'] then
    kinds := kinds || 'test-repeated'::text;
  end if;
  alter table commercial.bill_events drop constraint bill_events_kind_check;
  execute format('alter table commercial.bill_events add constraint bill_events_kind_check check (kind in (%s))',
    (select string_agg(quote_literal(kind), ', ' order by place) from unnest(kinds) with ordinality each_kind(kind, place)));
end
$kinds$;

-- 2. Whether a lab work item gave no result and will give none, and why.
create function commercial.lab_work_without_result(requested_work uuid) returns text
language sql stable
set search_path = pg_catalog, pg_temp
as $function$
  with samples as materialized (
    select specimen.id, specimen.status
      from lab.accessions accession
      join lab.specimens specimen on specimen.accession_id = accession.id
     where accession.work_item_id = requested_work
  ), tests as materialized (
    select execution.specimen_id,
           exists (select 1 from lab.result_invalidations withdrawal where withdrawal.result_id = result.id) as withdrawn,
           exists (select 1 from lab.result_releases release where release.result_id = result.id) as released
      from lab.work_item_requested_tests test
      join lab.test_executions execution on execution.requested_test_id = test.id
       and execution.status not in ('failed', 'cancelled')
      left join lab.results result on result.execution_id = execution.id
     where test.work_item_id = requested_work
  ), working as materialized (
    -- A sample that is waited for, taken or received, unless its result was withdrawn and nothing else is done on it.
    select samples.id from samples
     where samples.status in ('required', 'collected', 'received')
       and (not exists (select 1 from tests where tests.specimen_id = samples.id)
            or exists (select 1 from tests where tests.specimen_id = samples.id and not tests.withdrawn))
  )
  select case
    when exists (select 1 from tests where tests.released and not tests.withdrawn)
         or exists (select 1 from working) then null
    when exists (select 1 from tests where tests.withdrawn) then 'result-withdrawn'
    when exists (select 1 from samples where samples.status = 'rejected') then 'sample-rejected'
  end
$function$;

-- 3. The charge a new work item takes over, or null.
create function commercial.lab_repeat_line(requested_facility uuid, requested_patient uuid, requested_work uuid,
  code_system text, code text, requested_route uuid) returns uuid
language plpgsql
set search_path = pg_catalog, pg_temp
as $function$
declare
  found_line record;
  bill commercial.bills%rowtype;
  line commercial.bill_lines%rowtype;
  referrer uuid;
  why text;
begin
  if requested_patient is null or code_system is null or code is null then
    return null;
  end if;
  if requested_route is not null then
    select route.ordering_facility_id into referrer from ehr.order_routes route where route.id = requested_route;
    if referrer is null then
      return null;
    end if;
  end if;
  for found_line in
    select bill_line.id, bill_line.bill_id, bill_line.work_item_id
      from commercial.bills bill_row
      join commercial.bill_lines bill_line on bill_line.bill_id = bill_row.id and not bill_line.cancelled
       and bill_line.work_item_kind = 'lab' and bill_line.work_item_id <> requested_work
       and bill_line.created_at > clock_timestamp() - interval '90 days'
      join commercial.catalogue_items item on item.id = bill_line.catalogue_item_id
       and item.national_code_system = btrim(code_system) and item.national_code = btrim(code)
     where bill_row.facility_id = requested_facility and bill_row.patient_id = requested_patient
       and bill_row.voided_at is null
       -- Own with own, and referred with referred by the same facility.
       and (select route.ordering_facility_id from ehr.order_routes route
             where route.lab_work_item_id = bill_line.work_item_id and route.kind = 'lab_request'
               and route.receiving_facility_id = requested_facility limit 1) is not distinct from referrer
     order by bill_line.created_at, bill_line.id
  loop
    why := commercial.lab_work_without_result(found_line.work_item_id);
    continue when why is null;
    -- As it is once nobody else writes the bill: another repeat may have taken the charge meanwhile.
    select bill_row.* into bill from commercial.bills bill_row where bill_row.id = found_line.bill_id for update;
    select bill_line.* into line from commercial.bill_lines bill_line where bill_line.id = found_line.id for update;
    continue when bill.voided_at is not null or line.cancelled or line.work_item_id is distinct from found_line.work_item_id;
    update commercial.bill_lines bill_line
       set work_item_id = requested_work,
           note = coalesce(bill_line.note, 'Test done again, not charged again')
     where bill_line.id = line.id;
    perform commercial.bill_recompute(bill.id);
    perform commercial.bill_event(bill.id, bill.facility_id, 'test-repeated', null,
      jsonb_build_object('lineId', line.id, 'fromWorkItemId', line.work_item_id, 'workItemId', requested_work,
        'why', why));
    perform commercial.audit('commercial.bill.test-repeated', 'success', 'bill', bill.id::text, bill.patient_id,
      jsonb_build_object('lineId', line.id, 'fromWorkItemId', line.work_item_id, 'workItemId', requested_work,
        'why', why, 'by', 'system'), commercial.staff_source(null));
    return line.id;
  end loop;
  return null;
end
$function$;

-- 4. The hook: before 0162's, which makes a charge only for a work item that has none.
create function commercial.hook_lab_repeat_test() returns trigger
language plpgsql security definer
set search_path = pg_catalog, pg_temp
as $function$
declare
  line_value uuid;
begin
  if not commercial.hook_facility(new.facility_id) then
    return null;
  end if;
  line_value := commercial.lab_repeat_line(new.facility_id, new.patient_id, new.id, new.test_code_system,
    new.test_code, new.order_route_id);
  -- A referred test marked other than routine never waits for payment (0186): its own bill is deferred, here the one
  -- the charge stands on, when it is still owed.
  if line_value is not null and new.order_route_id is not null and new.priority is distinct from 'routine' then
    perform commercial.bill_defer_put(line.bill_id, 'emergency', 'system', 'Referred test marked ' || new.priority, null)
       from commercial.bill_lines line join commercial.bills bill on bill.id = line.bill_id
      where line.id = line_value and bill.visit_queue_entry_id is null and bill.due_kobo > 0;
  end if;
  return null;
end
$function$;

revoke all on function commercial.lab_work_without_result(uuid) from public;
revoke all on function commercial.lab_repeat_line(uuid, uuid, uuid, text, text, uuid) from public;
revoke all on function commercial.hook_lab_repeat_test() from public;

create trigger zy_billing_repeat_test after insert on lab.work_items
  for each row execute function commercial.hook_lab_repeat_test();

comment on function commercial.lab_work_without_result(uuid) is
  'Why a lab work item gave no result and will give none: sample-rejected or result-withdrawn. Null while a sample of it is waited for, taken or received (but one whose every test was withdrawn), and once any other result of it was released.';
comment on function commercial.lab_repeat_line(uuid, uuid, uuid, text, text, uuid) is
  'The charge a new lab work item takes over from one that gave no result: the same test, patient and laboratory, the last 90 days, own with own or the same referring facility. Moves the charge, with what was paid on it, and writes the bill''s event test-repeated and an audit row. Null: none, so the test is charged.';

-- Post-checks.
do $post$
declare
  owner_oid constant oid := (select relation.relowner from pg_class relation where relation.oid = 'commercial.bills'::regclass);
  kinds text := (select pg_get_constraintdef(constraint_row.oid) from pg_constraint constraint_row
                  where constraint_row.conrelid = 'commercial.bill_events'::regclass
                    and constraint_row.conname = 'bill_events_kind_check' and constraint_row.convalidated);
begin
  if kinds is null or exists (select 1 from unnest(array['create', 'line-add', 'line-cancel', 'payment', 'hmo-cover', 'confirm',
       'payment-void', 'hmo-cover-cancel', 'void', 'defer', 'attach-patient', 'hand-over', 'dispensing-reversed',
       'test-repeated']) wanted(kind) where strpos(kinds, quote_literal(wanted.kind)) = 0) then
    raise exception using errcode = '55000', message = '0187: post-check failed: the bill event kinds';
  end if;
  if exists (select 1 from unnest(array['commercial.lab_work_without_result(uuid)',
                  'commercial.lab_repeat_line(uuid,uuid,uuid,text,text,uuid)', 'commercial.hook_lab_repeat_test()']) signature
               left join pg_proc proc on proc.oid = to_regprocedure(signature)
              where proc.oid is null or proc.proowner <> owner_oid
                 or proc.proconfig is distinct from array['search_path=pg_catalog, pg_temp']
                 or proc.prosecdef <> (signature = 'commercial.hook_lab_repeat_test()')
                 or exists (select 1 from aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                             where acl.grantee <> proc.proowner)) then
    raise exception using errcode = '55000', message = '0187: post-check failed: a function''s owner, settings or grants';
  end if;
  if (select string_agg(hook.tgname || ':' || hook.tgfoid::regprocedure::text || ':' || hook.tgtype, ',' order by hook.tgname)
        from pg_trigger hook
       where hook.tgrelid = 'lab.work_items'::regclass and not hook.tgisinternal and hook.tgenabled = 'O'
         and hook.tgfoid in ('commercial.hook_lab_repeat_test()'::regprocedure, 'commercial.hook_lab_work_item()'::regprocedure))
       is distinct from 'zy_billing_repeat_test:commercial.hook_lab_repeat_test():5,'
         || 'zz_billing_lab_work_item:commercial.hook_lab_work_item():5' then
    raise exception using errcode = '55000', message = '0187: post-check failed: the laboratory''s two billing hooks';
  end if;
end
$post$;
