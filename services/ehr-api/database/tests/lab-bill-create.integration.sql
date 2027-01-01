\set ON_ERROR_STOP on
-- 0184 (Billing 2b; owner answer 5 of 4 December 2026, "Yes", hid-system#258
-- 7425928204): the lab role gets billing.bill.create. Rollback-only, apart
-- from the dblink extension below. Fictional data only: uuid prefix b187,
-- .invalid addresses.
--
-- A. As the runner left it: the one row, its one audit row (every column),
--    the holders of billing.bill.create, the lab role's billing codes, and
--    the attach step's second codes still off the lab role.
-- B. The migration (0184 run as written, psql \ir, as the runner runs it
--    inside its transaction, as the owner of auth.role_permissions):
--    0. run first, on the state before 0184, while this transaction holds
--       no strong lock (functions only until then: a temporary table would
--       be one): another session writes auth.role_permissions, and 0184
--       tries for about 5 seconds, then answers the runner's busy refusal
--       ("... stayed busy for 5 seconds ..."), nothing applied, no lock
--       kept; and with identity.staff under DDL in another session (the
--       last table of the lock step), a third session sees that 0184 holds
--       none of what an attempt takes between its attempts;
--    1. back to the state before 0184 for this transaction (the row out, its
--       audit row out; on a build with 0185, 0185's two bodies put back as
--       0159 made them and its two functions dropped, as 0185's header undo
--       does), and 0184 applies again: everything else in the
--       database is as before (a print of every role, code and other role
--       row, every other audit row, every table's row count, and every
--       function, relation, policy and trigger with its owner and grants),
--       and exactly the row and its audit row are added;
--    2. a second run answers "0184: already applied" and changes nothing;
--    3. pg_locks before commit against the header's Locks paragraph: every
--       table 0184 locks, at the strongest mode held, and nothing else;
--    4. each precondition refuses, nothing applied: the role or the code
--       inactive, each of the fourteen pinned bodies changed and one missing,
--       another function or a policy naming the code, the lab role holding
--       either of the attach step's second codes, and the half states (the
--       row alone, the audit row alone, the audit row written otherwise, two
--       audit rows, the audit row written as a staff member's, as a
--       service's or at a facility); the post-check refuses, each by a trigger beside 0184's
--       row, another role row of the code, a row of another code, and a role
--       or a code changed;
--    5. the busy refusal while this transaction holds an earlier file's
--       locks (dblink holds auth.role_permissions as a writer would): at
--       once, in one attempt, "... so it does not wait ...", the runner's
--       busy refusal, nothing applied, no lock kept.
-- C. The data path, through ehr-api's runtime role and the context its
--    transactions set (commercial.bill_create, bill_line_add,
--    bill_attach_patient):
--    1. the count (L3): lab memberships that gain the code, at real
--       facilities (the sealed QA tenant included) and at the sealed demo
--       tenant, by 0136's "active" rule, checked member by member against
--       auth.membership_has_permission (the memberships whose check turns
--       from no to yes): one fixture for each thing the rule leaves out (the
--       membership inactive or held by the cutover, the login disabled,
--       disabled until tomorrow or before its first password reset, the staff
--       record inactive or not verified, the facility suspended, the
--       organisation inactive or not the facility's, the lab role revoked, a
--       lab scientist who is also the front desk), one login with two lab
--       memberships, and one whose other role lists the code but is
--       inactive;
--    2. a lab member at a standalone laboratory makes an anonymous walk-in
--       lab bill and adds a line, at their own facility only: with another
--       facility in the session they are refused, and a lab member of
--       another facility does not find the bill;
--    3. a hospital lab scientist (the same lab role; the clinical owner's
--       call: acceptable clinically) makes a lab bill and adds any priced
--       item, a consultation included, to the visit bill the front desk
--       opened, as the front desk can;
--    4. the lab scientist still cannot put a bill on a Health ID (the attach
--       step's second code), void a bill, record a waiver or cancel a line;
--    5. without 0184's row the same lab member is refused (so 2 and 3 guard
--       the row).
-- A case that differs is recorded, and the suite fails at the end listing
-- every one. Fixtures are inserted with session_replication_role = replica
-- (no triggers or foreign-key checks; CHECK constraints still apply).

-- dblink is needed for the second sessions of B0 and B5. Creating it inside the suite's transaction would lock its
-- objects at ACCESS EXCLUSIVE, which 0184 reads as "this transaction holds an earlier migration's locks", so it is
-- created before the transaction (when the server has it and it is not there yet) and dropped again at the end.
select exists (select 1 from pg_available_extensions where name = 'dblink') as q182_dblink_available,
       not exists (select 1 from pg_extension where extname = 'dblink') as q182_dblink_create \gset
\if :q182_dblink_available
\if :q182_dblink_create
create extension dblink with schema public;
\endif
\endif

-- Runs 0184 as written, as the runner runs it inside its transaction, and keeps what it answered (SQLSTATE and
-- message, or 'applied'). psql stops an included file at its first error while ON_ERROR_STOP is on, and reads
-- ON_ERROR_STOP for a line before the line runs; so the line before turns it off for the line that includes 0184
-- (this suite goes on), and this line turns it on for 0184's own lines (0184 stops at its first error, as the
-- runner's one transaction does). Each run is followed by "\set ON_ERROR_STOP on" and "\set QUIET off".
\set run0184 '\\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\set ON_ERROR_STOP on \\ir ../migrations/0184_lab_bill_create.sql'
-- The same, with ON_ERROR_ROLLBACK on: psql undoes only the statement that failed, so the cases can read what this
-- transaction still holds right after a refusal (B0, B5). Followed by "\set ON_ERROR_ROLLBACK off" as well.
\set run0184kept '\\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\set ON_ERROR_STOP on \\set ON_ERROR_ROLLBACK on \\ir ../migrations/0184_lab_bill_create.sql'

begin;
-- As the runner's transaction (apply-migrations.mjs): a wait 0184 does not take NOWAIT ends after 5 seconds, as it
-- would there, instead of holding the suite.
set local lock_timeout = '5s';

-- Functions only until B0 is done: a temporary table or sequence would be a relation this transaction holds at
-- ACCESS EXCLUSIVE, so 0184 would make one attempt and refuse at once instead of trying for 5 seconds.
create function pg_temp.run_outcome(sqlstate text, message text) returns text language sql immutable as $f$
  select case when message = 'applied' then 'applied' else sqlstate || ' ' || message end
$f$;
-- The runner's test for a file's own busy refusal (dry-run-attempts.mjs).
create function pg_temp.busy_refusal(sqlstate text, message text) returns text language sql immutable as $f$
  select case when sqlstate = '55P03' and message ~ '^0184: '
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              else sqlstate || ' ' || message end;
$f$;
-- 0184's row and audit rows, counted.
create function pg_temp.made() returns text language sql as $f$
  select 'row ' || (select count(*) from auth.role_permissions
                     where role_code = 'lab' and permission_code = 'billing.bill.create')
         || ' audit ' || (select count(*) from audit.events where correlation_id = '0184-lab-bill-create')
$f$;
grant execute on function pg_temp.made() to public;
-- The state before 0184 for this transaction: its row and its audit row out (audit.events refuses a delete through
-- its trigger, so the delete runs with triggers off). On a build where 0185 (who pays a bill, after 0184 in the
-- release order) is applied, 0185's bodies come out first, as its header undo takes them out: 0184 pins
-- commercial.bill_create at 0159's body and refuses another function that names billing.bill.create, and 0185
-- replaces bill_create and adds a payer command that names the code. So bill_json and bill_create are put back as 0159
-- made them (0185's two fragments, the file's own, taken out; dry-run-attempts.test.mjs compares them with the file's,
-- and the md5 check below stops the suite if they differ) and 0185's two functions are dropped. 0185's columns stay:
-- 0184 reads none of them, and dropping them would lock commercial.bills ACCESS EXCLUSIVE, which B0 needs this
-- transaction not to hold. Function changes only (no relation lock stronger than ACCESS SHARE).
create function pg_temp.before_0184() returns void language plpgsql as $f$
declare
  edits constant text[][] := array[
    -- R3 bill_json: the bill's referral, and the referral-open rule on the patient, the name, the HMO reference and the
    -- HMO cover's approval code.
    array['commercial.bill_json(uuid)',
      $was$    from commercial.bills bill where bill.id = requested_bill$was$,
      $now$    from commercial.bills bill
    cross join lateral (select commercial.bill_referral(bill.id) as referral) referred
   where bill.id = requested_bill$now$, '1'],
    array['commercial.bill_json(uuid)',
      $was$    'handedOverAt', bill.handed_over_at,$was$,
      $now$    'referral', referred.referral,
    'handedOverAt', bill.handed_over_at,$now$, '1'],
    array['commercial.bill_json(uuid)',
      $was$    'patient', case when bill.patient_id is null then null else commercial.patient_card(bill.patient_id) end,$was$,
      $now$    'patient', case when bill.patient_id is null then null
                    when referred.referral->>'patientWithheld' = 'true'
                    then jsonb_build_object('patientId', null, 'displayName', 'Referred patient',
                           'healthIdLast4', commercial.patient_card(bill.patient_id)->'healthIdLast4')
                    else commercial.patient_card(bill.patient_id) end,$now$, '1'],
    array['commercial.bill_json(uuid)',
      $was$                        else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end,$was$,
      $now$                        when referred.referral->>'patientWithheld' = 'true' then 'Referred patient'
                        else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end,$now$, '1'],
    array['commercial.bill_json(uuid)',
      $was$'reference', bill.payer_hmo_reference)$was$,
      $now$'reference',
                case when referred.referral->>'patientWithheld' = 'true' then null else bill.payer_hmo_reference end)$now$, '1'],
    array['commercial.bill_json(uuid)',
      $was$'amountKobo', cover.amount_kobo, 'approvalCode', cover.approval_code,$was$,
      $now$'amountKobo', cover.amount_kobo,
                'approvalCode', case when referred.referral->>'patientWithheld' = 'true' then null else cover.approval_code end,$now$, '1'],
    -- R4 bill_create: a lab work item as the basis.
    array['commercial.bill_create(jsonb,text,text)',
      $was$  if patient_input ? 'visitQueueEntryId' then$was$,
      $now$  -- A lab work item of this facility as the basis: the bill the billing hook would put the test on (the patient's
  -- visit bill here, merged when it was there; else the test's own lab bill, one per test), with its first line, which
  -- bills the test; the request's other lines follow.
  if patient_input ? 'labWorkItemId' then
    select made.bill_id, made.merged into bill_id, merged
      from commercial.work_item_bill_new(actor.facility_id, source_value, patient_input, requested->'lines'->0,
             actor.membership_id, requested_key, requested_sha256) made;
    requested := jsonb_set(requested, '{lines}', (requested->'lines') - 0);
  elsif patient_input ? 'visitQueueEntryId' then$now$, '1'],
    -- R5 bill_list: a bill that withholds its patient is not found by the patient's name.
    array['commercial.bill_list(text,text,text,date,integer)',
      $was$                 else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end, q))$was$,
      $now$                 else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end, q)
                 and coalesce(commercial.bill_referral(bill.id)->>'patientWithheld', 'false') <> 'true')$now$, '1'],
    -- R6 outstanding: a bill that withholds its patient is listed in the group with no patient; and each bill names its
    -- payer (never the HMO reference) and says whether it withholds its patient.
    array['commercial.outstanding(integer,integer)',
      $was$bill.patient_id$was$,
      $now$(case when bill.id in (select withheld.id from unnest(withheld_ids) withheld(id)) then null else bill.patient_id end)$now$, '6'],
    array['commercial.outstanding(integer,integer)',
      $was$select (case when bill.id in (select withheld.id from unnest(withheld_ids) withheld(id)) then null else bill.patient_id end), min(bill.created_at) as oldest$was$,
      $now$select (case when bill.id in (select withheld.id from unnest(withheld_ids) withheld(id)) then null else bill.patient_id end) as patient_id,
                   min(bill.created_at) as oldest$now$, '1'],
    array['commercial.outstanding(integer,integer)',
      $was$  more boolean;
$was$,
      $now$  more boolean;
  withheld_ids uuid[];
$now$, '1'],
    array['commercial.outstanding(integer,integer)',
      $was$    raise exception using errcode = 'HB400', message = 'VALIDATION_FAILED', detail = '{"field": "olderThanDays"}';
  end if;
$was$,
      $now$    raise exception using errcode = 'HB400', message = 'VALIDATION_FAILED', detail = '{"field": "olderThanDays"}';
  end if;
  -- The open bills of referred tests whose referral has closed withhold their patient (owner answer 6): they are
  -- listed by bill number in the group with no patient.
  select coalesce(array_agg(bill.id), '{}'::uuid[]) into withheld_ids
    from commercial.bills bill
   where bill.facility_id = actor.facility_id and bill.due_kobo > 0 and bill.status <> 'void' and bill.source = 'lab'
     and bill.patient_id is not null and bill.visit_queue_entry_id is null
     and commercial.bill_referral(bill.id)->>'patientWithheld' = 'true';
$now$, '1'],
    array['commercial.outstanding(integer,integer)',
      $was$'dueKobo', bill.due_kobo, 'deferred', bill.deferred_reason is not null) order by$was$,
      $now$'dueKobo', bill.due_kobo, 'deferred', bill.deferred_reason is not null,
                  'payer', jsonb_build_object('kind', bill.payer_kind,
                    'facility', (select jsonb_build_object('id', payer_facility.id, 'name', payer_facility.name)
                                   from identity.facilities payer_facility where payer_facility.id = bill.payer_facility_id),
                    'hmo', (select jsonb_build_object('id', payer_hmo.id, 'name', payer_hmo.name)
                              from commercial.facility_hmos payer_hmo where payer_hmo.id = bill.payer_hmo_id)),
                  'patientWithheld', bill.id in (select withheld.id from unnest(withheld_ids) withheld(id))) order by$now$, '1'],
    -- R7 hmo_receivables: a bill that withholds its patient is named "Referred patient".
    array['commercial.hmo_receivables(uuid,integer)',
      $was$                            else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end,$was$,
      $now$                            when commercial.bill_referral(bill.id)->>'patientWithheld' = 'true' then 'Referred patient'
                            else (select patient.full_name from identity.patients patient where patient.id = bill.patient_id) end,$now$, '1'],
    -- R8 hook_lab_work_item: a referred test is billed, and one marked other than routine is deferred.
    array['commercial.hook_lab_work_item()',
      $was$
begin
  if not commercial.hook_facility(new.facility_id) or new.order_route_id is not null then
$was$,
      $now$
declare
  line_value uuid;
begin
  if not commercial.hook_facility(new.facility_id) then
$now$, '1'],
    array['commercial.hook_lab_work_item()',
      $was$  perform commercial.work_item_line(new.facility_id, new.patient_id, 'lab', new.id, new.test_code_system,
    new.test_code, new.test_name, 1, null);
$was$,
      $now$  -- A test another facility referred here is billed as this facility's own are, one bill per test where the
  -- patient has no visit here. One the referrer marked other than routine (urgent, asap or stat) never waits for
  -- payment: its own bill is deferred, as triage defers a visit's; on a visit's bill here the gate lets the test go
  -- ahead by its priority, and the visit's other charges are not deferred with it.
  line_value := commercial.work_item_line(new.facility_id, new.patient_id, 'lab', new.id, new.test_code_system,
    new.test_code, new.test_name, 1, null);
  if line_value is not null and new.order_route_id is not null and new.priority is distinct from 'routine' then
    perform commercial.bill_defer_put(line.bill_id, 'emergency', 'system', 'Referred test marked ' || new.priority, null)
       from commercial.bill_lines line join commercial.bills bill on bill.id = line.bill_id
      where line.id = line_value and bill.visit_queue_entry_id is null;
  end if;
$now$, '1'],
    -- R9 pay_before_refusal: never for a referred test marked other than routine.
    array['commercial.pay_before_refusal(uuid,text,uuid)',
      $was$    return null;
  end if;
  select bill_row.* into bill from commercial.bill_lines line
$was$,
      $now$    return null;
  end if;
  -- A test referred here that the referrer marked other than routine (urgent, asap or stat) never waits for payment:
  -- pay-before holds routine referred tests only.
  if requested_kind = 'lab'
     and exists (select 1 from ehr.order_routes route
                  where route.lab_work_item_id = requested_work and route.kind = 'lab_request'
                    and route.receiving_facility_id = requested_facility
                    and route.priority is distinct from 'routine') then
    return null;
  end if;
  select bill_row.* into bill from commercial.bill_lines line
$now$, '1'],
    -- R9 pay_before_refusal: who pays: the referring facility, for a test it referred; an HMO, for a test or a
    -- medicine, once its cover stands on that work item's own line.
    array['commercial.pay_before_refusal(uuid,text,uuid)',
      $was$  if bill.due_kobo > 0 then
    return 'PAYMENT_REQUIRED';
  end if;
$was$,
      $now$  -- Who pays (Ola's calls on pay-before and the payer): a test whose bill the facility that referred it
  -- pays is not held (that payer is read from the test's route, never typed; a referral is for a test, so lab work
  -- only); a test or a medicine whose bill an HMO pays is held until a cover of that HMO stands on the work item's
  -- own live line, of its kind (pending claim, or claimed or accepted once claims ship; never cancelled or
  -- rejected): a typed member reference alone never lifts it, nor a cover of another line (BILL-1 records each
  -- cover against its line). Any other payer as before.
  if (requested_kind = 'lab'
      and bill.payer_kind = 'referring_facility'
      and exists (select 1 from ehr.order_routes route
                   where route.lab_work_item_id = requested_work and route.kind = 'lab_request'
                     and route.receiving_facility_id = requested_facility
                     and route.ordering_facility_id = bill.payer_facility_id))
     or (bill.payer_kind = 'hmo'
         and exists (select 1 from commercial.hmo_covers cover
                       join commercial.bill_lines covered on covered.id = cover.bill_line_id
                      where cover.bill_id = bill.id and cover.hmo_id = bill.payer_hmo_id
                        and cover.status in ('pending_claim', 'claimed', 'accepted')
                        and covered.work_item_kind = requested_kind and covered.work_item_id = requested_work
                        and not covered.cancelled)) then
    return null;
  end if;
  if bill.due_kobo > 0 then
    return 'PAYMENT_REQUIRED';
  end if;
$now$, '1']];
  edit integer;
  signature text;
  source text;
  json_fragment constant text := $fragment$'payer', jsonb_build_object('kind', bill.payer_kind,
      'facility', (select jsonb_build_object('id', payer_facility.id, 'name', payer_facility.name)
                     from identity.facilities payer_facility where payer_facility.id = bill.payer_facility_id),
      'hmo', (select jsonb_build_object('id', payer_hmo.id, 'name', payer_hmo.name, 'reference', bill.payer_hmo_reference)
                from commercial.facility_hmos payer_hmo where payer_hmo.id = bill.payer_hmo_id)),
    $fragment$;
  create_fragment constant text := $fragment$  -- The payer, when the request names one: a new bill takes it (else the patient, the column's default);
  -- a visit's open bill keeps its own, and another payer is refused (PAYER_DIFFERS), nothing added.
  if coalesce(requested->'payer', 'null'::jsonb) <> 'null'::jsonb then
    perform commercial.bill_payer_put(bill_id, requested->'payer', actor.membership_id, merged);
  end if;
$fragment$;
begin
  -- On a build with 0186 (the referred-test functions), 0186 is taken out first, as its header's undo does: its seven
  -- bodies go back as 0159, 0162 and 0185 made them (with 0186's own edits, md5-checked; dry-run-attempts.test.mjs
  -- checks they are the file's) and its two functions are dropped; then 0185's, below.
  if to_regprocedure('commercial.bill_referral(uuid)') is not null then
    for edit in reverse array_length(edits, 1)..1 loop
      if signature is distinct from edits[edit][1] then
        if signature is not null then
          execute source;
        end if;
        signature := edits[edit][1];
        source := pg_get_functiondef(to_regprocedure(signature));
      end if;
      source := replace(source, edits[edit][3], edits[edit][2]);
    end loop;
    execute source;
    if exists (select 1 from (values ('commercial.bill_json(uuid)', '6928d6d97b4ab265adc493077226ec53'),
                     ('commercial.bill_create(jsonb,text,text)', '3182ca30ad2b806073d02d360222f3c6'),
                     ('commercial.bill_list(text,text,text,date,integer)', 'b552b51876dad0b20a039e711aed66e7'),
                     ('commercial.outstanding(integer,integer)', 'ef8cc7adf8f88bcecef4f4119885896f'),
                     ('commercial.hmo_receivables(uuid,integer)', 'c9f81bf8b21dd0ac3e4ab3d5f0732ae3'),
                     ('commercial.hook_lab_work_item()', '903edbb2d3a10fc4a91610cec007349a'),
                     ('commercial.pay_before_refusal(uuid,text,uuid)', '221e77c9fa06bab796189469f4e38c99'))
                 made(signature, body_md5)
                where (select md5(proc.prosrc) from pg_proc proc where proc.oid = to_regprocedure(made.signature))
                      is distinct from made.body_md5) then
      raise exception 'before 0184: 0186''s bodies did not go back to those of 0159, 0162 and 0185 (are these edits 0186''s?)';
    end if;
    drop function commercial.work_item_bill_new(uuid, text, jsonb, jsonb, uuid, text, text);
    drop function commercial.bill_referral(uuid);
  end if;
  if to_regprocedure('commercial.bill_payer_set(uuid,jsonb,bigint,text,text)') is not null then
    execute replace(pg_get_functiondef('commercial.bill_json(uuid)'::regprocedure), json_fragment, '');
    execute replace(pg_get_functiondef('commercial.bill_create(jsonb,text,text)'::regprocedure), create_fragment, '');
    if (select md5(prosrc) from pg_proc where oid = 'commercial.bill_json(uuid)'::regprocedure)
         is distinct from '46b9c6cb4f4bb67c4cfdae60ac6b0786'
       or (select md5(prosrc) from pg_proc where oid = 'commercial.bill_create(jsonb,text,text)'::regprocedure)
         is distinct from '665dc20070909425d73c65a2825e46b2' then
      raise exception 'before 0184: 0185''s bodies did not go back to 0159''s (are these fragments 0185''s?)';
    end if;
    drop function commercial.bill_payer_set(uuid, jsonb, bigint, text, text);
    drop function commercial.bill_payer_put(uuid, jsonb, uuid, boolean);
  end if;
  delete from auth.role_permissions where role_code = 'lab' and permission_code = 'billing.bill.create';
  perform set_config('session_replication_role', 'replica', true);
  delete from audit.events where correlation_id = '0184-lab-bill-create';
  perform set_config('session_replication_role', 'origin', true);
end
$f$;
create function pg_temp.lock_rank(mode text) returns integer language sql immutable as $f$
  select array_position(array['AccessShareLock', 'RowShareLock', 'RowExclusiveLock', 'ShareUpdateExclusiveLock',
    'ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock'], mode);
$f$;
-- The table locks a backend holds, as "relation:mode" pairs.
create function pg_temp.locks_of(backend integer) returns text language sql as $f$
  select coalesce(string_agg(lock_row.relation::text || ':' || lock_row.mode, ','), '') from pg_locks lock_row
   where lock_row.pid = backend and lock_row.locktype = 'relation' and lock_row.granted
$f$;
-- The tables (not PostgreSQL's own, not temporary ones) in a list of "relation:mode" pairs, each at its strongest
-- mode, leaving out the pairs listed in before; 'none' when there are none.
create function pg_temp.locks_added(now_held text, before text) returns text language sql as $f$
  select coalesce(string_agg(held.table_name || ' ' || held.strongest, ', ' order by held.table_name collate "C"), 'none')
    from (select namespace.nspname || '.' || class.relname as table_name,
                 (array_agg(pair.mode order by pg_temp.lock_rank(pair.mode) desc))[1] as strongest
            from (select split_part(entry, ':', 1)::oid as relation, split_part(entry, ':', 2) as mode
                    from unnest(string_to_array(nullif(now_held, ''), ',')) entry
                   where not (entry = any (string_to_array(before, ',')))) pair
            join pg_class class on class.oid = pair.relation and class.relkind in ('r', 'p')
            join pg_namespace namespace on namespace.oid = class.relnamespace
           where namespace.nspname not in ('pg_catalog', 'information_schema')
             and namespace.nspname not like 'pg_temp%' and namespace.nspname not like 'pg_toast%'
           group by namespace.nspname, class.relname) held
$f$;
-- 0184 runs as the owner of the role table, the role that applies it (the migration login in production).
select pg_get_userbyid(relowner) as q182_owner from pg_class where oid = 'auth.role_permissions'::regclass \gset

-- B0. The 5-second busy refusal, on the state before 0184, before this transaction holds any strong lock.
select count(*)::text as q182_b0_strong from pg_locks held
 where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
   and held.mode in ('ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock') \gset
\if :q182_dblink_available
select public.dblink_connect('q182_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
-- a. Another session writes role rows (ROW EXCLUSIVE on auth.role_permissions, as an uncommitted role change would):
-- 0184 tries every 100 ms for about 5 seconds, then the runner's busy refusal; nothing applied, nothing kept.
savepoint b0;
select pg_temp.before_0184();
select pg_temp.locks_of(pg_backend_pid()) as q182_locks \gset
select public.dblink_exec('q182_blocker', 'begin') as began \gset
select public.dblink_exec('q182_blocker', 'lock table auth.role_permissions in row exclusive mode') as blocked \gset
select clock_timestamp() as q182_started \gset
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184kept
\set ON_ERROR_STOP on
\set QUIET off
\set ON_ERROR_ROLLBACK off
reset role;
select pg_temp.busy_refusal(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
       || case when clock_timestamp() - :'q182_started'::timestamptz >= interval '4.9 seconds' then 'at least 4.9 s'
               else (clock_timestamp() - :'q182_started'::timestamptz)::text end
       || ' | ' || pg_temp.locks_added(pg_temp.locks_of(pg_backend_pid()), :'q182_locks') || ' | ' || pg_temp.made()
         as q182_b0a \gset
rollback to savepoint b0;
select public.dblink_exec('q182_blocker', 'rollback') as ended \gset
-- b. Another session runs DDL on identity.staff (ACCESS EXCLUSIVE), the last table of the lock step, so each attempt
-- takes every lock before it and then fails: a third session samples this transaction's locks at about 2 and 3
-- seconds, between attempts, and 0184 must hold none of what an attempt takes there (each attempt's subtransaction
-- gives back what it took; the role table held for the 5 seconds would stop every role change). One sample could fall
-- inside an attempt (about 0.1 ms in each 100), so either sample showing nothing is enough.
select public.dblink_connect('q182_observer',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_exec('q182_observer', $o$create function pg_temp.q182_sample(backend integer) returns text
  language plpgsql as $s$
  declare
    samples text[] := '{}';
  begin
    perform pg_sleep(2);
    samples := samples || (select coalesce(string_agg(lock_row.relation::text || ':' || lock_row.mode, ','), '')
                             from pg_locks lock_row
                            where lock_row.pid = backend and lock_row.locktype = 'relation' and lock_row.granted);
    perform pg_sleep(1);
    samples := samples || (select coalesce(string_agg(lock_row.relation::text || ':' || lock_row.mode, ','), '')
                             from pg_locks lock_row
                            where lock_row.pid = backend and lock_row.locktype = 'relation' and lock_row.granted);
    return array_to_string(samples, '|');
  end
  $s$$o$) as made_sampler \gset
savepoint b0;
select pg_temp.before_0184();
select pg_temp.locks_of(pg_backend_pid()) as q182_locks \gset
select public.dblink_exec('q182_blocker', 'begin') as began \gset
select public.dblink_exec('q182_blocker', 'lock table identity.staff in access exclusive mode') as blocked \gset
select public.dblink_send_query('q182_observer', format('select pg_temp.q182_sample(%s)', pg_backend_pid())) as sent \gset
select clock_timestamp() as q182_started \gset
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184kept
\set ON_ERROR_STOP on
\set QUIET off
\set ON_ERROR_ROLLBACK off
reset role;
select pg_temp.busy_refusal(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
       || case when clock_timestamp() - :'q182_started'::timestamptz >= interval '4.9 seconds' then 'at least 4.9 s'
               else (clock_timestamp() - :'q182_started'::timestamptz)::text end
       || ' | ' || (select case when bool_or(pg_temp.locks_added(sample, :'q182_locks') = 'none')
                                then 'nothing held between attempts'
                                else 'held between attempts: ' || string_agg(pg_temp.locks_added(sample, :'q182_locks'), ' / ')
                           end
                      from public.dblink_get_result('q182_observer') as sampled(samples text),
                           unnest(string_to_array(sampled.samples, '|')) sample)
       || ' | ' || pg_temp.locks_added(pg_temp.locks_of(pg_backend_pid()), :'q182_locks') || ' | ' || pg_temp.made()
         as q182_b0b \gset
rollback to savepoint b0;
select public.dblink_exec('q182_blocker', 'rollback') as ended \gset
select public.dblink_disconnect('q182_observer') as disconnected \gset
select public.dblink_disconnect('q182_blocker') as disconnected \gset
\else
\echo '0184 suite: dblink is not available on this server, so the busy refusals (B0, B5) are skipped'
\endif

create temporary table q182_outcomes (seq serial, name text primary key, expected text not null, actual text)
  on commit drop;
grant select, insert on q182_outcomes to public;
grant usage on sequence q182_outcomes_seq_seq to public;
create temporary table q182_saved (label text primary key, value jsonb) on commit drop;
create function pg_temp.check_case(case_name text, expected text, actual text) returns void language sql as $f$
  insert into pg_temp.q182_outcomes (name, expected, actual) values (case_name, expected, coalesce(actual, 'null'))
$f$;
grant execute on function pg_temp.check_case(text, text, text) to public;
select pg_temp.check_case('B0 this transaction held no strong table lock before B0', '0', :'q182_b0_strong');
\if :q182_dblink_available
select pg_temp.check_case('B0a auth.role_permissions written by another session: 0184 tries for about 5 seconds, '
  || 'then refuses as the runner retries; nothing applied, and the attempts kept no lock',
  'busy refusal: stayed busy for 5 seconds | at least 4.9 s | none | row 0 audit 0', :'q182_b0a');
select pg_temp.check_case('B0b identity.staff under DDL in another session (the last table of the lock step): '
  || 'between attempts 0184 holds none of what an attempt takes, as another session sees it; refused after about 5 '
  || 'seconds; nothing applied, nothing kept',
  'busy refusal: stayed busy for 5 seconds | at least 4.9 s | nothing held between attempts | none | row 0 audit 0',
  :'q182_b0b');
\endif
-- Everything but 0184's row and audit row: every role, code and other role row; every other audit row; every
-- table's row count (outside the temporary schemas; the two tables above counted without 0184's rows); and every
-- function, relation, policy and trigger with its owner and grants. One line each.
create function pg_temp.state_print() returns text language plpgsql as $f$
declare
  relation_row record;
  counts text[] := '{}';
  counted bigint;
begin
  for relation_row in
    select class.oid::regclass::text as name from pg_class class
      join pg_namespace namespace on namespace.oid = class.relnamespace
     where class.relkind in ('r', 'p')
       and namespace.nspname not in ('pg_catalog', 'information_schema')
       and namespace.nspname not like 'pg\_temp\_%' and namespace.nspname not like 'pg\_toast%'
       and class.oid not in ('auth.role_permissions'::regclass, 'audit.events'::regclass)
     order by class.oid::regclass::text collate "C"
  loop
    execute format('select count(*) from %s', relation_row.name) into counted;
    counts := counts || (relation_row.name || ' ' || counted);
  end loop;
  return concat_ws(E'\n',
    'roles ' || (select md5(string_agg(to_jsonb(role_row)::text, ',' order by role_row.code collate "C"))
                   from auth.roles role_row),
    'codes ' || (select md5(string_agg(to_jsonb(code_row)::text, ',' order by code_row.code collate "C"))
                   from auth.permissions code_row),
    'other role rows ' || (select count(*) || ' ' || md5(string_agg(to_jsonb(grant_row)::text, ','
                                   order by grant_row.role_code collate "C", grant_row.permission_code collate "C"))
                             from auth.role_permissions grant_row
                            where (grant_row.role_code, grant_row.permission_code) <> ('lab', 'billing.bill.create')),
    'other audit rows ' || (select count(*) || ' ' || md5(string_agg(to_jsonb(event_row)::text, ','
                                    order by event_row.sequence_id))
                              from audit.events event_row
                             where event_row.correlation_id is distinct from '0184-lab-bill-create'),
    'row counts ' || md5(array_to_string(counts, ',')),
    'functions ' || (select md5(string_agg(proc.oid::regprocedure::text || ' ' || md5(proc.prosrc) || ' '
                                           || pg_get_userbyid(proc.proowner) || ' ' || proc.prosecdef || ' '
                                           || proc.provolatile::text || ' ' || coalesce(proc.proconfig::text, '-') || ' '
                                           || coalesce(proc.proacl::text, '-'), ',' order by proc.oid::regprocedure::text collate "C"))
                       from pg_proc proc join pg_namespace namespace on namespace.oid = proc.pronamespace
                      where namespace.nspname not in ('pg_catalog', 'information_schema')
                        and namespace.nspname not like 'pg\_temp\_%' and namespace.nspname not like 'pg\_toast%'),
    'relations ' || (select md5(string_agg(class.oid::regclass::text || ' ' || class.relkind::text || ' '
                                           || pg_get_userbyid(class.relowner) || ' ' || coalesce(class.relacl::text, '-')
                                           || ' ' || class.relrowsecurity || ' ' || class.relforcerowsecurity, ','
                                           order by class.oid::regclass::text collate "C"))
                       from pg_class class join pg_namespace namespace on namespace.oid = class.relnamespace
                      where namespace.nspname not in ('pg_catalog', 'information_schema')
                        and namespace.nspname not like 'pg\_temp\_%' and namespace.nspname not like 'pg\_toast%'),
    'policies ' || (select md5(string_agg(policy_row.polrelid::regclass::text || ' ' || policy_row.polname || ' '
                                          || coalesce(pg_get_expr(policy_row.polqual, policy_row.polrelid), '-') || ' '
                                          || coalesce(pg_get_expr(policy_row.polwithcheck, policy_row.polrelid), '-'), ','
                                          order by policy_row.polrelid::regclass::text collate "C", policy_row.polname collate "C"))
                      from pg_policy policy_row),
    'triggers ' || (select md5(string_agg(trigger_row.tgrelid::regclass::text || ' ' || trigger_row.tgname || ' '
                                          || trigger_row.tgenabled::text || ' ' || trigger_row.tgfoid::regprocedure::text, ','
                                          order by trigger_row.tgrelid::regclass::text collate "C", trigger_row.tgname collate "C"))
                      from pg_trigger trigger_row
                      join pg_class class on class.oid = trigger_row.tgrelid
                      join pg_namespace namespace on namespace.oid = class.relnamespace
                     where namespace.nspname not like 'pg\_temp\_%'));
end
$f$;
-- A fictional change of a pinned body: the same function, its text one space longer (the md5 changes, nothing else).
create function pg_temp.tamper(signature text) returns text language plpgsql as $f$
declare
  before_md5 text := (select md5(prosrc) from pg_proc where oid = signature::regprocedure);
begin
  execute replace(pg_get_functiondef(signature::regprocedure), 'AS $function$', 'AS $function$ ');
  return case when (select md5(prosrc) from pg_proc where oid = signature::regprocedure) <> before_md5
              then 'changed' else 'unchanged' end;
end
$f$;
-- A. As the runner left it.
select pg_temp.check_case('A1 the row lab / billing.bill.create, once', 'row 1 audit 1', pg_temp.made());
select pg_temp.check_case('A2 its audit row, every column: the system actor, no person, facility or patient',
  'system|-|-|-|-|-|-|auth.role-permission.add|success|role-permission|lab/billing.bill.create|-|healthcare-operations'
  || '|Owner answer 5 (4 December 2026): lab staff create bills and add lines to them, as the front desk does'
  || '|-|-|migration|hid-0184|-|{"decision": "Billing 2b, owner answer 5 (hid-system#258, 4 December 2026)", '
  || '"roleCode": "lab", "migration": "0184", "permissionCode": "billing.bill.create"}',
  (select string_agg(concat_ws('|', event_row.actor_type, coalesce(event_row.actor_subject, '-'),
            coalesce(event_row.actor_account_id::text, '-'), coalesce(event_row.actor_membership_id::text, '-'),
            coalesce(event_row.organization_id::text, '-'), coalesce(event_row.facility_id::text, '-'),
            coalesce(event_row.patient_id::text, '-'), event_row.action, event_row.outcome, event_row.resource_type,
            event_row.resource_id, coalesce(event_row.resource_uuid::text, '-'), event_row.purpose_of_use,
            event_row.reason, coalesce(event_row.source_ip::text, '-'), coalesce(event_row.user_agent, '-'),
            event_row.provenance, event_row.source_system, coalesce(event_row.source_event_id, '-'),
            event_row.details::text), ' // ')
     from audit.events event_row where event_row.correlation_id = '0184-lab-bill-create'));
select pg_temp.check_case('A3 the holders of billing.bill.create: 0157''s four and lab',
  'billing_officer,cashier,lab,pharmacist,receptionist',
  (select string_agg(role_code, ',' order by role_code collate "C") from auth.role_permissions
    where permission_code = 'billing.bill.create'));
select pg_temp.check_case('A4 the lab role''s billing codes: 0157''s four and billing.bill.create; no adjust, defer, void, waiver or till code',
  'billing.bill.create billing.bill.read billing.catalogue.read billing.payment.record billing.shift.own',
  (select string_agg(permission_code, ' ' order by permission_code collate "C") from auth.role_permissions
    where role_code = 'lab' and permission_code like 'billing.%'));
select pg_temp.check_case('A5 the lab role holds neither of the attach step''s second codes', '0',
  (select count(*)::text from auth.role_permissions
    where role_code = 'lab' and permission_code in ('pharmacy.walk-in.create', 'identity.registration.write')));

-- The state as the runner left it, for the check after part B. On a build with 0185 it is not the state B1's run
-- of 0184 leaves (that state has 0185's bodies put back and its functions dropped, rolled back with B1), so it is
-- read here, in a savepoint, so that the tables it counts are not kept locked for the rest of the suite.
savepoint runner_state;
select pg_temp.state_print() as q182_state_runner \gset
rollback to savepoint runner_state;

-- B1. Back to the state before 0184, and 0184 again: exactly its row and its audit row are added.
savepoint b1;
select pg_temp.before_0184();
select pg_temp.state_print() as q182_state_before \gset
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
reset role;
-- Cases are kept in psql variables until the savepoint is rolled back (a row recorded inside it would go with it).
select pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as q182_b1_run,
       pg_temp.made() as q182_b1_made,
       case when pg_temp.state_print() = :'q182_state_before' then 'the same' else 'changed: ' || pg_temp.state_print() end
         as q182_b1_same,
       (select case when count(*) = 1 then 'as written' else 'not as written' end
          from audit.events event_row where event_row.correlation_id = '0184-lab-bill-create'
           and event_row.details = jsonb_build_object('roleCode', 'lab', 'permissionCode', 'billing.bill.create',
             'migration', '0184', 'decision', 'Billing 2b, owner answer 5 (hid-system#258, 4 December 2026)'))
         as q182_b1_audit,
       coalesce(current_setting('hid.m0184_gains', true), 'not set') as q182_gains_base \gset

-- B2. A second run: "0184: already applied", nothing changed.
select pg_temp.state_print() as q182_state_applied \gset
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made() || ' | '
  || case when pg_temp.state_print() = :'q182_state_applied' then 'the same' else 'changed' end as q182_b2 \gset
rollback to savepoint b1;
select pg_temp.check_case('B1 0184 applies on the state before it', 'applied', :'q182_b1_run');
select pg_temp.check_case('B1 it adds the row and one audit row', 'row 1 audit 1', :'q182_b1_made');
select pg_temp.check_case('B1 nothing else changed: roles, codes, other role rows, other audit rows, every table''s row '
  || 'count, functions, relations, policies, triggers', 'the same', :'q182_b1_same');
select pg_temp.check_case('B1 the audit row is the one A2 reads, as the helper compares it', 'as written', :'q182_b1_audit');
select pg_temp.check_case('B1 the count is kept for the suite', 'set',
  case when :'q182_gains_base' ~ '^real \d+ \(\d+ staff logins\), of them at the sealed QA tenant \d+; sealed demo \d+$'
       then 'set' else :'q182_gains_base' end);
select pg_temp.check_case('B2 a second run answers already applied and changes nothing',
  '55000 0184: already applied | row 1 audit 1 | the same', :'q182_b2');

-- B3. The locks: every table lock 0184 adds to those the state before 0184 holds, and the strongest mode held on each
-- table it locks (audit.events and auth.role_permissions are held ROW EXCLUSIVE by the state's deletes already, so
-- both are printed with what 0184 adds). Then rolled back.
savepoint locks;
select pg_temp.before_0184();
create temporary table locks_before on commit drop as
  select lock_row.relation, lock_row.mode from pg_locks lock_row
   where lock_row.pid = pg_backend_pid() and lock_row.granted and lock_row.locktype = 'relation';
grant select on locks_before to public;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
reset role;
create temporary table locks_after on commit drop as
  select lock_row.relation, lock_row.mode from pg_locks lock_row
   where lock_row.pid = pg_backend_pid() and lock_row.granted and lock_row.locktype = 'relation';
select pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || (select string_agg(table_name || ' ' || strongest, ', ' order by table_name)
        from (select namespace.nspname || '.' || class.relname as table_name,
                     (array_agg(locks_after.mode order by pg_temp.lock_rank(locks_after.mode) desc))[1] as strongest
                from locks_after
                join pg_class class on class.oid = locks_after.relation and class.relkind in ('r', 'p')
                join pg_namespace namespace on namespace.oid = class.relnamespace
               where namespace.nspname not in ('pg_catalog', 'information_schema', 'migration')
                 and namespace.nspname not like 'pg\_temp%' and namespace.nspname not like 'pg\_toast%'
                 and (exists (select 1 from locks_after added
                               where added.relation = locks_after.relation
                                 and not exists (select 1 from locks_before
                                                  where locks_before.relation = added.relation
                                                    and locks_before.mode = added.mode))
                      or locks_after.relation in ('audit.events'::regclass, 'auth.role_permissions'::regclass))
               group by namespace.nspname, class.relname) held) as q182_b3 \gset
rollback to savepoint locks;
select pg_temp.check_case('B3 the locks: the tables and modes 0184''s Locks paragraph declares, nothing else, nothing stronger',
  'applied | audit.events RowExclusiveLock, auth.account_roles AccessShareLock, auth.accounts RowShareLock, '
  || 'auth.permissions RowShareLock, auth.role_permissions ShareRowExclusiveLock, auth.roles RowShareLock, '
  || 'identity.facilities RowShareLock, identity.organizations RowShareLock, identity.patients RowShareLock, '
  || 'identity.sealed_demo_members AccessShareLock, identity.sealed_qa_members AccessShareLock, '
  || 'identity.staff AccessShareLock, identity.staff_facility_memberships RowShareLock', :'q182_b3');

-- B4. The preconditions and the post-check refuse, nothing applied. Each in a savepoint of its own, on the state
-- before 0184 (the half states on their own state), as the owner of the role table.
savepoint tamper;
select pg_temp.before_0184();
update auth.roles set active = false where code = 'lab';
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4a the role lab inactive: refused, nothing applied',
  '55000 0184: the role lab is missing or inactive; nothing applied | row 0 audit 0',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
update auth.permissions set active = false where code = 'billing.bill.create';
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4b the code billing.bill.create inactive: refused, nothing applied',
  '55000 0184: the code billing.bill.create is missing or inactive (0157 must be applied first); nothing applied | row 0 audit 0',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

-- B4c-B4j: each pinned body changed in turn (its text one space longer).
savepoint tamper;
select pg_temp.before_0184();
select pg_temp.tamper('auth.membership_has_permission(text,uuid,uuid,text)') as q182_tampered \gset
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4c auth.membership_has_permission(text,uuid,uuid,text) changed: refused, nothing applied',
  'changed | 55000 0184: these functions are not the ones this file relies on: auth.membership_has_permission(text,uuid,uuid,text); nothing applied | row 0 audit 0',
  :'q182_tampered' || ' | ' || pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
select pg_temp.tamper('commercial.caller(text)') as q182_tampered \gset
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4d commercial.caller(text) changed: refused, nothing applied',
  'changed | 55000 0184: these functions are not the ones this file relies on: commercial.caller(text); nothing applied | row 0 audit 0',
  :'q182_tampered' || ' | ' || pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
select pg_temp.tamper('commercial.holds(text)') as q182_tampered \gset
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4e commercial.holds(text) changed: refused, nothing applied',
  'changed | 55000 0184: these functions are not the ones this file relies on: commercial.holds(text); nothing applied | row 0 audit 0',
  :'q182_tampered' || ' | ' || pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
select pg_temp.tamper('commercial.bill_create(jsonb,text,text)') as q182_tampered \gset
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4f commercial.bill_create(jsonb,text,text) changed: refused, nothing applied',
  'changed | 55000 0184: these functions are not the ones this file relies on: commercial.bill_create(jsonb,text,text); nothing applied | row 0 audit 0',
  :'q182_tampered' || ' | ' || pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
select pg_temp.tamper('commercial.bill_line_add(uuid,jsonb,bigint,text,text)') as q182_tampered \gset
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4g commercial.bill_line_add(uuid,jsonb,bigint,text,text) changed: refused, nothing applied',
  'changed | 55000 0184: these functions are not the ones this file relies on: commercial.bill_line_add(uuid,jsonb,bigint,text,text); nothing applied | row 0 audit 0',
  :'q182_tampered' || ' | ' || pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
select pg_temp.tamper('commercial.bill_attach_patient(uuid,text,text,text)') as q182_tampered \gset
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4h commercial.bill_attach_patient(uuid,text,text,text) changed: refused, nothing applied',
  'changed | 55000 0184: these functions are not the ones this file relies on: commercial.bill_attach_patient(uuid,text,text,text); nothing applied | row 0 audit 0',
  :'q182_tampered' || ' | ' || pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
select pg_temp.tamper('identity.sealed_demo_facility(uuid)') as q182_tampered \gset
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4i identity.sealed_demo_facility(uuid) changed: refused, nothing applied',
  'changed | 55000 0184: these functions are not the ones this file relies on: identity.sealed_demo_facility(uuid); nothing applied | row 0 audit 0',
  :'q182_tampered' || ' | ' || pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
select pg_temp.tamper('identity.sealed_qa_facility(uuid)') as q182_tampered \gset
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4j identity.sealed_qa_facility(uuid) changed: refused, nothing applied',
  'changed | 55000 0184: these functions are not the ones this file relies on: identity.sealed_qa_facility(uuid); nothing applied | row 0 audit 0',
  :'q182_tampered' || ' | ' || pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

-- B4j1-B4j6: the bodies behind the permission check and the billing caller's "own facility only", changed in turn.
savepoint tamper;
select pg_temp.before_0184();
select pg_temp.tamper('identity.has_active_membership(text,uuid,uuid)') as q182_tampered \gset
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4j1 identity.has_active_membership(text,uuid,uuid) (the live membership the permission check asks for) changed: refused, nothing applied',
  'changed | 55000 0184: these functions are not the ones this file relies on: identity.has_active_membership(text,uuid,uuid); nothing applied | row 0 audit 0',
  :'q182_tampered' || ' | ' || pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
select pg_temp.tamper('auth.account_id_for_subject(text)') as q182_tampered \gset
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4j2 auth.account_id_for_subject(text) (the billing caller''s login) changed: refused, nothing applied',
  'changed | 55000 0184: these functions are not the ones this file relies on: auth.account_id_for_subject(text); nothing applied | row 0 audit 0',
  :'q182_tampered' || ' | ' || pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
select pg_temp.tamper('platform.current_actor_subject()') as q182_tampered \gset
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4j3 platform.current_actor_subject() (the session''s subject) changed: refused, nothing applied',
  'changed | 55000 0184: these functions are not the ones this file relies on: platform.current_actor_subject(); nothing applied | row 0 audit 0',
  :'q182_tampered' || ' | ' || pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
select pg_temp.tamper('platform.current_membership_id()') as q182_tampered \gset
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4j4 platform.current_membership_id() (the session''s membership) changed: refused, nothing applied',
  'changed | 55000 0184: these functions are not the ones this file relies on: platform.current_membership_id(); nothing applied | row 0 audit 0',
  :'q182_tampered' || ' | ' || pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
select pg_temp.tamper('platform.current_facility_id()') as q182_tampered \gset
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4j5 platform.current_facility_id() (the session''s facility) changed: refused, nothing applied',
  'changed | 55000 0184: these functions are not the ones this file relies on: platform.current_facility_id(); nothing applied | row 0 audit 0',
  :'q182_tampered' || ' | ' || pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
select pg_temp.tamper('platform.current_correlation_id()') as q182_tampered \gset
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4j6 platform.current_correlation_id() (the session''s correlation id) changed: refused, nothing applied',
  'changed | 55000 0184: these functions are not the ones this file relies on: platform.current_correlation_id(); nothing applied | row 0 audit 0',
  :'q182_tampered' || ' | ' || pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
alter function commercial.holds(text) rename to holds_q182_kept;
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4k a pinned function missing (commercial.holds renamed): refused, nothing applied',
  '55000 0184: these functions are not the ones this file relies on: commercial.holds(text); nothing applied | row 0 audit 0',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
create function commercial.q182_reader() returns text language sql as $f$ select 'billing.bill.create'::text $f$;
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4l another function names the code: refused, nothing applied',
  '55000 0184: billing.bill.create is read by more than the three functions this file names: commercial.q182_reader(); '
  || 'nothing applied | row 0 audit 0',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
create policy q182_policy on commercial.bills for select
  using (current_setting('hid.q182', true) is distinct from 'billing.bill.create');
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4m a policy names the code: refused, nothing applied',
  '55000 0184: billing.bill.create is read by more than the three functions this file names: policy q182_policy on '
  || 'commercial.bills; nothing applied | row 0 audit 0',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
insert into auth.role_permissions (role_code, permission_code) values ('lab', 'identity.registration.write');
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4n the lab role holds identity.registration.write: refused, nothing applied',
  '55000 0184: the role lab holds pharmacy.walk-in.create or identity.registration.write, so the code would also open '
  || 'putting a counter sale on a Health ID; nothing applied | row 0 audit 0',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
insert into auth.role_permissions (role_code, permission_code) values ('lab', 'pharmacy.walk-in.create');
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4o the lab role holds pharmacy.walk-in.create: refused, nothing applied',
  '55000 0184: the role lab holds pharmacy.walk-in.create or identity.registration.write, so the code would also open '
  || 'putting a counter sale on a Health ID; nothing applied | row 0 audit 0',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

-- The half states: the row alone; the audit row alone; the audit row written otherwise; two audit rows.
savepoint tamper;
select pg_temp.before_0184();
insert into auth.role_permissions (role_code, permission_code) values ('lab', 'billing.bill.create');
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4p half state: the row without its audit row is refused, nothing applied',
  '55000 0184: the row lab / billing.bill.create or an audit row of 0184 exists, with other content than 0184 leaves '
  || '(its audit row); not in the reviewed state; nothing applied | row 1 audit 0',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
delete from auth.role_permissions where role_code = 'lab' and permission_code = 'billing.bill.create';
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4q half state: the audit row without the row is refused, nothing applied',
  '55000 0184: the row lab / billing.bill.create or an audit row of 0184 exists, with other content than 0184 leaves '
  || '(the row lab / billing.bill.create); not in the reviewed state; nothing applied | row 0 audit 1',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
set local session_replication_role = replica;
update audit.events set details = details || '{"decision": "another"}'::jsonb
 where correlation_id = '0184-lab-bill-create';
set local session_replication_role = origin;
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4r half state: the audit row written otherwise is refused, nothing applied',
  '55000 0184: the row lab / billing.bill.create or an audit row of 0184 exists, with other content than 0184 leaves '
  || '(its audit row); not in the reviewed state; nothing applied | row 1 audit 1',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
insert into audit.events (correlation_id, actor_type, action, outcome, resource_type, resource_id, purpose_of_use,
  reason, provenance, source_system, details)
select correlation_id, actor_type, action, outcome, resource_type, resource_id, purpose_of_use, reason, provenance,
       source_system, details
  from audit.events where correlation_id = '0184-lab-bill-create';
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4s half state: two audit rows are refused, nothing applied',
  '55000 0184: the row lab / billing.bill.create or an audit row of 0184 exists, with other content than 0184 leaves '
  || '(its audit row); not in the reviewed state; nothing applied | row 1 audit 2',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

-- Half states whose audit row is not the system actor's or names a place: written as a staff member's (with the
-- subject and facility audit.events then requires), as a service's (only the actor type changed), or as the system
-- actor at a facility.
savepoint tamper;
set local session_replication_role = replica;
update audit.events set actor_type = 'staff', actor_subject = 'synthetic:q182-desk',
       facility_id = 'b1870000-0000-4000-8000-000000000011'
 where correlation_id = '0184-lab-bill-create';
set local session_replication_role = origin;
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4t half state: the audit row written as a staff member''s is refused, nothing applied',
  '55000 0184: the row lab / billing.bill.create or an audit row of 0184 exists, with other content than 0184 leaves '
  || '(its audit row); not in the reviewed state; nothing applied | row 1 audit 1',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
set local session_replication_role = replica;
update audit.events set actor_type = 'workload' where correlation_id = '0184-lab-bill-create';
set local session_replication_role = origin;
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4u half state: the audit row written as a service''s (actor workload, nothing else changed) is '
  || 'refused, nothing applied',
  '55000 0184: the row lab / billing.bill.create or an audit row of 0184 exists, with other content than 0184 leaves '
  || '(its audit row); not in the reviewed state; nothing applied | row 1 audit 1',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
set local session_replication_role = replica;
update audit.events set facility_id = 'b1870000-0000-4000-8000-000000000011'
 where correlation_id = '0184-lab-bill-create';
set local session_replication_role = origin;
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4v half state: the audit row written at a facility is refused, nothing applied',
  '55000 0184: the row lab / billing.bill.create or an audit row of 0184 exists, with other content than 0184 leaves '
  || '(its audit row); not in the reviewed state; nothing applied | row 1 audit 1',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

-- The post-check: a trigger that writes another role row beside 0184's (nurse / billing.bill.create).
savepoint tamper;
select pg_temp.before_0184();
create function auth.q182_beside() returns trigger language plpgsql as $f$
begin
  -- The code by the new row's own value, never its name (precondition d would refuse a body that names it).
  if new.role_code = 'lab' then
    insert into auth.role_permissions (role_code, permission_code) values ('nurse', new.permission_code);
  end if;
  return null;
end
$f$;
create trigger q182_beside after insert on auth.role_permissions for each row execute function auth.q182_beside();
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4w the post-check refuses another role row written beside 0184''s, nothing applied',
  '55000 0184: post-check failed: the role table | row 0 audit 0',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

-- The post-check, row by row: a trigger that writes a row of another code beside 0184's (nurse / billing.bill.read),
-- which the holders of billing.bill.create do not show.
savepoint tamper;
select pg_temp.before_0184();
create function auth.q182_other_code() returns trigger language plpgsql as $f$
begin
  if new.role_code = 'lab' then
    insert into auth.role_permissions (role_code, permission_code) values ('nurse', 'billing.bill.read');
  end if;
  return null;
end
$f$;
create trigger q182_other_code after insert on auth.role_permissions for each row execute function auth.q182_other_code();
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() || ' | nurse/billing.bill.read ' || (select count(*) from auth.role_permissions
  where role_code = 'nurse' and permission_code = 'billing.bill.read') as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4x the post-check refuses a row of another code written beside 0184''s, nothing applied',
  '55000 0184: post-check failed: the role table | row 0 audit 0 | nurse/billing.bill.read 0',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

-- The post-check, roles and codes: a trigger that changes a role's or a code's description beside 0184's row.
savepoint tamper;
select pg_temp.before_0184();
create function auth.q182_role_text() returns trigger language plpgsql as $f$
begin
  if new.role_code = 'lab' then
    update auth.roles set description = description || ' (changed)' where code = 'nurse';
  end if;
  return null;
end
$f$;
create trigger q182_role_text after insert on auth.role_permissions for each row execute function auth.q182_role_text();
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4y the post-check refuses a role changed beside 0184''s row, nothing applied',
  '55000 0184: post-check failed: the role table | row 0 audit 0',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

savepoint tamper;
select pg_temp.before_0184();
create function auth.q182_code_text() returns trigger language plpgsql as $f$
begin
  if new.role_code = 'lab' then
    update auth.permissions set description = description || ' (changed)' where code = 'billing.bill.read';
  end if;
  return null;
end
$f$;
create trigger q182_code_text after insert on auth.role_permissions for each row execute function auth.q182_code_text();
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint run;
select pg_temp.made() as q182_made \gset
rollback to savepoint tamper;
select pg_temp.check_case('B4z the post-check refuses a code changed beside 0184''s row, nothing applied',
  '55000 0184: post-check failed: the role table | row 0 audit 0',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'q182_made');

-- B5. The busy refusal while this transaction holds an earlier file's locks (here a SHARE lock an earlier file would
-- hold): another session writes the role table (ROW EXCLUSIVE, as an uncommitted role change would), and 0184 refuses
-- at once, in one attempt, keeping no lock.
\if :q182_dblink_available
savepoint busy;
select pg_temp.before_0184();
lock table ehr.catalog_versions in share mode;
select public.dblink_connect('q182_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_exec('q182_blocker', 'begin') as began \gset
select public.dblink_exec('q182_blocker', 'lock table auth.role_permissions in row exclusive mode') as blocked \gset
select pg_temp.locks_of(pg_backend_pid()) as q182_locks \gset
select clock_timestamp() as q182_started \gset
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184kept
\set ON_ERROR_STOP on
\set QUIET off
\set ON_ERROR_ROLLBACK off
reset role;
select pg_temp.busy_refusal(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
       || case when clock_timestamp() - :'q182_started'::timestamptz < interval '1 second' then 'at once' else 'waited' end
       || ' | ' || pg_temp.locks_added(pg_temp.locks_of(pg_backend_pid()), :'q182_locks') || ' | ' || pg_temp.made()
         as q182_b5 \gset
rollback to savepoint busy;
select public.dblink_exec('q182_blocker', 'rollback') as ended \gset
select public.dblink_disconnect('q182_blocker') as disconnected \gset
select pg_temp.check_case('B5 auth.role_permissions written by another session, and this transaction holds an earlier '
  || 'file''s locks: 0184 refuses at once, as the runner retries; nothing applied, and the attempt kept no lock',
  'busy refusal: so it does not wait | at once | none | row 0 audit 0', :'q182_b5');
\endif
select pg_temp.check_case('B after part B the database is as the runner left it', 'row 1 audit 1 | the same',
  pg_temp.made() || ' | ' || case when pg_temp.state_print() = :'q182_state_runner' then 'the same' else 'changed' end);

-- C. The data path. Fixtures: a standalone laboratory (LA), a hospital (HA), another laboratory (XB), a facility of
-- the sealed QA tenant (QF) and one of the sealed demo tenant (DF); for the count, a suspended laboratory (SF) and a
-- laboratory whose organisation is inactive (IO).
set local session_replication_role = replica;
insert into identity.purpose_of_use_codes (code, display, source_system) values
  ('direct-care', 'Direct patient care', 'lab-bill-test'),
  ('healthcare-operations', 'Healthcare operations', 'lab-bill-test')
  on conflict (code) do update set active = true;
create temporary table q182_places (key text primary key, organization uuid, facility uuid, name text,
  organization_active boolean, facility_status text) on commit drop;
insert into q182_places values
  ('LA', 'b1870000-0000-4000-8000-000000000001', 'b1870000-0000-4000-8000-000000000011', 'Fictional Laboratory A', true, 'verified'),
  ('HA', 'b1870000-0000-4000-8000-000000000002', 'b1870000-0000-4000-8000-000000000012', 'Fictional Hospital A', true, 'verified'),
  ('XB', 'b1870000-0000-4000-8000-000000000003', 'b1870000-0000-4000-8000-000000000013', 'Fictional Laboratory B', true, 'verified'),
  ('QF', 'b1870000-0000-4000-8000-000000000004', 'b1870000-0000-4000-8000-000000000014', 'Fictional QA Laboratory', true, 'verified'),
  ('DF', 'b1870000-0000-4000-8000-000000000005', 'b1870000-0000-4000-8000-000000000015', 'Fictional Demo Laboratory', true, 'verified'),
  ('SF', 'b1870000-0000-4000-8000-000000000006', 'b1870000-0000-4000-8000-000000000016', 'Fictional Suspended Laboratory', true, 'suspended'),
  ('IO', 'b1870000-0000-4000-8000-000000000007', 'b1870000-0000-4000-8000-000000000017', 'Fictional Closed Group Laboratory', false, 'verified');
insert into identity.organizations (id, name, slug, active)
select organization, name || ' Group', 'q182-' || lower(key), organization_active from q182_places;
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
select facility, organization, name, 'Q187-' || key, 'Africa/Lagos', facility_status = 'verified', facility_status
  from q182_places;
insert into identity.sealed_qa_members (member_kind, member_id)
select 'facility', facility from q182_places where key = 'QF';
insert into identity.sealed_demo_members (member_kind, member_id)
select 'facility', facility from q182_places where key = 'DF';
-- A fictional retired role that still lists the code but is inactive, so it grants nothing (member 21).
insert into auth.roles (code, description, active) values ('q182_retired_desk', 'Fictional retired desk role (0184 suite)', false);
insert into auth.role_permissions (role_code, permission_code) values ('q182_retired_desk', 'billing.bill.create');
-- Members: n, place, roles (one facility assignment each), membership active, name; then what C1's count turns on:
-- the login of another member (a second membership of one person), the login's status and disabled_until, the staff
-- record's active and verification, the cutover's hold, the roles revoked, and an organisation other than the
-- facility's.
create temporary table q182_members (n integer primary key, place text, roles text[], active boolean, name text,
  login integer, account_status text not null default 'active', disabled_until timestamptz,
  staff_active boolean not null default true, verification text not null default 'verified', hold text,
  revoked text[] not null default '{}', organization_place text) on commit drop;
insert into q182_members (n, place, roles, active, name) values
  (1, 'LA', array['lab'], true, 'Ada Labone'),
  (2, 'LA', array['admin'], true, 'Bola Adminone'),
  (3, 'HA', array['lab'], true, 'Chidi Labtwo'),
  (4, 'HA', array['receptionist'], true, 'Dayo Desktwo'),
  (5, 'HA', array['admin'], true, 'Efe Admintwo'),
  (6, 'XB', array['lab'], true, 'Femi Labthree'),
  (7, 'LA', array['lab', 'receptionist'], true, 'Gbenga Bothfour'),
  (8, 'LA', array['lab'], false, 'Hauwa Formerfive'),
  (9, 'QF', array['lab'], true, 'Ife Qalabsix'),
  (10, 'DF', array['lab'], true, 'Jide Demolabseven'),
  (17, 'SF', array['lab'], true, 'Rotimi Suspendedlab'),
  (18, 'IO', array['lab'], true, 'Sade Closedgroup'),
  (21, 'LA', array['lab', 'q182_retired_desk'], true, 'Uche Retireddesk');
insert into q182_members (n, place, roles, active, name, account_status) values
  (11, 'LA', array['lab'], true, 'Kunle Disabledlogin', 'disabled'),
  (12, 'QF', array['lab'], true, 'Lola Qafirstreset', 'pending_reset');
insert into q182_members (n, place, roles, active, name, disabled_until) values
  (13, 'LA', array['lab'], true, 'Musa Pausedlogin', now() + interval '1 day');
insert into q182_members (n, place, roles, active, name, staff_active) values
  (14, 'LA', array['lab'], true, 'Nkem Staffinactive', false);
insert into q182_members (n, place, roles, active, name, verification) values
  (15, 'LA', array['lab'], true, 'Obi Unverified', 'pending');
insert into q182_members (n, place, roles, active, name, hold) values
  (16, 'LA', array['lab'], true, 'Pelu Cutoverhold', 'Fictional cutover hold (0184 suite)');
insert into q182_members (n, place, roles, active, name, login) values
  (19, 'HA', array['lab'], true, 'Femi Labthree (second membership)', 6);
insert into q182_members (n, place, roles, active, name, revoked) values
  (20, 'LA', array['admin', 'lab'], true, 'Tobi Revokedlab', array['lab']);
insert into q182_members (n, place, roles, active, name, organization_place) values
  (22, 'LA', array['lab'], true, 'Vera Othergroup', 'HA');
create function pg_temp.login_of(n integer) returns integer language sql stable as $f$
  select coalesce(member_row.login, member_row.n) from pg_temp.q182_members member_row where member_row.n = login_of.n
$f$;
create function pg_temp.account(n integer) returns uuid language sql immutable as $f$
  select ('b1870100-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid
$f$;
create function pg_temp.staff(n integer) returns uuid language sql immutable as $f$
  select ('b1870200-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid
$f$;
create function pg_temp.member(n integer) returns uuid language sql immutable as $f$
  select ('b1870300-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid
$f$;
create function pg_temp.facility_of(n integer) returns uuid language sql stable as $f$
  select place_row.facility from pg_temp.q182_members member_row
    join pg_temp.q182_places place_row on place_row.key = member_row.place where member_row.n = facility_of.n
$f$;
insert into auth.accounts (id, subject, email, display_name, status, disabled_until)
select pg_temp.account(n), 'synthetic:q182-member-' || n, 'q182-member-' || n || '@example.invalid', name,
       account_status, disabled_until
  from q182_members where login is null;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active)
select pg_temp.staff(n), pg_temp.account(n), name, 'q182-member-' || n || '@example.invalid', verification, roles[1],
       staff_active
  from q182_members where login is null;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active, migration_hold_reason)
select pg_temp.member(n), pg_temp.staff(pg_temp.login_of(n)), pg_temp.account(pg_temp.login_of(n)),
       coalesce(organization_row.organization, place_row.organization), place_row.facility, roles[1], roles[1],
       member_row.login is null, member_row.active, member_row.hold
  from q182_members member_row join q182_places place_row on place_row.key = member_row.place
  left join q182_places organization_row on organization_row.key = member_row.organization_place;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason,
  granted_at, revoked_at, revoked_by, revocation_reason)
select gen_random_uuid(), pg_temp.account(pg_temp.login_of(n)), role_code, 'facility', pg_temp.member(n),
       place_row.facility, 'Synthetic 0184 suite role',
       now() - interval '1 day',
       case when role_code = any (member_row.revoked) then now() - interval '1 hour' end,
       case when role_code = any (member_row.revoked) then pg_temp.account(2) end,
       case when role_code = any (member_row.revoked) then 'Synthetic 0184 suite: moved to the front desk' end
  from q182_members member_row join q182_places place_row on place_row.key = member_row.place,
       unnest(member_row.roles) role_code;
-- A patient checked in at the hospital's front desk (for the visit bill).
insert into identity.patients (id, hid_code, first_name, last_name, full_name, gender, dob, status, source_system)
values ('b1870400-0000-4000-8000-000000000001', 'HID-QBLA87', 'Kemi', 'Billone', 'Kemi Billone', 'female',
        date '1990-03-04', 'active', 'hid');
set local session_replication_role = origin;

-- Billing's and stock's tables (0158-0161) each have a facility_owner_rows policy whose USING and WITH CHECK name the
-- role that applied them: (CURRENT_USER = '<that role>'::name) AND the session's facility. Once the tables move to
-- another owner (the rehearsal's non-superuser ownership check gives every object to a NOLOGIN NOSUPERUSER
-- NOBYPASSRLS owner), those policies refuse that owner's own definer functions ("new row violates row-level security
-- policy for table payment_settings"), so no bill can be made at all. They are 0158-0161's, not 0184's, and 0179's
-- suite (section D) re-points 0095's family the same way. So, for this transaction only, every policy that names a
-- role other than its table's owner as CURRENT_USER is re-pointed to the owner, with nothing else in it changed. On
-- any build the runner made (the applier owns the tables), nothing matches and nothing changes. Rolled back with the
-- rest of the suite.
do $repoint$
declare
  stranded record;
  using_new text;
  check_new text;
  repointed integer := 0;
begin
  for stranded in
    select policy_row.polname, policy_row.polrelid::regclass::text as relation_name, owner_row.rolname as owner_name,
           pg_get_expr(policy_row.polqual, policy_row.polrelid) as using_clause,
           pg_get_expr(policy_row.polwithcheck, policy_row.polrelid) as check_clause
      from pg_policy policy_row
      join pg_class relation on relation.oid = policy_row.polrelid
      join pg_roles owner_row on owner_row.oid = relation.relowner
     order by 2, 1
  loop
    using_new := regexp_replace(stranded.using_clause, 'CURRENT_USER = ''[a-z0-9_]+''::name',
      format('CURRENT_USER = %L::name', stranded.owner_name), 'g');
    check_new := regexp_replace(stranded.check_clause, 'CURRENT_USER = ''[a-z0-9_]+''::name',
      format('CURRENT_USER = %L::name', stranded.owner_name), 'g');
    if using_new is distinct from stranded.using_clause or check_new is distinct from stranded.check_clause then
      execute format('alter policy %I on %s%s%s', stranded.polname, stranded.relation_name,
        case when stranded.using_clause is null then '' else format(' using (%s)', using_new) end,
        case when stranded.check_clause is null then '' else format(' with check (%s)', check_new) end);
      repointed := repointed + 1;
    end if;
  end loop;
  raise notice '0184 suite, section C: % policies naming a role other than their table''s owner re-pointed to the owner, '
    'for this transaction only', repointed;
end
$repoint$;

create function pg_temp.as_member(n integer, facility uuid default null) returns void language sql as $f$
  select set_config('app.actor_subject', 'synthetic:q182-member-' || n, true),
    set_config('app.membership_id', pg_temp.member(n)::text, true),
    set_config('app.facility_id', coalesce(facility, pg_temp.facility_of(n))::text, true),
    set_config('app.correlation_id', 'q182-suite-' || n || '-' || (random() * 1e9)::bigint, true),
    set_config('app.purpose_of_use', 'healthcare-operations', true),
    set_config('app.own_facility_work', '0133', true),
    set_config('app.vitals_status', '0142', true);
$f$;
-- Runs one command as member n (at their facility, or the one given) under ehr-api's runtime role. Success keeps the
-- answer under label and answers 'ok'; a refusal answers its SQLSTATE and code.
create function pg_temp.ehr(saved_as text, n integer, statement text, facility uuid default null) returns text
language plpgsql as $f$
declare
  answer jsonb;
begin
  perform pg_temp.as_member(n, facility);
  set local role hid_ehr_api_runtime;
  execute statement into answer;
  reset role;
  insert into pg_temp.q182_saved as saved (label, value) values (saved_as, answer)
    on conflict on constraint q182_saved_pkey do update set value = excluded.value;
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
create function pg_temp.v(wanted text) returns jsonb language sql stable as $f$
  select saved.value from pg_temp.q182_saved saved where saved.label = wanted
$f$;
create function pg_temp.bill(wanted text) returns uuid language sql stable as $f$
  select coalesce(pg_temp.v(wanted)->'bill'->>'id', pg_temp.v(wanted)->>'id')::uuid
$f$;

-- C1. The count: 0184 on the state before it, with these members on file, against B1's run before them. It counts by
-- 0136's "active" rule, which is auth.membership_has_permission's, so it is checked against that function, member by
-- member: the memberships whose check for billing.bill.create turns from no to yes. Gaining: 1 (LA), 3 (HA), 6 (XB),
-- 19 (HA, 6's own login again), 21 (LA; their other role lists the code but is inactive) and 9 (the QA tenant, counted
-- as real), five logins; 10 at the demo tenant on its own. Not 7 (the front desk already holds the code), 8 (membership
-- inactive), 11 (login disabled), 12 (the QA tenant's login before its first password reset), 13 (login disabled
-- until tomorrow), 14 (staff record inactive), 15 (staff record not verified), 16 (held by the cutover), 17 (facility
-- suspended), 18 (organisation inactive), 20 (lab role revoked), 22 (membership of another organisation than its
-- facility's), nor the administrators and the front desk.
create function pg_temp.holders_among_members() returns integer[] language sql stable as $f$
  select coalesce(array_agg(member_row.n order by member_row.n), '{}') from pg_temp.q182_members member_row
   where auth.membership_has_permission('synthetic:q182-member-' || pg_temp.login_of(member_row.n),
           pg_temp.member(member_row.n), pg_temp.facility_of(member_row.n), 'billing.bill.create')
$f$;
create function pg_temp.count_of(members integer[]) returns text language sql stable as $f$
  select format('real +%s (+%s staff logins), of them at the sealed QA tenant +%s; sealed demo +%s',
           count(*) filter (where not identity.sealed_demo_facility(pg_temp.facility_of(n))),
           count(distinct pg_temp.login_of(n)) filter (where not identity.sealed_demo_facility(pg_temp.facility_of(n))),
           count(*) filter (where identity.sealed_qa_facility(pg_temp.facility_of(n))),
           count(*) filter (where identity.sealed_demo_facility(pg_temp.facility_of(n))))
    from unnest(members) n
$f$;
savepoint count;
select pg_temp.before_0184();
select pg_temp.holders_among_members()::text as q182_c1_held_before \gset
savepoint run;
set local role :"q182_owner";
\set ON_ERROR_STOP off
:run0184
\set ON_ERROR_STOP on
\set QUIET off
reset role;
select pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as q182_c1_run,
  (select format('real +%s (+%s staff logins), of them at the sealed QA tenant +%s; sealed demo +%s',
            after_count[1]::integer - base_count[1]::integer, after_count[2]::integer - base_count[2]::integer,
            after_count[3]::integer - base_count[3]::integer, after_count[4]::integer - base_count[4]::integer)
     from (select regexp_match(coalesce(current_setting('hid.m0184_gains', true), ''),
                    '^real (\d+) \((\d+) staff logins\), of them at the sealed QA tenant (\d+); sealed demo (\d+)$') as after_count,
                  regexp_match(:'q182_gains_base',
                    '^real (\d+) \((\d+) staff logins\), of them at the sealed QA tenant (\d+); sealed demo (\d+)$') as base_count)
          counts) as q182_c1_count,
  (select array_to_string(array_agg(n order by n), ',')
     from unnest(pg_temp.holders_among_members()) n where n <> all (:'q182_c1_held_before'::integer[])) as q182_c1_flipped,
  (select pg_temp.count_of(array_agg(n))
     from unnest(pg_temp.holders_among_members()) n where n <> all (:'q182_c1_held_before'::integer[])) as q182_c1_truth \gset
rollback to savepoint count;
select pg_temp.check_case('C1 0184 applies with lab members on file', 'applied', :'q182_c1_run');
select pg_temp.check_case('C1 the permission check (auth.membership_has_permission) turns from no to yes for members 1, '
  || '3, 6, 9, 10, 19 and 21 only', '1,3,6,9,10,19,21', :'q182_c1_flipped');
select pg_temp.check_case('C1 the count: six lab memberships at real facilities (five logins: 19 is 6''s second '
  || 'membership), one of them at the QA tenant, one at the demo tenant, against the count before these members',
  'real +6 (+5 staff logins), of them at the sealed QA tenant +1; sealed demo +1', :'q182_c1_count');
select pg_temp.check_case('C1 the count is exactly the memberships whose permission check turned (0136''s rule)',
  :'q182_c1_truth', :'q182_c1_count');

-- The price lists and settings, by each facility's administrator.
select pg_temp.check_case('C0 the laboratory''s settings', 'ok',
  pg_temp.ehr('la-settings', 2, $s$select commercial.settings_put('{"wherePaid":"both","methods":["cash","pos","transfer"],"payBefore":{"pharmacy":false,"lab":false},"allowDeferredFor":["emergency"],"transferAccount":null,"hmos":[],"tills":[],"dayCloseBy":"facility","receiptFooter":null,"checkInChargeItemId":null}', 0, false, false, 'kq182settings00000001', repeat('1', 64))$s$));
select pg_temp.check_case('C0 the hospital''s settings', 'ok',
  pg_temp.ehr('ha-settings', 5, $s$select commercial.settings_put('{"wherePaid":"both","methods":["cash","pos","transfer"],"payBefore":{"pharmacy":false,"lab":false},"allowDeferredFor":["emergency"],"transferAccount":null,"hmos":[],"tills":[],"dayCloseBy":"facility","receiptFooter":null,"checkInChargeItemId":null}', 0, false, false, 'kq182settings00000002', repeat('2', 64))$s$));
select pg_temp.check_case('C0 the laboratory prices a malaria test', 'ok',
  pg_temp.ehr('la-mp', 2, $s$select commercial.catalogue_create('{"kind":"other","name":"Malaria parasite test","prices":{"cashKobo":150000,"hmo":[]}}', 'kq182catalogue0000001', repeat('1', 64))$s$));
select pg_temp.check_case('C0 the laboratory prices a sample collection', 'ok',
  pg_temp.ehr('la-collect', 2, $s$select commercial.catalogue_create('{"kind":"other","name":"Sample collection","prices":{"cashKobo":50000,"hmo":[]}}', 'kq182catalogue0000002', repeat('2', 64))$s$));
select pg_temp.check_case('C0 the hospital prices a consultation', 'ok',
  pg_temp.ehr('ha-consult', 5, $s$select commercial.catalogue_create('{"kind":"other","name":"Consultation","prices":{"cashKobo":400000,"hmo":[]}}', 'kq182catalogue0000003', repeat('3', 64))$s$));
select pg_temp.check_case('C0 the hospital prices a blood sugar test', 'ok',
  pg_temp.ehr('ha-sugar', 5, $s$select commercial.catalogue_create('{"kind":"other","name":"Fasting blood sugar","prices":{"cashKobo":120000,"hmo":[]}}', 'kq182catalogue0000004', repeat('4', 64))$s$));

-- C2. A lab member at a standalone laboratory.
select pg_temp.check_case('C2 a lab member makes an anonymous walk-in lab bill at their laboratory', 'ok',
  pg_temp.ehr('la-bill', 1, format($s$select commercial.bill_create('{"source":"lab","patient":{"anonymous":true,"name":"Walk-in"},"lines":[{"catalogueItemId":"%s","quantity":1}]}', 'kq182labbill000000001', repeat('1', 64))$s$,
    pg_temp.v('la-mp')->>'id')));
select pg_temp.check_case('C2 the bill: the laboratory''s, source lab, not a counter sale, made by the lab member, one line',
  'true/lab/false/true/1/150000',
  (select format('%s/%s/%s/%s/%s/%s', (bill.facility_id = pg_temp.facility_of(1))::text, bill.source, bill.counter::text,
            (exists (select 1 from commercial.bill_lines line where line.bill_id = bill.id
                      and line.created_by_membership_id = pg_temp.member(1)))::text,
            (select count(*) from commercial.bill_lines line where line.bill_id = bill.id), bill.total_kobo)
     from commercial.bills bill where bill.id = pg_temp.bill('la-bill')));
select pg_temp.check_case('C2 the lab member adds a line to it', 'ok',
  pg_temp.ehr('la-line', 1, format($s$select commercial.bill_line_add('%s', '{"catalogueItemId":"%s","quantity":1}', null, 'kq182labline000000001', repeat('2', 64))$s$,
    pg_temp.bill('la-bill'), pg_temp.v('la-collect')->>'id')));
select pg_temp.check_case('C2 two lines, 200000 kobo', '2/200000',
  (select format('%s/%s', (select count(*) from commercial.bill_lines line where line.bill_id = bill.id), bill.total_kobo)
     from commercial.bills bill where bill.id = pg_temp.bill('la-bill')));
select pg_temp.check_case('C2 with another facility in the session (no membership there): refused', 'HB403 BILLING_NOT_ALLOWED',
  pg_temp.ehr('x', 1, format($s$select commercial.bill_create('{"source":"lab","patient":{"anonymous":true},"lines":[{"catalogueItemId":"%s","quantity":1}]}', 'kq182labbill000000002', repeat('3', 64))$s$,
    pg_temp.v('la-mp')->>'id'), pg_temp.facility_of(6)));
select pg_temp.check_case('C2 a lab member of another laboratory does not find the bill', 'HB404 BILL_NOT_FOUND',
  pg_temp.ehr('x', 6, format($s$select commercial.bill_line_add('%s', '{"catalogueItemId":"%s","quantity":1}', null, 'kq182labline000000002', repeat('4', 64))$s$,
    pg_temp.bill('la-bill'), pg_temp.v('la-mp')->>'id')));
select pg_temp.check_case('C2 nor prices with this laboratory''s item at their own', 'HB404 CATALOGUE_ITEM_NOT_FOUND',
  pg_temp.ehr('x', 6, format($s$select commercial.bill_create('{"source":"lab","patient":{"anonymous":true},"lines":[{"catalogueItemId":"%s","quantity":1}]}', 'kq182labbill000000003', repeat('5', 64))$s$,
    pg_temp.v('la-mp')->>'id')));

-- C3. A hospital lab scientist (the same lab role). The front desk checks a patient in and opens the visit bill.
do $$
begin
  perform pg_temp.as_member(4);
  insert into ehr.visit_queue (facility_id, patient_id, queue_day, stage, triage_level, check_in_basis,
    checked_in_by_account_id, checked_in_by_membership_id, checked_in_at, stage_changed_at, updated_by_membership_id)
  values (pg_temp.facility_of(4), 'b1870400-0000-4000-8000-000000000001', commercial.lagos_day(clock_timestamp()),
    'waiting', null, 'search', pg_temp.account(4), pg_temp.member(4), clock_timestamp(), clock_timestamp(),
    pg_temp.member(4));
end
$$;
select pg_temp.check_case('C3 the front desk opens the visit bill with a consultation', 'ok',
  pg_temp.ehr('ha-visit', 4, format($s$select commercial.bill_create('{"source":"visit","patient":{"visitQueueEntryId":"%s"},"lines":[{"catalogueItemId":"%s","quantity":1}]}', 'kq182visitbill0000001', repeat('1', 64))$s$,
    (select id from ehr.visit_queue where patient_id = 'b1870400-0000-4000-8000-000000000001'),
    pg_temp.v('ha-consult')->>'id')));
select pg_temp.check_case('C3 the hospital lab scientist makes an anonymous lab bill', 'ok',
  pg_temp.ehr('ha-lab-bill', 3, format($s$select commercial.bill_create('{"source":"lab","patient":{"anonymous":true},"lines":[{"catalogueItemId":"%s","quantity":1}]}', 'kq182labbill000000004', repeat('6', 64))$s$,
    pg_temp.v('ha-sugar')->>'id')));
select pg_temp.check_case('C3 the hospital lab scientist adds the blood sugar test to the visit bill', 'ok',
  pg_temp.ehr('ha-visit-sugar', 3, format($s$select commercial.bill_line_add('%s', '{"catalogueItemId":"%s","quantity":1}', null, 'kq182labline000000003', repeat('7', 64))$s$,
    pg_temp.bill('ha-visit'), pg_temp.v('ha-sugar')->>'id')));
select pg_temp.check_case('C3 and any priced item, a second consultation, as the front desk can (the owner''s yes)', 'ok',
  pg_temp.ehr('ha-visit-consult', 3, format($s$select commercial.bill_line_add('%s', '{"catalogueItemId":"%s","quantity":1}', null, 'kq182labline000000004', repeat('8', 64))$s$,
    pg_temp.bill('ha-visit'), pg_temp.v('ha-consult')->>'id')));
select pg_temp.check_case('C3 the front desk adds the same item the same way', 'ok',
  pg_temp.ehr('ha-visit-desk', 4, format($s$select commercial.bill_line_add('%s', '{"catalogueItemId":"%s","quantity":1}', null, 'kq182deskline00000001', repeat('9', 64))$s$,
    pg_temp.bill('ha-visit'), pg_temp.v('ha-consult')->>'id')));
select pg_temp.check_case('C3 the visit bill: four manual lines, two of them the lab scientist''s, 1320000 kobo',
  '4/2/1320000',
  (select format('%s/%s/%s', (select count(*) from commercial.bill_lines line where line.bill_id = bill.id),
            (select count(*) from commercial.bill_lines line where line.bill_id = bill.id
              and line.created_by_membership_id = pg_temp.member(3)), bill.total_kobo)
     from commercial.bills bill where bill.id = pg_temp.bill('ha-visit')));
select pg_temp.check_case('C3 every bill''s totals agree', '0',
  (select count(*) filter (where not commercial.bill_totals_agree(id))::text from commercial.bills));

-- C4. What the lab role still cannot do, on the front desk's visit bill (so these cases do not depend on C2 and C3).
select pg_temp.check_case('C4 the hospital lab scientist cannot put a bill on a Health ID (the attach step''s second code)',
  'HB403 BILLING_NOT_ALLOWED',
  pg_temp.ehr('x', 3, format($s$select commercial.bill_attach_patient('%s', 'HID-QBLA87', 'kq182attach0000000001', repeat('1', 64))$s$,
    pg_temp.bill('ha-visit'))));
select pg_temp.check_case('C4 nor void a bill', 'HB403 BILLING_NOT_ALLOWED',
  pg_temp.ehr('x', 3, format($s$select commercial.bill_void('%s', 'Made in error', null, 'kq182void000000000001', repeat('1', 64))$s$,
    pg_temp.bill('ha-visit'))));
select pg_temp.check_case('C4 nor waive', 'HB403 BILLING_NOT_ALLOWED',
  pg_temp.ehr('x', 3, format($s$select commercial.payment_record('%s', '{"method":"waiver","amountKobo":1000,"billLineId":"%s","reason":"Hardship"}', null, 'kq182waive00000000001', repeat('1', 64))$s$,
    pg_temp.bill('ha-visit'),
    (select id from commercial.bill_lines where bill_id = pg_temp.bill('ha-visit') order by created_at, id limit 1))));
select pg_temp.check_case('C4 nor cancel a line', 'HB403 BILLING_NOT_ALLOWED',
  pg_temp.ehr('x', 3, format($s$select commercial.bill_line_cancel('%s', '%s', 'Added in error', null, 'kq182cancel0000000001', repeat('1', 64))$s$,
    pg_temp.bill('ha-visit'),
    (select id from commercial.bill_lines where bill_id = pg_temp.bill('ha-visit') order by created_at, id limit 1))));

-- C5. Without 0184's row the same lab member is refused.
savepoint without;
delete from auth.role_permissions where role_code = 'lab' and permission_code = 'billing.bill.create';
select pg_temp.ehr('x', 1, format($s$select commercial.bill_create('{"source":"lab","patient":{"anonymous":true},"lines":[{"catalogueItemId":"%s","quantity":1}]}', 'kq182labbill000000005', repeat('7', 64))$s$,
    pg_temp.v('la-mp')->>'id')) as q182_c5_create,
  pg_temp.ehr('x', 3, format($s$select commercial.bill_line_add('%s', '{"catalogueItemId":"%s","quantity":1}', null, 'kq182labline000000005', repeat('a', 64))$s$,
    pg_temp.bill('ha-visit'), pg_temp.v('ha-consult')->>'id')) as q182_c5_line,
  pg_temp.ehr('x', 7, format($s$select commercial.bill_create('{"source":"lab","patient":{"anonymous":true},"lines":[{"catalogueItemId":"%s","quantity":1}]}', 'kq182labbill000000006', repeat('8', 64))$s$,
    pg_temp.v('la-mp')->>'id')) as q182_c5_desk \gset
rollback to savepoint without;
select pg_temp.check_case('C5 without 0184''s row: the lab member cannot make a bill', 'HB403 BILLING_NOT_ALLOWED',
  :'q182_c5_create');
select pg_temp.check_case('C5 nor add a line', 'HB403 BILLING_NOT_ALLOWED', :'q182_c5_line');
select pg_temp.check_case('C5 the lab member who is also the front desk still can', 'ok', :'q182_c5_desk');

do $$
declare
  mismatch text;
begin
  select string_agg(format('%s: expected %s, got %s', name, expected, actual), E'\n' order by seq) into mismatch
    from pg_temp.q182_outcomes where actual is distinct from expected;
  if mismatch is not null then
    raise exception E'0184 lab bill create suite failed:\n%', mismatch;
  end if;
  raise notice '0184 lab bill create: % cases passed', (select count(*) from pg_temp.q182_outcomes);
end $$;

rollback;

\if :q182_dblink_available
\if :q182_dblink_create
drop extension if exists dblink;
\endif
\endif
