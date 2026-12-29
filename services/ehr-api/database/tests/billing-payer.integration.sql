\set ON_ERROR_STOP on
-- 0183 (billing 2c, the payer; owner answer 1 of 4 December 2026): a bill
-- names who pays it, the patient (every bill today), the referring facility
-- or one of the facility's HMOs. Rollback-only, apart from the dblink
-- extension below (created before the transaction where the server has it
-- and it is not there, and dropped at the end). Fictional data only: uuid
-- prefix b188, .invalid addresses, Health IDs HID-PY..22. On a migrated
-- database 0183 has run already; where a case needs it, the file is run here
-- as written (psql \ir, as the runner runs it inside its transaction, as the
-- owner of schema commercial) and stops at its first error (see run0183).
--   A. Busy refusals, first, while this transaction holds no strong lock
--      (dblink): another session's open transaction has read a bill, and
--      0183 tries for about 5 seconds, then refuses 55P03 "0183: ... stayed
--      busy for 5 seconds; nothing applied; ..."; while this transaction holds
--      an earlier file's strong lock and another session writes an HMO, it
--      refuses at once ("... so it does not wait; ..."); both are the
--      runner's busy refusal. Another session writing the five tables it
--      only reads does not stop it: it answers "0183: already applied".
--   B. As migrated: the four columns (type, NOT NULL, default), the CHECK
--      and the two keys; the two new functions (body md5, plpgsql, VOLATILE,
--      SECURITY DEFINER for the command only, search_path, the commercial
--      owner's, signatures) and their grants (the command: the EHR and schema
--      test runtimes alone; the helper: no runtime); bill_json and
--      bill_create each 0159's body with exactly one insertion, their owner,
--      settings and grants kept.
--   C. What it does, as the EHR runtime with the app.* settings ehr-api sets,
--      at a fictional laboratory with two HMOs (one inactive), a referring
--      hospital and another laboratory with its own HMO: a new bill reads
--      the patient; the HMO payer is set before payment (the bill's JSON names
--      the HMO, its reference trimmed, the version moves, one audit row), the
--      same payer again writes nothing, and back to the patient; an inactive
--      HMO, another facility's or none is HMO_NOT_FOUND; every malformed
--      payer is VALIDATION_FAILED; the referring facility is refused on a bill
--      with no referred test (PAYER_NOT_REFERRED), and on a bill with a
--      referred lab test (a route from the hospital) it is the route's
--      ordering facility, named in the JSON, never another, and never with a
--      second referrer's test on the bill, and never from a cancelled one;
--      each kind's CHECK and the two keys,
--      written as the owner; once a payment is taken (or voided, or a waiver
--      recorded) PAYER_LOCKED, and the receipt names the payer, while an HMO cover, live
--      or cancelled, locks nothing (recorded before or after the HMO is named
--      payer); a member
--      without billing.bill.create, another facility's member, a stale
--      version, a void bill and a reused key are refused as BILL-1 refuses
--      them, and a replay answers the same; POST /commercial/bills takes a
--      payer (an HMO, or null for the patient), refuses a malformed or
--      unreferred one with no bill made, and lines that join a visit's open
--      bill never change its payer (the same one or none goes on; another is
--      PAYER_DIFFERS, paid or not, no line added); the read and the list name
--      the payer.
--   D. The file as written: back to the state before 0183 with the header's
--      undo, word for word (dry-run-attempts.test.mjs compares them), which
--      gives back 0159's bodies, drops the two functions and the columns, and
--      keeps every bill; the preconditions refuse, nothing applied (each body
--      pinned changed, the replaced bodies' settings or grants changed, 0086
--      missing, a column it needs of another type, the owner unable to read
--      the order routes, the applier not the owner, and three half states); a
--      bill written, the table rewritten, or another commercial function
--      changed while it runs (event triggers stand in for them) is refused by
--      its post-checks; with every precondition met it applies on a table
--      with rows: every bill made before reads the patient, commercial.bills
--      keeps its file, and nothing else in schema commercial changed (its
--      tables' definitions and rows, and every other function, compared
--      before and after); a second run answers "0183: already applied", and a
--      run after a change to what it made answers "not in the reviewed state".
--      The runbook's put-back of the payers, word for word: refused for a role
--      that is only a member of the owner role, and run as the owner.
-- After an ownership transfer (the rehearsal's non-superuser definer check),
-- the Billing tables' facility_owner_rows policies name the old owner; inside
-- this transaction only, each such policy is re-pointed to its table's
-- current owner first (as 0179's and 0181's suites do), so the definer
-- functions read and write as on any build the runner made.
-- Each case records its outcome; the suite fails at the end listing every
-- case whose outcome differs.

select exists (select 1 from pg_available_extensions where name = 'dblink') as b188_dblink_available,
       not exists (select 1 from pg_extension where extname = 'dblink') as b188_dblink_create \gset
\if :b188_dblink_available
\if :b188_dblink_create
create extension dblink with schema public;
\endif
\endif

-- Runs 0183 as written, as the runner runs it inside its transaction, and keeps what it answered (SQLSTATE and
-- message, or 'applied'). psql reads ON_ERROR_STOP for a line before the line runs: the line before each run turns it
-- off (this suite goes on), and this macro turns it on for 0183's own lines (0183 stops at its first error, as the
-- runner's one transaction does). Each run is followed by "\set ON_ERROR_STOP on" and "\set QUIET off".
\set run0183 '\\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\set ON_ERROR_STOP on \\ir ../migrations/0183_billing_payer.sql'

begin;
set constraints all deferred;
-- On a build with 0184 (the referred-test functions, applied after 0183), 0184 is taken out first, as its header's undo
-- does: its seven bodies go back as 0159, 0162 and 0183 made them (with 0184's own edits, md5-checked;
-- dry-run-attempts.test.mjs checks they are the file's) and its two functions are dropped. This suite then runs 0183
-- on the state it was written for. Without 0184 nothing changes.
do $before0184$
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
begin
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
      raise exception 'before 0183: 0184''s bodies did not go back to those of 0159, 0162 and 0183 (are these edits 0184''s?)';
    end if;
    drop function commercial.work_item_bill_new(uuid, text, jsonb, jsonb, uuid, text, text);
    drop function commercial.bill_referral(uuid);
  end if;
end
$before0184$;

-- The SQLSTATE and message of a statement, or 'ok'.
create function pg_temp.outcome(statement text) returns text language plpgsql as $f$
begin
  execute statement;
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
-- The runner's test for a file's own busy refusal (dry-run-attempts.mjs).
create function pg_temp.busy_refusal(sqlstate text, message text) returns text language sql immutable as $f$
  select case when sqlstate = '55P03' and message ~ '^0183: '
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              else sqlstate || ' ' || message end;
$f$;
-- What 0183 makes, and whether it is there: the payer columns, the two new functions and the two replaced bodies.
create function pg_temp.made() returns text language sql stable as $f$
  select concat_ws(' | ',
    'columns ' || coalesce((select string_agg(attribute.attname, ',' order by attribute.attnum) from pg_attribute attribute
                             where attribute.attrelid = 'commercial.bills'::regclass and not attribute.attisdropped
                               and attribute.attname like 'payer\_%'), 'none'),
    'put ' || coalesce((select md5(proc.prosrc) from pg_proc proc
                         where proc.oid = to_regprocedure('commercial.bill_payer_put(uuid,jsonb,uuid,boolean)')), 'none'),
    'set ' || coalesce((select md5(proc.prosrc) from pg_proc proc
                         where proc.oid = to_regprocedure('commercial.bill_payer_set(uuid,jsonb,bigint,text,text)')), 'none'),
    'json ' || (select md5(proc.prosrc) from pg_proc proc where proc.oid = 'commercial.bill_json(uuid)'::regprocedure),
    'create ' || (select md5(proc.prosrc) from pg_proc proc
                   where proc.oid = 'commercial.bill_create(jsonb,text,text)'::regprocedure));
$f$;
select 'columns none | put none | set none | json 46b9c6cb4f4bb67c4cfdae60ac6b0786 | create 665dc20070909425d73c65a2825e46b2'
         as b188_before,
       'columns payer_kind,payer_facility_id,payer_hmo_id,payer_hmo_reference | put 9c15dc6410ea9a6beea4986a4ee41df7 | '
         || 'set 4cdf441b1b5804da1faec4d9c54bb59d | json 6928d6d97b4ab265adc493077226ec53 | '
         || 'create 3182ca30ad2b806073d02d360222f3c6' as b188_after \gset
select pg_get_userbyid(namespace.nspowner) as b188_owner,
       (select role_row.rolsuper from pg_roles role_row where role_row.oid = namespace.nspowner) as b188_owner_super,
       pg_get_userbyid(namespace.nspowner) = session_user as b188_owner_is_session
  from pg_namespace namespace where namespace.nspname = 'commercial' \gset

-- A. Busy refusals, before this transaction takes any strong lock. After a refused run the transaction is rolled back
-- to the savepoint before anything else runs, as the runner rolls back.
\if :b188_dblink_available
select public.dblink_connect('b188_holder',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
-- A1. Another session's open transaction has read a bill (ACCESS SHARE on commercial.bills): 0183 tries for about 5
-- seconds.
select public.dblink_exec('b188_holder', 'begin') as began \gset
select public.dblink_exec('b188_holder', 'lock table commercial.bills in access share mode') as holding \gset
savepoint busy_five;
select clock_timestamp() as b188_t0 \gset
set local role :"b188_owner";
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint busy_five;
select pg_temp.busy_refusal(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as b188_busy_five,
       extract(epoch from clock_timestamp() - :'b188_t0'::timestamptz) between 4.5 and 8 as b188_busy_five_timed,
       round(extract(epoch from clock_timestamp() - :'b188_t0'::timestamptz)::numeric, 2) as b188_busy_five_seconds,
       pg_temp.made() as b188_made_busy_five \gset
select public.dblink_exec('b188_holder', 'rollback') as ended \gset
-- A2. This transaction holds an earlier file's strong lock (as the runner's dry run of several files does), and the
-- other session writes an HMO (ROW EXCLUSIVE on commercial.facility_hmos): 0183 refuses at once.
select public.dblink_exec('b188_holder', 'begin') as began \gset
select public.dblink_exec('b188_holder', 'lock table commercial.facility_hmos in row exclusive mode') as holding \gset
savepoint busy_once;
lock table identity.organizations in share mode;
select clock_timestamp() as b188_t0 \gset
set local role :"b188_owner";
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint busy_once;
select pg_temp.busy_refusal(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as b188_busy_once,
       extract(epoch from clock_timestamp() - :'b188_t0'::timestamptz) < 1 as b188_busy_once_timed,
       round(extract(epoch from clock_timestamp() - :'b188_t0'::timestamptz)::numeric * 1000) as b188_busy_once_ms,
       pg_temp.made() as b188_made_busy_once \gset
select public.dblink_exec('b188_holder', 'rollback') as ended \gset
-- A3. The other session writes the five tables 0183 only reads (ROW EXCLUSIVE, every write): 0183 takes its ACCESS
-- SHARE and goes on to its preconditions.
select public.dblink_exec('b188_holder', 'begin') as began \gset
select public.dblink_exec('b188_holder', 'lock table commercial.bill_lines, commercial.payments, commercial.hmo_covers, '
  || 'identity.patients, ehr.visit_queue in row exclusive mode') as holding \gset
savepoint busy_writers;
set local role :"b188_owner";
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint busy_writers;
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' as b188_busy_writers \gset
select public.dblink_exec('b188_holder', 'rollback') as ended \gset
select public.dblink_disconnect('b188_holder') as disconnected \gset
\echo '0183 suite: the busy refusals took' :b188_busy_five_seconds 's and' :b188_busy_once_ms 'ms'
\else
\echo '0183 suite: dblink is not available on this server, so A1-A3 (the busy refusals) are skipped'
\endif

-- The outcomes, kept from here (creating a temporary table takes ACCESS EXCLUSIVE on it, which 0183's lock step
-- would read as an earlier file's strong lock, so section A records into psql variables first).
create temporary table b188_outcomes (seq serial, name text primary key, expected text not null, actual text)
  on commit drop;
create function pg_temp.check_case(case_name text, expected text, actual text) returns void language sql as $f$
  insert into pg_temp.b188_outcomes (name, expected, actual) values (case_name, expected, coalesce(actual, '(null)'))
$f$;
\if :b188_dblink_available
select pg_temp.check_case('A1 another session''s open transaction read a bill: the 5-second busy refusal',
  'busy refusal: stayed busy for 5 seconds | t', :'b188_busy_five' || ' | ' || :'b188_busy_five_timed');
select pg_temp.check_case('A1 nothing applied', :'b188_after', :'b188_made_busy_five');
select pg_temp.check_case('A2 holding an earlier file''s strong lock, an HMO being written: refused at once',
  'busy refusal: so it does not wait | t', :'b188_busy_once' || ' | ' || :'b188_busy_once_timed');
select pg_temp.check_case('A2 nothing applied', :'b188_after', :'b188_made_busy_once');
select pg_temp.check_case('A3 another session writing the five tables it only reads does not stop it',
  '55000 0183: already applied', :'b188_busy_writers');
\endif

-- After an ownership transfer, re-point the owner policies that name another role than their table's owner (inside
-- this transaction only). On any build the runner made nothing matches and nothing changes.
do $repoint$
declare
  stranded record;
begin
  for stranded in
    select policy_row.polname, policy_row.polrelid::regclass::text as relation_name, owner_row.rolname as owner_name,
           pg_get_expr(policy_row.polqual, policy_row.polrelid) as using_clause,
           pg_get_expr(policy_row.polwithcheck, policy_row.polrelid) as check_clause
      from pg_policy policy_row
      join pg_class relation on relation.oid = policy_row.polrelid
      join pg_roles owner_row on owner_row.oid = relation.relowner
     where (pg_get_expr(policy_row.polqual, policy_row.polrelid) ~ '^\(CURRENT_USER = ''[a-z0-9_]+''::name\)$'
            or pg_get_expr(policy_row.polqual, policy_row.polrelid)
               ~ '^\(\(CURRENT_USER = ''[a-z0-9_]+''::name\) AND \(facility_id = platform\.current_facility_id\(\)\)\)$')
       and pg_get_expr(policy_row.polqual, policy_row.polrelid) !~ format('CURRENT_USER = %L::name', owner_row.rolname)
  loop
    if stranded.using_clause ~ 'facility_id' then
      execute format('alter policy %I on %s using (current_user = %L::name and facility_id = platform.current_facility_id())%s',
        stranded.polname, stranded.relation_name, stranded.owner_name,
        case when stranded.check_clause = stranded.using_clause
             then format(' with check (current_user = %L::name and facility_id = platform.current_facility_id())',
                         stranded.owner_name) else '' end);
    else
      execute format('alter policy %I on %s using (current_user = %L::name)%s', stranded.polname,
        stranded.relation_name, stranded.owner_name,
        case when stranded.check_clause = stranded.using_clause
             then format(' with check (current_user = %L::name)', stranded.owner_name) else '' end);
    end if;
  end loop;
end
$repoint$;

-- B. As migrated.
select pg_temp.check_case('B1 the four payer columns: payer_kind text NOT NULL default patient, then three with no '
  || 'default, after the table''s others',
  'payer_kind text t ''patient''::text, payer_facility_id uuid f -, payer_hmo_id uuid f -, payer_hmo_reference text f -'
  || ' | after the others: true',
  (select string_agg(format('%s %s %s %s', attribute.attname, format_type(attribute.atttypid, attribute.atttypmod),
            attribute.attnotnull, coalesce(pg_get_expr(default_row.adbin, default_row.adrelid), '-')), ', '
            order by attribute.attnum)
     from pg_attribute attribute
     left join pg_attrdef default_row on default_row.adrelid = attribute.attrelid and default_row.adnum = attribute.attnum
    where attribute.attrelid = 'commercial.bills'::regclass and not attribute.attisdropped
      and attribute.attname like 'payer\_%')
  || ' | after the others: ' || ((select min(attnum) from pg_attribute where attrelid = 'commercial.bills'::regclass
                                   and attname like 'payer\_%' and not attisdropped)
                                 > (select max(attnum) from pg_attribute where attrelid = 'commercial.bills'::regclass
                                     and attname not like 'payer\_%' and attnum > 0 and not attisdropped))::text);
select pg_temp.check_case('B2 the CHECK that ties the columns to the kind, and the two keys, validated',
  'bills_payer_ck t CHECK ((((payer_kind = ''patient''::text) AND (payer_facility_id IS NULL) AND (payer_hmo_id IS NULL) AND (payer_hmo_reference IS NULL)) OR ((payer_kind = ''referring_facility''::text) AND (payer_facility_id IS NOT NULL) AND (payer_facility_id <> facility_id) AND (payer_hmo_id IS NULL) AND (payer_hmo_reference IS NULL)) OR ((payer_kind = ''hmo''::text) AND (payer_facility_id IS NULL) AND (payer_hmo_id IS NOT NULL) AND (payer_hmo_reference IS NOT NULL) AND (payer_hmo_reference = btrim(payer_hmo_reference)) AND ((length(payer_hmo_reference) >= 3) AND (length(payer_hmo_reference) <= 60))))) | '
  || 'bills_payer_facility_fk t FOREIGN KEY (payer_facility_id) REFERENCES identity.facilities(id) ON DELETE RESTRICT | '
  || 'bills_payer_hmo_fk t FOREIGN KEY (payer_hmo_id, facility_id) REFERENCES commercial.facility_hmos(id, facility_id) ON DELETE RESTRICT',
  (select string_agg(format('%s %s %s', constraint_row.conname, constraint_row.convalidated,
            pg_get_constraintdef(constraint_row.oid)), ' | ' order by constraint_row.conname)
     from pg_constraint constraint_row
    where constraint_row.conrelid = 'commercial.bills'::regclass and constraint_row.conname like 'bills\_payer\_%'));
select pg_temp.check_case('B3 the two new functions as made: body, plpgsql, VOLATILE, SECURITY DEFINER for the command '
  || 'only, search_path, the commercial owner''s, signature',
  'commercial.bill_payer_put(uuid,jsonb,uuid,boolean) 9c15dc6410ea9a6beea4986a4ee41df7 plpgsql v f {"search_path=pg_catalog, pg_temp"} t void {requested_bill,requested_payer,member_value,merging}; '
  || 'commercial.bill_payer_set(uuid,jsonb,bigint,text,text) 4cdf441b1b5804da1faec4d9c54bb59d plpgsql v t {"search_path=pg_catalog, pg_temp"} t jsonb {requested_bill,requested,expected_version,requested_key,requested_sha256}',
  (select string_agg(format('%s %s %s %s %s %s %s %s %s', replace(proc.oid::regprocedure::text, ' ', ''),
            md5(proc.prosrc), language_row.lanname, proc.provolatile, proc.prosecdef, proc.proconfig,
            proc.proowner = (select nspowner from pg_namespace where nspname = 'commercial'), proc.prorettype::regtype,
            proc.proargnames), '; ' order by proc.oid::regprocedure::text)
     from pg_proc proc join pg_language language_row on language_row.oid = proc.prolang
    where proc.oid in (to_regprocedure('commercial.bill_payer_put(uuid,jsonb,uuid,boolean)'),
                       to_regprocedure('commercial.bill_payer_set(uuid,jsonb,bigint,text,text)'))));
-- The runtimes that may execute a function, directly or through membership (never the owner's own roles).
create function pg_temp.executors(signature text) returns text language sql stable as $f$
  select coalesce((select string_agg(role_row.rolname, ',' order by role_row.rolname)
                     from pg_roles role_row
                    where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                      and not pg_has_role(role_row.oid, (select nspowner from pg_namespace where nspname = 'commercial'),
                                          'MEMBER')
                      and to_regprocedure(signature) is not null
                      and has_function_privilege(role_row.oid, signature, 'EXECUTE')), 'none')
    || ' / PUBLIC ' || coalesce((select bool_or(acl.grantee = 0)::text
                                   from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                                  where proc.oid = to_regprocedure(signature)), 'missing');
$f$;
-- The roles a function is granted to directly (EXECUTE), but its owner.
create function pg_temp.grantees(signature text) returns text language sql stable as $f$
  select coalesce((select string_agg(case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end
                                     || case when acl.is_grantable then '*' else '' end, ',' order by 1)
                     from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                    where proc.oid = to_regprocedure(signature) and acl.grantee <> proc.proowner), 'none');
$f$;
select pg_temp.check_case('B4 the grants: the command to the EHR and schema test runtimes (EXECUTE), so exactly the roles '
  || 'that may make a bill may set its payer; the helper to none; bill_create and bill_json kept; never PUBLIC',
  'set: hid_ehr_runtime,hid_schema_test_runtime | set as create: true | put: none / none | '
  || 'create: hid_ehr_runtime,hid_schema_test_runtime | json: none',
  'set: ' || pg_temp.grantees('commercial.bill_payer_set(uuid,jsonb,bigint,text,text)')
  || ' | set as create: ' || (pg_temp.executors('commercial.bill_payer_set(uuid,jsonb,bigint,text,text)')
                              = pg_temp.executors('commercial.bill_create(jsonb,text,text)'))::text
  || ' | put: ' || pg_temp.grantees('commercial.bill_payer_put(uuid,jsonb,uuid,boolean)') || ' / '
  || split_part(pg_temp.executors('commercial.bill_payer_put(uuid,jsonb,uuid,boolean)'), ' / ', 1)
  || ' | create: ' || pg_temp.grantees('commercial.bill_create(jsonb,text,text)')
  || ' | json: ' || pg_temp.grantees('commercial.bill_json(uuid)'));
select pg_temp.check_case('B5 bill_json and bill_create: each 0159''s body with exactly one insertion and nothing else, '
  || 'owner, language, volatility, SECURITY DEFINER and search_path kept',
  '46b9c6cb4f4bb67c4cfdae60ac6b0786 sql s f t 1 | 665dc20070909425d73c65a2825e46b2 plpgsql v t t 1',
  (select format('%s %s %s %s %s %s', md5(replace(proc.prosrc, $fragment$'payer', jsonb_build_object('kind', bill.payer_kind,
      'facility', (select jsonb_build_object('id', payer_facility.id, 'name', payer_facility.name)
                     from identity.facilities payer_facility where payer_facility.id = bill.payer_facility_id),
      'hmo', (select jsonb_build_object('id', payer_hmo.id, 'name', payer_hmo.name, 'reference', bill.payer_hmo_reference)
                from commercial.facility_hmos payer_hmo where payer_hmo.id = bill.payer_hmo_id)),
    $fragment$, '')), language_row.lanname, proc.provolatile, proc.prosecdef,
            proc.proconfig = array['search_path=pg_catalog, pg_temp'], (length(proc.prosrc) - length(replace(proc.prosrc,
              '''payer'', jsonb_build_object(', ''))) / length('''payer'', jsonb_build_object('))
     from pg_proc proc join pg_language language_row on language_row.oid = proc.prolang
    where proc.oid = 'commercial.bill_json(uuid)'::regprocedure)
  || ' | ' ||
  (select format('%s %s %s %s %s %s', md5(replace(proc.prosrc, $fragment$  -- The payer, when the request names one: a new bill takes it (else the patient, the column's default);
  -- a visit's open bill keeps its own, and another payer is refused (PAYER_DIFFERS), nothing added.
  if coalesce(requested->'payer', 'null'::jsonb) <> 'null'::jsonb then
    perform commercial.bill_payer_put(bill_id, requested->'payer', actor.membership_id, merged);
  end if;
$fragment$, '')), language_row.lanname, proc.provolatile, proc.prosecdef,
            proc.proconfig = array['search_path=pg_catalog, pg_temp'], (length(proc.prosrc) - length(replace(proc.prosrc,
              'commercial.bill_payer_put(', ''))) / length('commercial.bill_payer_put('))
     from pg_proc proc join pg_language language_row on language_row.oid = proc.prolang
    where proc.oid = 'commercial.bill_create(jsonb,text,text)'::regprocedure));

-- C. Fictional facilities: a laboratory (L, the billing facility), a hospital that refers to it (R) and another
-- laboratory (X). Written as the owner, with triggers off for the fixtures (as the 0181 suite writes its own).
set local session_replication_role = replica;
insert into identity.purpose_of_use_codes (code, display, source_system) values
  ('direct-care', 'Direct patient care', 'billing-payer-suite'),
  ('healthcare-operations', 'Healthcare operations', 'billing-payer-suite')
  on conflict (code) do update set active = true;
create temporary table b188_place (key text primary key, n integer not null unique, name text not null,
  organization_id uuid, facility_id uuid) on commit drop;
insert into b188_place (key, n, name) values ('lab', 1, 'Payer Lab'), ('referrer', 2, 'Payer Referrer Hospital'),
  ('other', 3, 'Payer Other Lab');
update b188_place set organization_id = ('b1880001-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
                      facility_id = ('b1880002-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid;
insert into identity.organizations (id, name, slug, source_system)
select organization_id, name, 'billing-payer-' || key, 'hid' from b188_place;
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
select facility_id, organization_id, name, 'PAYER-' || upper(key), 'Africa/Lagos', true, 'verified' from b188_place;
-- Staff: at L an administrator (settings, price list, voids), the front desk and a cashier; at X an administrator and
-- the front desk.
create temporary table b188_member (n integer primary key, place text not null, role_code text not null,
  name text not null) on commit drop;
insert into b188_member values
  (11, 'lab', 'admin', 'Payer Lab Admin'), (12, 'lab', 'receptionist', 'Payer Lab Desk'),
  (13, 'lab', 'cashier', 'Payer Lab Cashier'), (31, 'other', 'admin', 'Payer Other Admin'),
  (32, 'other', 'receptionist', 'Payer Other Desk');
insert into auth.accounts (id, subject, email, display_name, status)
select ('b1880003-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'synthetic:billing-payer-' || n,
       'billing-payer-' || n || '@example.invalid', name, 'active'
  from b188_member;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select ('b1880004-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       ('b1880003-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, name, 'billing-payer-' || n || '@example.invalid',
       'verified', role_code
  from b188_member;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active)
select ('b1880005-0000-4000-8000-' || lpad(member.n::text, 12, '0'))::uuid,
       ('b1880004-0000-4000-8000-' || lpad(member.n::text, 12, '0'))::uuid,
       ('b1880003-0000-4000-8000-' || lpad(member.n::text, 12, '0'))::uuid, place.organization_id, place.facility_id,
       member.role_code, member.role_code, true, true
  from b188_member member join b188_place place on place.key = member.place;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select gen_random_uuid(), ('b1880003-0000-4000-8000-' || lpad(member.n::text, 12, '0'))::uuid, member.role_code,
       'facility', ('b1880005-0000-4000-8000-' || lpad(member.n::text, 12, '0'))::uuid, place.facility_id,
       'Synthetic billing payer suite role'
  from b188_member member join b188_place place on place.key = member.place;
-- A patient with an open waiting-list entry at L.
insert into identity.patients (id, hid_code, first_name, last_name, full_name, gender, dob, status, source_system)
values ('b1880006-0000-4000-8000-000000000001', 'HID-PYRA22', 'Adaeze', 'Payerone', 'Adaeze Payerone', 'female',
        date '1991-03-04', 'active', 'hid');
insert into ehr.visit_queue (id, facility_id, patient_id, queue_day, stage, triage_level, check_in_basis,
  checked_in_by_account_id, checked_in_by_membership_id, checked_in_at, stage_changed_at, updated_by_membership_id)
values ('b1880007-0000-4000-8000-000000000001', 'b1880002-0000-4000-8000-000000000001',
        'b1880006-0000-4000-8000-000000000001', commercial.lagos_day(clock_timestamp()), 'waiting', null, 'search',
        'b1880003-0000-4000-8000-000000000012', 'b1880005-0000-4000-8000-000000000012', clock_timestamp(),
        clock_timestamp(), 'b1880005-0000-4000-8000-000000000012');
-- Four referred lab tests at L (accepted routes, as 0086 makes them): w1, w3 and w4 from the hospital R, w2 from the
-- laboratory X.
-- Only the route rows are written (a bill line names its work item by id, with no key), and only the columns their
-- CHECKs need; the keys are off for the fixture.
insert into ehr.order_routes (id, kind, patient_id, ordering_organization_id, ordering_facility_id,
  source_lab_request_id, source_encounter_id, source_order_version, receiving_organization_id, receiving_facility_id,
  state, sent_by_account_id, sent_by_membership_id, created_at, respond_by, patient_agreement,
  attestation_text_version, attested_by_name, attested_receiving_facility_name, orderer_account_id,
  orderer_membership_id, orderer_name, test_code_system, test_code, test_display, priority, requested_at,
  accepted_at, accepted_by_account_id, accepted_by_membership_id, accept_idempotency_key, accept_request_sha256,
  lab_work_item_id, writes_end_at, access_ends_at, idempotency_key, request_sha256, correlation_id)
select ('b1880009-0000-4000-8000-' || lpad(route.n::text, 12, '0'))::uuid, 'lab_request',
       'b1880006-0000-4000-8000-000000000001', sender.organization_id, sender.facility_id,
       ('b188000a-0000-4000-8000-' || lpad(route.n::text, 12, '0'))::uuid,
       ('b188000b-0000-4000-8000-' || lpad(route.n::text, 12, '0'))::uuid, 1,
       'b1880001-0000-4000-8000-000000000001', 'b1880002-0000-4000-8000-000000000001', 'accepted',
       'b1880003-0000-4000-8000-000000000031', 'b1880005-0000-4000-8000-000000000031', now(),
       now() + interval '168 hours', 'clinician_attested', 'billing-payer-suite', 'Payer Referring Doctor',
       'Payer Lab', 'b1880003-0000-4000-8000-000000000031', 'b1880005-0000-4000-8000-000000000031',
       'Payer Referring Doctor', 'http://loinc.org', '718-7', 'Haemoglobin', 'routine', now(),
       now(), 'b1880003-0000-4000-8000-000000000012', 'b1880005-0000-4000-8000-000000000012',
       'billing-payer-accept-' || route.n || '-000000', repeat('a', 64),
       ('b1880008-0000-4000-8000-' || lpad(route.n::text, 12, '0'))::uuid, now() + interval '10 days',
       now() + interval '20 days', 'billing-payer-route-' || route.n || '-0000000', repeat('b', 64),
       'billing-payer-route-' || route.n
  from (values (1, 'referrer'), (2, 'other'), (3, 'referrer'), (4, 'referrer')) route(n, place)
  join b188_place sender on sender.key = route.place;
set local session_replication_role = origin;

create temporary table b188_saved (label text primary key, value jsonb) on commit drop;
-- A member's session, as ehr-api sets it for a billing route.
create function pg_temp.as_member(n integer) returns void language sql as $f$
  select set_config('app.actor_subject', 'synthetic:billing-payer-' || n, true),
    set_config('app.membership_id', ('b1880005-0000-4000-8000-' || lpad(n::text, 12, '0')), true),
    set_config('app.facility_id', (select place.facility_id::text from pg_temp.b188_member member
                                     join pg_temp.b188_place place on place.key = member.place
                                    where member.n = as_member.n), true),
    set_config('app.correlation_id', 'billing-payer-suite-' || n || '-' || (random() * 1e9)::bigint, true),
    set_config('app.purpose_of_use', 'healthcare-operations', true);
$f$;
-- Runs one command as member n under the EHR runtime. Success keeps the answer under label and answers 'ok'; a
-- refusal answers its SQLSTATE and code, and its JSON detail where it has one (VALIDATION_FAILED's field).
create function pg_temp.ehr(saved_as text, n integer, statement text) returns text language plpgsql as $f$
declare
  answer jsonb;
  detail_text text;
begin
  perform pg_temp.as_member(n);
  set local role hid_ehr_runtime;
  execute statement into answer;
  reset role;
  insert into pg_temp.b188_saved as saved (label, value) values (saved_as, answer)
    on conflict on constraint b188_saved_pkey do update set value = excluded.value;
  return 'ok';
exception when others then
  get stacked diagnostics detail_text = pg_exception_detail;
  return sqlstate || ' ' || sqlerrm || coalesce(' ' || nullif(detail_text, ''), '');
end
$f$;
-- A saved answer. VOLATILE, as every read below that follows a command in the same statement: each call sees what the
-- calls before it in that statement wrote.
create function pg_temp.v(wanted text) returns jsonb language sql volatile as $f$
  select saved.value from pg_temp.b188_saved saved where saved.label = wanted
$f$;
-- A bill's stored payer columns, and its line count, as they are now.
create function pg_temp.payer_columns(bill_id text) returns text language sql volatile as $f$
  select format('%s %s %s %s', bill.payer_kind, coalesce(bill.payer_facility_id::text, '-'),
           coalesce(bill.payer_hmo_id::text, '-'), coalesce(bill.payer_hmo_reference, '-'))
    from commercial.bills bill where bill.id = bill_id::uuid
$f$;
create function pg_temp.line_count(bill_id text) returns text language sql volatile as $f$
  select count(*)::text from commercial.bill_lines line where line.bill_id = line_count.bill_id::uuid
$f$;
create function pg_temp.k(label text) returns text language sql immutable as $f$ select 'k' || md5(label) $f$;
create function pg_temp.h(label text) returns text language sql immutable as $f$
  select md5(label) || md5(label || '/')
$f$;
-- Member n sets the payer of a saved bill (by its label) to the payer given, at the bill's version as saved (or the
-- version given); the answer is saved under label.
create function pg_temp.set_payer(label text, n integer, bill_label text, payer text, version_value bigint default null)
returns text language sql as $f$
  select pg_temp.ehr(label, n, format('select commercial.bill_payer_set(%L, %L, %s, %L, %L)',
    coalesce(pg_temp.v(bill_label)->>'id', pg_temp.v(bill_label)->'bill'->>'id'), payer,
    coalesce(version_value::text, pg_temp.v(bill_label)->>'version', pg_temp.v(bill_label)->'bill'->>'version'),
    pg_temp.k(label), pg_temp.h(label)))
$f$;
-- A fresh copy of a saved bill (bill_get as the front desk at L).
create function pg_temp.reread(label text, bill_label text) returns text language sql as $f$
  select pg_temp.ehr(label, 12, format('select commercial.bill_get(%L)',
    coalesce(pg_temp.v(bill_label)->>'id', pg_temp.v(bill_label)->'bill'->>'id')))
$f$;
-- The payer audit rows of a bill.
create function pg_temp.payer_audits(bill_id text) returns text language sql volatile as $f$
  select count(*) || coalesce(' ' || string_agg(format('%s>%s %s/%s %s', event_row.details->>'from',
           event_row.details->>'to', coalesce(event_row.details->>'hmoId', '-'),
           coalesce(event_row.details->>'payerFacilityId', '-'), event_row.actor_type), ', '
           order by event_row.sequence_id), '')
    from audit.events event_row
   where event_row.action = 'commercial.bill.payer-set' and event_row.resource_id = bill_id
$f$;

-- The settings at L (two HMOs, one inactive) and at X (its own HMO), and a priced item at each.
select pg_temp.check_case('C0 fixtures: L''s settings with two HMOs, X''s with one, and an item at each', 'ok ok ok ok',
  pg_temp.ehr('settings:lab', 11, format($s$select commercial.settings_put('{"wherePaid":"cashier","methods":["cash","pos","transfer"],"payBefore":{"pharmacy":false,"lab":false},"allowDeferredFor":["emergency"],"transferAccount":null,"hmos":[{"name":"Fictional Care HMO"},{"name":"Inactive Shield HMO","active":false}],"tills":[],"dayCloseBy":"facility","receiptFooter":null,"checkInChargeItemId":null}', 0, false, false, %L, %L)$s$,
    pg_temp.k('settings:lab'), pg_temp.h('settings:lab')))
  || ' ' || pg_temp.ehr('settings:other', 31, format($s$select commercial.settings_put('{"wherePaid":"cashier","methods":["cash","pos","transfer"],"payBefore":{"pharmacy":false,"lab":false},"allowDeferredFor":["emergency"],"transferAccount":null,"hmos":[{"name":"Other Facility HMO"}],"tills":[],"dayCloseBy":"facility","receiptFooter":null,"checkInChargeItemId":null}', 0, false, false, %L, %L)$s$,
    pg_temp.k('settings:other'), pg_temp.h('settings:other')))
  || ' ' || pg_temp.ehr('item:lab', 11, format($s$select commercial.catalogue_create('{"kind":"other","name":"Payer suite test fee","prices":{"cashKobo":500000,"hmo":[]}}', %L, %L)$s$,
    pg_temp.k('item:lab'), pg_temp.h('item:lab')))
  || ' ' || pg_temp.ehr('item:other', 31, format($s$select commercial.catalogue_create('{"kind":"other","name":"Payer suite other fee","prices":{"cashKobo":300000,"hmo":[]}}', %L, %L)$s$,
    pg_temp.k('item:other'), pg_temp.h('item:other'))));
select (select value->>'id' from jsonb_array_elements(pg_temp.v('settings:lab')->'hmos') value
         where value->>'name' = 'Fictional Care HMO') as b188_hmo,
       (select value->>'id' from jsonb_array_elements(pg_temp.v('settings:lab')->'hmos') value
         where value->>'name' = 'Inactive Shield HMO') as b188_hmo_inactive,
       (select value->>'id' from jsonb_array_elements(pg_temp.v('settings:other')->'hmos') value
         where value->>'name' = 'Other Facility HMO') as b188_hmo_other,
       pg_temp.v('item:lab')->>'id' as b188_item, pg_temp.v('item:other')->>'id' as b188_item_other \gset
-- An anonymous walk-in lab bill at L by the front desk (as POST /commercial/bills makes one), with no payer.
create function pg_temp.walk_in(label text, n integer, item text, payer text default null) returns text language sql as $f$
  select pg_temp.ehr(label, n, format('select commercial.bill_create(%L, %L, %L)',
    jsonb_build_object('source', 'lab', 'patient', jsonb_build_object('anonymous', true, 'name', 'Walk-in ' || label),
      'lines', jsonb_build_array(jsonb_build_object('catalogueItemId', item, 'quantity', 1)))
    || case when payer is null then '{}'::jsonb else jsonb_build_object('payer', payer::jsonb) end,
    pg_temp.k(label), pg_temp.h(label)))
$f$;

-- C1. A new bill reads the patient.
select pg_temp.check_case('C1 a new bill with no payer: the patient', 'ok {"hmo": null, "kind": "patient", "facility": null}',
  pg_temp.walk_in('c1', 12, :'b188_item') || ' ' || (pg_temp.v('c1')->'bill'->'payer')::text);
-- C2. The HMO payer, before any payment: named in the JSON with its reference trimmed; the version moves; one audit row.
select pg_temp.check_case('C2 the HMO payer is set before payment, and the bill names it',
  format('ok {"hmo": {"id": "%s", "name": "Fictional Care HMO", "reference": "NHIA/PAY/0001"}, "kind": "hmo", "facility": null} v%s',
    :'b188_hmo', (pg_temp.v('c1')->'bill'->>'version')::integer + 1),
  pg_temp.set_payer('c2', 12, 'c1', format('{"kind": "hmo", "hmoId": "%s", "reference": "  NHIA/PAY/0001 "}', :'b188_hmo'))
  || ' ' || (pg_temp.v('c2')->'payer')::text || ' v' || (pg_temp.v('c2')->>'version'));
select pg_temp.check_case('C2 one audit row: commercial.bill.payer-set, from patient to hmo, the HMO''s id, by the member',
  format('1 patient>hmo %s/- staff', :'b188_hmo'), pg_temp.payer_audits(pg_temp.v('c1')->'bill'->>'id'));
select pg_temp.check_case('C2 the stored columns', format('hmo - %s NHIA/PAY/0001', :'b188_hmo'),
  pg_temp.payer_columns(pg_temp.v('c1')->'bill'->>'id'));
-- C3. The same payer again writes nothing; then back to the patient.
select pg_temp.check_case('C3 the same payer again: answered, same version, no audit row',
  format('ok v%s 1', pg_temp.v('c2')->>'version'),
  pg_temp.set_payer('c3', 12, 'c2', format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA/PAY/0001"}', :'b188_hmo'))
  || ' v' || (pg_temp.v('c3')->>'version') || ' ' || split_part(pg_temp.payer_audits(pg_temp.v('c1')->'bill'->>'id'), ' ', 1));
select pg_temp.check_case('C3 back to the patient: every payer column empty, a second audit row',
  'ok {"hmo": null, "kind": "patient", "facility": null} | patient - - - | 2',
  pg_temp.set_payer('c3b', 13, 'c3', '{"kind": "patient"}') || ' ' || (pg_temp.v('c3b')->'payer')::text || ' | '
  || pg_temp.payer_columns(pg_temp.v('c1')->'bill'->>'id')
  || ' | ' || split_part(pg_temp.payer_audits(pg_temp.v('c1')->'bill'->>'id'), ' ', 1));
-- C4. HMOs that are not this facility's active ones.
select pg_temp.check_case('C4 an inactive HMO, another facility''s HMO, an HMO that is not there: HMO_NOT_FOUND',
  'HB404 HMO_NOT_FOUND | HB404 HMO_NOT_FOUND | HB404 HMO_NOT_FOUND',
  pg_temp.set_payer('c4a', 12, 'c3b', format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA/PAY/0002"}', :'b188_hmo_inactive'))
  || ' | ' || pg_temp.set_payer('c4b', 12, 'c3b', format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA/PAY/0002"}', :'b188_hmo_other'))
  || ' | ' || pg_temp.set_payer('c4c', 12, 'c3b', '{"kind": "hmo", "hmoId": "b1880000-0000-4000-8000-0000000000ff", "reference": "NHIA/PAY/0002"}'));
-- C5. Malformed payers.
select pg_temp.check_case('C5 ' || shape.label || ': VALIDATION_FAILED (payer)', 'HB400 VALIDATION_FAILED {"field": "payer"}',
  pg_temp.set_payer('c5:' || shape.label, 12, 'c3b', shape.payer))
  from (values ('a string', '"hmo"'), ('an array', '[]'), ('no kind', '{}'), ('a kind that is not one', '{"kind": "insurer"}'),
    ('a kind that is not text', '{"kind": 1}'), ('another key', '{"kind": "patient", "note": "x"}'),
    ('the patient with an HMO', format('{"kind": "patient", "hmoId": "%s"}', :'b188_hmo')),
    ('an HMO with no reference', format('{"kind": "hmo", "hmoId": "%s"}', :'b188_hmo')),
    ('an HMO reference of two characters', format('{"kind": "hmo", "hmoId": "%s", "reference": " AB "}', :'b188_hmo')),
    ('an HMO reference of 61 characters', format('{"kind": "hmo", "hmoId": "%s", "reference": "%s"}', :'b188_hmo', repeat('R', 61))),
    ('an HMO reference of spaces only', format('{"kind": "hmo", "hmoId": "%s", "reference": "     "}', :'b188_hmo')),
    ('an HMO reference of tabs only', format('{"kind": "hmo", "hmoId": "%s", "reference": "\t\t\t\t"}', :'b188_hmo')),
    ('an HMO reference of line breaks only', format('{"kind": "hmo", "hmoId": "%s", "reference": "\r\n\r\n"}', :'b188_hmo')),
    ('an HMO reference of no-break spaces only', format('{"kind": "hmo", "hmoId": "%s", "reference": "\u00a0\u00a0\u00a0\u00a0"}', :'b188_hmo')),
    ('an HMO reference of zero-width spaces only', format('{"kind": "hmo", "hmoId": "%s", "reference": "\u200b\u200b\u200b"}', :'b188_hmo')),
    ('an HMO reference of two tabs and one letter', format('{"kind": "hmo", "hmoId": "%s", "reference": "\t\tA"}', :'b188_hmo')),
    ('an HMO reference that is a number', format('{"kind": "hmo", "hmoId": "%s", "reference": 12345}', :'b188_hmo')),
    ('an HMO id that is not a uuid', '{"kind": "hmo", "hmoId": "hmo-1", "reference": "NHIA/PAY/0003"}'),
    ('an HMO with a facility', format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA/PAY/0003", "facilityId": "b1880002-0000-4000-8000-000000000002"}', :'b188_hmo')),
    ('the referring facility with an HMO', format('{"kind": "referring_facility", "hmoId": "%s"}', :'b188_hmo')),
    ('the referring facility with a facility that is not a uuid', '{"kind": "referring_facility", "facilityId": "R"}'))
    shape(label, payer);
select pg_temp.check_case('C5 nothing was written by the refusals', '2 patient',
  split_part(pg_temp.payer_audits(pg_temp.v('c1')->'bill'->>'id'), ' ', 1) || ' '
  || split_part(pg_temp.payer_columns(pg_temp.v('c1')->'bill'->>'id'), ' ', 1));
-- C6. The referring facility: refused on a bill with no referred test.
select pg_temp.check_case('C6 the referring facility on a bill with no referred test: PAYER_NOT_REFERRED',
  'HB409 PAYER_NOT_REFERRED | HB409 PAYER_NOT_REFERRED',
  pg_temp.set_payer('c6a', 12, 'c3b', '{"kind": "referring_facility"}') || ' | '
  || pg_temp.set_payer('c6b', 12, 'c3b', '{"kind": "referring_facility", "facilityId": "b1880002-0000-4000-8000-000000000002"}'));
-- C7. A bill for a referred lab test (as 0184 will make one per test: the route's work item on its line), made here as
-- the owner at L's session.
create function pg_temp.routed_bill(label text, work_items uuid[]) returns text language plpgsql as $f$
declare
  bill_id uuid;
  work uuid;
begin
  perform pg_temp.as_member(12);
  bill_id := commercial.bill_new('b1880002-0000-4000-8000-000000000001', 'lab', 'b1880006-0000-4000-8000-000000000001',
    null, null, false, null, null, null);
  foreach work in array work_items loop
    perform commercial.bill_line_put(bill_id, (select (saved.value->>'id')::uuid from pg_temp.b188_saved saved
                                                where saved.label = 'item:lab'),
      1, 'lab', 'lab', work, false, null, null, null, null);
  end loop;
  insert into pg_temp.b188_saved (label, value) values (label, commercial.bill_json(bill_id));
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
select pg_temp.check_case('C7 a bill for the hospital''s referred test: the referring facility is the route''s ordering '
  || 'facility, named in the JSON',
  'ok ok {"hmo": null, "kind": "referring_facility", "facility": {"id": "b1880002-0000-4000-8000-000000000002", "name": "Payer Referrer Hospital"}}',
  pg_temp.routed_bill('c7', array['b1880008-0000-4000-8000-000000000001'::uuid]) || ' '
  || pg_temp.set_payer('c7a', 12, 'c7', '{"kind": "referring_facility"}') || ' ' || (pg_temp.v('c7a')->'payer')::text);
select pg_temp.check_case('C7 the same facility named: answered; another facility named: PAYER_NOT_REFERRED',
  'ok | HB409 PAYER_NOT_REFERRED | 1 patient>referring_facility -/b1880002-0000-4000-8000-000000000002 staff',
  pg_temp.set_payer('c7b', 12, 'c7a', '{"kind": "referring_facility", "facilityId": "b1880002-0000-4000-8000-000000000002"}')
  || ' | ' || pg_temp.set_payer('c7c', 12, 'c7a', '{"kind": "referring_facility", "facilityId": "b1880002-0000-4000-8000-000000000003"}')
  || ' | ' || pg_temp.payer_audits(pg_temp.v('c7')->>'id'));
select pg_temp.check_case('C7 a bill with two referrers'' tests: PAYER_NOT_REFERRED',
  'ok HB409 PAYER_NOT_REFERRED',
  pg_temp.routed_bill('c7d', array['b1880008-0000-4000-8000-000000000003'::uuid,
                                   'b1880008-0000-4000-8000-000000000002'::uuid]) || ' '
  || pg_temp.set_payer('c7e', 12, 'c7d', '{"kind": "referring_facility"}'));
-- A cancelled referred line names no referrer: beside an own line (so the bill is not void), a bill whose only
-- referred line is cancelled is refused the referring facility. The own line and the cancel are written as the owner,
-- as bill_line_put and bill_line_cancel write them.
savepoint cancelled_referral;
select pg_temp.routed_bill('c7f', array['b1880008-0000-4000-8000-000000000004'::uuid]) as b188_c7f \gset
select commercial.bill_line_put((pg_temp.v('c7f')->>'id')::uuid, :'b188_item'::uuid, 1, 'manual', null, null, false,
         null, 'b1880005-0000-4000-8000-000000000012', null, null) is not null as b188_c7f_own \gset
select :'b188_c7f_own' || ' ' || (select count(*) from commercial.bill_lines line
                                   where line.bill_id = (pg_temp.v('c7f')->>'id')::uuid)::text as b188_c7f_lines \gset
update commercial.bill_lines set cancelled = true, cancel_reason = 'Fictional: cancelled for the payer suite',
       cancelled_by_membership_id = 'b1880005-0000-4000-8000-000000000011', cancelled_at = clock_timestamp()
 where bill_id = (pg_temp.v('c7f')->>'id')::uuid and work_item_kind = 'lab';
select pg_temp.set_payer('c7g', 12, 'c7f', '{"kind": "referring_facility"}', (select row_version from commercial.bills
         where id = (pg_temp.v('c7f')->>'id')::uuid)) as b188_c7g \gset
rollback to savepoint cancelled_referral;
select pg_temp.check_case('C7 a bill whose only referred line is cancelled, beside an own line: PAYER_NOT_REFERRED',
  'ok t 2 HB409 PAYER_NOT_REFERRED', :'b188_c7f' || ' ' || :'b188_c7f_lines' || ' ' || :'b188_c7g');
-- C8. Each kind's CHECK, and the two keys, written directly as the owner (each in its own savepoint).
create function pg_temp.write_payer(bill_label text, assignments text) returns text language plpgsql as $f$
begin
  perform pg_temp.as_member(12);
  execute format('update commercial.bills set %s where id = %L', assignments,
    coalesce(pg_temp.v(bill_label)->>'id', pg_temp.v(bill_label)->'bill'->>'id'));
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
select pg_temp.check_case('C8 ' || shape.label, shape.expected, pg_temp.write_payer('c3b', shape.assignments))
  from (values
    ('the patient with a facility', 'payer_facility_id = ''b1880002-0000-4000-8000-000000000002''',
     '23514 new row for relation "bills" violates check constraint "bills_payer_ck"'),
    ('the patient with a reference', 'payer_hmo_reference = ''NHIA/PAY/0004''',
     '23514 new row for relation "bills" violates check constraint "bills_payer_ck"'),
    ('the referring facility with none', 'payer_kind = ''referring_facility''',
     '23514 new row for relation "bills" violates check constraint "bills_payer_ck"'),
    ('the referring facility as the bill''s own', 'payer_kind = ''referring_facility'', payer_facility_id = facility_id',
     '23514 new row for relation "bills" violates check constraint "bills_payer_ck"'),
    ('the referring facility with an HMO too', format('payer_kind = ''referring_facility'', payer_facility_id = '
       || '''b1880002-0000-4000-8000-000000000002'', payer_hmo_id = %L', :'b188_hmo'),
     '23514 new row for relation "bills" violates check constraint "bills_payer_ck"'),
    ('an HMO with no reference', format('payer_kind = ''hmo'', payer_hmo_id = %L', :'b188_hmo'),
     '23514 new row for relation "bills" violates check constraint "bills_payer_ck"'),
    ('an HMO with no HMO', 'payer_kind = ''hmo'', payer_hmo_reference = ''NHIA/PAY/0004''',
     '23514 new row for relation "bills" violates check constraint "bills_payer_ck"'),
    ('an HMO reference untrimmed', format('payer_kind = ''hmo'', payer_hmo_id = %L, payer_hmo_reference = '' NHIA/PAY/0004''', :'b188_hmo'),
     '23514 new row for relation "bills" violates check constraint "bills_payer_ck"'),
    ('an HMO reference of 61 characters', format('payer_kind = ''hmo'', payer_hmo_id = %L, payer_hmo_reference = %L', :'b188_hmo', repeat('R', 61)),
     '23514 new row for relation "bills" violates check constraint "bills_payer_ck"'),
    ('an HMO with a facility too', format('payer_kind = ''hmo'', payer_hmo_id = %L, payer_hmo_reference = ''NHIA/PAY/0004'', '
       || 'payer_facility_id = ''b1880002-0000-4000-8000-000000000002''', :'b188_hmo'),
     '23514 new row for relation "bills" violates check constraint "bills_payer_ck"'),
    ('a kind that is not one', 'payer_kind = ''insurer''',
     '23514 new row for relation "bills" violates check constraint "bills_payer_ck"'),
    ('no kind', 'payer_kind = null',
     '23502 null value in column "payer_kind" of relation "bills" violates not-null constraint'),
    ('another facility''s HMO (the key)', format('payer_kind = ''hmo'', payer_hmo_id = %L, payer_hmo_reference = ''NHIA/PAY/0004''', :'b188_hmo_other'),
     '23503 insert or update on table "bills" violates foreign key constraint "bills_payer_hmo_fk"'),
    ('a facility that is not there (the key)', 'payer_kind = ''referring_facility'', payer_facility_id = ''b1880002-0000-4000-8000-0000000000ff''',
     '23503 insert or update on table "bills" violates foreign key constraint "bills_payer_facility_fk"'),
    ('each kind as the CHECK allows it: hmo', format('payer_kind = ''hmo'', payer_hmo_id = %L, payer_hmo_reference = ''NHIA/PAY/0004''', :'b188_hmo'), 'ok'),
    ('each kind as the CHECK allows it: referring_facility', 'payer_kind = ''referring_facility'', payer_hmo_id = null, '
       || 'payer_hmo_reference = null, payer_facility_id = ''b1880002-0000-4000-8000-000000000002''', 'ok'),
    ('each kind as the CHECK allows it: patient', 'payer_kind = ''patient'', payer_facility_id = null', 'ok'))
    shape(label, assignments, expected);
-- C9. A payment locks the payer, and the receipt names the payer the bill had when it was paid.
select pg_temp.check_case('C9 a bill with the HMO payer is paid in cash by the cashier, and its receipt names the payer',
  format('ok ok ok ok paid hmo Fictional Care HMO NHIA/PAY/0005 %s', 'R-'),
  pg_temp.walk_in('c9', 12, :'b188_item', format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA/PAY/0005"}', :'b188_hmo'))
  || ' ' || pg_temp.ehr('c9:day', 13, format('select commercial.day_open(null, 0, %L, %L)', pg_temp.k('c9:day'), pg_temp.h('c9:day')))
  || ' ' || pg_temp.ehr('c9:paid', 13, format($s$select commercial.payment_record(%L, '{"method":"cash","amountKobo":500000}', %s, %L, %L)$s$,
       pg_temp.v('c9')->'bill'->>'id', pg_temp.v('c9')->'bill'->>'version', pg_temp.k('c9:paid'), pg_temp.h('c9:paid')))
  || ' ' || pg_temp.ehr('c9:receipt', 13, format('select commercial.receipt(%L, null)', pg_temp.v('c9')->'bill'->>'id'))
  || ' ' || (pg_temp.v('c9:receipt')->'bill'->>'status') || ' ' || (pg_temp.v('c9:receipt')->'bill'->'payer'->>'kind')
  || ' ' || (pg_temp.v('c9:receipt')->'bill'->'payer'->'hmo'->>'name')
  || ' ' || (pg_temp.v('c9:receipt')->'bill'->'payer'->'hmo'->>'reference')
  || ' ' || left(pg_temp.v('c9:receipt')->>'receiptNumber', 2));
select pg_temp.check_case('C9 once paid, the payer cannot change, not even to the same kind with another reference',
  'HB409 PAYER_LOCKED | HB409 PAYER_LOCKED | ok',
  pg_temp.set_payer('c9a', 12, 'c9:paid', '{"kind": "patient"}') || ' | '
  || pg_temp.set_payer('c9b', 12, 'c9:paid', format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA/PAY/0006"}', :'b188_hmo'))
  || ' | ' || pg_temp.set_payer('c9c', 12, 'c9:paid', format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA/PAY/0005"}', :'b188_hmo')));
-- A voided payment still locks it (its receipt was printed naming the payer).
savepoint voided;
update commercial.payments set voided_at = clock_timestamp(), void_reason = 'Fictional: voided for the payer suite',
       voided_by_membership_id = 'b1880005-0000-4000-8000-000000000011'
 where bill_id = (pg_temp.v('c9')->'bill'->>'id')::uuid;
select pg_temp.set_payer('c9d', 12, 'c9:paid', '{"kind": "patient"}') as b188_voided \gset
rollback to savepoint voided;
select pg_temp.check_case('C9 a voided payment still locks the payer', 'HB409 PAYER_LOCKED', :'b188_voided');
-- A waiver is a payment (it prints a receipt, which names the payer), so a bill with a waiver alone is locked too. Written
-- as the owner, as payment_record writes a waiver (L's settings take no "waiver" method here).
savepoint waived;
select pg_temp.walk_in('c9w', 12, :'b188_item') as b188_c9w \gset
insert into commercial.payments (facility_id, bill_id, bill_line_id, method, amount_kobo, reason, status, receipt_number,
  received_by_membership_id)
select 'b1880002-0000-4000-8000-000000000001', (pg_temp.v('c9w')->'bill'->>'id')::uuid,
       (pg_temp.v('c9w')->'bill'->'lines'->0->>'id')::uuid, 'waiver', 100000, 'Fictional: waived for the payer suite',
       'recorded', 'R-2026-900188', 'b1880005-0000-4000-8000-000000000011';
select pg_temp.set_payer('c9x', 12, 'c9w', format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA/PAY/0014"}', :'b188_hmo'))
  as b188_waived \gset
rollback to savepoint waived;
select pg_temp.check_case('C9 a waiver alone locks the payer (a waiver is a payment with a receipt)',
  'ok HB409 PAYER_LOCKED', :'b188_c9w' || ' ' || :'b188_waived');
-- An HMO cover does not lock it, live or cancelled: a cover is the HMO's approval, not money paid, and prints no
-- receipt. So the cashier may record the HMO's approval first and then name that HMO as payer (the natural order), the
-- payer may still change while a cover is live, and a cancelled cover leaves it free. The covers are written as the
-- owner (L takes no "hmo" payment method here), as payment_record writes them.
savepoint covered;
select pg_temp.walk_in('c9e', 12, :'b188_item') as b188_c9e \gset
insert into commercial.hmo_covers (facility_id, bill_id, bill_line_id, hmo_id, amount_kobo, approval_code,
  recorded_by_membership_id, idempotency_key, request_sha256)
select 'b1880002-0000-4000-8000-000000000001', (pg_temp.v('c9e')->'bill'->>'id')::uuid,
       (pg_temp.v('c9e')->'bill'->'lines'->0->>'id')::uuid, :'b188_hmo'::uuid, 100000, 'APPROVAL-0183',
       'b1880005-0000-4000-8000-000000000013', 'billing-payer-cover-000001', repeat('c', 64);
select pg_temp.set_payer('c9f', 12, 'c9e', format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA/PAY/0007"}', :'b188_hmo'))
  || ' ' || coalesce(pg_temp.v('c9f')->'payer'->>'kind', '-') as b188_cover_first \gset
select pg_temp.set_payer('c9g', 12, 'c9f', '{"kind": "patient"}') || ' '
  || coalesce(pg_temp.v('c9g')->'payer'->>'kind', '-') as b188_cover_live \gset
update commercial.hmo_covers set status = 'cancelled', cancelled_at = clock_timestamp(),
       cancel_reason = 'Fictional: cancelled for the payer suite',
       cancelled_by_membership_id = 'b1880005-0000-4000-8000-000000000011'
 where bill_id = (pg_temp.v('c9e')->'bill'->>'id')::uuid;
select pg_temp.set_payer('c9h', 12, 'c9g', format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA/PAY/0013"}', :'b188_hmo'))
  || ' ' || coalesce(pg_temp.v('c9h')->'payer'->>'kind', '-') as b188_cover_cancelled \gset
rollback to savepoint covered;
select pg_temp.check_case('C9 the HMO''s approval recorded first (a live cover), then that HMO named as payer: answered',
  'ok ok hmo', :'b188_c9e' || ' ' || :'b188_cover_first');
select pg_temp.check_case('C9 while a cover is live the payer can still change (a cover is not money paid)',
  'ok patient', :'b188_cover_live');
select pg_temp.check_case('C9 a cancelled cover does not lock the payer either', 'ok hmo', :'b188_cover_cancelled');
-- C10. Who may set it, where, at which version, and once.
select pg_temp.check_case('C10 a member without billing.bill.create (the administrator): BILLING_NOT_ALLOWED',
  'HB403 BILLING_NOT_ALLOWED', pg_temp.set_payer('c10a', 11, 'c3b', '{"kind": "patient"}'));
select pg_temp.check_case('C10 another facility''s front desk: BILL_NOT_FOUND', 'HB404 BILL_NOT_FOUND',
  pg_temp.set_payer('c10b', 32, 'c3b', format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA/PAY/0008"}', :'b188_hmo_other')));
select pg_temp.check_case('C10 a stale version: VERSION_CONFLICT', 'HB412 VERSION_CONFLICT',
  pg_temp.set_payer('c10c', 12, 'c3b', '{"kind": "patient"}', 1));
select pg_temp.check_case('C10 no key: IDEMPOTENCY_KEY_REQUIRED', 'HB400 IDEMPOTENCY_KEY_REQUIRED',
  pg_temp.ehr('c10k', 12, format($s$select commercial.bill_payer_set(%L, '{"kind": "patient"}', null, null, null)$s$,
    pg_temp.v('c3b')->>'id')));
select pg_temp.check_case('C10 a replay answers the bill again with replayed, and writes nothing',
  format('ok true v%s 2', pg_temp.v('c3b')->>'version'),
  pg_temp.ehr('c2', 12, format($s$select commercial.bill_payer_set(%L, '{"kind": "hmo", "hmoId": "%s", "reference": "  NHIA/PAY/0001 "}', %s, %L, %L)$s$,
    pg_temp.v('c1')->'bill'->>'id', :'b188_hmo', pg_temp.v('c1')->'bill'->>'version', pg_temp.k('c2'), pg_temp.h('c2')))
  || ' ' || (pg_temp.v('c2')->>'replayed') || ' v' || (pg_temp.v('c2')->>'version') || ' '
  || split_part(pg_temp.payer_audits(pg_temp.v('c1')->'bill'->>'id'), ' ', 1));
select pg_temp.check_case('C10 the same key with another request: IDEMPOTENCY_KEY_REUSED', 'HB409 IDEMPOTENCY_KEY_REUSED',
  pg_temp.ehr('c10e', 12, format($s$select commercial.bill_payer_set(%L, '{"kind": "patient"}', null, %L, %L)$s$,
    pg_temp.v('c1')->'bill'->>'id', pg_temp.k('c2'), pg_temp.h('c2-other'))));
select pg_temp.check_case('C10 a void bill: BILL_VOID', 'ok HB409 BILL_VOID',
  pg_temp.walk_in('c10f', 12, :'b188_item') || ' '
  || case when pg_temp.ehr('c10f:void', 11, format($s$select commercial.bill_void(%L, 'Fictional: made in error', %s, %L, %L)$s$,
                 pg_temp.v('c10f')->'bill'->>'id', pg_temp.v('c10f')->'bill'->>'version', pg_temp.k('c10f:void'),
                 pg_temp.h('c10f:void'))) = 'ok'
          then pg_temp.set_payer('c10g', 12, 'c10f:void', '{"kind": "patient"}') else 'void refused' end);
-- A bill is void too when all its lines were taken off (0159's bill_recompute; it has no voided_at).
select pg_temp.walk_in('c10h', 12, :'b188_item') as b188_c10h \gset
select pg_temp.ehr('c10h:off', 11, format($s$select commercial.bill_line_cancel(%L, %L, 'Fictional: taken off', %s, %L, %L)$s$,
       pg_temp.v('c10h')->'bill'->>'id', pg_temp.v('c10h')->'bill'->'lines'->0->>'id',
       pg_temp.v('c10h')->'bill'->>'version', pg_temp.k('c10h:off'), pg_temp.h('c10h:off'))) as b188_c10h_off \gset
select pg_temp.set_payer('c10i', 12, 'c10h:off', format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA/PAY/0011"}',
         :'b188_hmo')) as b188_c10i \gset
select pg_temp.check_case('C10 a bill that is void because its only line was taken off: BILL_VOID',
  'ok ok void - | HB409 BILL_VOID | patient - - -',
  :'b188_c10h' || ' ' || :'b188_c10h_off' || ' ' || (select bill.status || ' ' || coalesce(bill.voided_at::text, '-') from commercial.bills bill
              where bill.id = (pg_temp.v('c10h')->'bill'->>'id')::uuid)
  || ' | ' || :'b188_c10i' || ' | ' || pg_temp.payer_columns(pg_temp.v('c10h')->'bill'->>'id'));
-- C11. POST /commercial/bills with a payer.
select count(*) as b188_bills_before from commercial.bills where facility_id = 'b1880002-0000-4000-8000-000000000001' \gset
select pg_temp.check_case('C11 a bill made with an HMO payer names it; with payer null, the patient',
  'ok hmo NHIA/PAY/0009 ok patient',
  pg_temp.walk_in('c11a', 12, :'b188_item', format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA/PAY/0009"}', :'b188_hmo'))
  || ' ' || (pg_temp.v('c11a')->'bill'->'payer'->>'kind') || ' ' || (pg_temp.v('c11a')->'bill'->'payer'->'hmo'->>'reference')
  || ' ' || pg_temp.walk_in('c11b', 12, :'b188_item', 'null') || ' ' || (pg_temp.v('c11b')->'bill'->'payer'->>'kind'));
select pg_temp.check_case('C11 a malformed payer, an inactive HMO or the referring facility refuse the bill: none made',
  'HB400 VALIDATION_FAILED {"field": "payer"} | HB404 HMO_NOT_FOUND | HB409 PAYER_NOT_REFERRED | 2',
  pg_temp.walk_in('c11c', 12, :'b188_item', '{"kind": "hmo"}') || ' | '
  || pg_temp.walk_in('c11d', 12, :'b188_item', format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA/PAY/0010"}', :'b188_hmo_inactive'))
  || ' | ' || pg_temp.walk_in('c11e', 12, :'b188_item', '{"kind": "referring_facility"}') || ' | '
  || ((select count(*) from commercial.bills where facility_id = 'b1880002-0000-4000-8000-000000000001')
      - :b188_bills_before)::text);
-- The visit's bill, made with a payer. Lines that join it later (merged) never change its payer: the same payer, or
-- none, goes on; another is refused PAYER_DIFFERS, whether or not anything is paid, and no line is added (POST
-- .../payer is the one way to change it).
create function pg_temp.visit_bill(label text, payer text default null) returns text language sql as $f$
  select pg_temp.ehr(label, 12, format('select commercial.bill_create(%L, %L, %L)',
    jsonb_build_object('source', 'visit', 'patient', jsonb_build_object('visitQueueEntryId', 'b1880007-0000-4000-8000-000000000001'),
      'lines', jsonb_build_array(jsonb_build_object('catalogueItemId', (select value->>'id' from pg_temp.b188_saved where label = 'item:lab'), 'quantity', 1)))
    || case when payer is null then '{}'::jsonb else jsonb_build_object('payer', payer::jsonb) end,
    pg_temp.k(label), pg_temp.h(label)))
$f$;
select pg_temp.check_case('C11 a visit''s bill made with an HMO payer names it, with one audit row',
  format('ok hmo Adaeze Payerone | 1 patient>hmo %s/- staff', :'b188_hmo'),
  pg_temp.visit_bill('c11f', format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA/PAY/0011"}', :'b188_hmo'))
  || ' ' || (pg_temp.v('c11f')->'bill'->'payer'->>'kind') || ' ' || (pg_temp.v('c11f')->'bill'->>'displayName')
  || ' | ' || pg_temp.payer_audits(pg_temp.v('c11f')->'bill'->>'id'));
select pg_temp.check_case('C11 more lines for the visit naming another payer, nothing paid yet: PAYER_DIFFERS, no line '
  || 'added, the payer and its audit rows as they were',
  format('HB409 PAYER_DIFFERS | 1 | hmo - %s NHIA/PAY/0011 | 1', :'b188_hmo'),
  pg_temp.visit_bill('c11u', '{"kind": "patient"}') || ' | ' || pg_temp.line_count(pg_temp.v('c11f')->'bill'->>'id')
  || ' | ' || pg_temp.payer_columns(pg_temp.v('c11f')->'bill'->>'id')
  || ' | ' || split_part(pg_temp.payer_audits(pg_temp.v('c11f')->'bill'->>'id'), ' ', 1));
select pg_temp.check_case('C11 more lines for the visit naming the same payer: merged, the payer kept, no audit row',
  'ok true hmo 2 | 1',
  pg_temp.visit_bill('c11s', format('{"kind": "hmo", "hmoId": "%s", "reference": " NHIA/PAY/0011 "}', :'b188_hmo'))
  || ' ' || (pg_temp.v('c11s')->>'merged') || ' ' || (pg_temp.v('c11s')->'bill'->'payer'->>'kind') || ' '
  || jsonb_array_length(pg_temp.v('c11s')->'bill'->'lines')
  || ' | ' || split_part(pg_temp.payer_audits(pg_temp.v('c11f')->'bill'->>'id'), ' ', 1));
select pg_temp.check_case('C11 once paid: more lines with no payer keep it; naming another is still PAYER_DIFFERS (not '
  || 'PAYER_LOCKED), no line added',
  'ok | ok true hmo 3 | HB409 PAYER_DIFFERS 3',
  pg_temp.ehr('c11f:paid', 13, format($s$select commercial.payment_record(%L, '{"method":"cash","amountKobo":500000}', %s, %L, %L)$s$,
       pg_temp.v('c11s')->'bill'->>'id', pg_temp.v('c11s')->'bill'->>'version', pg_temp.k('c11f:paid'), pg_temp.h('c11f:paid')))
  || ' | ' || pg_temp.visit_bill('c11g') || ' ' || (pg_temp.v('c11g')->>'merged') || ' '
  || (pg_temp.v('c11g')->'bill'->'payer'->>'kind') || ' ' || jsonb_array_length(pg_temp.v('c11g')->'bill'->'lines')
  || ' | ' || pg_temp.visit_bill('c11h', '{"kind": "patient"}') || ' '
  || pg_temp.line_count(pg_temp.v('c11f')->'bill'->>'id'));
-- C12. The read and the list name the payer.
select pg_temp.check_case('C12 the bill read and every item of the list name the payer',
  format('ok hmo %s | ok true', :'b188_hmo'),
  pg_temp.reread('c12', 'c11a') || ' ' || (pg_temp.v('c12')->'payer'->>'kind') || ' '
  || (pg_temp.v('c12')->'payer'->'hmo'->>'id') || ' | '
  || pg_temp.ehr('c12:list', 13, 'select commercial.bill_list(null, null, null, null, 1)') || ' '
  || (select bool_and(item ? 'payer') and count(*) > 0 from jsonb_array_elements(pg_temp.v('c12:list')->'items') item)::text);
-- C13. The runtimes: only the EHR and schema test runtimes call the command; the Pharmacy and Lab runtimes cannot.
select pg_temp.check_case('C13 the Pharmacy and Lab runtimes cannot set a payer', 'true false false false',
  has_function_privilege('hid_ehr_runtime', 'commercial.bill_payer_set(uuid,jsonb,bigint,text,text)', 'EXECUTE')::text
  || ' ' || has_function_privilege('hid_pharmacy_runtime', 'commercial.bill_payer_set(uuid,jsonb,bigint,text,text)', 'EXECUTE')::text
  || ' ' || has_function_privilege('hid_lab_runtime', 'commercial.bill_payer_set(uuid,jsonb,bigint,text,text)', 'EXECUTE')::text
  || ' ' || has_function_privilege('hid_ehr_runtime', 'commercial.bill_payer_put(uuid,jsonb,uuid,boolean)', 'EXECUTE')::text);

-- D. The file as written. Back to the state before 0183 for this transaction with the header's undo, as the owner of
-- schema commercial; then the preconditions, the apply and the re-runs. Rolled back.
-- Every outcome of D1-D3 is noted in the psql variable b188_d (a savepoint's rollback would take rows of a table with
-- it) and recorded after the rollback of file_runs.
create function pg_temp.note(notes text, case_name text, expected text, actual text) returns text language sql immutable
as $f$
  select (coalesce(nullif(notes, ''), '[]')::jsonb
          || jsonb_build_array(jsonb_build_array(case_name, expected, coalesce(actual, '(null)'))))::text
$f$;
-- Every commercial table's rows (bills' without the payer columns), by md5, as the suite's role reads them (a
-- superuser, or the owner at no facility, which then reads none: the rows' part is then empty both times).
create function pg_temp.commercial_rows() returns text language plpgsql stable as $f$
declare
  relation record;
  digest text;
  answer text := '';
begin
  for relation in select relname from pg_class where relnamespace = 'commercial'::regnamespace and relkind = 'r'
                   order by relname loop
    execute format('select coalesce(md5(string_agg((to_jsonb(row_value) - %L - %L - %L - %L)::text, E''\n'' '
      || 'order by (to_jsonb(row_value) - %L - %L - %L - %L)::text collate "C")), ''none'') from commercial.%I row_value',
      'payer_kind', 'payer_facility_id', 'payer_hmo_id', 'payer_hmo_reference',
      'payer_kind', 'payer_facility_id', 'payer_hmo_id', 'payer_hmo_reference', relation.relname) into digest;
    answer := answer || relation.relname || '=' || digest || ' ';
  end loop;
  return answer;
end
$f$;
-- The rest of schema commercial, independent of the file's own helper: each table's definition (columns but the
-- payer ones, constraints but the payer ones, indexes, triggers, policies, row security, ACL) and its rows (bills'
-- without the payer columns), and every function but the four 0183 makes or replaces (body, settings, owner, ACL).
create function pg_temp.commercial_rest() returns text language sql stable as $f$
  select md5(concat_ws(E'\n',
    (select string_agg(format('%s %s %s %s %s', relation.relname, relation.relkind, relation.relacl,
              relation.relrowsecurity, relation.relforcerowsecurity), E'\n' order by relation.relname)
       from pg_class relation where relation.relnamespace = 'commercial'::regnamespace),
    (select string_agg(format('%s.%s %s %s %s', attribute.attrelid::regclass, attribute.attname,
              format_type(attribute.atttypid, attribute.atttypmod), attribute.attnotnull,
              pg_get_expr(default_row.adbin, default_row.adrelid)), E'\n' order by attribute.attrelid::regclass::text,
              attribute.attnum)
       from pg_attribute attribute join pg_class relation on relation.oid = attribute.attrelid
       left join pg_attrdef default_row on default_row.adrelid = attribute.attrelid and default_row.adnum = attribute.attnum
      where relation.relnamespace = 'commercial'::regnamespace and attribute.attnum > 0 and not attribute.attisdropped
        and attribute.attname not like 'payer\_%'),
    (select string_agg(format('%s %s', constraint_row.conname, pg_get_constraintdef(constraint_row.oid)), E'\n'
              order by constraint_row.conrelid::regclass::text, constraint_row.conname)
       from pg_constraint constraint_row
      where constraint_row.connamespace = 'commercial'::regnamespace and constraint_row.conname not like 'bills\_payer\_%'),
    (select string_agg(pg_get_indexdef(index_row.indexrelid), E'\n' order by index_row.indexrelid::regclass::text)
       from pg_index index_row join pg_class relation on relation.oid = index_row.indrelid
      where relation.relnamespace = 'commercial'::regnamespace),
    (select string_agg(pg_get_triggerdef(trigger_row.oid), E'\n' order by trigger_row.tgrelid::regclass::text,
              trigger_row.tgname)
       from pg_trigger trigger_row join pg_class relation on relation.oid = trigger_row.tgrelid
      where relation.relnamespace = 'commercial'::regnamespace and not trigger_row.tgisinternal),
    (select string_agg(format('%s %s %s %s', policy_row.polrelid::regclass, policy_row.polname,
              pg_get_expr(policy_row.polqual, policy_row.polrelid), pg_get_expr(policy_row.polwithcheck, policy_row.polrelid)),
              E'\n' order by policy_row.polrelid::regclass::text, policy_row.polname)
       from pg_policy policy_row join pg_class relation on relation.oid = policy_row.polrelid
      where relation.relnamespace = 'commercial'::regnamespace),
    (select string_agg(format('%s %s %s %s %s %s %s', proc.oid::regprocedure, md5(proc.prosrc), proc.provolatile,
              proc.prosecdef, proc.proconfig, proc.proowner::regrole, proc.proacl), E'\n' order by proc.oid::regprocedure::text)
       from pg_proc proc
      where proc.pronamespace = 'commercial'::regnamespace
        and proc.oid::regprocedure::text not in ('commercial.bill_json(uuid)', 'commercial.bill_create(jsonb,text,text)',
          'commercial.bill_payer_put(uuid,jsonb,uuid,boolean)', 'commercial.bill_payer_set(uuid,jsonb,bigint,text,text)')),
    pg_temp.commercial_rows()))
$f$;
\set b188_d '[]'
savepoint file_runs;
-- Another facility's bill that its own HMO pays: the undo's copy holds every facility's payers. And the payers named so
-- far, as the undo must keep them.
select pg_temp.walk_in('d:other', 32, :'b188_item_other', format('{"kind": "hmo", "hmoId": "%s", "reference": "OTHER/PAY/01"}',
         :'b188_hmo_other')) as b188_other_made \gset
create function pg_temp.named_payers() returns text language sql volatile as $f$
  select string_agg(concat_ws(' ', id, facility_id, payer_kind, payer_facility_id, payer_hmo_id, payer_hmo_reference), ', '
                    order by id) from commercial.bills where payer_kind <> 'patient'
$f$;
select pg_temp.named_payers() as b188_named \gset
savepoint undo;
set local role :"b188_owner";
-- Where the undo fails (a database without 0183), the cases below say so; the suite goes on.
\set ON_ERROR_STOP off
-- The header's undo, word for word (dry-run-attempts.test.mjs compares them):
lock table commercial.bills in access exclusive mode nowait;
lock table identity.facilities, commercial.facility_hmos in access exclusive mode nowait;
lock table commercial.bill_lines, commercial.payments, commercial.hmo_covers, identity.patients, ehr.visit_queue
  in access share mode nowait;
do $undo0183$
declare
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
  -- The payers that are not the patient, kept so that the runbook ("Before 0183") can put them back: no other table holds
  -- the HMO's reference. The bills' forced row security would hide them from their owner here.
  alter table commercial.bills no force row level security;
  create table commercial.bill_payers_before_undo_0183 as
    select bill.id as bill_id, bill.facility_id, bill.payer_kind, bill.payer_facility_id, bill.payer_hmo_id,
           bill.payer_hmo_reference, clock_timestamp() as copied_at
      from commercial.bills bill where bill.payer_kind <> 'patient';
  alter table commercial.bills force row level security;
  execute replace(pg_get_functiondef('commercial.bill_json(uuid)'::regprocedure), json_fragment, '');
  execute replace(pg_get_functiondef('commercial.bill_create(jsonb,text,text)'::regprocedure), create_fragment, '');
  if (select md5(prosrc) from pg_proc where oid = 'commercial.bill_json(uuid)'::regprocedure)
       is distinct from '46b9c6cb4f4bb67c4cfdae60ac6b0786'
     or (select md5(prosrc) from pg_proc where oid = 'commercial.bill_create(jsonb,text,text)'::regprocedure)
       is distinct from '665dc20070909425d73c65a2825e46b2' then
    raise exception using errcode = '55000', message = 'undo 0183: a body is not as 0159 made it; nothing changed';
  end if;
  drop function commercial.bill_payer_set(uuid, jsonb, bigint, text, text);
  drop function commercial.bill_payer_put(uuid, jsonb, uuid, boolean);
  alter table commercial.bills drop column payer_kind, drop column payer_facility_id, drop column payer_hmo_id,
    drop column payer_hmo_reference;
end
$undo0183$;
-- The end of the header's undo.
\set ON_ERROR_STOP on
\if :ERROR
rollback to savepoint undo;
\endif
reset role;
select pg_temp.made() as b188_made_undone,
       (select count(*) from pg_constraint where conrelid = 'commercial.bills'::regclass
                                             and conname like 'bills\_payer\_%') as b188_undone_constraints,
       (select count(*) from commercial.bills where facility_id = 'b1880002-0000-4000-8000-000000000001')
         = :b188_bills_before + 3 as b188_undone_bills_kept \gset
select pg_temp.ehr('undone:read', 12, format('select commercial.bill_get(%L)', pg_temp.v('c11a')->'bill'->>'id'))
  || ' ' || coalesce((pg_temp.v('undone:read') ? 'payer')::text, 'no answer') as b188_undone_read \gset
select pg_temp.note(:'b188_d', 'D1 the undo gives back 0159''s two bodies, drops the two functions, the columns and their '
  || 'constraints, and keeps every bill', :'b188_before' || ' | 0 | t',
  :'b188_made_undone' || ' | ' || :'b188_undone_constraints' || ' | ' || :'b188_undone_bills_kept') as b188_d \gset
select pg_temp.note(:'b188_d', 'D1 after the undo a bill answers without a payer, as before 0183', 'ok false',
  :'b188_undone_read') as b188_d \gset
-- The undo's copy of the payers, as the suite's role (a superuser) reads it: none when the undo made none.
create function pg_temp.kept_payers() returns text language plpgsql volatile as $f$
declare
  answer text;
begin
  if to_regclass('commercial.bill_payers_before_undo_0183') is null then return 'no copy'; end if;
  execute $q$select coalesce(string_agg(concat_ws(' ', bill_id, facility_id, payer_kind, payer_facility_id, payer_hmo_id,
    payer_hmo_reference), ', ' order by bill_id), 'empty') from commercial.bill_payers_before_undo_0183$q$ into answer;
  return answer;
end
$f$;
select pg_temp.note(:'b188_d', 'D1 the undo keeps every payer that is not the patient, of every facility, with the HMO''s '
  || 'reference', 'ok true true true | ' || :'b188_named',
  :'b188_other_made' || ' ' || (:'b188_named' like '%NHIA/PAY/0009%') || ' ' || (:'b188_named' like '%OTHER/PAY/01%') || ' '
  || (:'b188_named' like '%referring_facility%') || ' | ' || pg_temp.kept_payers()) as b188_d \gset
select pg_temp.note(:'b188_d', 'D1 the copy is the schema owner''s with no grant to anyone, and the bills'' row security is '
  || 'forced again', 'true no grant true true',
  coalesce((select (relation.relowner = namespace.nspowner)::text || ' ' || coalesce(relation.relacl::text, 'no grant')
              from pg_class relation join pg_namespace namespace on namespace.oid = relation.relnamespace
             where relation.oid = to_regclass('commercial.bill_payers_before_undo_0183')), 'no copy')
  || (select format(' %s %s', case when relrowsecurity then 'true' else 'false' end,
                    case when relforcerowsecurity then 'true' else 'false' end)
        from pg_class where oid = 'commercial.bills'::regclass)) as b188_d \gset
-- The state before 0183, kept for D3's comparison, and a bill made before it (an anonymous lab bill, paid).
select pg_temp.walk_in('d:before', 12, :'b188_item') || ' '
       || pg_temp.ehr('d:before:paid', 13, format($s$select commercial.payment_record(%L, '{"method":"cash","amountKobo":500000}', %s, %L, %L)$s$,
            pg_temp.v('d:before')->'bill'->>'id', pg_temp.v('d:before')->'bill'->>'version', pg_temp.k('d:before:paid'),
            pg_temp.h('d:before:paid'))) as b188_made_before \gset
select pg_temp.commercial_rest() as b188_rest_before, pg_relation_filenode('commercial.bills') as b188_file_before,
       (select count(*) from commercial.bills) as b188_bills_all_before \gset

-- D2. Each precondition changed in its own savepoint ("tamper"): 0183, run as the owner, refuses with its own words.
-- The run is rolled back with the change, so the state after each is the undone one.
\set tamper 'savepoint tamper;'
\set run_as_owner 'set local role :"b188_owner";'
\set refused 'rollback to savepoint tamper; select pg_temp.note(:''b188_d'', :''b188_name'', :''b188_expected'' || '' | '' || :''b188_before'', :''LAST_ERROR_SQLSTATE'' || '' '' || :''LAST_ERROR_MESSAGE'' || '' | '' || pg_temp.made()) as b188_d \\gset'
\set b188_name 'D2 bill_json not 0159''s'
\set b188_expected '55000 0183: these functions are not the ones this file replaces or relies on: commercial.bill_json(uuid); nothing applied'
:tamper
do $t$ begin execute replace(pg_get_functiondef('commercial.bill_json(uuid)'::regprocedure), '''handedOverAt'', bill.handed_over_at,', '''handedOverAt'',  bill.handed_over_at,'); end $t$;
:run_as_owner
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b188_name 'D2 bill_create not 0159''s'
\set b188_expected '55000 0183: these functions are not the ones this file replaces or relies on: commercial.bill_create(jsonb,text,text); nothing applied'
:tamper
do $t$ begin execute replace(pg_get_functiondef('commercial.bill_create(jsonb,text,text)'::regprocedure), 'merged boolean := false;', 'merged boolean := false; '); end $t$;
:run_as_owner
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b188_name 'D2 caller and receipt not 0158''s and 0160''s'
\set b188_expected '55000 0183: these functions are not the ones this file replaces or relies on: commercial.caller(text), commercial.receipt(uuid,uuid); nothing applied'
:tamper
do $t$ begin
  execute replace(pg_get_functiondef('commercial.caller(text)'::regprocedure), 'actor_organization uuid;', 'actor_organization uuid; ');
  execute replace(pg_get_functiondef('commercial.receipt(uuid,uuid)'::regprocedure), '''bill'', commercial.bill_json(bill.id),', '''bill'', commercial.bill_json(bill.id) ,');
end $t$;
:run_as_owner
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b188_name 'D2 the list, the read, the lock, the key and the audit not as made'
\set b188_expected '55000 0183: these functions are not the ones this file replaces or relies on: commercial.audit(text,text,text,text,uuid,jsonb,text), commercial.bill_get(uuid), commercial.bill_list(text,text,text,date,integer), commercial.bill_lock(uuid,uuid,bigint), commercial.command_record(text,text,text,uuid), commercial.command_replay(text,text,text), commercial.staff_source(uuid); nothing applied'
:tamper
do $t$
declare
  signature text;
begin
  foreach signature in array array['commercial.audit(text,text,text,text,uuid,jsonb,text)', 'commercial.bill_get(uuid)',
      'commercial.bill_list(text,text,text,date,integer)', 'commercial.bill_lock(uuid,uuid,bigint)',
      'commercial.command_record(text,text,text,uuid)', 'commercial.command_replay(text,text,text)',
      'commercial.staff_source(uuid)'] loop
    execute regexp_replace(pg_get_functiondef(signature::regprocedure), '\$function\$\s*$', E'\n$function$');
  end loop;
end $t$;
:run_as_owner
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b188_name 'D2 bill_create not SECURITY DEFINER'
\set b188_expected '55000 0183: commercial.bill_json or commercial.bill_create is not owned or set as 0159 made them; nothing applied'
:tamper
alter function commercial.bill_create(jsonb, text, text) security invoker;
:run_as_owner
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b188_name 'D2 bill_json''s search_path changed'
:tamper
alter function commercial.bill_json(uuid) set search_path = pg_catalog, public, pg_temp;
:run_as_owner
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b188_name 'D2 bill_json granted to the EHR runtime'
\set b188_expected '55000 0183: commercial.bill_json or commercial.bill_create is granted to another role than 0159 and runtime-grants.sql grant it; nothing applied'
:tamper
grant execute on function commercial.bill_json(uuid) to hid_ehr_runtime;
:run_as_owner
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b188_name 'D2 bill_create executable by PUBLIC'
:tamper
grant execute on function commercial.bill_create(jsonb, text, text) to public;
:run_as_owner
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b188_name 'D2 0086''s order routes missing'
\set b188_expected '55000 0183: 0086, 0158, 0159 and 0160 must be applied first; nothing applied'
:tamper
alter table ehr.order_routes rename to order_routes_set_aside;
:run_as_owner
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b188_name 'D2 0159''s bills missing'
\set b188_expected '55000 0183: 0158 and 0159 must be applied first; nothing applied'
:tamper
alter table commercial.bills rename to bills_set_aside;
:run_as_owner
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
select format('55000 0183: the bills, HMOs, facilities or order routes are not as 0086, 0158 and 0159 made them, or %s '
  || '(the owner of schema commercial) may not read the facilities and order routes or reference the facilities; '
  || 'nothing applied', :'b188_owner') as b188_expected \gset
\set b188_name 'D2 the route''s work item not a uuid'
:tamper
alter table ehr.order_routes rename column lab_work_item_id to lab_work_item_ref;
alter table ehr.order_routes add column lab_work_item_id text;
:run_as_owner
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b188_name 'D2 the HMOs without their unique (id, facility_id)'
:tamper
alter table commercial.facility_hmos drop constraint facility_hmos_id_facility_id_key cascade;
:run_as_owner
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
-- A superuser owner may read anything, so there the run applies (and is rolled back).
select case when :'b188_owner_super' then '00000 applied' else :'b188_expected' end as b188_expected \gset
\set b188_name 'D2 the owner may not read the order routes'
:tamper
revoke select on ehr.order_routes from public, :"b188_owner";
:run_as_owner
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
-- This session's own role, where it is not the owner (where it is, the run applies and is rolled back).
select case when :'b188_owner_is_session' then '00000 applied'
            else format('42501 0183: apply 0183 as %s, the owner of schema commercial and of commercial.bills (the role '
              || 'that applied 0157-0162), not %s; nothing applied', :'b188_owner', session_user) end as b188_expected \gset
\set b188_name 'D2 the applier is not the owner of schema commercial'
:tamper
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b188_name 'D2 half state: a payer column alone'
\set b188_expected '55000 0183: a payer column, constraint or function, or a body as 0183 leaves it, is there, but not all of 0183 (the payer columns of commercial.bills; the constraints (bills_payer_ck, bills_payer_facility_fk, bills_payer_hmo_fk); the functions (commercial.bill_create(jsonb,text,text), commercial.bill_json(uuid), commercial.bill_payer_put(uuid,jsonb,uuid,boolean), commercial.bill_payer_set(uuid,jsonb,bigint,text,text)); the new functions'' signatures); not in the reviewed state; nothing applied'
:tamper
:run_as_owner
alter table commercial.bills add column payer_kind text;
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b188_name 'D2 half state: another commercial.bill_payer_put alone (PUBLIC may execute it, as CREATE leaves it)'
\set b188_expected '55000 0183: a payer column, constraint or function, or a body as 0183 leaves it, is there, but not all of 0183 (the payer columns of commercial.bills; the constraints (bills_payer_ck, bills_payer_facility_fk, bills_payer_hmo_fk); the functions (commercial.bill_create(jsonb,text,text), commercial.bill_json(uuid), commercial.bill_payer_put(uuid,jsonb,uuid,boolean), commercial.bill_payer_set(uuid,jsonb,bigint,text,text)); the new functions'' signatures; the grants (commercial.bill_payer_put(uuid,jsonb,uuid,boolean))); not in the reviewed state; nothing applied'
:tamper
:run_as_owner
create function commercial.bill_payer_put(requested_bill uuid, requested_payer jsonb, member_value uuid,
  merging boolean) returns void
  language sql set search_path = pg_catalog, pg_temp as $$ select $$;
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
\set b188_name 'D2 half state: 0183 applied, then bill_json put back alone'
\set b188_expected '55000 0183: a payer column, constraint or function, or a body as 0183 leaves it, is there, but not all of 0183 (the functions (commercial.bill_json(uuid))); not in the reviewed state; nothing applied'
:tamper
:run_as_owner
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP off
\set QUIET off
do $t$ begin execute replace(pg_get_functiondef('commercial.bill_json(uuid)'::regprocedure), $fragment$'payer', jsonb_build_object('kind', bill.payer_kind,
      'facility', (select jsonb_build_object('id', payer_facility.id, 'name', payer_facility.name)
                     from identity.facilities payer_facility where payer_facility.id = bill.payer_facility_id),
      'hmo', (select jsonb_build_object('id', payer_hmo.id, 'name', payer_hmo.name, 'reference', bill.payer_hmo_reference)
                from commercial.facility_hmos payer_hmo where payer_hmo.id = bill.payer_hmo_id)),
    $fragment$, ''); end $t$;
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
reset role;
-- What the file must never do while it runs, each made to happen by an event trigger (which needs a superuser, as the
-- rehearsal's session is; elsewhere the cases say they did not run): a bill written, the table rewritten, another
-- commercial function changed. Every precondition holds and steps 2-4 run; step 5's post-checks refuse, nothing applied.
select rolsuper as b188_session_super from pg_roles where rolname = session_user \gset
\if :b188_session_super
create function public.b188_while_it_runs() returns event_trigger language plpgsql security definer
  set search_path = pg_catalog, pg_temp as $f$
begin
  if current_setting('b188.inside', true) = 'yes' then
    return;
  end if;
  perform set_config('b188.inside', 'yes', true);
  if current_setting('b188.what', true) = 'write' then
    update commercial.bills set updated_at = updated_at where id = (pg_temp.v('d:before')->'bill'->>'id')::uuid;
  elsif current_setting('b188.what', true) = 'rewrite' then
    alter table commercial.bills alter column payer_hmo_reference type text using payer_hmo_reference || '';
  elsif current_setting('b188.what', true) = 'other' then
    alter function commercial.member_name(uuid) set search_path = pg_catalog, public, pg_temp;
  end if;
  perform set_config('b188.inside', '', true);
end
$f$;
create event trigger b188_while_it_runs on ddl_command_end when tag in ('ALTER TABLE')
  execute function public.b188_while_it_runs();
\set b188_name 'D2 a bill written while it runs'
\set b188_expected '55000 0183: commercial.bills was rewritten or a bill written; it must be neither'
:tamper
select set_config('b188.what', 'write', true) as what \gset
:run_as_owner
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
reset role;
\set b188_name 'D2 commercial.bills rewritten while it runs'
:tamper
select set_config('b188.what', 'rewrite', true) as what \gset
:run_as_owner
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
reset role;
\set b188_name 'D2 another commercial function changed while it runs'
\set b188_expected '55000 0183: something else in schema commercial changed'
:tamper
select set_config('b188.what', 'other', true) as what \gset
:run_as_owner
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
:refused
reset role;
drop event trigger b188_while_it_runs;
drop function public.b188_while_it_runs();
\else
\echo '0183 suite: this session is not a superuser, so the event triggers of the three "while it runs" cases are not made'
select pg_temp.note(:'b188_d', 'D2 ' || what, 'not run: no superuser', 'not run: no superuser') as b188_d
  from (values ('a bill written while it runs'), ('commercial.bills rewritten while it runs'),
               ('another commercial function changed while it runs')) cases(what) \gset
\endif

-- D3. With every precondition met it applies on a table with rows: every bill made before reads the patient (the
-- HMO payers named in C are gone with the undo's columns), the table keeps its file, and nothing else in schema
-- commercial changed.
savepoint apply;
set local role :"b188_owner";
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
\if :ERROR
rollback to savepoint apply;
\endif
reset role;
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' || ' | ' || pg_temp.made() as b188_applied \gset
select pg_temp.note(:'b188_d', 'D3 0183 as written applies on 0159''s bodies', '00000 applied | ' || :'b188_after',
  :'b188_applied') as b188_d \gset
select pg_temp.note(:'b188_d', 'D3 every bill made before reads the patient, and none was written or rewritten',
  format('%s patient | file %s | stored default {patient}', :b188_bills_all_before, :b188_file_before),
  (select count(*) || ' ' || string_agg(distinct payer_kind, ',') from commercial.bills where payer_hmo_id is null
     and payer_facility_id is null and payer_hmo_reference is null)
  || ' | file ' || pg_relation_filenode('commercial.bills')
  || ' | stored default ' || (select attmissingval::text from pg_attribute
                               where attrelid = 'commercial.bills'::regclass and attname = 'payer_kind')) as b188_d \gset
select pg_temp.note(:'b188_d', 'D3 nothing else in schema commercial changed (its tables'' definitions and rows, every '
  || 'other function)', :'b188_rest_before', pg_temp.commercial_rest()) as b188_d \gset
select pg_temp.note(:'b188_d', 'D3 the bill made and paid before 0183 reads the patient, and its payer is locked',
  'ok patient | HB409 PAYER_LOCKED',
  pg_temp.reread('d:after', 'd:before') || ' ' || (pg_temp.v('d:after')->'payer'->>'kind') || ' | '
  || pg_temp.set_payer('d:after:set', 12, 'd:after', format('{"kind": "hmo", "hmoId": "%s", "reference": "NHIA/PAY/0012"}', :'b188_hmo')))
  as b188_d \gset
-- The runbook's way to put the payers back from the undo's copy: one bill took a payment since the undo (its receipt
-- names the patient), so it stays in the copy; every other payer is back as it was, with an audit row by the system.
select pg_temp.ehr('d:late', 13, format($s$select commercial.payment_record(%L, '{"method":"cash","amountKobo":100000}', null, %L, %L)$s$,
         pg_temp.v('c11a')->'bill'->>'id', pg_temp.k('d:late'), pg_temp.h('d:late'))) as b188_late \gset
select set_config('app.facility_id', '', true) as nowhere \gset
-- The block is kept in a variable, so that both runs below use the same text.
select $b188$
-- The runbook's put-back, word for word (dry-run-attempts.test.mjs compares them):
do $payers$
declare
  kept record;
  patient_value uuid;
  back integer := 0;
begin
  for kept in select * from commercial.bill_payers_before_undo_0183 order by facility_id, bill_id loop
    -- The bills and payments show their owner one facility at a time.
    perform set_config('app.facility_id', kept.facility_id::text, true);
    -- A payment under way holds the bill: wait for it, so that the next statement sees it.
    perform 1 from commercial.bills bill where bill.id = kept.bill_id for update;
    if not found then
      raise exception 'payers: % cannot see bill %: run this as the owner of schema commercial; nothing changed', current_user, kept.bill_id;
    end if;
    update commercial.bills bill
       set payer_kind = kept.payer_kind, payer_facility_id = kept.payer_facility_id, payer_hmo_id = kept.payer_hmo_id,
           payer_hmo_reference = kept.payer_hmo_reference, row_version = bill.row_version + 1, updated_at = clock_timestamp()
     where bill.id = kept.bill_id and bill.payer_kind = 'patient'
       and not exists (select 1 from commercial.payments payment
                        where payment.bill_id = bill.id and payment.received_at > kept.copied_at)
    returning bill.patient_id into patient_value;
    if found then
      perform commercial.audit('commercial.bill.payer-set', 'success', 'bill', kept.bill_id::text, patient_value,
        jsonb_build_object('from', 'patient', 'to', kept.payer_kind, 'payerFacilityId', kept.payer_facility_id,
          'hmoId', kept.payer_hmo_id, 'by', 'system'), 'hid-billing');
      delete from commercial.bill_payers_before_undo_0183 copy where copy.bill_id = kept.bill_id;
      back := back + 1;
    end if;
  end loop;
  raise notice 'payers: % put back, % left in the copy', back, (select count(*) from commercial.bill_payers_before_undo_0183);
end
$payers$;
-- The end of the runbook's put-back.
$b188$ as b188_put_back \gset
-- A role that is only a member of the owner role: the bills' row security names the owner itself, so the member reads the
-- copy but sees no bill, and the block says so at the first one instead of ending with nothing put back. That nothing
-- changes when this happens in a transaction of its own is in scripts/billing-payer-one-transaction.test.mjs.
\set b188_name 'D3 a role that is only a member of the owner role sees no bill, and the put-back refuses at the first one'
\if :b188_session_super
select format('P0001 payers: b188_member cannot see bill %s: run this as the owner of schema commercial; nothing changed',
              kept.bill_id) as b188_expected
  from commercial.bill_payers_before_undo_0183 kept order by kept.facility_id, kept.bill_id limit 1 \gset
savepoint as_member;
create role b188_member in role :"b188_owner";
set local role b188_member;
\set LAST_ERROR_SQLSTATE 00000
\set LAST_ERROR_MESSAGE 'ran to its end'
\set ON_ERROR_STOP off
:b188_put_back
\set ON_ERROR_STOP on
rollback to savepoint as_member;
select pg_temp.note(:'b188_d', :'b188_name', :'b188_expected', :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE')
  as b188_d \gset
\else
select pg_temp.note(:'b188_d', :'b188_name', 'not run: no superuser', 'not run: no superuser') as b188_d \gset
\endif
savepoint put_back;
set local role :"b188_owner";
\set ON_ERROR_STOP off
:b188_put_back
\set ON_ERROR_STOP on
\if :ERROR
rollback to savepoint put_back;
\endif
reset role;
select pg_temp.note(:'b188_d', 'D3 the runbook puts every payer back from the copy, but for the bill paid since the undo, '
  || 'which stays in the copy',
  'ok true | true',
  :'b188_late' || ' ' || (pg_temp.named_payers() = (select string_agg(named, ', ' order by named)
     from unnest(string_to_array(:'b188_named', ', ')) named where named not like (pg_temp.v('c11a')->'bill'->>'id') || ' %'))
  || ' | ' || (pg_temp.kept_payers() = (select named from unnest(string_to_array(:'b188_named', ', ')) named
                                          where named like (pg_temp.v('c11a')->'bill'->>'id') || ' %'))) as b188_d \gset
select pg_temp.note(:'b188_d', 'D3 the other facility''s bill reads its HMO and reference again, with one audit row by the '
  || 'system', 'ok hmo OTHER/PAY/01 | system',
  pg_temp.ehr('d:other:after', 32, format('select commercial.bill_get(%L)', pg_temp.v('d:other')->'bill'->>'id')) || ' '
  || (pg_temp.v('d:other:after')->'payer'->>'kind') || ' ' || coalesce(pg_temp.v('d:other:after')->'payer'->'hmo'->>'reference', '-')
  || ' | ' || coalesce((select event_row.actor_type from audit.events event_row
                         where event_row.action = 'commercial.bill.payer-set'
                           and event_row.resource_id = pg_temp.v('d:other')->'bill'->>'id'
                         order by event_row.sequence_id desc limit 1), 'none')) as b188_d \gset
-- D4. A second run, and a run after a change to what it made.
savepoint second;
set local role :"b188_owner";
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint second;
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' as b188_second \gset
savepoint changed;
select pg_temp.outcome('grant execute on function commercial.bill_payer_put(uuid, jsonb, uuid, boolean) to hid_ehr_runtime')
  as granted \gset
set local role :"b188_owner";
\set ON_ERROR_STOP off
:run0183
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint changed;
select :'LAST_ERROR_SQLSTATE' || ' ' || :'LAST_ERROR_MESSAGE' as b188_changed \gset
rollback to savepoint file_runs;
insert into pg_temp.b188_outcomes (name, expected, actual)
select noted->>0, noted->>1, noted->>2 from jsonb_array_elements(:'b188_d'::jsonb) with ordinality listed(noted, n) order by n;
select pg_temp.check_case('D4 a second run answers already applied', '55000 0183: already applied', :'b188_second');
select pg_temp.check_case('D4 a run after the helper is granted to a runtime: not in the reviewed state',
  '55000 0183: a payer column, constraint or function, or a body as 0183 leaves it, is there, but not all of 0183 (the '
  || 'grants (commercial.bill_payer_put(uuid,jsonb,uuid,boolean))); not in the reviewed state; nothing applied', :'b188_changed');
select pg_temp.check_case('D the state after the rolled-back runs is the migrated one', :'b188_after', pg_temp.made());

-- The report.
do $report$
declare
  failed text;
  total integer;
begin
  select count(*) into total from pg_temp.b188_outcomes;
  select string_agg(format(E'  %s\n    expected [%s]\n    got      [%s]', name, expected, actual), E'\n' order by seq)
    into failed from pg_temp.b188_outcomes where expected is distinct from actual;
  if failed is not null then
    raise exception E'0183 billing payer suite: % of % cases failed:\n%',
      (select count(*) from pg_temp.b188_outcomes where expected is distinct from actual), total, failed;
  end if;
  raise notice '0183 billing payer suite: all % cases passed', total;
end
$report$;

rollback;

-- Rolled back, the fixtures and commands still leave dead rows in small tables, past autovacuum's threshold; autovacuum
-- would then take SHARE UPDATE EXCLUSIVE on them while a later suite runs a migration file as written, whose NOWAIT
-- lock step refuses at once when its transaction already holds strong locks (as the 0181 suite says). So they are
-- vacuumed here, in this session (a role that may not vacuum a table gets a warning and goes on).
vacuum auth.accounts, auth.account_roles, identity.staff, identity.staff_facility_memberships, identity.organizations,
  identity.facilities, identity.purpose_of_use_codes, identity.patients, ehr.visit_queue, ehr.order_routes, audit.events,
  commercial.payment_settings, commercial.facility_hmos, commercial.tills, commercial.catalogue_items,
  commercial.catalogue_item_prices, commercial.catalogue_events, commercial.commands, commercial.number_counters,
  commercial.till_days, commercial.bills, commercial.bill_lines, commercial.bill_events, commercial.payments,
  commercial.hmo_covers;

\if :b188_dblink_create
\if :b188_dblink_available
drop extension dblink;
\endif
\endif
