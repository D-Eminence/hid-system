\set ON_ERROR_STOP on
-- 0182 "Discussed with the patient" (the clinical owner's design note on
-- hid-system#258, 7214807340; a port of #177's 0107, f11044c6, whose suite
-- this extends). Rollback-only, apart from the dblink extension below and
-- A6's own fixtures, which another session commits and deletes again.
-- Fictional data only: uuid prefix c179, .invalid addresses.
--
-- A. The migration (0182 run as written, psql \ir, as the runner runs it
--    inside its transaction, as the tables' owner):
--    1. as the runner left it: the eight functions, the event table (row-level
--       security forced, no privilege), its two policies by name, command,
--       roles, permissive flag, USING and WITH CHECK apart, its trigger in
--       0152's form, the owner's policy on lab.work_items in full (0145's
--       owner-relative form, for PUBLIC: no step after an ownership
--       transfer, section 9), its
--       foreign keys (the one to identity.patients kept: ID-8b's "kept"),
--       EXECUTE for the Lab and schema test runtimes only, lab.result.discuss
--       for doctor and clinician only, 0182's three audit rows; 0166's two
--       pair CHECKs by definition and the four code columns nullable; who
--       wrote a row (the addendum 7311399070): actor_kind text not null
--       default 'staff', the three actor ids nullable, the actor CHECK by
--       its printed definition; and no runtime path that can write a system
--       row (every function body in the database that names the table, the
--       two that write it writing 'staff'; no runtime role may insert, and
--       none is a MEMBER of the owner, with or without INHERIT, so none may
--       SET ROLE to it);
--    2. the header's removal (before 0166's undo): with no event recorded it
--       takes 0182 out whole (policy, functions, table, role rows,
--       permission, ledger row) and 0166's step 0a no longer stops on 0182;
--       0182 then applies again, as written; step 0a finds the file by how
--       its name ends, so the ledger row renumbered 0183 is refused too;
--       and each of the header's two
--       blocks takes every lock it needs first, NOWAIT: while another
--       session reads identity.patients the removal refuses at once (A2b),
--       and while one holds it the undo does (A2c), nothing changed; while
--       another session holds the runner's ledger, as a runner plan or dry
--       run does, the removal refuses at once too (A2d); each under the
--       runner's 5-second lock_timeout, so a block that waits fails its
--       case instead of holding the suite;
--    3. pg_locks before commit against the header's Locks paragraph: every
--       table 0182 locks, at the strongest mode held, and nothing else; run
--       with jit on and with jit off, the runner's setting is the same after
--       it (A3b);
--    4. the preconditions refuse, nothing applied: 0166's pair CHECK gone or
--       printed otherwise, a code column NOT NULL again, the encounter's
--       imported_paper_records nullable, a pinned body replaced, a row of
--       lab.result.discuss (inactive) already there, a doctor code
--       missing, a runtime role that may SET ROLE to the owner without
--       inheriting it (A4j: pg_has_role's USAGE misses it, MEMBER does not);
--       a code another file adds to both roles passes (the tolerant
--       check), and the roles' codes after are theirs before plus
--       lab.result.discuss; a second run answers "0182: already applied";
--    5. the busy refusal while this transaction holds an earlier file's
--       locks (dblink holds lab.accessions): at once, "... so it does not
--       wait ...", the runner's busy refusal; and the same while another
--       session holds identity.organizations, which only the audit rows'
--       foreign key checks open (A5b). This transaction always holds strong
--       locks, so the 5-second path runs 0182's lock step (word for word, as
--       a function) in a fresh session that holds nothing, while another
--       session reads lab.work_items: it tries every 100 ms and refuses
--       after about 5 seconds, "... stayed busy for 5 seconds ...", holding
--       nothing after (A5c);
--    6. a duplicate sent while the first is in flight (another session has
--       marked and holds the version's advisory lock, uncommitted) waits for
--       that lock and answers the first's event, replayed (A6). Both
--       sessions must see the same rows, so this case alone commits its own
--       fixtures (ids c17e..., from a third session) and deletes them after,
--       and before, should a run have stopped in between.
-- B. The data path (#177's suite, sections 3-9b, and the note's changes):
--    the patient gate, finished visits only (D-F), with Imported paper
--    records visits, signed and unsigned, never finished (also under a
--    NOSUPERUSER NOBYPASSRLS owner, and finished under #177's predicate, so
--    the change is what keeps them out); a name-only "Retroviral screening"
--    result (0166) listed with its codes null, marked, withdrawn; a
--    name-only "Full blood count" from a finished visit (the services gate
--    both, as they have no code, #426; lab-api's
--    discussion-suite-fixtures.spec.ts checks that); marks, withdrawals, the
--    list, the table; the page-bounded gate
--    answers exactly as the gate over every result did (f44e264a), for all
--    ids and for each id, after the fixtures, after the marks, withdrawals
--    and a released correction, after the undo's system withdrawals, and
--    under another owner; the paged list, walked in pages of 1, 3 and 200,
--    gives the whole list f44e264a gave, row for row and in order (also for
--    51 results, and under another owner), with its limit and cursor
--    refusals; a routed version newer than the last reported one is not
--    released, an older one changed;
--    a corrected result keeps its hold (D-B; section 7d, again under another
--    owner, and E5g for a merged record): the list gives the flag of every
--    version released before the one shown, and the patient's own session
--    reads those same versions, by the real policies; for a routed result
--    the list also gives the text its route reported back (value text, unit
--    and range, at the version shown and at each earlier one), the same the
--    patient's session reads, and the ordinary correction of one held by its
--    text is marked and then read by the patient; a local row gives none;
--    S2: every owner-run function and trigger that reads lab.work_items,
--    run in a patient-self session with and without the owner-only policy:
--    the same refusal or no row. The table refuses a staff row with a null
--    actor, and a system row that is a mark, has another reason code, or
--    names a member; it takes a system row as the undo writes it.
-- C. The undo (the header's block, word for word: dry-run-attempts.test.mjs
--    compares them): every active mark withdrawn first by a system row
--    naming no member (reason code other, the undo's words, never the
--    marking clinician's ids; one system audit row each), then the two role
--    rows out with their audit rows; the gate then hides the gated results
--    that were marked (a critical one and a name-only "Retroviral
--    screening"), the list
--    shows each system row as "Withdrawn by the owner-signed undo of 0182",
--    the commands refuse, every gate row reads not discussed, the step
--    after it finds no active mark, and a second run writes nothing. The
--    other order is why: with the role rows gone first, a clinician cannot
--    withdraw. The removal refuses once an event is recorded.
-- D. The QA tenant is a real facility (the clinical owner's call A5; the owner rule of
--    2 December 2026, #258 7348046670): on 0123's sealed QA fixtures, QA
--    Hospital's doctor, through QA Patient One's own share, lists, marks and
--    withdraws a sensitive result, and QA Patient One's gate reads it
--    discussed only while it is marked; the seal holds (no crossing to a
--    real facility or patient). It also runs after an ownership transfer
--    (the rehearsal's non-superuser ownership check): staging's owner
--    policies that name the owner at migration time (0095's and its family,
--    0061 to 0137; not 0182's) are re-pointed to the table's current owner
--    inside its rolled-back savepoint first.
-- E. Joined records (D-C; ID-8b's 0175): while a merge's link is live, the kept
--    record's doctor finds the merged record's released results in the kept
--    record's list, each with the record it is on, and marks and withdraws
--    them by the kept record's id, on a write grant there, and a deny
--    directive of either record refuses; by the merged record's own id both
--    are refused, whoever holds a grant; no patient's session ever reads a
--    merged record's result, marked or not, or a mark made through the link;
--    0175's own undo withdraws every mark made through the link, by the
--    system, and each record is on its own again.
--
-- Fixtures are inserted with session_replication_role = replica (no triggers
-- or foreign-key checks; CHECK constraints still apply). Every data case then
-- runs with triggers enforced, as hid_lab_runtime (or hid_ehr_runtime) with
-- the app.* settings exactly as the services set them.

-- dblink is needed for A5's second session. Creating it inside the suite's
-- transaction would lock its objects at ACCESS EXCLUSIVE, so it is created
-- before the transaction (when the server has it and it is not there yet)
-- and dropped again at the end.
select exists (select 1 from pg_available_extensions where name = 'dblink') as q180_dblink_available,
       not exists (select 1 from pg_extension where extname = 'dblink') as q180_dblink_create \gset
\if :q180_dblink_available
\if :q180_dblink_create
create extension dblink with schema public;
\endif
\endif

-- Runs 0182 as written, as the runner runs it inside its transaction, and keeps what it answered (SQLSTATE and
-- message, or 'applied'). psql stops an included file at its first error while ON_ERROR_STOP is on, and reads
-- ON_ERROR_STOP for a line before the line runs; so the line before turns it off for the line that includes 0182
-- (this suite goes on), and this line turns it on for 0182's own lines (0182 stops at its first error, as the
-- runner's one transaction does). Each run is followed by "\set ON_ERROR_STOP on" and "\set QUIET off".
\set run0182 '\\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\set ON_ERROR_STOP on \\ir ../migrations/0182_lab_result_discussions.sql'

begin;

-- A case of part A stops the suite at once when it fails. Passes are counted in a sequence, which keeps its count
-- across ROLLBACK TO SAVEPOINT.
create temporary sequence q180_passed;
grant usage on sequence q180_passed to public;
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $f$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception E'0182 lab result discussions suite failed: %:\n  expected [%]\n  got      [%]', case_name,
      expected, coalesce(actual, 'null');
  end if;
  perform nextval('pg_temp.q180_passed');
  raise notice '0182 suite: % passed', case_name;
end
$f$;
grant execute on function pg_temp.expect(text, text, text) to public;
-- The SQLSTATE and message of a statement, or 'ok'.
create function pg_temp.outcome(statement text) returns text language plpgsql as $f$
begin
  execute statement;
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
grant execute on function pg_temp.outcome(text) to public;
-- The runner's test for a file's own busy refusal (dry-run-attempts.mjs).
create function pg_temp.busy_refusal(sqlstate text, message text) returns text language sql immutable as $f$
  select case when sqlstate = '55P03' and message ~ '^0182: '
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              else sqlstate || ' ' || message end;
$f$;
-- What 0182 makes, and whether it is there: the table, the eight functions (body, owner, attributes, grants), the
-- policies and trigger, the permission and its role rows. Nothing printed when 0182 is not applied but "none".
create function pg_temp.made() returns text language sql as $f$
  select concat_ws(' | ',
    'table ' || coalesce(to_regclass('lab.result_discussion_events')::text, 'none'),
    'functions ' || (select count(*) from pg_proc proc where proc.pronamespace = 'lab'::regnamespace
                       and proc.proname in ('result_visit_finished', 'result_discussion_target', 'patient_self_result_gates',
                                            'record_result_discussion', 'withdraw_result_discussion',
                                            'list_result_discussions', 'result_discussion_link_check',
                                            'withdraw_marks_on_merge_undo')),
    'trigger ' || (select count(*) from pg_trigger trigger_row
                    where trigger_row.tgrelid = 'identity.patient_merges'::regclass
                      and trigger_row.tgname = 'patient_merges_withdraw_lab_marks'),
    'policy ' || (select count(*) from pg_policy policy_row where policy_row.polrelid = 'lab.work_items'::regclass
                    and policy_row.polname = 'lab_work_items_patient_result_gate'),
    'permission ' || (select count(*) from auth.permissions where code = 'lab.result.discuss'),
    'role rows ' || (select count(*) from auth.role_permissions where permission_code = 'lab.result.discuss'));
$f$;
create function pg_temp.catalog_print() returns text language sql as $f$
  select concat_ws(E'\n',
    (select string_agg(format('%s %s %s %s %s %s %s %s', proc.proname, md5(proc.prosrc), pg_get_userbyid(proc.proowner),
              proc.prosecdef, proc.provolatile, proc.proconfig, pg_get_function_result(proc.oid),
              (select string_agg(pg_get_userbyid(acl.grantee) || ':' || acl.privilege_type, ',' order by
                                 pg_get_userbyid(acl.grantee))
                 from aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                where acl.grantee <> proc.proowner)), E'\n' order by proc.proname)
       from pg_proc proc where proc.pronamespace = 'lab'::regnamespace
        and proc.proname in ('result_visit_finished', 'result_discussion_target', 'patient_self_result_gates',
                             'record_result_discussion', 'withdraw_result_discussion', 'list_result_discussions',
                             'result_discussion_link_check', 'withdraw_marks_on_merge_undo')),
    (select string_agg(format('%s %s %s %s %s %s', policy_row.polname, policy_row.polcmd,
              (select string_agg(case when role_id = 0 then 'public' when role_id = relation.relowner then 'owner'
                                      else pg_get_userbyid(role_id)::text end, ',')
                 from unnest(policy_row.polroles) role_id),
              policy_row.polpermissive, pg_get_expr(policy_row.polqual, policy_row.polrelid),
              pg_get_expr(policy_row.polwithcheck, policy_row.polrelid)), E'\n' order by policy_row.polname)
       from pg_policy policy_row join pg_class relation on relation.oid = policy_row.polrelid
      where policy_row.polrelid = to_regclass('lab.result_discussion_events')
         or (policy_row.polrelid = 'lab.work_items'::regclass and policy_row.polname = 'lab_work_items_patient_result_gate')),
    (select string_agg(format('%s %s %s', constraint_row.conname, constraint_row.convalidated,
              pg_get_constraintdef(constraint_row.oid)), E'\n' order by constraint_row.conname)
       from pg_constraint constraint_row where constraint_row.conrelid = to_regclass('lab.result_discussion_events')),
    (select string_agg(format('%s %s %s %s %s %s', trigger_row.tgname, trigger_row.tgtype, trigger_row.tgfoid::regprocedure,
              trigger_row.tgenabled, trigger_row.tgnargs, trigger_row.tgqual is null), E'\n' order by trigger_row.tgname)
       from pg_trigger trigger_row
      where trigger_row.tgrelid = to_regclass('lab.result_discussion_events') and not trigger_row.tgisinternal),
    (select string_agg(pg_get_triggerdef(trigger_row.oid) || ' ' || trigger_row.tgenabled::text, E'\n' order by trigger_row.tgname)
       from pg_trigger trigger_row
      where trigger_row.tgrelid = 'identity.patient_merges'::regclass and not trigger_row.tgisinternal),
    (select string_agg(role_code || ' ' || permission_code, ',' order by role_code)
       from auth.role_permissions where permission_code = 'lab.result.discuss'),
    (select string_agg(code || ' ' || active || ' ' || description, ',') from auth.permissions
      where code = 'lab.result.discuss'));
$f$;
select relation.relowner::regrole::text as q180_owner from pg_class relation
 where relation.oid = 'lab.results'::regclass \gset
select pg_temp.catalog_print() as q180_applied \gset

-- A1. As the runner left it.
select pg_temp.expect('A1a the eight functions: owners, definer, volatility, search_path, results, EXECUTE',
  'list_result_discussions owner t s {"search_path=pg_catalog, pg_temp"} | 4 to hid_lab_runtime, 4 to '
  || 'hid_schema_test_runtime | '
  || 'patient_self_result_gates owner t s | record_result_discussion owner t v | result_discussion_link_check owner f v '
  || 'none | result_discussion_target owner f s none | result_visit_finished owner t s none | withdraw_marks_on_merge_undo '
  || 'owner t v none | withdraw_result_discussion owner t v',
  (select string_agg(format('%s %s %s %s', proc.proname,
            case when proc.proowner = (select relowner from pg_class where oid = 'lab.results'::regclass) then 'owner'
                 else 'other' end, proc.prosecdef, proc.provolatile)
            || case proc.proname when 'list_result_discussions' then ' ' || proc.proconfig::text || ' | '
                   || (select string_agg(format('%s to %s', counted.functions, counted.grantee), ', '
                                         order by counted.grantee)
                         from (select pg_get_userbyid(acl.grantee) as grantee, count(*) as functions
                                 from pg_proc other, lateral aclexplode(other.proacl) acl
                                where other.pronamespace = 'lab'::regnamespace
                                  and other.proname in ('patient_self_result_gates', 'record_result_discussion',
                                                        'withdraw_result_discussion', 'list_result_discussions')
                                  and pg_get_userbyid(acl.grantee) in ('hid_lab_runtime', 'hid_schema_test_runtime')
                                  and acl.privilege_type = 'EXECUTE'
                                group by acl.grantee) counted)
                 when 'patient_self_result_gates' then '' when 'record_result_discussion' then ''
                 when 'withdraw_result_discussion' then ''
                 else ' ' || case when exists (select 1 from aclexplode(
                   coalesce(proc.proacl, acldefault('f', proc.proowner))) acl where acl.grantee <> proc.proowner)
                   then 'granted' else 'none' end end, ' | ' order by proc.proname)
     from pg_proc proc where proc.pronamespace = 'lab'::regnamespace
      and proc.proname in ('result_visit_finished', 'result_discussion_target', 'patient_self_result_gates',
                           'record_result_discussion', 'withdraw_result_discussion', 'list_result_discussions',
                           'result_discussion_link_check', 'withdraw_marks_on_merge_undo')
      and proc.proconfig = array['search_path=pg_catalog, pg_temp']));
-- A1b's and A1c's reads, as functions: each also asked again below with a privilege 0182 never gives.
create function pg_temp.a1b() returns text language sql as $f$
  select coalesce((select string_agg(format('%s on %s%s', coalesce(grantee.rolname, 'PUBLIC'), proc.oid::regprocedure,
                                            case when privilege.is_grantable then ' with grant option' else '' end), '; ')
                     from pg_proc proc, aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) privilege
                     left join pg_roles grantee on grantee.oid = privilege.grantee
                    where proc.pronamespace = 'lab'::regnamespace
                      and proc.proname in ('result_visit_finished', 'result_discussion_target', 'patient_self_result_gates',
                                           'record_result_discussion', 'withdraw_result_discussion',
                                           'list_result_discussions', 'result_discussion_link_check',
                                           'withdraw_marks_on_merge_undo')
                      and privilege.grantee <> proc.proowner
                      and (proc.proname in ('result_visit_finished', 'result_discussion_target',
                                            'result_discussion_link_check', 'withdraw_marks_on_merge_undo')
                           or coalesce(grantee.rolname, 'PUBLIC') not in ('hid_lab_runtime', 'hid_schema_test_runtime')
                           or privilege.is_grantable)),
                  'none')
$f$;
create function pg_temp.a1c() returns text language sql as $f$
  select case when relation.relowner = (select relowner from pg_class where oid = 'lab.results'::regclass)
              then 'owner' else 'other' end || ' ' || relation.relrowsecurity || ' ' || relation.relforcerowsecurity
         || ' ' || coalesce((select string_agg(pg_get_userbyid(acl.grantee) || ':' || acl.privilege_type, ',')
                               from aclexplode(coalesce(relation.relacl, acldefault('r', relation.relowner))) acl
                              where acl.grantee <> relation.relowner), 'none')
         || ' | columns ' || coalesce((select string_agg(attribute_row.attname || ':' || attribute_row.attacl::text, ',')
                                         from pg_attribute attribute_row
                                        where attribute_row.attrelid = relation.oid and attribute_row.attnum > 0
                                          and attribute_row.attacl is not null), 'none')
    from pg_class relation where relation.oid = 'lab.result_discussion_events'::regclass
$f$;
select pg_temp.expect('A1b EXECUTE: the four commands to hid_lab_runtime and hid_schema_test_runtime only, never with '
  || 'grant option; never PUBLIC', 'none', pg_temp.a1b());
select pg_temp.expect('A1c the event table: owner, row-level security enabled and forced, no privilege for anyone, on '
  || 'the table or a column', 'owner true true none | columns none', pg_temp.a1c());
savepoint grant_option;
grant execute on function lab.record_result_discussion(uuid, uuid, bigint, text, text) to hid_lab_runtime
  with grant option;
grant select (reason) on lab.result_discussion_events to hid_ehr_runtime;
select pg_temp.a1b() as q180_a1b_grantable, pg_temp.a1c() as q180_a1c_column \gset
rollback to savepoint grant_option;
select pg_temp.expect('A1b2 and A1c2 a grant with grant option to the Lab runtime, and a column grant on the event '
  || 'table, are each found (post-checks f and b refuse them too)',
  'hid_lab_runtime on lab.record_result_discussion(uuid,uuid,bigint,text,text) with grant option | owner true true none '
  || '| columns reason:{hid_ehr_runtime=r/' || (select rolname from pg_roles where oid = (select relowner from pg_class
                                               where oid = 'lab.result_discussion_events'::regclass)) || '}',
  :'q180_a1b_grantable' || ' | ' || :'q180_a1c_column');
select pg_temp.expect('A1d the three policies, each by name, command, roles, permissive flag, USING and WITH CHECK '
  || '(the owner''s policy on lab.work_items in 0145''s owner-relative form, for PUBLIC)',
  'lab_work_items_patient_result_gate r public t ( SELECT CASE WHEN pg_has_role(( SELECT relation.relowner FROM '
  || 'pg_class relation WHERE (relation.oid = (''lab.work_items''::regclass)::oid)), ''USAGE''::text) THEN '
  || 'lab.patient_self_context(work_items.patient_id) ELSE false END AS "case") - | '
  || 'result_discussion_events_command_insert a public t - true | '
  || 'result_discussion_events_command_read r public t true -',
  (select string_agg(format('%s %s %s %s %s %s', policy_row.polname, policy_row.polcmd,
            (select string_agg(case when role_id = 0 then 'public' when role_id = relation.relowner then 'owner'
                                    else pg_get_userbyid(role_id)::text end, ',')
               from unnest(policy_row.polroles) role_id),
            policy_row.polpermissive,
            regexp_replace(coalesce(pg_get_expr(policy_row.polqual, policy_row.polrelid), '-'), '\s+', ' ', 'g'),
            coalesce(pg_get_expr(policy_row.polwithcheck, policy_row.polrelid), '-')), ' | ' order by policy_row.polname)
     from pg_policy policy_row join pg_class relation on relation.oid = policy_row.polrelid
    where policy_row.polrelid = 'lab.result_discussion_events'::regclass
       or (policy_row.polrelid = 'lab.work_items'::regclass
           and policy_row.polname = 'lab_work_items_patient_result_gate')));
select pg_temp.expect('A1e the trigger in 0152''s form, and no other: 27 (before update or delete, each row), '
  || 'platform.reject_mutation(), no WHEN, no column list, no arguments, enabled O',
  'result_discussion_events_no_mutation 27 platform.reject_mutation() O t t 0',
  (select string_agg(format('%s %s %s %s %s %s %s', trigger_row.tgname, trigger_row.tgtype, trigger_row.tgfoid::regprocedure,
            trigger_row.tgenabled, trigger_row.tgqual is null, trigger_row.tgattr = ''::int2vector, trigger_row.tgnargs), ' | ')
     from pg_trigger trigger_row
    where trigger_row.tgrelid = 'lab.result_discussion_events'::regclass and not trigger_row.tgisinternal));
select pg_temp.expect('A1e2 the trigger on identity.patient_merges, the only one there: after an undo of a live link',
  'CREATE TRIGGER patient_merges_withdraw_lab_marks AFTER UPDATE OF status ON identity.patient_merges FOR EACH ROW '
  || 'WHEN (((old.status = ''merged''::text) AND (new.status = ''undone''::text))) EXECUTE FUNCTION '
  || 'lab.withdraw_marks_on_merge_undo() O',
  (select string_agg(pg_get_triggerdef(trigger_row.oid) || ' ' || trigger_row.tgenabled::text, ' | ')
     from pg_trigger trigger_row
    where trigger_row.tgrelid = 'identity.patient_merges'::regclass and not trigger_row.tgisinternal));
select pg_temp.expect('A1f the foreign keys: the one to identity.patients kept (ID-8b "kept"), each ON DELETE RESTRICT',
  'result_discussion_events_actor_fk identity.staff_facility_memberships r | '
  || 'result_discussion_events_merge_fk identity.patient_merges r | '
  || 'result_discussion_events_patient_id_fkey identity.patients r | '
  || 'result_discussion_events_release_fk lab.result_releases r | '
  || 'result_discussion_events_result_facility_id_fkey identity.facilities r',
  (select string_agg(format('%s %s %s', constraint_row.conname, constraint_row.confrelid::regclass,
            constraint_row.confdeltype), ' | ' order by constraint_row.conname)
     from pg_constraint constraint_row
    where constraint_row.conrelid = 'lab.result_discussion_events'::regclass and constraint_row.contype = 'f'));
select pg_temp.expect('A1g no runtime role is a member of the owner (MEMBER: with or without INHERIT, since a member '
  || 'may SET ROLE to it), so the owner''s policy admits the owner alone',
  'none',
  coalesce((select string_agg(role_row.rolname, ', ') from pg_roles role_row
             where (role_row.rolname like 'hid\_%\_runtime' or role_row.rolname = 'hid_schema_test_runtime')
               and pg_has_role(role_row.oid, (select relowner from pg_class where oid = 'lab.work_items'::regclass),
                               'MEMBER')), 'none'));
-- Releases H and I add seven codes to each of the two roles (0155's two appointment codes, 0157's billing.bill.defer
-- and 0164's four emergency board codes), and 0171 its two Outreach sensitive-test codes to clinician (their own suites
-- check them); the counts here leave them out, as role-permission-changes does.
create function pg_temp.later_role_code(code text) returns boolean language sql immutable as $f$
  select code in ('ehr.appointment.read', 'ehr.appointment.write') or code like 'billing.%' or code like 'ehr.ed.%'
    or code like 'outreach.sensitive-test.%'
$f$;
select pg_temp.expect('A1h lab.result.discuss: active, for clinician and doctor only; each role''s codes those '
  || '0001-0153 give it plus lab.result.discuss (releases H and I''s and 0171''s left out)',
  'true | clinician,doctor | clinician 43 doctor 37',
  (select (select active::text from auth.permissions where code = 'lab.result.discuss') || ' | '
          || (select string_agg(role_code, ',' order by role_code) from auth.role_permissions
               where permission_code = 'lab.result.discuss') || ' | '
          || (select string_agg(role_code || ' ' || n, ' ' order by role_code)
                from (select role_code, count(*) n from auth.role_permissions where role_code in ('doctor', 'clinician')
                         and not pg_temp.later_role_code(permission_code)
                       group by role_code) counted)));
select pg_temp.expect('A1i 0182''s audit rows: the system actor, no person, the code and each role''s row',
  'auth.permission.add permission lab.result.discuss | auth.role-permission.add role-permission clinician/lab.result.discuss | '
  || 'auth.role-permission.add role-permission doctor/lab.result.discuss | system only, no account, membership, '
  || 'facility or patient, source hid-0182',
  (select string_agg(format('%s %s %s', event_row.action, event_row.resource_type, event_row.resource_id), ' | '
                     order by event_row.action, event_row.resource_id)
     from audit.events event_row where event_row.correlation_id = '0182-lab-result-discussions')
  || ' | ' || (select case when bool_and(event_row.actor_type = 'system' and event_row.actor_account_id is null
                                         and event_row.actor_membership_id is null and event_row.facility_id is null
                                         and event_row.patient_id is null and event_row.source_system = 'hid-0182'
                                         and event_row.provenance = 'migration')
                           then 'system only, no account, membership, facility or patient, source hid-0182'
                           else 'not as 0182 writes them' end
                 from audit.events event_row where event_row.correlation_id = '0182-lab-result-discussions'));
select pg_temp.expect('A1j 0166 under it: the four code columns nullable, the two pair CHECKs by definition',
  'code null | code_system null | test_code null | test_code_system null | '
  || 'order_route_result_reports_test_code_pair_ck CHECK (((test_code_system IS NULL) = (test_code IS NULL))) | '
  || 'work_item_requested_tests_code_pair_ck CHECK (((code_system IS NULL) = (code IS NULL)))',
  (select string_agg(attribute_row.attname || case when attribute_row.attnotnull then ' not null' else ' null' end, ' | '
                     order by attribute_row.attname)
     from pg_attribute attribute_row
    where (attribute_row.attrelid, attribute_row.attname) in (
            ('lab.work_item_requested_tests'::regclass, 'code_system'), ('lab.work_item_requested_tests'::regclass, 'code'),
            ('lab.order_route_result_reports'::regclass, 'test_code_system'),
            ('lab.order_route_result_reports'::regclass, 'test_code')))
  || ' | ' || (select string_agg(constraint_row.conname || ' ' || pg_get_constraintdef(constraint_row.oid), ' | '
                                 order by constraint_row.conname)
                 from pg_constraint constraint_row
                where constraint_row.conname in ('work_item_requested_tests_code_pair_ck',
                                                 'order_route_result_reports_test_code_pair_ck')
                  and constraint_row.conrelid in ('lab.work_item_requested_tests'::regclass,
                                                  'lab.order_route_result_reports'::regclass)));
select pg_temp.expect('A1k no mark or withdrawal yet (A2 needs none)', '0',
  (select count(*)::text from lab.result_discussion_events));
-- Who wrote a row (the addendum 7311399070, taking the backend reviewer's should-fix in 7223557280).
select pg_temp.expect('A1l who wrote a row: actor_kind text not null default staff, the three actor ids nullable, and '
  || 'the actor CHECK (staff: all three set; system: none, a withdrawal, reason code other)',
  'actor_kind text not null ''staff''::text | actor_account_id uuid null - | actor_membership_id uuid null - | '
  || 'actor_facility_id uuid null - | CHECK (COALESCE((((actor_kind = ''staff''::text) AND (actor_account_id IS NOT NULL) '
  || 'AND (actor_membership_id IS NOT NULL) AND (actor_facility_id IS NOT NULL)) OR ((actor_kind = ''system''::text) AND '
  || '(actor_account_id IS NULL) AND (actor_membership_id IS NULL) AND (actor_facility_id IS NULL) AND (kind = '
  || '''withdrawn''::text) AND (reason_code = ''other''::text))), false))',
  (select string_agg(format('%s %s %s %s', attribute_row.attname, format_type(attribute_row.atttypid, attribute_row.atttypmod),
                            case when attribute_row.attnotnull then 'not null' else 'null' end,
                            coalesce(pg_get_expr(default_row.adbin, default_row.adrelid), '-')), ' | '
                     order by attribute_row.attnum)
     from pg_attribute attribute_row
     left join pg_attrdef default_row
       on default_row.adrelid = attribute_row.attrelid and default_row.adnum = attribute_row.attnum
    where attribute_row.attrelid = 'lab.result_discussion_events'::regclass and attribute_row.attname like 'actor\_%')
  || ' | ' || (select pg_get_constraintdef(constraint_row.oid) from pg_constraint constraint_row
                where constraint_row.conrelid = 'lab.result_discussion_events'::regclass
                  and constraint_row.conname = 'result_discussion_events_actor_ck'));
-- No runtime path can write a system row. Every function in the database (this transaction's own pg_temp helpers
-- aside) whose body names the table, and what it does with it: only the two commands write it, each writing 'staff'
-- and never 'system', and the trigger function of a merge's undo, which writes withdrawals by 'system' only (E9). No
-- runtime role may insert into it directly (no privilege, A1c) or act as the owner (no runtime role is a MEMBER of it,
-- with or without INHERIT, so none may SET ROLE to it; A1g), so any other system row comes only from code run as the
-- owner by hand: the header's undo (C2).
select pg_temp.expect('A1m the writers: the two commands, each writing staff, and the trigger function of a merge''s undo, '
  || 'withdrawals by the system only; no runtime role may insert, or SET ROLE to the owner',
  'lab.list_result_discussions(uuid,uuid,integer) reads | lab.patient_self_result_gates(uuid,uuid[],uuid[]) reads | '
  || 'lab.record_result_discussion(uuid,uuid,bigint,text,text) writes staff | '
  || 'lab.withdraw_marks_on_merge_undo() writes system withdrawals | '
  || 'lab.withdraw_result_discussion(uuid,uuid,bigint,text,text,text,text) writes staff | insert for none | '
  || 'members of the owner: none',
  (select string_agg(proc.oid::regprocedure::text || ' '
            || case when proc.prosrc !~* '(insert\s+into|update|delete\s+from|copy|merge\s+into)\s+lab\.result_discussion_events'
                    then 'reads'
                    when (select count(*) from regexp_matches(proc.prosrc, 'insert into lab\.result_discussion_events', 'g')) = 1
                         and proc.prosrc ~ 'insert into lab\.result_discussion_events \([^)]*\yactor_kind\y[^)]*\)\s+values \([^;]*''withdrawn'', ''other'', ''[^'']*'', ''system'''
                         and proc.prosrc !~ '''(discussed'', ''|staff)' and proc.prosrc !~ 'actor_account_id|actor_membership_id'
                    then 'writes system withdrawals'
                    when proc.prosrc ~ '''system''' then 'writes system'
                    when (select count(*) from regexp_matches(proc.prosrc, 'insert into lab\.result_discussion_events', 'g')) = 1
                         and proc.prosrc ~ 'insert into lab\.result_discussion_events as new_event \([^)]*\yactor_kind\y[^)]*\)\s+values \([^;]*''staff'''
                    then 'writes staff'
                    else 'writes unknown' end, ' | ' order by proc.oid::regprocedure::text)
     from pg_proc proc join pg_namespace namespace on namespace.oid = proc.pronamespace
    where proc.prosrc like '%result\_discussion\_events%' and namespace.nspname not like 'pg\_temp\_%')
  || ' | insert for ' || coalesce((select string_agg(role_row.rolname, ',' order by role_row.rolname) from pg_roles role_row
                                    where (role_row.rolname like 'hid\_%\_runtime' or role_row.rolname in (
                                             'hid_schema_test_runtime', 'hid_document_scanner', 'hid_ocr_worker',
                                             'hid_audit_writer', 'hid_event_dispatcher', 'hid_event_delivery_commands',
                                             'hid_notification_worker'))
                                      and has_table_privilege(role_row.oid, 'lab.result_discussion_events', 'INSERT')),
                                  'none')
  || ' | members of the owner: '
  || coalesce((select string_agg(role_row.rolname, ',' order by role_row.rolname) from pg_roles role_row
                where (role_row.rolname like 'hid\_%\_runtime' or role_row.rolname in (
                         'hid_schema_test_runtime', 'hid_document_scanner', 'hid_ocr_worker', 'hid_audit_writer',
                         'hid_event_dispatcher', 'hid_event_delivery_commands', 'hid_notification_worker'))
                  and role_row.oid <> (select relowner from pg_class where oid = 'lab.result_discussion_events'::regclass)
                  and pg_has_role(role_row.oid, (select relowner from pg_class
                                                  where oid = 'lab.result_discussion_events'::regclass), 'MEMBER')),
              'none'));

-- A2. The header's removal, before 0166's undo (as the tables' owner, the block's body word for word). With no
-- event recorded it takes 0182 out whole; 0166's step 0a (its header's block, word for word as 0166's suite runs
-- it) then no longer stops on 0182, and 0182 applies again as written.
create function pg_temp.remove_0182() returns void language plpgsql as $remove0182$
begin
  lock table lab.work_items, lab.result_discussion_events, lab.result_releases, identity.facilities,
    identity.staff_facility_memberships, identity.patients, identity.patient_merges in access exclusive mode nowait;
  lock table auth.role_permissions, auth.permissions in share row exclusive mode nowait;
  lock table auth.accounts, identity.organizations in row share mode nowait;
  lock table audit.events, migration.schema_migrations in row exclusive mode nowait;
  if exists (select 1 from lab.result_discussion_events) then
    raise exception using errcode = '55000',
      message = 'remove 0182: a mark or withdrawal is recorded, and the events are never dropped; 0182 stays, '
        || 'and 0166 is not undone';
  end if;
  insert into audit.events (correlation_id, actor_type, action, outcome, resource_type, resource_id,
    purpose_of_use, reason, provenance, source_system, details)
  select 'remove-0182-lab-result-discussions', 'system', 'auth.role-permission.remove', 'success',
         'role-permission', grant_row.role_code || '/' || grant_row.permission_code, 'healthcare-operations',
         'Owner-signed removal of 0182 before 0166''s undo', 'migration', 'hid-0182-undo',
         jsonb_build_object('roleCode', grant_row.role_code, 'permissionCode', grant_row.permission_code,
           'migration', '0182', 'undo', true)
    from auth.role_permissions grant_row
   where grant_row.permission_code = 'lab.result.discuss'
   order by grant_row.role_code collate "C";
  delete from auth.role_permissions where (role_code, permission_code) in (('clinician', 'lab.result.discuss'),
    ('doctor', 'lab.result.discuss'));
  drop policy lab_work_items_patient_result_gate on lab.work_items;
  drop trigger patient_merges_withdraw_lab_marks on identity.patient_merges;
  drop function lab.list_result_discussions(uuid, uuid, integer), lab.withdraw_result_discussion(uuid, uuid,
    bigint, text, text, text, text), lab.record_result_discussion(uuid, uuid, bigint, text, text),
    lab.patient_self_result_gates(uuid, uuid[], uuid[]), lab.result_discussion_target(uuid, uuid),
    lab.result_visit_finished(uuid, uuid, uuid), lab.result_discussion_link_check(uuid, uuid),
    lab.withdraw_marks_on_merge_undo();
  drop table lab.result_discussion_events;
  insert into audit.events (correlation_id, actor_type, action, outcome, resource_type, resource_id,
    purpose_of_use, reason, provenance, source_system, details)
  values ('remove-0182-lab-result-discussions', 'system', 'auth.permission.remove', 'success', 'permission',
    'lab.result.discuss', 'healthcare-operations', 'Owner-signed removal of 0182 before 0166''s undo',
    'migration', 'hid-0182-undo',
    jsonb_build_object('permissionCode', 'lab.result.discuss', 'migration', '0182', 'undo', true));
  delete from auth.permissions where code = 'lab.result.discuss';
  delete from migration.schema_migrations where version = '0182_lab_result_discussions.sql';
end
$remove0182$;
-- 0166's step 0a, the body of 0166's header block (dry-run-attempts.test.mjs compares 0166's suite's copy with it).
create function pg_temp.undo_0166_step_0a() returns void language plpgsql as $undo0166$
declare
  later text;
begin
  select string_agg(ledger.version, ', ' order by ledger.version) into later
    from migration.schema_migrations ledger
   where ledger.version > '0166_name_only_lab_tests_and_diagnoses.sql'
     and (ledger.version like '%\_lab\_request\_groups.sql'
          or ledger.version like '%\_lab\_result\_discussions.sql'
          or ledger.version like '%\_order\_sets\_and\_templates.sql')
     and not (ledger.version like '%\_lab\_request\_groups.sql'
              and to_regprocedure('ehr.lab_request_group_fixed()') is null
              and not exists (select 1 from pg_trigger trigger_row
                               where trigger_row.tgrelid = 'ehr.lab_requests'::regclass
                                 and trigger_row.tgname = 'lab_requests_group_fixed')
              and (select md5(proc.prosrc) from pg_proc proc
                    where proc.oid = 'lab.validate_work_item()'::regprocedure)
                  = 'efac15072e0a6e68dff199026ff6f73e');
  if later is not null then
    raise exception using errcode = '55000',
      message = 'undo 0166: ' || later || ' needs 0166; undo it first, or do not undo 0166';
  end if;
end
$undo0166$;
grant execute on function pg_temp.remove_0182() to public;
grant execute on function pg_temp.undo_0166_step_0a() to public;
-- The header's undo (run in C), the block's body word for word.
create function pg_temp.undo_0182() returns void language plpgsql as $undo0182$
declare
  mark record;
  withdrawal uuid;
  undo_reason constant text := 'Withdrawn by the owner-signed undo of 0182';
  correlation constant text := 'undo-0182-lab-result-discussions';
begin
  lock table lab.result_discussion_events, auth.role_permissions in share row exclusive mode nowait;
  lock table audit.events in row exclusive mode nowait;
  lock table lab.result_releases, identity.patients, identity.facilities, identity.staff_facility_memberships,
    identity.patient_merges, identity.organizations, auth.accounts in row share mode nowait;
  for mark in
    select latest.* from (select distinct on (event.result_id, event.result_version) event.*
                            from lab.result_discussion_events event
                           order by event.result_id, event.result_version, event.event_no desc) latest
     where latest.kind = 'discussed'
     order by latest.result_id, latest.result_version
  loop
    if not pg_try_advisory_xact_lock(hashtextextended('lab.result_discussion:' || mark.result_id::text || ':'
                                       || mark.result_version::text, 0)) then
      raise exception using errcode = '55P03',
        message = 'undo 0182: a mark or withdrawal is in flight; nothing changed; run the undo again';
    end if;
    insert into lab.result_discussion_events (result_id, result_version, patient_id, merge_id,
      result_facility_id, event_no, kind, reason_code, reason, actor_kind, idempotency_key, request_sha256,
      correlation_id)
    values (mark.result_id, mark.result_version, mark.patient_id, mark.merge_id, mark.result_facility_id,
      mark.event_no + 1, 'withdrawn', 'other', undo_reason, 'system', 'undo-0182:' || mark.id::text,
      encode(sha256(convert_to('undo-0182:' || mark.id::text, 'UTF8')), 'hex'), correlation)
    returning id into withdrawal;
    insert into audit.events (correlation_id, actor_type, facility_id, patient_id, action, outcome,
      resource_type, resource_id, purpose_of_use, reason, provenance, source_system, details)
    values (correlation, 'system', mark.actor_facility_id, mark.patient_id, 'lab.result.discussion.withdraw',
      'success', 'lab-result', mark.result_id::text, 'healthcare-operations', 'Owner-signed undo of 0182',
      'migration', 'hid-0182-undo',
      jsonb_build_object('resultVersion', mark.result_version, 'reasonCode', 'other', 'eventId', withdrawal,
        'markEventId', mark.id, 'migration', '0182', 'undo', true));
  end loop;
  insert into audit.events (correlation_id, actor_type, action, outcome, resource_type, resource_id,
    purpose_of_use, reason, provenance, source_system, details)
  select correlation, 'system', 'auth.role-permission.remove', 'success', 'role-permission',
         grant_row.role_code || '/' || grant_row.permission_code, 'healthcare-operations',
         'Owner-signed undo of 0182', 'migration', 'hid-0182-undo',
         jsonb_build_object('roleCode', grant_row.role_code, 'permissionCode', grant_row.permission_code,
           'migration', '0182', 'undo', true)
    from auth.role_permissions grant_row
   where grant_row.permission_code = 'lab.result.discuss'
   order by grant_row.role_code collate "C";
  delete from auth.role_permissions where (role_code, permission_code) in (('clinician', 'lab.result.discuss'),
    ('doctor', 'lab.result.discuss'));
  if exists (select 1 from auth.role_permissions grant_row
              where grant_row.permission_code = 'lab.result.discuss')
     or exists (select 1 from (select distinct on (event.result_id, event.result_version) event.kind
                                 from lab.result_discussion_events event
                                order by event.result_id, event.result_version, event.event_no desc) latest
                 where latest.kind = 'discussed') then
    raise exception using errcode = '55000',
      message = 'undo 0182: a role row or an active mark is left; nothing changed';
  end if;
end
$undo0182$;
grant execute on function pg_temp.undo_0182() to public;
-- The ledger row as the runner writes it, wherever this suite runs (a database built by the runner has it).
select exists (select 1 from migration.schema_migrations where version = '0182_lab_result_discussions.sql')
  as q180_ledger_row \gset
savepoint removal;
\if :q180_ledger_row
\else
insert into migration.schema_migrations (version, checksum_sha256, applied_by, execution_ms)
values ('0182_lab_result_discussions.sql', repeat('0', 64), 'lab-result-discussions suite', 1);
\endif
-- Another file that builds on 0166 and is applied (ORD-6's groups file, 0169) is named too.
select coalesce(string_agg(version || ', ', '' order by version), '') as q180_groups_file
  from migration.schema_migrations where version like '%\_lab\_request\_groups.sql' \gset
select pg_temp.outcome('select pg_temp.undo_0166_step_0a()') as q180_step0a_before \gset
set local role :"q180_owner";
select pg_temp.outcome('select pg_temp.remove_0182()') as q180_removed \gset
reset role;
select pg_temp.made() as q180_made_removed \gset
select pg_temp.outcome('select pg_temp.undo_0166_step_0a()') as q180_step0a_after \gset
select (select count(*) from migration.schema_migrations where version = '0182_lab_result_discussions.sql')
       || ' ledger row, ' || (select count(*) from audit.events where correlation_id = 'remove-0182-lab-result-discussions')
       || ' audit rows' as q180_removal_rows \gset
set local jit = on;
set local role :"q180_owner";
\set ON_ERROR_STOP off
:run0182
\set ON_ERROR_STOP on
\set QUIET off
reset role;
select current_setting('jit') as q180_jit_on \gset
select pg_temp.expect('A2 the removal: 0166''s step 0a stopped on 0182, then 0182 is out whole (its ledger row too) '
  || 'and step 0a passes; 0182 applies again exactly as the runner made it',
  '55000 undo 0166: ' || :'q180_groups_file' || '0182_lab_result_discussions.sql needs 0166; undo it first, or do not '
  || 'undo 0166 | ok | table none | functions 0 | trigger 0 | policy 0 | permission 0 | role rows 0 | '
  || coalesce('55000 undo 0166: ' || nullif(rtrim(:'q180_groups_file', ', '), '') || ' needs 0166; undo it first, or do '
              || 'not undo 0166', 'ok')
  || ' | 0 ledger row, 3 audit rows | applied | as made',
  :'q180_step0a_before' || ' | ' || :'q180_removed' || ' | ' || :'q180_made_removed' || ' | ' || :'q180_step0a_after'
  || ' | ' || :'q180_removal_rows' || ' | ' || :'LAST_ERROR_MESSAGE' || ' | '
  || case when pg_temp.catalog_print() = :'q180_applied' then 'as made' else 'not as made' end);
rollback to savepoint removal;
-- A2 renumbered: 0166's step 0a finds this file by how its name ends, at any number (#346's a3d55351; the backend
-- review of #404, S1), so a final number other than the booked 0182 is refused all the same, by its own name.
savepoint removal_renumbered;
delete from migration.schema_migrations where version = '0182_lab_result_discussions.sql';
insert into migration.schema_migrations (version, checksum_sha256, applied_by, execution_ms)
values ('0183_lab_result_discussions.sql', repeat('0', 64), 'lab-result-discussions suite', 1);
select pg_temp.expect('A2 renumbered: 0166''s step 0a refuses on the file at another number, naming it',
  '55000 undo 0166: ' || :'q180_groups_file' || '0183_lab_result_discussions.sql needs 0166; undo it first, or do not '
  || 'undo 0166',
  pg_temp.outcome('select pg_temp.undo_0166_step_0a()'));
rollback to savepoint removal_renumbered;

-- A2b, A2c and A2d. Each of the header's two blocks takes every lock it needs first, NOWAIT, so a busy table refuses
-- it at once and nothing changes. The removal drops the event table, and with it the foreign key triggers on the four
-- tables it references (ACCESS EXCLUSIVE on each): while another session reads identity.patients, it refuses at
-- once. The undo's rows' foreign key checks open identity.patients and the other tables they reference at ROW
-- SHARE: while another session holds identity.patients (ACCESS EXCLUSIVE, as DDL would), it refuses at once. With
-- the blocks as they were (f44e264a), the removal waited at its DROP TABLE and the undo at its first row's check.
-- The removal's last statement deletes 0182's ledger row: while another session holds the ledger, it refuses at
-- once, before any change (A2d). A runner plan or dry run holds the ledger at ACCESS EXCLUSIVE for its whole
-- transaction (its bootstrap ALTER); this transaction read the ledger above and keeps that read's ACCESS SHARE, which
-- an ACCESS EXCLUSIVE holder here would wait for, so the holder takes SHARE, which the removal's ROW EXCLUSIVE meets
-- as it would meet the runner's (as the block was before, it waited at its DELETE, holding lab.work_items,
-- identity.patients and the other tables at ACCESS EXCLUSIVE). Each case runs under a 5-second lock_timeout, the
-- runner's, so a block that waits again fails the case instead of holding the suite.
\if :q180_dblink_available
select public.dblink_connect('q180_holder',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
savepoint removal_busy;
select public.dblink_exec('q180_holder', 'begin') as began \gset
select public.dblink_exec('q180_holder', 'set local lock_timeout = ''10s''') as timed \gset
select public.dblink_exec('q180_holder', 'do $r$ begin perform 1 from identity.patients limit 1; end $r$') as reading \gset
set local lock_timeout = '5s';
set local role :"q180_owner";
select pg_temp.outcome('select pg_temp.remove_0182()') as q180_removal_busy \gset
reset role;
select pg_temp.made() as q180_made_busy \gset
select public.dblink_exec('q180_holder', 'rollback') as ended \gset
rollback to savepoint removal_busy;
select pg_temp.expect('A2b the removal while another session reads identity.patients: refused at once, nothing changed',
  '55P03 could not obtain lock on relation "identity.patients" | table lab.result_discussion_events | functions 8 | trigger 1 | policy 1 | '
  || 'permission 1 | role rows 2',
  :'q180_removal_busy' || ' | ' || :'q180_made_busy');
savepoint undo_locks;
select public.dblink_exec('q180_holder', 'begin') as began \gset
select public.dblink_exec('q180_holder', 'set local lock_timeout = ''10s''') as timed \gset
select public.dblink_exec('q180_holder', 'lock table identity.patients in access exclusive mode') as holding \gset
set local lock_timeout = '5s';
set local role :"q180_owner";
select pg_temp.outcome('select pg_temp.undo_0182()') as q180_undo_locked \gset
reset role;
select pg_temp.made() as q180_made_locked \gset
select public.dblink_exec('q180_holder', 'rollback') as ended \gset
rollback to savepoint undo_locks;
select pg_temp.expect('A2c the undo while another session holds identity.patients: refused at once, nothing changed',
  '55P03 could not obtain lock on relation "identity.patients" | table lab.result_discussion_events | functions 8 | trigger 1 | policy 1 | '
  || 'permission 1 | role rows 2',
  :'q180_undo_locked' || ' | ' || :'q180_made_locked');
savepoint removal_ledger;
select public.dblink_exec('q180_holder', 'begin') as began \gset
select public.dblink_exec('q180_holder', 'set local lock_timeout = ''10s''') as timed \gset
select public.dblink_exec('q180_holder', 'lock table migration.schema_migrations in share mode') as holding \gset
set local lock_timeout = '5s';
set local role :"q180_owner";
select pg_temp.outcome('select pg_temp.remove_0182()') as q180_removal_ledger \gset
reset role;
select pg_temp.made() as q180_made_ledger \gset
select public.dblink_exec('q180_holder', 'rollback') as ended \gset
rollback to savepoint removal_ledger;
select public.dblink_disconnect('q180_holder') as disconnected \gset
select pg_temp.expect('A2d the removal while another session holds the runner''s ledger: refused at once, before any '
  || 'change',
  '55P03 could not obtain lock on relation "migration.schema_migrations" | table lab.result_discussion_events | functions 8 | '
  || 'trigger 1 | policy 1 | permission 1 | role rows 2',
  :'q180_removal_ledger' || ' | ' || :'q180_made_ledger');
\else
\echo '0182 suite: dblink is not available on this server, so A2b, A2c and A2d (the blocks'' locks) are skipped'
\endif

-- The state before 0182 for this transaction, for A3-A5, by renames and deletes only (DROP would hold every table
-- the new table references): the table and its indexes, the eight functions, the policy and the trigger on identity.patient_merges under other names, the
-- code and its role rows deleted. 0182's earlier audit rows stay (its post-check counts this transaction's only).
create function pg_temp.before_0182() returns void language plpgsql as $f$
declare
  name text;
begin
  alter table lab.result_discussion_events rename to result_discussion_events_q180_kept;
  foreach name in array array['result_discussion_events_pkey', 'result_discussion_events_event_uq',
                              'result_discussion_events_idempotency_uq', 'result_discussion_events_patient_idx'] loop
    execute format('alter index lab.%I rename to %I', name, name || '_q180_kept');
  end loop;
  -- Constraint names are chosen unique in the schema, so the kept table's names go too.
  for name in select constraint_row.conname from pg_constraint constraint_row
               where constraint_row.conrelid = 'lab.result_discussion_events_q180_kept'::regclass
                 and constraint_row.conname not like '%\_q180\_kept' loop
    execute format('alter table lab.result_discussion_events_q180_kept rename constraint %I to %I', name,
      name || '_q180_kept');
  end loop;
  foreach name in array array['lab.result_visit_finished(uuid,uuid,uuid)', 'lab.result_discussion_target(uuid,uuid)',
      'lab.patient_self_result_gates(uuid,uuid[],uuid[])', 'lab.record_result_discussion(uuid,uuid,bigint,text,text)',
      'lab.withdraw_result_discussion(uuid,uuid,bigint,text,text,text,text)',
      'lab.list_result_discussions(uuid,uuid,integer)', 'lab.result_discussion_link_check(uuid,uuid)',
      'lab.withdraw_marks_on_merge_undo()'] loop
    execute format('alter function %s rename to %I', name,
      (select proc.proname from pg_proc proc where proc.oid = name::regprocedure) || '_q180_kept');
  end loop;
  alter policy lab_work_items_patient_result_gate on lab.work_items rename to lab_work_items_patient_result_gate_q180_kept;
  alter trigger patient_merges_withdraw_lab_marks on identity.patient_merges
    rename to patient_merges_withdraw_lab_marks_q180_kept;
  delete from auth.role_permissions where permission_code = 'lab.result.discuss';
  delete from auth.permissions where code = 'lab.result.discuss';
end
$f$;

-- A3. The locks: every table lock 0182 adds to those the state before 0182 holds, and the strongest mode held on
-- each table it locks (on lab.work_items, identity.patient_merges, auth.permissions and auth.role_permissions the
-- renames and deletes above already hold a lock: lab.work_items' ACCESS EXCLUSIVE, which 0182 also takes last, and
-- identity.patient_merges' SHARE ROW EXCLUSIVE, here under the trigger rename's ACCESS EXCLUSIVE, are pinned by the
-- attempt's statement, dry-run-attempts.test.mjs). Then rolled back.
savepoint locks;
select pg_temp.before_0182();
create temporary table locks_before on commit drop as
  select lock_row.relation, lock_row.mode from pg_locks lock_row
   where lock_row.pid = pg_backend_pid() and lock_row.granted and lock_row.locktype = 'relation';
set local jit = off;
set local role :"q180_owner";
\set ON_ERROR_STOP off
:run0182
\set ON_ERROR_STOP on
\set QUIET off
reset role;
select current_setting('jit') as q180_jit_off \gset
create temporary table locks_after on commit drop as
  select lock_row.relation, lock_row.mode from pg_locks lock_row
   where lock_row.pid = pg_backend_pid() and lock_row.granted and lock_row.locktype = 'relation';
create function pg_temp.lock_rank(mode text) returns integer language sql immutable as $f$
  select array_position(array['AccessShareLock', 'RowShareLock', 'RowExclusiveLock', 'ShareUpdateExclusiveLock',
    'ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock'], mode);
$f$;
select pg_temp.expect('A3 the locks: the tables and modes 0182''s Locks paragraph declares, nothing else, nothing stronger',
  'applied | audit.events RowExclusiveLock, auth.accounts RowShareLock, auth.permissions RowExclusiveLock, '
  || 'auth.role_permissions ShareRowExclusiveLock, auth.roles RowShareLock, ehr.encounters AccessShareLock, '
  || 'ehr.lab_requests AccessShareLock, ehr.order_routes AccessShareLock, identity.facilities ShareRowExclusiveLock, '
  || 'identity.organizations RowShareLock, identity.patient_merges AccessExclusiveLock, '
  || 'identity.patients ShareRowExclusiveLock, '
  || 'identity.staff_facility_memberships ShareRowExclusiveLock, '
  || 'lab.accessions AccessShareLock, lab.order_route_result_reports AccessShareLock, '
  || 'lab.result_discussion_events AccessExclusiveLock, lab.result_releases ShareRowExclusiveLock, '
  || 'lab.results AccessShareLock, lab.test_executions AccessShareLock, lab.work_item_requested_tests AccessShareLock, '
  || 'lab.work_items AccessExclusiveLock',
  :'LAST_ERROR_MESSAGE' || ' | '
  || (select string_agg(table_name || ' ' || strongest, ', ' order by table_name)
        from (select namespace.nspname || '.' || class.relname as table_name,
                     (array_agg(locks_after.mode order by pg_temp.lock_rank(locks_after.mode) desc))[1] as strongest
                from locks_after
                join pg_class class on class.oid = locks_after.relation and class.relkind in ('r', 'p')
                join pg_namespace namespace on namespace.oid = class.relnamespace
               where namespace.nspname not in ('pg_catalog', 'information_schema', 'migration')
                 and namespace.nspname not like 'pg_temp%' and namespace.nspname not like 'pg_toast%'
                 and class.relname not like '%\_q180\_kept'
                 and (exists (select 1 from locks_after added
                               where added.relation = locks_after.relation
                                 and not exists (select 1 from locks_before
                                                  where locks_before.relation = added.relation
                                                    and locks_before.mode = added.mode))
                      or locks_after.relation in ('lab.work_items'::regclass, 'identity.patient_merges'::regclass,
                                                  'auth.permissions'::regclass,
                                                  'auth.role_permissions'::regclass))
               group by namespace.nspname, class.relname) held));
rollback to savepoint locks;
-- A3b. JIT: the lock step turns it off for its attempts only and puts the runner's own setting back, so the rest of
-- the file and every later file in the runner's transaction run with the runner's value (A2 ran the file with jit on,
-- A3 with jit off).
select pg_temp.expect('A3b JIT: the runner''s setting is the same after 0182 as before it (on stays on, off stays off)',
  'on // off', :'q180_jit_on' || ' // ' || :'q180_jit_off');

-- A4. The preconditions refuse, nothing applied; the tolerant role check; "already applied". Each in a savepoint of
-- its own, on the state before 0182, as the tables' owner.
create function pg_temp.run_outcome(sqlstate text, message text) returns text language sql as $f$
  select case when message = 'applied' then 'applied' else sqlstate || ' ' || message end
$f$;
savepoint tamper;
select pg_temp.before_0182();
alter table lab.order_route_result_reports drop constraint order_route_result_reports_test_code_pair_ck;
set local role :"q180_owner";
\set ON_ERROR_STOP off
:run0182
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint tamper;
select pg_temp.expect('A4a 0166''s pair CHECK on the routed reports gone: 0166 is the marker',
  '55000 0182: 0001-0154, 0166 and 0175 must be applied first | table none',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || 'table ' || coalesce(to_regclass('lab.result_discussion_events_q180_kept')::text, 'none'));
savepoint tamper;
select pg_temp.before_0182();
alter table lab.work_item_requested_tests drop constraint work_item_requested_tests_code_pair_ck,
  add constraint work_item_requested_tests_code_pair_ck check ((code_system is null) = (code is null) or code = '');
set local role :"q180_owner";
\set ON_ERROR_STOP off
:run0182
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint tamper;
select pg_temp.expect('A4b 0166''s pair CHECK on the requested tests printed otherwise (section 1b, under the locks)',
  '55000 0182: 0166''s pair CHECKs on lab.work_item_requested_tests and lab.order_route_result_reports are not as 0166 '
  || 'made them',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
savepoint tamper;
select pg_temp.before_0182();
alter table lab.order_route_result_reports alter column test_code set not null;
set local role :"q180_owner";
\set ON_ERROR_STOP off
:run0182
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint tamper;
select pg_temp.expect('A4c a code column NOT NULL again (0166''s nullable pair pinned)',
  '55000 0182: an object this migration relies on differs from the migrations before it: lab.order_route_result_reports.test_code',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
savepoint tamper;
select pg_temp.before_0182();
alter table ehr.encounters alter column imported_paper_records drop not null;
set local role :"q180_owner";
\set ON_ERROR_STOP off
:run0182
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint tamper;
select pg_temp.expect('A4d the encounter''s imported_paper_records nullable (D-F reads it, pinned boolean NOT NULL)',
  '55000 0182: an object this migration relies on differs from the migrations before it: ehr.encounters.imported_paper_records',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
savepoint tamper;
select pg_temp.before_0182();
create or replace function platform.current_facility_id() returns uuid language sql stable
  set search_path = pg_catalog, pg_temp
  as $f$ select nullif(current_setting('app.facility_id', true), '')::uuid $f$;
set local role :"q180_owner";
\set ON_ERROR_STOP off
:run0182
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint tamper;
select pg_temp.expect('A4e a pinned body replaced (platform.current_facility_id)',
  '55000 0182: a function this migration relies on differs from the migrations before it: platform.current_facility_id()',
  -- The message ends with the md5 found.
  regexp_replace(pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'), ' md5 [0-9a-f]{32}$', ''));
-- The consent gate: ID-8b's (0175) only. Its body with one comment line more is refused; so is a database without
-- 0175's index of the live links.
savepoint tamper;
select pg_temp.before_0182();
do $$ begin
  execute regexp_replace(pg_get_functiondef('identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamptz)'
                                              ::regprocedure),
                         '\$function\$\s*$', E'-- A4e2: not the body 0175 leaves\n$function$');
end $$;
set local role :"q180_owner";
\set ON_ERROR_STOP off
:run0182
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint tamper;
select pg_temp.expect('A4e2 the consent gate is the one ID-8b''s 0175 leaves (e71c7b0e), and any other body refuses',
  '55000 0182: a function this migration relies on differs from the migrations before it: '
  || 'identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamptz) | e71c7b0e27a5ec62c308043ca6ee0f0b',
  regexp_replace(pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'), ' md5 [0-9a-f]{32}$', '') || ' | '
  || (select md5(prosrc) from pg_proc
       where oid = 'identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamptz)'::regprocedure));
savepoint tamper;
select pg_temp.before_0182();
drop index identity.patient_merges_one_live_link_per_source_ux;
set local role :"q180_owner";
\set ON_ERROR_STOP off
:run0182
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint tamper;
select pg_temp.expect('A4e3 0175''s index of the live links gone: 0175 must be applied first',
  '55000 0182: 0001-0154, 0166 and 0175 must be applied first',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
savepoint tamper;
select pg_temp.before_0182();
insert into auth.permissions (code, description, active)
values ('lab.result.discuss', 'Mark a released Lab result as discussed with the patient, or withdraw the mark', false);
set local role :"q180_owner";
\set ON_ERROR_STOP off
:run0182
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint tamper;
select pg_temp.expect('A4f a row of lab.result.discuss already there, switched off: a plain insert refuses, never '
  || 'reactivates it',
  '55000 0182: the permission lab.result.discuss is already there (a row of auth.permissions or auth.role_permissions); '
  || 'nothing applied',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
savepoint tamper;
select pg_temp.before_0182();
delete from auth.role_permissions where role_code = 'doctor' and permission_code = 'ocr.job.start';
set local role :"q180_owner";
\set ON_ERROR_STOP off
:run0182
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint tamper;
select pg_temp.expect('A4g a doctor code 0001-0153 give (ocr.job.start, 0150) missing',
  '55000 0182: the role table is not in the reviewed state (doctor lacks a code 0001-0153 give it); nothing applied',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- An applier that is not the owner of schema lab and may not act as it is told so, before anything is read.
savepoint tamper;
select pg_temp.before_0182();
set local role hid_lab_runtime;
\set ON_ERROR_STOP off
:run0182
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint tamper;
select pg_temp.expect('A4l an applier that is not the owner and may not act as it',
  format('42501 0182: hid_lab_runtime is not %s and may not act as it (INHERIT and SET)', :'q180_owner'),
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- A runtime role granted the owner WITH INHERIT FALSE, SET TRUE: it may SET ROLE to the owner, so it may act as it,
-- though pg_has_role's USAGE (inherited privileges) says no. MEMBER says yes, and 0182 refuses (section 0e; with
-- USAGE, as f44e264a had it, the check passed).
savepoint tamper;
select pg_temp.before_0182();
grant :"q180_owner" to hid_lab_runtime with inherit false, set true;
select 'USAGE ' || pg_has_role('hid_lab_runtime', :'q180_owner', 'USAGE') || ', MEMBER '
       || pg_has_role('hid_lab_runtime', :'q180_owner', 'MEMBER') as q180_usage_member \gset
set local role :"q180_owner";
\set ON_ERROR_STOP off
:run0182
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint tamper;
-- (hid_lab_api_runtime, the Lab API's login role, is a member of hid_lab_runtime, so of the owner too; the list is
-- sorted here.)
select pg_temp.expect('A4j a runtime role that may SET ROLE to the owner without inheriting it: USAGE misses it, '
  || 'MEMBER does not, and 0182 refuses',
  format('USAGE false, MEMBER true | 42501 0182: missing privileges: runtime role hid_lab_api_runtime is a member of '
    || '%1$s; runtime role hid_lab_runtime is a member of %1$s', :'q180_owner'),
  :'q180_usage_member' || ' | '
  || (select case when outcome like '42501 0182: missing privileges: %'
                  then '42501 0182: missing privileges: '
                       || (select string_agg(item, '; ' order by item)
                             from regexp_split_to_table(substr(outcome, 33), '; ') item)
                  else outcome end
        from pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') outcome));
-- The tolerant check: a code a later file adds to both roles (as 0155, 0157 and 0164 do), here a stand-in code; 0182
-- applies, and each role's codes after are its codes before plus lab.result.discuss.
savepoint tamper;
select pg_temp.before_0182();
insert into auth.permissions (code, description) values ('q180.sprint.stand-in', 'A stand-in for a sprint file''s code');
insert into auth.role_permissions (role_code, permission_code) values ('clinician', 'q180.sprint.stand-in'),
  ('doctor', 'q180.sprint.stand-in');
set local role :"q180_owner";
\set ON_ERROR_STOP off
:run0182
\set ON_ERROR_STOP on
\set QUIET off
reset role;
select pg_temp.expect('A4h a code another file adds to both roles passes; each role keeps it and gains lab.result.discuss',
  'applied | clinician 44 lab.result.discuss,q180.sprint.stand-in | doctor 38 lab.result.discuss,q180.sprint.stand-in',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || (select string_agg(role_code || ' ' || n || ' ' || codes, ' | ' order by role_code)
        from (select role_code, count(*) n,
                     string_agg(permission_code, ',' order by permission_code)
                       filter (where permission_code in ('lab.result.discuss', 'q180.sprint.stand-in')) codes
                from auth.role_permissions where role_code in ('doctor', 'clinician')
                 and not pg_temp.later_role_code(permission_code) group by role_code) counted));
rollback to savepoint tamper;
savepoint tamper;
set local role :"q180_owner";
\set ON_ERROR_STOP off
:run0182
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint tamper;
select pg_temp.expect('A4i a second run answers "0182: already applied" (55000); nothing changed',
  '55000 0182: already applied | as made',
  pg_temp.run_outcome(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || case when pg_temp.catalog_print() = :'q180_applied' then 'as made' else 'not as made' end);

-- A5. The busy refusal while this transaction holds an earlier file's locks (here the renames' ACCESS EXCLUSIVE):
-- another session holds lab.accessions (ACCESS EXCLUSIVE, as DDL would), and 0182 refuses at once. A5 and A5b run
-- 0182 under the runner's 5-second lock_timeout, so a lock 0182 would wait for fails the case instead of holding the
-- suite.
\if :q180_dblink_available
savepoint busy;
select pg_temp.before_0182();
select public.dblink_connect('q180_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_exec('q180_blocker', 'begin') as began \gset
select public.dblink_exec('q180_blocker', 'lock table lab.accessions in access exclusive mode') as blocked \gset
set local lock_timeout = '5s';
set local role :"q180_owner";
\set ON_ERROR_STOP off
:run0182
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint busy;
select public.dblink_exec('q180_blocker', 'rollback') as ended \gset
select public.dblink_disconnect('q180_blocker') as disconnected \gset
select pg_temp.expect('A5 lab.accessions held by another session, and this transaction holds an earlier file''s locks: '
  || '0182 refuses at once, as the runner retries; nothing applied',
  'busy refusal: so it does not wait | as made',
  pg_temp.busy_refusal(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || case when pg_temp.catalog_print() = :'q180_applied' then 'as made' else 'not as made' end);
-- A5b. The same while another session holds identity.organizations (ACCESS EXCLUSIVE, as DDL would). Only the
-- audit rows' foreign key checks open it, at ROW SHARE even for a null key, and give it back before commit, so A3
-- would not show it without the lock step; f44e264a did not lock it there, and its audit rows waited for it.
savepoint busy;
select pg_temp.before_0182();
select public.dblink_connect('q180_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_exec('q180_blocker', 'begin') as began \gset
select public.dblink_exec('q180_blocker', 'set local lock_timeout = ''10s''') as timed \gset
select public.dblink_exec('q180_blocker', 'lock table identity.organizations in access exclusive mode') as blocked \gset
set local lock_timeout = '5s';
set local role :"q180_owner";
\set ON_ERROR_STOP off
:run0182
\set ON_ERROR_STOP on
\set QUIET off
rollback to savepoint busy;
select public.dblink_exec('q180_blocker', 'rollback') as ended \gset
select public.dblink_disconnect('q180_blocker') as disconnected \gset
select pg_temp.expect('A5b identity.organizations held by another session: 0182 refuses at once, its own busy refusal; '
  || 'nothing applied',
  'busy refusal: so it does not wait | as made',
  pg_temp.busy_refusal(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | '
  || case when pg_temp.catalog_print() = :'q180_applied' then 'as made' else 'not as made' end);
-- A5c. The 5-second path (the backend review of #404, minor: A5 and A5b always hold an earlier file's locks, so only
-- the at-once refusal was reached). This transaction always holds strong locks (its temporary objects, and the state
-- before 0182), so 0182's lock step runs here as a function, its DO block's body word for word
-- (dry-run-attempts.test.mjs compares the two), in a fresh session that holds nothing, while a third session reads
-- lab.work_items (ACCESS SHARE, as any Lab reader does): every attempt fails at the last lock (ACCESS EXCLUSIVE on
-- lab.work_items NOWAIT), every 100 ms, and after 50 attempts, about 5 seconds, it refuses with the 5-second busy
-- refusal; the attempts gave back what they took. Under an 8-second statement_timeout, so a step that waits longer
-- fails the case. A step that gave up at once (attempt >= 1) or never (attempt >= 500000) fails it too.
create function pg_temp.lock_step_0182() returns void language plpgsql as $locks$
declare
  attempt integer := 0;
  runner_lock_timeout text := current_setting('lock_timeout');
  runner_jit text := current_setting('jit');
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
  -- One transaction only: section 0's mark is set for its transaction alone. Refused here, before any lock.
  if coalesce(current_setting('hid.m0182_section0', true), '') = '' then
    raise exception using errcode = '55000',
      message = '0182: runs only inside one transaction (the runner, or psql --single-transaction with ON_ERROR_STOP); '
        || 'nothing applied';
  end if;
  -- Compiling the index step's plans would cost more than the 5 seconds the attempts may take (see Locks).
  perform set_config('jit', 'off', true);
  loop
    attempt := attempt + 1;
    begin
      lock table lab.results, lab.test_executions, lab.work_item_requested_tests, lab.accessions,
        lab.order_route_result_reports, ehr.encounters, ehr.lab_requests, ehr.order_routes
        in access share mode nowait;
      perform set_config('lock_timeout', '10ms', true);
      execute 'select 1 from lab.results where false';
      execute 'select 1 from lab.test_executions where false';
      execute 'select 1 from lab.work_item_requested_tests where false';
      execute 'select 1 from lab.accessions where false';
      execute 'select 1 from lab.order_route_result_reports where false';
      execute 'select 1 from ehr.encounters where false';
      execute 'select 1 from ehr.lab_requests where false';
      execute 'select 1 from ehr.order_routes where false';
      perform set_config('lock_timeout', runner_lock_timeout, true);
      lock table auth.roles, auth.accounts, identity.organizations in row share mode nowait;
      lock table auth.permissions, audit.events in row exclusive mode nowait;
      lock table auth.role_permissions, lab.result_releases, identity.facilities, identity.staff_facility_memberships,
        identity.patients, identity.patient_merges in share row exclusive mode nowait;
      lock table lab.work_items in access exclusive mode nowait;
      exit;
    exception when lock_not_available then
      -- Both endings are the runner's busy refusal (dry-run-attempts.mjs), so a dry run tries again. The release's
      -- one declaration names 0181 and this file, so once 0181 is in, a run with it is refused: both say what to sign.
      if holding then
        raise exception using errcode = '55P03',
          message = '0182: if 0181 is already applied, a new declaration naming 0182 and runtime-grants.sql must be '
            || 'signed before the release is run again; lab.work_items or a table 0182 locks (its Lab, EHR, identity, '
            || 'role and audit tables, or their indexes) is busy, and this transaction already holds an earlier '
            || 'migration''s locks, so it does not wait; nothing applied; run the release again at a quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0182: if 0181 is already applied, a new declaration naming 0182 and runtime-grants.sql must be '
            || 'signed before the release is run again; lab.work_items or a table 0182 locks (its Lab, EHR, identity, '
            || 'role and audit tables, or their indexes) stayed busy for 5 seconds; nothing applied; run the release '
            || 'again at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
  perform set_config('jit', runner_jit, true);
end
$locks$;
select public.dblink_connect('q180_reader',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_connect('q180_runner',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_exec('q180_runner',
  regexp_replace(pg_get_functiondef('pg_temp.lock_step_0182()'::regprocedure), 'FUNCTION pg_temp_[0-9]+\.',
                 'FUNCTION pg_temp.')) as created \gset
select public.dblink_exec('q180_runner', $o$create function pg_temp.lock_step_outcome() returns text language plpgsql as $f$
declare
  started timestamptz := clock_timestamp();
begin
  perform set_config('hid.m0182_section0', 'checked', true);
  begin
    perform pg_temp.lock_step_0182();
  exception when others then
    return sqlstate || '|' || sqlerrm || '|' || round(extract(epoch from clock_timestamp() - started)::numeric, 1);
  end;
  return 'ok||' || round(extract(epoch from clock_timestamp() - started)::numeric, 1);
end
$f$$o$) as created \gset
select pid as q180_runner_pid from public.dblink('q180_runner', 'select pg_backend_pid()') as runner(pid integer) \gset
select public.dblink_exec('q180_reader', 'begin') as began \gset
select public.dblink_exec('q180_reader', 'do $r$ begin perform 1 from lab.work_items limit 1; end $r$') as reading \gset
select public.dblink_exec('q180_runner', 'begin') as began \gset
select public.dblink_exec('q180_runner', 'set local statement_timeout = ''8s''') as timed \gset
select outcome as q180_five_seconds from public.dblink('q180_runner', 'select pg_temp.lock_step_outcome()')
  as runner(outcome text) \gset
-- What the runner holds after the refusal, its transaction still open: no lock on any table but the catalog's.
select count(*) as q180_runner_held from pg_locks held join pg_class relation on relation.oid = held.relation
 where held.pid = :q180_runner_pid and held.locktype = 'relation'
   and relation.relnamespace <> 'pg_catalog'::regnamespace \gset
select public.dblink_exec('q180_runner', 'rollback') as ended \gset
select public.dblink_exec('q180_reader', 'rollback') as ended \gset
select public.dblink_disconnect('q180_runner') as disconnected \gset
select public.dblink_disconnect('q180_reader') as disconnected \gset
select pg_temp.expect('A5c lab.work_items read by another session, and this session holds nothing: the lock step tries '
  || 'every 100 ms for 5 seconds, then refuses as the runner retries, and holds nothing after',
  'busy refusal: stayed busy for 5 seconds | about 5 seconds | 0 tables held',
  pg_temp.busy_refusal(split_part(:'q180_five_seconds', '|', 1), split_part(:'q180_five_seconds', '|', 2)) || ' | '
  || case when split_part(:'q180_five_seconds', '|', 3)::numeric between 4.8 and 7.0 then 'about 5 seconds'
          else split_part(:'q180_five_seconds', '|', 3) || ' seconds' end
  || ' | ' || :'q180_runner_held' || ' tables held');
-- A6. A duplicate sent while the first is in flight (the backend review of #404, minor: no case showed the advisory
-- lock). The first request runs in another session and is still in flight (it has written its mark and holds the
-- version's advisory lock, uncommitted); the same request, same key, sent here meanwhile, waits for that lock, and
-- once the first commits it finds the first's event and answers it, replayed. Without the lock it would answer
-- IDEMPOTENCY_KEY_REUSED or 23505. The two sessions must see the same patient and result, and this transaction's
-- rows are invisible to another session, so the case's own fixtures (ids c17e...) are committed by a third session
-- before the race and deleted after it (and before it, should a run have stopped in between), with triggers off, as
-- the suite owner: one facility, one doctor with a direct-care write grant, one patient, one released result.
create function pg_temp.race_fixtures(remove boolean) returns text language sql immutable as $race$
  select case when remove then $sql$do $d$ begin
  perform set_config('session_replication_role', 'replica', true);
  -- 0133's own-work list: its trigger on lab.work_items fires always, even with triggers off.
  delete from identity.own_work_patients where facility_id::text like 'c17e%';
  delete from lab.result_discussion_events where result_id::text like 'c17e%';
  delete from lab.result_releases where id::text like 'c17e%';
  delete from lab.result_verifications where id::text like 'c17e%';
  delete from lab.result_revisions where id::text like 'c17e%';
  delete from lab.results where id::text like 'c17e%';
  delete from lab.test_executions where id::text like 'c17e%';
  delete from lab.work_item_requested_tests where id::text like 'c17e%';
  delete from lab.work_items where id::text like 'c17e%';
  delete from ehr.lab_requests where id::text like 'c17e%';
  delete from ehr.encounters where id::text like 'c17e%';
  delete from identity.consent_grants where id::text like 'c17e%';
  delete from identity.patients where id::text like 'c17e%';
  delete from auth.account_roles where id::text like 'c17e%';
  delete from identity.staff_facility_memberships where id::text like 'c17e%';
  delete from identity.staff where id::text like 'c17e%';
  delete from auth.accounts where id::text like 'c17e%';
  delete from identity.facilities where id::text like 'c17e%';
  delete from identity.organizations where id::text like 'c17e%';
end $d$$sql$
  else $sql$do $d$ begin
  perform set_config('session_replication_role', 'replica', true);
  insert into identity.organizations (id, name, slug)
  values ('c17e1001-0000-4000-8000-000000000001', 'Discussion Race Organization', 'discussion-race-organization');
  insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
  values ('c17e1002-0000-4000-8000-000000000001', 'c17e1001-0000-4000-8000-000000000001', 'Discussion Race Facility',
    'LRD-RACE-1', 'Africa/Lagos', true, 'verified');
  insert into auth.accounts (id, subject, email, display_name, status)
  values ('c17e1003-0000-4000-8000-000000000001', 'synthetic:lrd-race-1', 'lrd-race-1@example.invalid',
    'Discussion Race 1', 'active');
  insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
  values ('c17e1004-0000-4000-8000-000000000001', 'c17e1003-0000-4000-8000-000000000001', 'Discussion Race 1',
    'lrd-race-1@example.invalid', 'verified', 'doctor');
  insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
    membership_role, app_role, active)
  values ('c17e1005-0000-4000-8000-000000000001', 'c17e1004-0000-4000-8000-000000000001',
    'c17e1003-0000-4000-8000-000000000001', 'c17e1001-0000-4000-8000-000000000001',
    'c17e1002-0000-4000-8000-000000000001', 'doctor', 'doctor', true);
  insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
  values ('c17e1021-0000-4000-8000-000000000001', 'c17e1003-0000-4000-8000-000000000001', 'doctor', 'facility',
    'c17e1005-0000-4000-8000-000000000001', 'c17e1002-0000-4000-8000-000000000001', 'Synthetic discussion race role');
  insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, gender, dob, status)
  values ('c17e1006-0000-4000-8000-000000000001', null, 'HID-LRDRACE', 'Race', 'Fictional', 'Race Fictional', 'female',
    '1991-05-05', 'active');
  insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope, status,
    reason, starts_at, expires_at, break_glass, purpose_of_use)
  values ('c17e1008-0000-4000-8000-000000000001', 'c17e1006-0000-4000-8000-000000000001',
    'c17e1004-0000-4000-8000-000000000001', 'c17e1003-0000-4000-8000-000000000001',
    'c17e1005-0000-4000-8000-000000000001', 'c17e1002-0000-4000-8000-000000000001', 'write_records', 'active',
    'Synthetic discussion race grant', clock_timestamp() - interval '1 hour', clock_timestamp() + interval '1 day',
    false, 'direct-care');
  insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type, status,
    started_at, ended_at)
  values ('c17e1009-0000-4000-8000-000000000001', 'c17e1006-0000-4000-8000-000000000001',
    'c17e1002-0000-4000-8000-000000000001', 'c17e1003-0000-4000-8000-000000000001',
    'c17e1005-0000-4000-8000-000000000001', 'ambulatory', 'completed', clock_timestamp() - interval '2 days',
    clock_timestamp() - interval '1 day');
  insert into ehr.lab_requests (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
    test_code_system, test_code, test_display, priority, status, clinical_information, created_at)
  values ('c17e1010-0000-4000-8000-000000000001', 'c17e1009-0000-4000-8000-000000000001',
    'c17e1006-0000-4000-8000-000000000001', 'c17e1002-0000-4000-8000-000000000001',
    'c17e1003-0000-4000-8000-000000000001', 'c17e1005-0000-4000-8000-000000000001', 'http://loinc.org', '718-7',
    'Haemoglobin', 'routine', 'active', 'Synthetic discussion race order', clock_timestamp() - interval '2 days');
  insert into lab.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_order_id,
    source_ehr_order_version, source_encounter_id, priority, test_code_system, test_code, test_name, requested_by,
    requested_at, accepted_by, accepted_by_membership_id, idempotency_key, request_sha256, correlation_id, order_route_id)
  values ('c17e1011-0000-4000-8000-000000000001', 'c17e1006-0000-4000-8000-000000000001',
    'c17e1002-0000-4000-8000-000000000001', 'c17e1002-0000-4000-8000-000000000001',
    'c17e1010-0000-4000-8000-000000000001', 1, 'c17e1009-0000-4000-8000-000000000001', 'routine', 'http://loinc.org',
    '718-7', 'Haemoglobin', 'c17e1003-0000-4000-8000-000000000001', clock_timestamp() - interval '2 days',
    'c17e1003-0000-4000-8000-000000000001', 'c17e1005-0000-4000-8000-000000000001', 'lrd-race-fixture-work-0001',
    repeat('a', 64), 'lrd-race-fixture', null);
  insert into lab.work_item_requested_tests (id, work_item_id, facility_id, patient_id, ordinal, code_system, code, name)
  values ('c17e1012-0000-4000-8000-000000000001', 'c17e1011-0000-4000-8000-000000000001',
    'c17e1002-0000-4000-8000-000000000001', 'c17e1006-0000-4000-8000-000000000001', 1, 'http://loinc.org', '718-7',
    'Haemoglobin');
  insert into lab.test_executions (id, accession_id, specimen_id, requested_test_id, patient_id, facility_id, status,
    started_by, started_by_membership_id, started_at, completed_by, completed_by_membership_id, completed_at,
    idempotency_key, request_sha256, correlation_id, row_version)
  values ('c17e1013-0000-4000-8000-000000000001', gen_random_uuid(), gen_random_uuid(),
    'c17e1012-0000-4000-8000-000000000001', 'c17e1006-0000-4000-8000-000000000001',
    'c17e1002-0000-4000-8000-000000000001', 'completed', 'c17e1003-0000-4000-8000-000000000001',
    'c17e1005-0000-4000-8000-000000000001', clock_timestamp(), 'c17e1003-0000-4000-8000-000000000001',
    'c17e1005-0000-4000-8000-000000000001', clock_timestamp(), 'lrd-race-fixture-execution-0001', repeat('a', 64),
    'lrd-race-fixture', 2);
  insert into lab.results (id, execution_id, patient_id, facility_id, created_by, created_by_membership_id,
    current_version)
  values ('c17e1014-0000-4000-8000-000000000001', 'c17e1013-0000-4000-8000-000000000001',
    'c17e1006-0000-4000-8000-000000000001', 'c17e1002-0000-4000-8000-000000000001',
    'c17e1003-0000-4000-8000-000000000001', 'c17e1005-0000-4000-8000-000000000001', 1);
  insert into lab.result_revisions (id, result_id, execution_id, patient_id, facility_id, version, result_type,
    numeric_value, unit, abnormal_flag, entered_by, entered_by_membership_id, idempotency_key, request_sha256,
    correlation_id, revision_kind, supersedes_version, correction_reason)
  values ('c17e1015-0000-4000-8000-000000000001', 'c17e1014-0000-4000-8000-000000000001',
    'c17e1013-0000-4000-8000-000000000001', 'c17e1006-0000-4000-8000-000000000001',
    'c17e1002-0000-4000-8000-000000000001', 1, 'numeric', 6, 'g/dL', 'normal', 'c17e1003-0000-4000-8000-000000000001',
    'c17e1005-0000-4000-8000-000000000001', 'lrd-race-fixture-revision-0001', repeat('a', 64), 'lrd-race-fixture',
    'original', null, null);
  insert into lab.result_verifications (id, result_id, execution_id, patient_id, facility_id, result_version,
    verified_by, verified_by_membership_id, verified_at, reason, idempotency_key, request_sha256, correlation_id)
  values ('c17e1016-0000-4000-8000-000000000001', 'c17e1014-0000-4000-8000-000000000001',
    'c17e1013-0000-4000-8000-000000000001', 'c17e1006-0000-4000-8000-000000000001',
    'c17e1002-0000-4000-8000-000000000001', 1, 'c17e1003-0000-4000-8000-000000000001',
    'c17e1005-0000-4000-8000-000000000001', clock_timestamp(), 'Synthetic verification', 'lrd-race-fixture-verify-0001',
    repeat('a', 64), 'lrd-race-fixture');
  insert into lab.result_releases (id, verification_id, result_id, execution_id, patient_id, facility_id,
    result_version, released_by, released_by_membership_id, released_at, reason, idempotency_key, request_sha256,
    correlation_id)
  values ('c17e1017-0000-4000-8000-000000000001', 'c17e1016-0000-4000-8000-000000000001',
    'c17e1014-0000-4000-8000-000000000001', 'c17e1013-0000-4000-8000-000000000001',
    'c17e1006-0000-4000-8000-000000000001', 'c17e1002-0000-4000-8000-000000000001', 1,
    'c17e1003-0000-4000-8000-000000000001', 'c17e1005-0000-4000-8000-000000000001', timestamptz '2026-10-01 08:00+00',
    'Synthetic release', 'lrd-race-fixture-release-0001', repeat('b', 64), 'lrd-race-fixture');
end $d$$sql$ end
$race$;
-- lab-api's staff session for the race's doctor, and the mark both requests send.
create function pg_temp.race_session() returns text language sql immutable as $f$
  select $s$perform set_config('app.actor_subject', 'synthetic:lrd-race-1', true),
    set_config('app.facility_id', 'c17e1002-0000-4000-8000-000000000001', true),
    set_config('app.correlation_id', 'lrd-race-correlation', true),
    set_config('app.membership_id', 'c17e1005-0000-4000-8000-000000000001', true),
    set_config('app.purpose_of_use', 'direct-care', true), set_config('app.account_id', '', true),
    set_config('app.patient_id', '', true), set_config('app.session_id', '', true),
    set_config('app.self_authorized_until', '', true);$s$
$f$;
create function pg_temp.race_mark() returns text language sql immutable as $f$
  select $s$lab.record_result_discussion('c17e1006-0000-4000-8000-000000000001', 'c17e1014-0000-4000-8000-000000000001', 1,
    'lrd-race-key-0001-mark', repeat('9', 64))$s$
$f$;
-- The duplicate, here: its answer, or its SQLSTATE and message.
create function pg_temp.race_second() returns text language plpgsql as $f$
declare
  answer text;
begin
  execute 'do $d$ begin ' || pg_temp.race_session() || ' end $d$';
  execute format('select format(''%%s|%%s|%%s'', m.event_no, m.state, m.replayed) from %s m', pg_temp.race_mark())
    into answer;
  return answer;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
-- Whether the first request is in flight: marked, not committed (in its pg_sleep), waiting up to 5 seconds for it; and
-- whether it holds an advisory lock meanwhile. pg_stat_activity's state is read once per transaction and then kept
-- (wait_event is read live), and the suite is one transaction: each poll discards that snapshot first, or a first
-- poll that finds the first request still idle would find it idle at every poll.
create function pg_temp.race_in_flight(first_pid integer) returns text language plpgsql as $f$
begin
  for attempt in 1 .. 200 loop
    perform pg_stat_clear_snapshot();
    if exists (select 1 from pg_stat_activity activity
                where activity.pid = first_pid and activity.state = 'active' and activity.wait_event = 'PgSleep') then
      return 'in flight, ' || case when exists (select 1 from pg_locks held
                                                 where held.pid = first_pid and held.locktype = 'advisory'
                                                   and held.granted)
                                   then 'holding its advisory lock' else 'no advisory lock' end;
    end if;
    perform pg_sleep(0.025);
  end loop;
  return 'not in flight';
end
$f$;
grant execute on function pg_temp.race_fixtures(boolean), pg_temp.race_session(), pg_temp.race_mark(),
  pg_temp.race_second(), pg_temp.race_in_flight(integer) to public;
select public.dblink_connect('q180_setup',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_connect('q180_first',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_exec('q180_setup', pg_temp.race_fixtures(true)) as cleaned \gset
select public.dblink_exec('q180_setup', pg_temp.race_fixtures(false)) as committed \gset
select pid as q180_first_pid from public.dblink('q180_first', 'select pg_backend_pid()') as first(pid integer) \gset
-- The first request, as hid_lab_runtime in the Lab API's session, in flight: it marks, then holds its transaction
-- (and the version's advisory lock) open for 1.5 seconds before it commits.
select public.dblink_send_query('q180_first', 'do $d$ begin execute ''set local role hid_lab_runtime''; '
  || pg_temp.race_session() || ' perform * from ' || pg_temp.race_mark() || '; perform pg_sleep(1.5); end $d$')
  as sent \gset
select pg_temp.race_in_flight(:q180_first_pid) as q180_race_first \gset
set local role hid_lab_runtime;
select pg_temp.race_second() as q180_race_second \gset
reset role;
select status as q180_race_first_done from public.dblink_get_result('q180_first') as first(status text) \gset
select count(*) as q180_race_rest from public.dblink_get_result('q180_first') as first(status text) \gset
select count(*) || ' event, ' || coalesce(string_agg(event.event_no || ':' || event.kind || ':' || event.actor_kind, ','),
         'none') as q180_race_events
  from lab.result_discussion_events event where event.result_id = 'c17e1014-0000-4000-8000-000000000001' \gset
select public.dblink_exec('q180_setup', pg_temp.race_fixtures(true)) as cleaned \gset
-- Every table the case wrote, the own-work row 0133's trigger adds included.
select (select count(*) from identity.organizations where id::text like 'c17e%')
       + (select count(*) from identity.facilities where id::text like 'c17e%')
       + (select count(*) from auth.accounts where id::text like 'c17e%')
       + (select count(*) from identity.staff where id::text like 'c17e%')
       + (select count(*) from identity.staff_facility_memberships where id::text like 'c17e%')
       + (select count(*) from auth.account_roles where id::text like 'c17e%')
       + (select count(*) from identity.patients where id::text like 'c17e%')
       + (select count(*) from identity.consent_grants where id::text like 'c17e%')
       + (select count(*) from ehr.encounters where id::text like 'c17e%')
       + (select count(*) from ehr.lab_requests where id::text like 'c17e%')
       + (select count(*) from lab.work_items where id::text like 'c17e%')
       + (select count(*) from identity.own_work_patients where facility_id::text like 'c17e%')
       + (select count(*) from lab.work_item_requested_tests where id::text like 'c17e%')
       + (select count(*) from lab.test_executions where id::text like 'c17e%')
       + (select count(*) from lab.results where id::text like 'c17e%')
       + (select count(*) from lab.result_revisions where id::text like 'c17e%')
       + (select count(*) from lab.result_verifications where id::text like 'c17e%')
       + (select count(*) from lab.result_releases where id::text like 'c17e%')
       + (select count(*) from lab.result_discussion_events where result_id::text like 'c17e%') as q180_race_left \gset
select public.dblink_disconnect('q180_first') as disconnected \gset
select public.dblink_disconnect('q180_setup') as disconnected \gset
select pg_temp.expect('A6 a duplicate sent while the first is in flight waits for the version''s advisory lock and '
  || 'answers the first''s event, replayed; one event; the case''s rows are gone after',
  'in flight, holding its advisory lock | 1|discussed|t | DO | 1 event, 1:discussed:staff | 0 left',
  :'q180_race_first' || ' | ' || :'q180_race_second' || ' | ' || :'q180_race_first_done' || ' | '
  || :'q180_race_events' || ' | ' || :'q180_race_left' || ' left');
\else
\echo '0182 suite: dblink is not available on this server, so A5, A5b and A5c (the busy refusals) and A6 (a duplicate in flight) are skipped'
\endif

-- B. The data path. Fixtures (#177's, and patient PC for the note's changes). IDs:
-- c179KKKK-0000-4000-8000-00000000NNNN (KKKK the kind, NNNN the number). Facilities 1 FA (clinic and its lab), 2 FB (the lab FA routes
-- to), 3 FC (another clinic). Staff n: 1 doctor at FA (write grant for PA and
-- PB), 2 nurse at FA (write grant), 3 doctor at FA (no grant), 4 doctor at FA
-- (break-glass grant only), 5 doctor at FA (read grant only), 6 lab at FB, 7
-- doctor at FC (write grant at FC), 8 lab at FA, 10 doctor at FB (write grant for PA at FB, the performing facility of
-- the routed results). Patients 1 PA, 2 PB and 3 PC,
-- each with a live patient session; staff 1 (at FA) and 7 (at FC) hold write
-- grants for PC.
-- The blocks between "-- Race fixture: begin" and "-- Race fixture: end", here
-- and in section E, are also what
-- services/ehr-api/scripts/lab-result-discussion-race-checks.mjs commits for
-- its two-session checks: SQL only in them, no psql command.
-- Race fixture: begin
create function pg_temp.lrd_id(kind integer, n integer) returns uuid language sql immutable as $$
  select format('c179%s-0000-4000-8000-%s', lpad(kind::text, 4, '0'), lpad(n::text, 12, '0'))::uuid
$$;

set local session_replication_role = replica;
insert into identity.organizations (id, name, slug) values
  (pg_temp.lrd_id(1001, 1), 'Discussion Suite Organization', 'discussion-suite-organization');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
select pg_temp.lrd_id(1002, n), pg_temp.lrd_id(1001, 1), 'Discussion Suite Facility ' || n, 'LRD-SUITE-' || n,
       'Africa/Lagos', true, 'verified'
  from generate_series(1, 3) n;
insert into auth.accounts (id, subject, email, display_name, status)
select pg_temp.lrd_id(1003, n), 'synthetic:lrd-' || n, 'lrd-' || n || '@example.invalid', 'Discussion Suite ' || n,
       'active'
  from (select generate_series(1, 8) union all select 10 union all select 11 union all select 12 union all select 13) s(n);
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select pg_temp.lrd_id(1004, m.n), pg_temp.lrd_id(1003, m.n), 'Discussion Suite ' || m.n,
       'lrd-' || m.n || '@example.invalid', 'verified', m.role_code
  from (values (1, 'doctor', 1), (2, 'nurse', 1), (3, 'doctor', 1), (4, 'doctor', 1), (5, 'doctor', 1),
               (6, 'lab', 2), (7, 'doctor', 3), (8, 'lab', 1), (10, 'doctor', 2)) m(n, role_code, facility);
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, active)
select pg_temp.lrd_id(1005, m.n), pg_temp.lrd_id(1004, m.n), pg_temp.lrd_id(1003, m.n), pg_temp.lrd_id(1001, 1),
       pg_temp.lrd_id(1002, m.facility), m.role_code, m.role_code, true
  from (values (1, 'doctor', 1), (2, 'nurse', 1), (3, 'doctor', 1), (4, 'doctor', 1), (5, 'doctor', 1),
               (6, 'lab', 2), (7, 'doctor', 3), (8, 'lab', 1), (10, 'doctor', 2)) m(n, role_code, facility);
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select pg_temp.lrd_id(1021, m.n), pg_temp.lrd_id(1003, m.n), m.role_code, 'facility', pg_temp.lrd_id(1005, m.n),
       pg_temp.lrd_id(1002, m.facility), 'Synthetic discussion suite role'
  from (values (1, 'doctor', 1), (2, 'nurse', 1), (3, 'doctor', 1), (4, 'doctor', 1), (5, 'doctor', 1),
               (6, 'lab', 2), (7, 'doctor', 3), (8, 'lab', 1), (10, 'doctor', 2)) m(n, role_code, facility);
insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, gender, dob, status) values
  (pg_temp.lrd_id(1006, 1), pg_temp.lrd_id(1003, 11), 'HID-LRDPATA', 'Adaeze', 'Fictional', 'Adaeze Fictional',
   'female', '1990-01-01', 'active'),
  (pg_temp.lrd_id(1006, 2), pg_temp.lrd_id(1003, 12), 'HID-LRDPATB', 'Bayo', 'Fictional', 'Bayo Fictional',
   'male', '1988-02-02', 'active'),
  (pg_temp.lrd_id(1006, 3), pg_temp.lrd_id(1003, 13), 'HID-LRDPATC', 'Chiamaka', 'Fictional', 'Chiamaka Fictional',
   'female', '1992-03-03', 'active');
insert into auth.sessions (id, account_id, family_id, refresh_token_sha256, access_jti, account_token_version,
  authentication_method, issued_at, expires_at, absolute_expires_at, session_kind, patient_id)
select pg_temp.lrd_id(1007, n), pg_temp.lrd_id(1003, 10 + n), pg_temp.lrd_id(1007, n),
       md5('lrd-session-' || n) || md5('lrd-session-' || n), gen_random_uuid(), 1, 'password',
       clock_timestamp() - interval '1 minute', clock_timestamp() + interval '1 hour',
       clock_timestamp() + interval '2 hours', 'patient', pg_temp.lrd_id(1006, n)
  from generate_series(1, 3) n;
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope,
  status, reason, starts_at, expires_at, break_glass, purpose_of_use)
select pg_temp.lrd_id(1008, g.n), pg_temp.lrd_id(1006, g.patient), pg_temp.lrd_id(1004, g.staff),
       pg_temp.lrd_id(1003, g.staff), pg_temp.lrd_id(1005, g.staff), pg_temp.lrd_id(1002, g.facility), g.scope,
       'active', 'Synthetic discussion suite grant', clock_timestamp() - interval '1 hour',
       clock_timestamp() + interval '1 day', g.scope = 'break_glass', g.purpose
  from (values (1, 1, 1, 1, 'write_records', 'direct-care'), (2, 1, 2, 1, 'write_records', 'direct-care'),
               (3, 1, 4, 1, 'break_glass', 'emergency'), (4, 1, 5, 1, 'read_records', 'direct-care'),
               (5, 1, 7, 3, 'write_records', 'direct-care'), (6, 2, 1, 1, 'write_records', 'direct-care'),
               (7, 3, 1, 1, 'write_records', 'direct-care'), (8, 3, 7, 3, 'write_records', 'direct-care'),
               (9, 1, 10, 2, 'write_records', 'direct-care'))
         g(n, patient, staff, facility, scope, purpose);

-- One Lab chain per result n: encounter and lab request at the ordering
-- facility; work item, requested test, execution and result at the lab
-- facility (another one when route is given); revisions 1..current, verified
-- and released 1..released; an invalidation of the last released version.
-- imported: the encounter is the patient's "Imported paper records" visit at
-- that facility (0113's shape: type other, completed, ended when started);
-- name_only: the test by its name, every code pair null (0166).
create function pg_temp.lrd_chain(n integer, patient integer, lab_facility integer, ordering_facility integer,
  encounter_status text, request_status text, route integer, released integer, current_version integer,
  flag text, invalidated boolean, test_name text, imported boolean default false, name_only boolean default false)
returns void language plpgsql as $f$
declare
  clinician integer := case ordering_facility when 3 then 7 else 1 end;
  scientist integer := case lab_facility when 2 then 6 when 3 then 7 else 8 end;
  v integer;
begin
  if imported then
    insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type,
      status, started_at, ended_at, chief_complaint, imported_paper_records)
    values (pg_temp.lrd_id(1009, n), pg_temp.lrd_id(1006, patient), pg_temp.lrd_id(1002, ordering_facility),
      pg_temp.lrd_id(1003, clinician), pg_temp.lrd_id(1005, clinician), 'other', 'completed',
      timestamptz '2026-09-01 08:00+00', timestamptz '2026-09-01 08:00+00', 'Imported paper records (Migrate)', true);
  else
    insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type,
      status, started_at, ended_at)
    values (pg_temp.lrd_id(1009, n), pg_temp.lrd_id(1006, patient), pg_temp.lrd_id(1002, ordering_facility),
      pg_temp.lrd_id(1003, clinician), pg_temp.lrd_id(1005, clinician), 'ambulatory', encounter_status,
      clock_timestamp() - interval '2 days',
      case when encounter_status = 'completed' then clock_timestamp() - interval '1 day' end);
  end if;
  insert into ehr.lab_requests (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
    test_code_system, test_code, test_display, priority, status, clinical_information, created_at)
  values (pg_temp.lrd_id(1010, n), pg_temp.lrd_id(1009, n), pg_temp.lrd_id(1006, patient),
    pg_temp.lrd_id(1002, ordering_facility), pg_temp.lrd_id(1003, clinician), pg_temp.lrd_id(1005, clinician),
    case when not name_only then 'http://loinc.org' end, case when not name_only then '718-7' end, test_name,
    'routine', request_status, 'Synthetic discussion suite order',
    clock_timestamp() - interval '2 days');
  insert into lab.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_order_id,
    source_ehr_order_version, source_encounter_id, priority, test_code_system, test_code, test_name, requested_by,
    requested_at, accepted_by, accepted_by_membership_id, idempotency_key, request_sha256, correlation_id,
    order_route_id)
  values (pg_temp.lrd_id(1011, n), pg_temp.lrd_id(1006, patient), pg_temp.lrd_id(1002, lab_facility),
    pg_temp.lrd_id(1002, ordering_facility), pg_temp.lrd_id(1010, n), 1, pg_temp.lrd_id(1009, n), 'routine',
    case when not name_only then 'http://loinc.org' end, case when not name_only then '718-7' end, test_name,
    pg_temp.lrd_id(1003, clinician), clock_timestamp() - interval '2 days',
    pg_temp.lrd_id(1003, scientist), pg_temp.lrd_id(1005, scientist), 'lrd-fixture-work-' || lpad(n::text, 4, '0'),
    repeat('a', 64), 'lrd-fixture', case when route is not null then pg_temp.lrd_id(1019, route) end);
  insert into lab.work_item_requested_tests (id, work_item_id, facility_id, patient_id, ordinal, code_system, code,
    name)
  values (pg_temp.lrd_id(1012, n), pg_temp.lrd_id(1011, n), pg_temp.lrd_id(1002, lab_facility),
    pg_temp.lrd_id(1006, patient), 1, case when not name_only then 'http://loinc.org' end,
    case when not name_only then '718-7' end, test_name);
  insert into lab.test_executions (id, accession_id, specimen_id, requested_test_id, patient_id, facility_id, status,
    started_by, started_by_membership_id, started_at, completed_by, completed_by_membership_id, completed_at,
    idempotency_key, request_sha256, correlation_id, row_version)
  values (pg_temp.lrd_id(1013, n), gen_random_uuid(), gen_random_uuid(), pg_temp.lrd_id(1012, n),
    pg_temp.lrd_id(1006, patient), pg_temp.lrd_id(1002, lab_facility), 'completed', pg_temp.lrd_id(1003, scientist),
    pg_temp.lrd_id(1005, scientist), clock_timestamp(), pg_temp.lrd_id(1003, scientist),
    pg_temp.lrd_id(1005, scientist), clock_timestamp(), 'lrd-fixture-execution-' || lpad(n::text, 4, '0'),
    repeat('a', 64), 'lrd-fixture', 2);
  insert into lab.results (id, execution_id, patient_id, facility_id, created_by, created_by_membership_id,
    current_version)
  values (pg_temp.lrd_id(1014, n), pg_temp.lrd_id(1013, n), pg_temp.lrd_id(1006, patient),
    pg_temp.lrd_id(1002, lab_facility), pg_temp.lrd_id(1003, scientist), pg_temp.lrd_id(1005, scientist),
    current_version);
  for v in 1 .. current_version loop
    perform pg_temp.lrd_revision(n, v, flag);
  end loop;
  for v in 1 .. released loop
    perform pg_temp.lrd_release(n, v);
  end loop;
  if invalidated then
    insert into lab.result_invalidations (result_id, execution_id, patient_id, facility_id, result_version,
      disposition, actor_id, actor_membership_id, reason, idempotency_key, request_sha256, correlation_id)
    select r.id, r.execution_id, r.patient_id, r.facility_id, released, 'entered_in_error', r.created_by,
           r.created_by_membership_id, 'Synthetic entered in error', 'lrd-fixture-void-' || lpad(n::text, 4, '0'),
           repeat('a', 64), 'lrd-fixture'
      from lab.results r where r.id = pg_temp.lrd_id(1014, n);
  end if;
end $f$;
create function pg_temp.lrd_revision(n integer, v integer, flag text) returns void language sql as $f$
  insert into lab.result_revisions (id, result_id, execution_id, patient_id, facility_id, version, result_type,
    numeric_value, unit, abnormal_flag, entered_by, entered_by_membership_id, idempotency_key, request_sha256,
    correlation_id, revision_kind, supersedes_version, correction_reason)
  select pg_temp.lrd_id(1015, n * 10 + v), r.id, r.execution_id, r.patient_id, r.facility_id, v, 'numeric', 5 + v,
         'g/dL', flag, r.created_by, r.created_by_membership_id,
         'lrd-fixture-revision-' || lpad((n * 10 + v)::text, 4, '0'), repeat('a', 64), 'lrd-fixture',
         case when v = 1 then 'original' else 'correction' end, case when v > 1 then v - 1 end,
         case when v > 1 then 'Synthetic correction' end
    from lab.results r where r.id = pg_temp.lrd_id(1014, n)
$f$;
create function pg_temp.lrd_release(n integer, v integer) returns void language sql as $f$
  insert into lab.result_verifications (id, result_id, execution_id, patient_id, facility_id, result_version,
    verified_by, verified_by_membership_id, verified_at, reason, idempotency_key, request_sha256, correlation_id)
  select pg_temp.lrd_id(1016, n * 10 + v), r.id, r.execution_id, r.patient_id, r.facility_id, v, r.created_by,
         r.created_by_membership_id, clock_timestamp(), 'Synthetic verification',
         'lrd-fixture-verify-' || lpad((n * 10 + v)::text, 4, '0'), repeat('a', 64), 'lrd-fixture'
    from lab.results r where r.id = pg_temp.lrd_id(1014, n);
  insert into lab.result_releases (id, verification_id, result_id, execution_id, patient_id, facility_id,
    result_version, released_by, released_by_membership_id, released_at, reason, idempotency_key, request_sha256,
    correlation_id)
  select pg_temp.lrd_id(1017, n * 10 + v), pg_temp.lrd_id(1016, n * 10 + v), r.id, r.execution_id, r.patient_id,
         r.facility_id, v, r.created_by, r.created_by_membership_id,
         timestamptz '2026-10-01 08:00+00' + make_interval(hours => n, mins => v), 'Synthetic release',
         'lrd-fixture-release-' || lpad((n * 10 + v)::text, 4, '0'), repeat('b', 64), 'lrd-fixture'
    from lab.results r where r.id = pg_temp.lrd_id(1014, n)
$f$;
-- A route from FA to FB for chain n, accepted (or cancelled as wrong
-- patient), and the result reports that came back to FA.
create function pg_temp.lrd_route(n integer, ended text) returns void language sql as $f$
  insert into ehr.order_routes (id, kind, patient_id, ordering_organization_id, ordering_facility_id,
    source_lab_request_id, source_encounter_id, source_order_version, receiving_organization_id,
    receiving_facility_id, state, sent_by_account_id, sent_by_membership_id, created_at, respond_by,
    patient_agreement, attestation_text_version, attested_by_name, attested_receiving_facility_name,
    orderer_account_id, orderer_membership_id, orderer_name, test_code_system, test_code, test_display, priority,
    requested_at, accepted_at, accepted_by_account_id, accepted_by_membership_id, accept_idempotency_key,
    accept_request_sha256, lab_work_item_id, writes_end_at, access_ends_at, ended_at, ended_kind, idempotency_key,
    request_sha256, correlation_id)
  values (pg_temp.lrd_id(1019, n), 'lab_request', pg_temp.lrd_id(1006, 1), pg_temp.lrd_id(1001, 1),
    pg_temp.lrd_id(1002, 1), pg_temp.lrd_id(1010, n), pg_temp.lrd_id(1009, n), 1, pg_temp.lrd_id(1001, 1),
    pg_temp.lrd_id(1002, 2), case when ended is null then 'accepted' else 'cancelled' end, pg_temp.lrd_id(1003, 1),
    pg_temp.lrd_id(1005, 1), timestamptz '2026-10-01 07:00+00', timestamptz '2026-10-01 07:00+00' + interval '168 hours',
    'clinician_attested', 'order-route-lab-attestation-v1', 'Discussion Suite 1', 'Discussion Suite Facility 2',
    pg_temp.lrd_id(1003, 1), pg_temp.lrd_id(1005, 1), 'Discussion Suite 1', 'http://loinc.org', '718-7',
    'Routed Test ' || n, 'routine', timestamptz '2026-10-01 07:00+00', timestamptz '2026-10-01 07:30+00',
    pg_temp.lrd_id(1003, 6), pg_temp.lrd_id(1005, 6), 'lrd-fixture-accept-' || lpad(n::text, 4, '0'),
    repeat('c', 64), pg_temp.lrd_id(1011, n), timestamptz '2026-10-20 07:30+00', timestamptz '2026-10-30 07:30+00',
    case when ended is not null then timestamptz '2026-10-02 07:30+00' end, ended,
    'lrd-fixture-route-' || lpad(n::text, 4, '0'), repeat('d', 64), 'lrd-fixture')
$f$;
create function pg_temp.lrd_report(n integer, kind text, v integer, flag text default 'normal') returns void
language sql as $f$
  insert into lab.order_route_result_reports (route_id, work_item_id, result_id, result_version, kind,
    test_code_system, test_code, test_name, result_type, numeric_value, unit, abnormal_flag, revision_kind,
    occurred_at, performing_facility_id)
  values (pg_temp.lrd_id(1019, n), pg_temp.lrd_id(1011, n), pg_temp.lrd_id(1014, n), v, kind, 'http://loinc.org',
    '718-7', 'Routed Test ' || n, case when kind = 'released' then 'numeric' end,
    case when kind = 'released' then 6 end, case when kind = 'released' then 'g/dL' end,
    case when kind = 'released' then flag end, case when kind = 'released' then 'original' end,
    timestamptz '2026-10-01 08:00+00' + make_interval(hours => n), pg_temp.lrd_id(1002, 2))
$f$;

-- Chains (patient, lab facility, ordering facility, encounter, request, route,
-- released, current, flag, invalidated, test).
select pg_temp.lrd_chain(1, 1, 1, 1, 'completed', 'active', null, 1, 1, 'normal', false, 'Haemoglobin');
select pg_temp.lrd_chain(2, 1, 1, 1, 'in_progress', 'active', null, 1, 1, 'normal', false, 'Haemoglobin');
select pg_temp.lrd_chain(3, 1, 1, 1, 'cancelled', 'active', null, 1, 1, 'normal', false, 'Haemoglobin');
select pg_temp.lrd_chain(4, 1, 1, 1, 'entered_in_error', 'active', null, 1, 1, 'normal', false, 'Haemoglobin');
select pg_temp.lrd_chain(5, 1, 1, 1, 'completed', 'cancelled', null, 1, 1, 'normal', false, 'Haemoglobin');
select pg_temp.lrd_chain(6, 1, 1, 1, 'completed', 'entered_in_error', null, 1, 1, 'normal', false, 'Haemoglobin');
select pg_temp.lrd_chain(7, 1, 2, 1, 'completed', 'active', 7, 1, 1, 'normal', false, 'Routed Test 7');
select pg_temp.lrd_chain(8, 1, 2, 1, 'completed', 'active', 8, 1, 1, 'normal', false, 'Routed Test 8');
select pg_temp.lrd_chain(9, 2, 1, 1, 'completed', 'active', null, 1, 1, 'normal', false, 'Haemoglobin');
select pg_temp.lrd_chain(10, 1, 3, 3, 'completed', 'active', null, 1, 1, 'normal', false, 'Haemoglobin');
select pg_temp.lrd_chain(11, 1, 1, 1, 'completed', 'completed', null, 1, 2, 'normal', false, 'Haemoglobin');
select pg_temp.lrd_chain(12, 1, 1, 1, 'completed', 'active', null, 1, 1, 'normal', true, 'Haemoglobin');
select pg_temp.lrd_chain(13, 1, 2, 1, 'completed', 'active', 13, 1, 1, 'normal', false, 'Routed Test 13');
select pg_temp.lrd_chain(14, 1, 1, 1, 'completed', 'on_hold', null, 1, 1, 'critical_candidate', false, 'Potassium');
select pg_temp.lrd_chain(15, 1, 2, 1, 'completed', 'active', 15, 1, 1, 'normal', false, 'Routed Test 15');
select pg_temp.lrd_chain(16, 1, 1, 1, 'completed', 'active', null, 0, 1, 'normal', false, 'Haemoglobin');
select pg_temp.lrd_route(7, 'wrong_patient'), pg_temp.lrd_route(8, null), pg_temp.lrd_route(13, null),
       pg_temp.lrd_route(15, null);
select pg_temp.lrd_report(7, 'released', 1), pg_temp.lrd_report(8, 'released', 1),
       pg_temp.lrd_report(13, 'released', 1), pg_temp.lrd_report(13, 'entered_in_error', 1),
       pg_temp.lrd_report(15, 'released', 1);
-- Patient PC (the note's changes): an Imported paper records visit at FA with no signed note (31) and one at FC with
-- a signed note (32), each with a released result; two name-only tests from finished visits, "Retroviral screening"
-- (33; a sensitive name) and "Full blood count" (34; an ordinary one); lab-api gates both, as they have no code (#426;
-- its discussion-suite-fixtures.spec.ts checks it); and an ordinary finished visit (35).
select pg_temp.lrd_chain(31, 3, 1, 1, 'completed', 'active', null, 1, 1, 'normal', false, 'Haemoglobin', true);
select pg_temp.lrd_chain(32, 3, 3, 3, 'completed', 'active', null, 1, 1, 'normal', false, 'Haemoglobin', true);
select pg_temp.lrd_chain(33, 3, 1, 1, 'completed', 'active', null, 1, 1, 'normal', false, 'Retroviral screening', false, true);
select pg_temp.lrd_chain(34, 3, 1, 1, 'completed', 'active', null, 1, 1, 'normal', false, 'Full blood count', false, true);
select pg_temp.lrd_chain(35, 3, 1, 1, 'completed', 'active', null, 1, 1, 'normal', false, 'Haemoglobin');
insert into ehr.clinical_notes (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  note_type, title, status, signed_at, signed_by)
values (pg_temp.lrd_id(1022, 32), pg_temp.lrd_id(1009, 32), pg_temp.lrd_id(1006, 3), pg_temp.lrd_id(1002, 3),
  pg_temp.lrd_id(1003, 7), pg_temp.lrd_id(1005, 7), 'imported', 'Imported paper record', 'signed',
  timestamptz '2026-09-01 09:00+00', pg_temp.lrd_id(1003, 7));
set local session_replication_role = origin;
-- Race fixture: end

do $$
declare owner_role text := (select proowner::regrole::text from pg_proc
                             where oid = 'lab.patient_self_result_gates(uuid,uuid[],uuid[])'::regprocedure);
begin
  perform set_config('lrd_suite.owner_bypasses_rls',
    (select (rolsuper or rolbypassrls)::text from pg_roles where rolname = owner_role), true);
  perform set_config('lrd_suite.audit_before', (select count(*)::text from audit.events), true);
end $$;

create temporary table lrd_cases (
  seq serial, name text primary key, expected text not null, actual text
) on commit drop;

-- Runs a statement as run_as: 'ok', or the SQLSTATE and message it raised.
-- With keep = false a successful statement is undone.
create function pg_temp.lrd_try(run_as text, statement text, keep boolean) returns text language plpgsql as $$
declare outcome text;
begin
  if run_as is not null then
    execute format('set local role %I', run_as);
  end if;
  begin
    execute statement;
    outcome := 'ok';
    if not keep then raise exception using errcode = 'P0001', message = 'lrd-suite: undo'; end if;
  exception when others then
    if sqlerrm <> 'lrd-suite: undo' then outcome := sqlstate || ' ' || sqlerrm; end if;
  end;
  reset role;
  return outcome;
end $$;
create function pg_temp.lrd_case(case_name text, expected text, statement text, keep boolean default true,
  run_as text default 'hid_lab_runtime')
returns void language plpgsql as $$
begin
  insert into lrd_cases (name, expected, actual) values (case_name, expected, pg_temp.lrd_try(run_as, statement, keep));
end $$;
-- Raises listing every case so far whose outcome differs; else a notice.
create function pg_temp.lrd_outcome(stage text) returns void language plpgsql as $$
declare
  mismatches text;
begin
  select string_agg(format('%s: expected %s, got %s', name, expected, actual), E'\n' order by seq)
    into mismatches
    from lrd_cases
   where actual is distinct from expected;
  if mismatches is not null then
    raise exception E'lab result discussion cases failed (owner bypasses row-level security: %):\n%',
      current_setting('lrd_suite.owner_bypasses_rls'), mismatches;
  end if;
  raise notice '%: % cases passed (owner_bypasses_rls: %)', stage,
    (select count(*) from lrd_cases), current_setting('lrd_suite.owner_bypasses_rls');
end $$;
-- A DO block that runs the query and raises P0001 unless its rows (as text,
-- sorted, joined with |) are the expected ones.
create function pg_temp.lrd_q(query text, expected text) returns text language sql as $f$
  select format($s$do $d$ declare got text; begin
    execute 'select string_agg(x::text, ''|'' order by x::text) from (' || %L || ') x' into got;
    if got is distinct from %L then
      raise exception using errcode = 'P0001', message = 'got ' || coalesce(got, 'nothing');
    end if; end $d$$s$, query, expected)
$f$;
-- lab-api's staff session (DatabaseService.withTransaction) for member n.
create function pg_temp.as_staff(n integer, purpose text default 'direct-care',
  correlation text default 'lrd-suite-correlation') returns void language sql as $f$
  select set_config('app.actor_subject', 'synthetic:lrd-' || n, true),
    set_config('app.facility_id', (select facility_id::text from identity.staff_facility_memberships
                                    where id = pg_temp.lrd_id(1005, n)), true),
    set_config('app.correlation_id', coalesce(correlation, ''), true),
    set_config('app.membership_id', pg_temp.lrd_id(1005, n)::text, true),
    set_config('app.purpose_of_use', purpose, true),
    set_config('app.account_id', '', true), set_config('app.patient_id', '', true),
    set_config('app.session_id', '', true), set_config('app.self_authorized_until', '', true);
$f$;
-- lab-api's patient session (DatabaseService.withPatientTransaction) for patient n.
create function pg_temp.as_patient(n integer) returns void language sql as $f$
  select set_config('app.actor_subject', 'synthetic:lrd-' || (10 + n), true),
    set_config('app.account_id', pg_temp.lrd_id(1003, 10 + n)::text, true),
    set_config('app.patient_id', pg_temp.lrd_id(1006, n)::text, true),
    set_config('app.session_id', pg_temp.lrd_id(1007, n)::text, true),
    set_config('app.self_authorized_until', (clock_timestamp() + interval '1 minute')::text, true),
    set_config('app.correlation_id', 'lrd-suite-patient-' || n, true),
    set_config('app.purpose_of_use', 'patient-self', true),
    set_config('app.facility_id', '', true), set_config('app.membership_id', '', true);
$f$;
create function pg_temp.as_nobody() returns void language sql as $f$
  select set_config('app.actor_subject', '', true), set_config('app.account_id', '', true),
    set_config('app.patient_id', '', true), set_config('app.session_id', '', true),
    set_config('app.self_authorized_until', '', true), set_config('app.correlation_id', '', true),
    set_config('app.purpose_of_use', '', true), set_config('app.facility_id', '', true),
    set_config('app.membership_id', '', true);
$f$;
-- Statement texts. r(n) is result n's id; the gate row of result n for
-- patient p as (released_version, finished_visit, discussed).
create function pg_temp.r(n integer) returns text language sql immutable as $$ select pg_temp.lrd_id(1014, n)::text $$;
-- The gate answers for the result ids it is given (lab-api passes its page's): ids() is every result of the
-- fixtures (1-60, and 9b's 2001-2040), gates(p) patient p's gate over all of them, as a FROM item; gate(p, n) asks
-- for result n alone.
create function pg_temp.ids() returns text language sql as $$
  select array(select pg_temp.lrd_id(1014, n) from generate_series(1, 60) n
               union all select pg_temp.lrd_id(1014, n) from generate_series(2001, 2040) n)::text
$$;
create function pg_temp.gates(p integer) returns text language sql as $f$
  select format('lab.patient_self_result_gates(%L, %L::uuid[])', pg_temp.lrd_id(1006, p), pg_temp.ids())
$f$;
create function pg_temp.gate(p integer, n integer) returns text language sql as $f$
  select format('select g.released_version, g.finished_visit, g.discussed '
    || 'from lab.patient_self_result_gates(%L, array[%L]::uuid[]) g where g.result_id = %L', pg_temp.lrd_id(1006, p),
    pg_temp.r(n), pg_temp.r(n))
$f$;
create function pg_temp.mark(n integer, v integer, key text, sha text, patient integer default 1) returns text
language sql as $f$
  select format('select m.event_no, m.state, m.finished_visit, m.replayed from lab.record_result_discussion(%L, %L, %s, %L, %L) m',
    pg_temp.lrd_id(1006, patient), pg_temp.r(n), v, key, sha)
$f$;
create function pg_temp.withdraw(n integer, v integer, code text, reason text, key text, sha text,
  patient integer default 1) returns text
language sql as $f$
  select format('select w.event_no, w.state, w.finished_visit, w.replayed from lab.withdraw_result_discussion(%L, %L, %s, %L, %L, %L, %L) w',
    pg_temp.lrd_id(1006, patient), pg_temp.r(n), v, code, reason, key, sha)
$f$;
-- One page of up to 201 rows (0182's bound, what lab-api asks for; all the suite's), from the first.
create function pg_temp.list_rows(query_tail text, patient integer default 1) returns text language sql as $f$
  select format('select %s from lab.list_result_discussions(%L, null, 201) l', query_tail,
    pg_temp.lrd_id(1006, patient))
$f$;
-- S2's equivalence. The gate and the list as f44e264a had them (the gate over every result of the patient, the whole
-- list), word for word but for their names, run as the 0182 functions' owner (copies_owned(), again after section
-- 9's transfer): the gate bounded by its ids and the paged list must answer exactly as these do.
create function pg_temp.gates_whole(p_patient_id uuid)
returns table (result_id uuid, released_version bigint, finished_visit boolean, discussed boolean)
language sql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
  select result_row.id, release.result_version,
         lab.result_visit_finished(work_item.source_encounter_id, work_item.source_ehr_order_id,
           work_item.order_route_id),
         coalesce((select event.kind = 'discussed'
                     from lab.result_discussion_events event
                    where event.result_id = result_row.id and event.result_version = release.result_version
                      and event.patient_id = result_row.patient_id
                    order by event.event_no desc
                    limit 1), false)
    from lab.results result_row
    join lateral (select max(released.result_version) as result_version
                    from lab.result_releases released
                   where released.result_id = result_row.id and released.patient_id = result_row.patient_id) release
      on release.result_version is not null
    join lab.test_executions execution
      on execution.id = result_row.execution_id and execution.patient_id = result_row.patient_id
    join lab.work_item_requested_tests requested
      on requested.id = execution.requested_test_id and requested.patient_id = result_row.patient_id
    join lab.work_items work_item
      on work_item.id = requested.work_item_id and work_item.patient_id = result_row.patient_id
   where lab.patient_self_context(p_patient_id) and result_row.patient_id = p_patient_id
$$;
create function pg_temp.list_whole(p_patient_id uuid)
returns table (
  result_id uuid,
  result_version bigint,
  test_code_system text,
  test_code text,
  test_name text,
  abnormal_flag text,
  released_at timestamptz,
  finished_visit boolean,
  discussion_state text,
  discussion_event_no integer,
  discussion_at timestamptz,
  discussion_by_membership_id uuid,
  discussion_by_system text,
  withdrawal_reason_code text
)
language plpgsql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
#variable_conflict use_column
declare
  v_correlation text := platform.current_correlation_id();
  v_subject text;
  v_membership uuid;
  v_facility uuid;
begin
  if v_correlation is null or length(v_correlation) not between 8 and 128 then
    raise exception using errcode = '42501', message = 'LAB_CONTEXT_REQUIRED';
  end if;
  if platform.current_purpose_of_use() is distinct from 'direct-care' then
    raise exception using errcode = '42501', message = 'PURPOSE_OF_USE_REQUIRED';
  end if;
  if p_patient_id is null then
    raise exception using errcode = '22023', message = 'RESULT_DISCUSSION_INVALID';
  end if;
  v_subject := platform.current_actor_subject();
  v_membership := platform.current_membership_id();
  v_facility := platform.current_facility_id();
  if not coalesce(auth.membership_has_permission(v_subject, v_membership, v_facility, 'lab.result.released.read'),
                  false) then
    raise exception using errcode = '42501', message = 'PERMISSION_DENIED';
  end if;
  if not coalesce(identity.has_active_consent_grant(p_patient_id, v_subject, v_membership, v_facility,
                    'read_records', 'direct-care'), false) then
    raise exception using errcode = '42501', message = 'PATIENT_ACCESS_DENIED';
  end if;
  return query
    select listed.result_id, listed.result_version, listed.test_code_system, listed.test_code, listed.test_name,
           listed.abnormal_flag, listed.released_at, listed.finished_visit, latest.kind, latest.event_no,
           latest.occurred_at, latest.actor_membership_id,
           case when latest.actor_kind = 'system' then latest.reason end, latest.reason_code
      from (
        -- The local path: this facility's own results.
        select result_row.id as result_id, release.result_version, requested.code_system as test_code_system,
               requested.code as test_code, requested.name as test_name, revision.abnormal_flag,
               release.released_at,
               lab.result_visit_finished(work_item.source_encounter_id, work_item.source_ehr_order_id,
                 work_item.order_route_id) as finished_visit
          from lab.results result_row
          join lab.test_executions execution
            on execution.id = result_row.execution_id and execution.patient_id = result_row.patient_id
          join lab.work_item_requested_tests requested
            on requested.id = execution.requested_test_id and requested.patient_id = result_row.patient_id
          join lab.work_items work_item
            on work_item.id = requested.work_item_id and work_item.patient_id = result_row.patient_id
          join lateral (select released.result_version, released.released_at
                          from lab.result_releases released
                         where released.result_id = result_row.id
                         order by released.result_version desc
                         limit 1) release on true
          join lab.result_revisions revision
            on revision.result_id = result_row.id and revision.version = release.result_version
         where result_row.patient_id = p_patient_id and result_row.facility_id = v_facility
           and not exists (select 1 from lab.result_invalidations invalidation
                            where invalidation.result_id = result_row.id
                              and invalidation.result_version >= release.result_version)
        union all
        -- The routed path: results reported back through routes this facility
        -- ordered for this patient.
        select report.result_id, report.result_version, report.test_code_system, report.test_code,
               report.test_name, report.abnormal_flag, report.occurred_at,
               lab.result_visit_finished(route.source_encounter_id, route.source_lab_request_id, route.id)
          from ehr.order_routes route
          join lateral (select distinct on (released.result_id) released.*
                          from lab.order_route_result_reports released
                         where released.route_id = route.id and released.kind = 'released'
                         order by released.result_id, released.result_version desc) report on true
         where route.patient_id = p_patient_id and route.kind = 'lab_request'
           and route.ordering_facility_id = v_facility
           and not exists (select 1 from lab.order_route_result_reports in_error
                            where in_error.route_id = route.id and in_error.result_id = report.result_id
                              and in_error.kind = 'entered_in_error'
                              and in_error.result_version >= report.result_version)
      ) listed
      left join lateral (select event.kind, event.event_no, event.occurred_at, event.actor_kind,
                                event.actor_membership_id, event.reason_code, event.reason
                           from lab.result_discussion_events event
                          where event.result_id = listed.result_id and event.result_version = listed.result_version
                            and event.patient_id = p_patient_id
                          order by event.event_no desc
                          limit 1) latest on true
     order by listed.released_at desc, listed.result_id;
end
$$;
create function pg_temp.copies_owned() returns void language plpgsql as $f$
declare
  owner_role text := (select proowner::regrole::text from pg_proc
                       where oid = 'lab.patient_self_result_gates(uuid,uuid[],uuid[])'::regprocedure);
begin
  execute format('alter function pg_temp.gates_whole(uuid) owner to %s', owner_role);
  execute format('alter function pg_temp.list_whole(uuid) owner to %s', owner_role);
end
$f$;
select pg_temp.copies_owned();
-- Patient p's gate against the whole gate, in the session at hand: (the whole gate's rows, all ids at once the same,
-- each id alone the same, the ids twice and a null the same, and with all ids or every second one named as held the
-- same but for the named ones without an active mark). ids() holds other patients' results too.
create function pg_temp.gate_same(p integer) returns text language sql as $f$
  select format($q$
    with whole as (select w.result_id, w.discussed, w::text as row_text from pg_temp.gates_whole(%1$L) w)
    select (select count(*) from whole),
           (select string_agg(g::text, '|' order by g.result_id)
              from lab.patient_self_result_gates(%1$L, %2$L::uuid[]) g)
             is not distinct from (select string_agg(whole.row_text, '|' order by whole.result_id) from whole),
           (select bool_and((select string_agg(g::text, '|')
                               from lab.patient_self_result_gates(%1$L, array[wanted.id]) g)
                              is not distinct from (select string_agg(whole.row_text, '|') from whole
                                                     where whole.result_id = wanted.id))
              from unnest(%2$L::uuid[]) wanted(id)),
           (select string_agg(g::text, '|' order by g.result_id)
              from lab.patient_self_result_gates(%1$L, %2$L::uuid[] || %2$L::uuid[] || array[null]::uuid[]) g)
             is not distinct from (select string_agg(whole.row_text, '|' order by whole.result_id) from whole),
           (select bool_and((select string_agg(g::text, '|' order by g.result_id)
                               from lab.patient_self_result_gates(%1$L, %2$L::uuid[], held.ids) g)
                              is not distinct from (select string_agg(whole.row_text, '|' order by whole.result_id)
                                                      from whole where whole.discussed or whole.result_id <> all(held.ids)))
              from (values (%2$L::uuid[]), (array(select named.id from unnest(%2$L::uuid[]) with ordinality named(id, n)
                                                   where named.n %% 2 = 0))) held(ids))
  $q$, pg_temp.lrd_id(1006, p), pg_temp.ids())
$f$;
-- Patient p's list walked as lab-api pages it (one row more than the page, to know whether another follows; the
-- cursor is the release_id of the last row shown), against the whole list (its rows have none of release_id,
-- record_patient_id, on_merged_record, earlier_flags and the reported text; every row here is on patient p's own
-- record, not a merged one, and section 7d reads the flags and the text): (rows, pages, the same rows in the same
-- order).
create function pg_temp.list_walk(p integer, page integer, out walked_rows integer, out walked_pages integer,
  out as_whole boolean) language plpgsql as $f$
declare
  patient uuid := pg_temp.lrd_id(1006, p);
  whole text[];
  walked text[] := '{}';
  got text[];
  after_id uuid;
  more boolean := true;
begin
  select coalesce(array_agg((to_jsonb(w) - 'ordinality')::text order by w.ordinality), '{}')
    into whole from pg_temp.list_whole(patient) with ordinality w;
  walked_pages := 0;
  while more loop
    select coalesce(array_agg((to_jsonb(l) - 'ordinality')::text order by l.ordinality), '{}')
      into got from lab.list_result_discussions(patient, after_id, page + 1) with ordinality l;
    more := cardinality(got) > page;
    walked := walked || array(select (got_row::jsonb - 'release_id' - 'record_patient_id' - 'on_merged_record'
                                       - 'earlier_flags' - 'reported_text' - 'reported_unit' - 'reported_range'
                                       - 'earlier_texts' - 'earlier_units' - 'earlier_ranges')::text
                                       || case when got_row::jsonb ->> 'record_patient_id' = patient::text
                                                 and got_row::jsonb ->> 'on_merged_record' = 'false' then ''
                                               else ' on another record' end
                                from unnest(got[1:page]) got_row);
    walked_pages := walked_pages + 1;
    if more then
      after_id := (got[page]::jsonb ->> 'release_id')::uuid;
    end if;
    if walked_pages > 1000 then
      raise exception 'lrd-suite: the walk does not end';
    end if;
  end loop;
  walked_rows := cardinality(walked);
  as_whole := walked = whole;
end
$f$;
-- The walks of patient p in pages of each size, and what they answer when the whole list has n rows.
create function pg_temp.walks(p integer, sizes integer[] default array[1, 3, 200]) returns text language sql as $f$
  select format('select w.* from unnest(%L::integer[]) size, pg_temp.list_walk(%s, size) w', sizes, p)
$f$;
create function pg_temp.walked(n integer, sizes integer[] default array[1, 3, 200]) returns text language sql as $f$
  select string_agg(format('(%s,%s,t)', n, greatest(1, ceil(n::numeric / size))::integer), '|'
                    order by format('(%s,%s,t)', n, greatest(1, ceil(n::numeric / size))::integer))
    from unnest(sizes) size
$f$;
-- The stages' equivalence cases: the gates of PA, PB and PC in their own sessions, PB's asked in PA's and PA's in a
-- staff session (no row, either way); PA's and PC's lists at FA and PC's at FC walked in pages of 1, 3 and 200.
create function pg_temp.equivalent(stage text) returns void language sql as $f$
  select pg_temp.as_patient(1);
  select pg_temp.lrd_case(stage || ' gate PA: bounded as whole', 'ok', pg_temp.lrd_q(pg_temp.gate_same(1), '(14,t,t,t,t)'));
  select pg_temp.lrd_case(stage || ' gate PB asked in PA''s session: no row either way', 'ok',
    pg_temp.lrd_q(pg_temp.gate_same(2), '(0,t,t,t,t)'));
  select pg_temp.as_patient(2);
  select pg_temp.lrd_case(stage || ' gate PB: bounded as whole', 'ok', pg_temp.lrd_q(pg_temp.gate_same(2), '(1,t,t,t,t)'));
  select pg_temp.as_patient(3);
  select pg_temp.lrd_case(stage || ' gate PC: bounded as whole', 'ok', pg_temp.lrd_q(pg_temp.gate_same(3), '(5,t,t,t,t)'));
  select pg_temp.as_staff(1);
  select pg_temp.lrd_case(stage || ' gate PA in a staff session: no row either way', 'ok',
    pg_temp.lrd_q(pg_temp.gate_same(1), '(0,t,t,t,t)'));
  select pg_temp.lrd_case(stage || ' list PA at FA: every page as the whole list', 'ok',
    pg_temp.lrd_q(pg_temp.walks(1), pg_temp.walked(11)));
  select pg_temp.lrd_case(stage || ' list PC at FA: every page as the whole list', 'ok',
    pg_temp.lrd_q(pg_temp.walks(3), pg_temp.walked(4)));
  select pg_temp.as_staff(7);
  select pg_temp.lrd_case(stage || ' list PC at FC: every page as the whole list', 'ok',
    pg_temp.lrd_q(pg_temp.walks(3), pg_temp.walked(1)));
  select pg_temp.as_nobody();
$f$;

-- EQ1. S2's equivalence on the fixtures as made: corrections (11's pending), unfinished, routed (one ended
-- wrong_patient, one in error), invalidated, unreleased, imported, name-only and critical results.
select pg_temp.equivalent('EQ1 the fixtures:');

-- 3. The patient gate: finished visits only (D-F), isolation (G1-G9).
select pg_temp.as_patient(1);
select pg_temp.lrd_case('G1 completed encounter, active request: finished, not discussed', 'ok',
  pg_temp.lrd_q(pg_temp.gate(1, 1), '(1,t,f)'));
select pg_temp.lrd_case('G2 encounter in progress: not finished', 'ok', pg_temp.lrd_q(pg_temp.gate(1, 2), '(1,f,f)'));
select pg_temp.lrd_case('G3 encounter cancelled: not finished', 'ok', pg_temp.lrd_q(pg_temp.gate(1, 3), '(1,f,f)'));
select pg_temp.lrd_case('G4 encounter entered in error: not finished', 'ok',
  pg_temp.lrd_q(pg_temp.gate(1, 4), '(1,f,f)'));
select pg_temp.lrd_case('G5 request cancelled: not finished', 'ok', pg_temp.lrd_q(pg_temp.gate(1, 5), '(1,f,f)'));
select pg_temp.lrd_case('G6 request entered in error: not finished', 'ok',
  pg_temp.lrd_q(pg_temp.gate(1, 6), '(1,f,f)'));
select pg_temp.lrd_case('G7 routed, the route ended wrong_patient: not finished', 'ok',
  pg_temp.lrd_q(pg_temp.gate(1, 7), '(1,f,f)'));
select pg_temp.lrd_case('G8 routed, ordinary: finished', 'ok', pg_temp.lrd_q(pg_temp.gate(1, 8), '(1,t,f)'));
select pg_temp.lrd_case('G8b request on hold: finished; another facility''s result too', 'ok',
  pg_temp.lrd_q(format('select count(*) filter (where g.finished_visit) from %s g '
    || 'where g.result_id in (%L, %L)', pg_temp.gates(1), pg_temp.r(14), pg_temp.r(10)), '(2)'));
select pg_temp.lrd_case('G8c the last released version, not the pending correction', 'ok',
  pg_temp.lrd_q(pg_temp.gate(1, 11), '(1,t,f)'));
select pg_temp.lrd_case('G8d one row per released result of the patient (none unreleased, none of PB)', 'ok',
  pg_temp.lrd_q(format('select count(*), count(*) filter (where g.result_id = %L) from %s g',
    pg_temp.r(16), pg_temp.gates(1)), '(14,0)'));
select pg_temp.lrd_case('G9a patient A''s session asking for B: no row', 'ok',
  pg_temp.lrd_q(format('select count(*) from %s g', pg_temp.gates(2)), '(0)'));
select pg_temp.as_patient(2);
select pg_temp.lrd_case('G9b patient B''s own session: B''s result', 'ok', pg_temp.lrd_q(pg_temp.gate(2, 9), '(1,t,f)'));
select pg_temp.as_nobody();
select pg_temp.lrd_case('G9c no patient context: no row', 'ok',
  pg_temp.lrd_q(format('select count(*) from %s g', pg_temp.gates(1)), '(0)'));
select pg_temp.as_staff(1);
select pg_temp.lrd_case('G9d staff context: no row', 'ok',
  pg_temp.lrd_q(format('select count(*) from %s g', pg_temp.gates(1)), '(0)'));

-- 4. G11: the Lab runtime itself reads no work item in a patient session and
-- has no right on the event table.
select pg_temp.as_patient(1);
select pg_temp.lrd_case('G11a hid_lab_runtime sees no work item in a patient session', 'ok',
  pg_temp.lrd_q('select count(*) from lab.work_items', '(0)'));
select pg_temp.lrd_case('G11b hid_lab_runtime sees the patient''s results (unchanged)', 'ok',
  pg_temp.lrd_q(format('select count(*) > 0 from lab.results where patient_id = %L', pg_temp.lrd_id(1006, 1)), '(t)'));
select pg_temp.lrd_case('G11c select events refused', '42501 permission denied for table result_discussion_events',
  'select * from lab.result_discussion_events');
select pg_temp.as_staff(1);
select pg_temp.lrd_case('G11d insert event refused', '42501 permission denied for table result_discussion_events',
  format($s$insert into lab.result_discussion_events (result_id, result_version, patient_id, result_facility_id,
    event_no, kind, actor_account_id, actor_membership_id, actor_facility_id, idempotency_key, request_sha256,
    correlation_id) values (%L, 1, %L, %L, 1, 'discussed', %L, %L, %L, 'lrd-suite-direct-insert', repeat('e', 64),
    'lrd-suite-correlation')$s$, pg_temp.r(1), pg_temp.lrd_id(1006, 1), pg_temp.lrd_id(1002, 1),
    pg_temp.lrd_id(1003, 1), pg_temp.lrd_id(1005, 1), pg_temp.lrd_id(1002, 1)));
select pg_temp.lrd_case('G11d2 insert a system row (the undo''s kind) refused: the Lab runtime has no path to one',
  '42501 permission denied for table result_discussion_events',
  format($s$insert into lab.result_discussion_events (result_id, result_version, patient_id, result_facility_id,
    event_no, kind, reason_code, reason, actor_kind, idempotency_key, request_sha256, correlation_id)
    values (%L, 1, %L, %L, 2, 'withdrawn', 'other', 'Fictional system withdrawal', 'system', 'lrd-suite-direct-insert',
    repeat('e', 64), 'lrd-suite-correlation')$s$, pg_temp.r(1), pg_temp.lrd_id(1006, 1), pg_temp.lrd_id(1002, 1)));
select pg_temp.lrd_case('G11e update events refused', '42501 permission denied for table result_discussion_events',
  'update lab.result_discussion_events set kind = kind');
select pg_temp.lrd_case('G11f delete events refused', '42501 permission denied for table result_discussion_events',
  'delete from lab.result_discussion_events');
select pg_temp.lrd_case('G11g the visit check is the owner''s alone',
  '42501 permission denied for function result_visit_finished',
  format('select lab.result_visit_finished(%L, %L, null)', pg_temp.lrd_id(1009, 1), pg_temp.lrd_id(1010, 1)));
select pg_temp.lrd_case('G11h the target helper is the owner''s alone',
  '42501 permission denied for function result_discussion_target',
  format('select * from lab.result_discussion_target(%L, %L)', pg_temp.lrd_id(1006, 1), pg_temp.r(1)));

-- 5. Marking (R1-R17), withdrawing (W1-W10) and versions (G10), in order.
select pg_temp.as_staff(1);
select pg_temp.lrd_case('R1 a doctor with a write grant marks result 1 v1', 'ok',
  pg_temp.lrd_q(pg_temp.mark(1, 1, 'lrd-key-0001-record', repeat('1', 64)), '(1,discussed,t,f)'));
select pg_temp.as_patient(1);
select pg_temp.lrd_case('G10a marked: discussed', 'ok', pg_temp.lrd_q(pg_temp.gate(1, 1), '(1,t,t)'));
select pg_temp.as_staff(1);
select pg_temp.lrd_case('R2 same key and request: replayed', 'ok',
  pg_temp.lrd_q(pg_temp.mark(1, 1, 'lrd-key-0001-record', repeat('1', 64)), '(1,discussed,t,t)'));
select pg_temp.lrd_case('R3 same key, another request', 'P0001 IDEMPOTENCY_KEY_REUSED',
  pg_temp.mark(1, 1, 'lrd-key-0001-record', repeat('2', 64)));
select pg_temp.lrd_case('R3b same key for another result', 'P0001 IDEMPOTENCY_KEY_REUSED',
  pg_temp.mark(2, 1, 'lrd-key-0001-record', repeat('1', 64)));
select pg_temp.lrd_case('R4 a new key while discussed: the existing mark', 'ok',
  pg_temp.lrd_q(pg_temp.mark(1, 1, 'lrd-key-0002-record', repeat('3', 64)), '(1,discussed,t,t)'));
select pg_temp.as_staff(1, 'healthcare-operations');
select pg_temp.lrd_case('R5 another purpose of use', '42501 PURPOSE_OF_USE_REQUIRED',
  pg_temp.mark(1, 1, 'lrd-key-0005-record', repeat('5', 64)));
select pg_temp.as_staff(1, 'direct-care', null);
select pg_temp.lrd_case('R6 no correlation ID', '42501 LAB_CONTEXT_REQUIRED',
  pg_temp.mark(1, 1, 'lrd-key-0006-record', repeat('6', 64)));
select pg_temp.as_staff(2);
select pg_temp.lrd_case('R7 a nurse (no lab.result.discuss)', '42501 PERMISSION_DENIED',
  pg_temp.mark(1, 1, 'lrd-key-0007-record', repeat('7', 64)));
select pg_temp.as_staff(3);
select pg_temp.lrd_case('R8 a doctor with no grant', '42501 PATIENT_ACCESS_DENIED',
  pg_temp.mark(1, 1, 'lrd-key-0008-record', repeat('8', 64)));
select pg_temp.as_staff(4);
select pg_temp.lrd_case('R9 a doctor with a break-glass grant only', '42501 PATIENT_ACCESS_DENIED',
  pg_temp.mark(1, 1, 'lrd-key-0009-record', repeat('9', 64)));
select pg_temp.as_staff(5);
select pg_temp.lrd_case('R10 a doctor with a read grant only', '42501 PATIENT_ACCESS_DENIED',
  pg_temp.mark(1, 1, 'lrd-key-0010-record', repeat('a', 64)));
-- D-C for the withdrawal (the backend review of #404, minor): withdrawing needs the write grant too, so the same three
-- doctors cannot withdraw result 1's active mark (a check loosened to read_records would let W10 through).
select pg_temp.as_staff(3);
select pg_temp.lrd_case('W8 withdraw: a doctor with no grant', '42501 PATIENT_ACCESS_DENIED',
  pg_temp.withdraw(1, 1, 'marked_in_error', 'Fictional withdrawal reason eight', 'lrd-key-0118-withdraw',
    repeat('8', 64)));
select pg_temp.as_staff(4);
select pg_temp.lrd_case('W9 withdraw: a doctor with a break-glass grant only', '42501 PATIENT_ACCESS_DENIED',
  pg_temp.withdraw(1, 1, 'marked_in_error', 'Fictional withdrawal reason nine', 'lrd-key-0119-withdraw',
    repeat('9', 64)));
select pg_temp.as_staff(5);
select pg_temp.lrd_case('W10 withdraw: a doctor with a read grant only', '42501 PATIENT_ACCESS_DENIED',
  pg_temp.withdraw(1, 1, 'marked_in_error', 'Fictional withdrawal reason ten', 'lrd-key-0120-withdraw',
    repeat('a', 64)));
select pg_temp.as_staff(1);
select pg_temp.lrd_case('R10b version 0', '22023 RESULT_DISCUSSION_INVALID',
  pg_temp.mark(1, 0, 'lrd-key-0011-record', repeat('b', 64)));
select pg_temp.lrd_case('R10c a short idempotency key', '22023 RESULT_DISCUSSION_INVALID',
  pg_temp.mark(1, 1, 'short-key', repeat('b', 64)));
select pg_temp.lrd_case('R10d a request digest that is not hex', '22023 RESULT_DISCUSSION_INVALID',
  pg_temp.mark(1, 1, 'lrd-key-0012-record', repeat('G', 64)));
select pg_temp.lrd_case('R11 another patient''s result', 'P0002 RESULT_NOT_FOUND',
  pg_temp.mark(9, 1, 'lrd-key-0013-record', repeat('c', 64)));
select pg_temp.lrd_case('R12 another facility''s result, no route', 'P0002 RESULT_NOT_FOUND',
  pg_temp.mark(10, 1, 'lrd-key-0014-record', repeat('c', 64)));
select pg_temp.lrd_case('R12b an unreleased result', 'P0001 RESULT_NOT_RELEASED',
  pg_temp.mark(16, 1, 'lrd-key-0015-record', repeat('c', 64)));
-- Result 11: v1 released, a v2 correction entered but not released
-- (current_version 2). The list and the patient gate offer v1, so v1 is the
-- version to mark; v2 is not released yet.
select pg_temp.lrd_case('R14a correction pending: the last released v1 is marked', 'ok',
  pg_temp.lrd_q(pg_temp.mark(11, 1, 'lrd-key-0016-record', repeat('c', 64)), '(1,discussed,t,f)'));
select pg_temp.as_patient(1);
select pg_temp.lrd_case('R14c correction pending: the patient gate counts the v1 mark', 'ok',
  pg_temp.lrd_q(pg_temp.gate(1, 11), '(1,t,t)'));
select pg_temp.as_staff(1);
select pg_temp.lrd_case('R14b correction pending: v2 not released', 'P0001 RESULT_NOT_RELEASED',
  pg_temp.mark(11, 2, 'lrd-key-0017-record', repeat('c', 64)));
-- Once that correction is released, a replay of R14a's mark of v1 would claim a mark the patient chat no longer
-- honours (D-E): refused, as a replay after a withdrawal is (the backend review of #404, minor). The same on the
-- routed path once v2 is reported back. Rolled back.
select pg_temp.lrd_case('R14d before the correction is released, a replay of R14a''s mark answers its event', 'ok',
  pg_temp.lrd_q(pg_temp.mark(11, 1, 'lrd-key-0016-record', repeat('c', 64)), '(1,discussed,t,t)'));
savepoint corrected;
select pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.mark(15, 1, 'lrd-key-0027-record', repeat('d', 64)),
  '(1,discussed,t,f)'), true) as q180_routed_marked \gset
set local session_replication_role = replica;
select pg_temp.lrd_release(11, 2);
select pg_temp.lrd_report(15, 'released', 2);
set local session_replication_role = origin;
select pg_temp.expect('R14e a replay of a v1 mark once v2 is released (local) or reported back (routed, v1 of result 15 '
  || 'marked first): refused, never "discussed"; a new mark of v1 is a changed version',
  'ok | P0001 RESULT_DISCUSSION_CHANGED | P0001 RESULT_DISCUSSION_CHANGED | P0001 RESULT_VERSION_CHANGED',
  :'q180_routed_marked' || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(11, 1, 'lrd-key-0016-record', repeat('c', 64)), false) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(15, 1, 'lrd-key-0027-record', repeat('d', 64)), false) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(11, 1, 'lrd-key-0028-record', repeat('c', 64)), false));
rollback to savepoint corrected;
-- An older version's mark withdrawn from a screen left open, after the correction was released and marked: only that
-- version's mark ends, and the patient's chat keeps the correction (D-E). Rolled back.
set local session_replication_role = replica;
select pg_temp.lrd_release(11, 2);
set local session_replication_role = origin;
select pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.mark(11, 2, 'lrd-key-0036-record', repeat('d', 64)),
    '(1,discussed,t,f)'), true) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.withdraw(11, 1, 'wrong_patient',
    'Fictional withdrawal reason of result eleven', 'lrd-key-0124-withdraw', repeat('d', 64)), '(2,withdrawn,t,f)'),
    true) as q180_older \gset
select pg_temp.as_patient(1);
select pg_temp.expect('W1c an older version''s mark withdrawn while the newer one is marked: the newer stays marked for '
  || 'the patient''s gate', 'ok | ok | ok', :'q180_older' || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.gate(1, 11), '(2,t,t)'), false));
select pg_temp.as_staff(1);
rollback to savepoint corrected;
-- Entered in error since the mark, this version or a later one (D-E): a repeat is refused as a first mark is, never
-- "discussed", on the local path (lab.result_invalidations) and on the routed one (the route's report). A repeated
-- withdrawal answers its event all the same: the result is withdrawn and hidden, as the event says. Rolled back.
create function pg_temp.lrd_void(n integer, v integer) returns void language sql as $f$
  insert into lab.result_invalidations (result_id, execution_id, patient_id, facility_id, result_version,
    disposition, actor_id, actor_membership_id, reason, idempotency_key, request_sha256, correlation_id)
  select r.id, r.execution_id, r.patient_id, r.facility_id, v, 'entered_in_error', r.created_by,
         r.created_by_membership_id, 'Synthetic entered in error', 'lrd-suite-void-' || lpad((n * 10 + v)::text, 4, '0'),
         repeat('a', 64), 'lrd-suite'
    from lab.results r where r.id = pg_temp.lrd_id(1014, n)
$f$;
savepoint in_error;
select pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.mark(15, 1, 'lrd-key-0029-record', repeat('d', 64)),
  '(1,discussed,t,f)'), true) as q180_routed_marked \gset
set local session_replication_role = replica;
select pg_temp.lrd_void(11, 1);
select pg_temp.lrd_report(15, 'entered_in_error', 1);
set local session_replication_role = origin;
select pg_temp.expect('R14f a replay of a mark once its version is entered in error (local: R14a''s; routed: reported '
  || 'back so, v1 of result 15 marked first): refused as a first mark is, never "discussed"',
  'ok | P0001 RESULT_ENTERED_IN_ERROR | P0001 RESULT_ENTERED_IN_ERROR | P0001 RESULT_ENTERED_IN_ERROR | '
  || 'P0001 RESULT_ENTERED_IN_ERROR',
  :'q180_routed_marked' || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(11, 1, 'lrd-key-0016-record', repeat('c', 64)), false) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(11, 1, 'lrd-key-0028-record', repeat('c', 64)), false) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(15, 1, 'lrd-key-0029-record', repeat('d', 64)), false) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(15, 1, 'lrd-key-0030-record', repeat('d', 64)), false));
rollback to savepoint in_error;
set local session_replication_role = replica;
select pg_temp.lrd_release(11, 2);
select pg_temp.lrd_void(11, 2);
set local session_replication_role = origin;
select pg_temp.expect('R14f2 a later version entered in error: the replay of the v1 mark is refused so too',
  'P0001 RESULT_ENTERED_IN_ERROR',
  pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(11, 1, 'lrd-key-0016-record', repeat('c', 64)), false));
-- A first mark (a new key) answers the same, of a version already marked (11) or never marked (14; 15 routed, at the
-- facility that ordered it and at the one that performed it), and of the later version itself: never "a newer version".
set local session_replication_role = replica;
select pg_temp.lrd_release(14, 2), pg_temp.lrd_void(14, 2), pg_temp.lrd_release(15, 2), pg_temp.lrd_void(15, 2),
       pg_temp.lrd_report(15, 'released', 2), pg_temp.lrd_report(15, 'entered_in_error', 2);
set local session_replication_role = origin;
create temporary table lrd_first (seq serial, answer text) on commit drop;
insert into lrd_first (answer) select n || ' v' || v || ' ' || pg_temp.lrd_try('hid_lab_runtime',
    pg_temp.mark(n, v, 'lrd-key-0035-record', repeat('c', 64)), false)
  from (values (11, 1), (11, 2), (14, 1), (14, 2), (15, 1), (15, 2)) asked(n, v);
select pg_temp.as_staff(10);
insert into lrd_first (answer) select 'performing 15 v' || v || ' ' || pg_temp.lrd_try('hid_lab_runtime',
    pg_temp.mark(15, v, 'lrd-key-0035-record', repeat('c', 64)), false)
  from (values (1), (2)) asked(v);
select pg_temp.as_staff(1);
select pg_temp.expect('R14f3 a later version released and entered in error: a first mark is refused as the repeat is, '
  || 'whichever version it names and at both facilities',
  '11 v1 P0001 RESULT_ENTERED_IN_ERROR | 11 v2 P0001 RESULT_ENTERED_IN_ERROR | 14 v1 P0001 RESULT_ENTERED_IN_ERROR | '
  || '14 v2 P0001 RESULT_ENTERED_IN_ERROR | 15 v1 P0001 RESULT_ENTERED_IN_ERROR | 15 v2 P0001 RESULT_ENTERED_IN_ERROR | '
  || 'performing 15 v1 P0001 RESULT_ENTERED_IN_ERROR | performing 15 v2 P0001 RESULT_ENTERED_IN_ERROR',
  (select string_agg(answer, ' | ' order by seq) from lrd_first));
rollback to savepoint in_error;
select pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.withdraw(11, 1, 'marked_in_error',
  'Fictional withdrawal reason of result eleven', 'lrd-key-0121-withdraw', repeat('d', 64)), '(2,withdrawn,t,f)'),
  true) as q180_withdrawn \gset
set local session_replication_role = replica;
select pg_temp.lrd_void(11, 1);
set local session_replication_role = origin;
select pg_temp.expect('R14g withdrawn, then entered in error: the repeated withdrawal still answers its event, the '
  || 'repeated mark is refused as entered in error',
  'ok | ok | P0001 RESULT_ENTERED_IN_ERROR',
  :'q180_withdrawn' || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.withdraw(11, 1, 'marked_in_error',
       'Fictional withdrawal reason of result eleven', 'lrd-key-0121-withdraw', repeat('d', 64)), '(2,withdrawn,t,t)'),
       false) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(11, 1, 'lrd-key-0016-record', repeat('c', 64)), false));
rollback to savepoint in_error;
select pg_temp.lrd_case('R15 invalidated', 'P0001 RESULT_ENTERED_IN_ERROR',
  pg_temp.mark(12, 1, 'lrd-key-0018-record', repeat('c', 64)));
select pg_temp.lrd_case('R16a routed: the ordering facility marks a released report', 'ok',
  pg_temp.lrd_q(pg_temp.mark(8, 1, 'lrd-key-0019-record', repeat('c', 64)), '(1,discussed,t,f)'));
select pg_temp.lrd_case('R16b routed: an entered_in_error report', 'P0001 RESULT_ENTERED_IN_ERROR',
  pg_temp.mark(13, 1, 'lrd-key-0020-record', repeat('c', 64)));
select pg_temp.lrd_case('R16c routed, the route ended wrong_patient: marked, visit not finished', 'ok',
  pg_temp.lrd_q(pg_temp.mark(7, 1, 'lrd-key-0021-record', repeat('c', 64)), '(1,discussed,f,f)'));
select pg_temp.lrd_case('R16d routed: a version newer than the last reported back is not released, as on the local '
  || 'path (f44e264a answered RESULT_VERSION_CHANGED)', 'P0001 RESULT_NOT_RELEASED',
  pg_temp.mark(8, 2, 'lrd-key-0022-record', repeat('c', 64)));
-- Once the route reports v2 back, v1 is an older version: changed (rolled back after).
savepoint routed_v2;
set local session_replication_role = replica;
select pg_temp.lrd_report(15, 'released', 2);
set local session_replication_role = origin;
select pg_temp.expect('R16g routed: with v2 reported back, v1 is a changed version and v3 is not released',
  'P0001 RESULT_VERSION_CHANGED | P0001 RESULT_NOT_RELEASED',
  pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(15, 1, 'lrd-key-0025-record', repeat('c', 64)), false) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(15, 3, 'lrd-key-0026-record', repeat('c', 64)), false));
rollback to savepoint routed_v2;
select pg_temp.as_staff(6);
select pg_temp.lrd_case('R16e the performing lab''s scientist (no lab.result.discuss)', '42501 PERMISSION_DENIED',
  pg_temp.mark(8, 1, 'lrd-key-0023-record', repeat('c', 64)));
-- A doctor at the performing facility with a direct-care write grant for the patient. The visit is FA's, whose request
-- row-level security closes to FB: finished_visit is null (not known here), never false, in the mark, its replay, the
-- withdrawal and the list, for a visit that is finished (15). Where the route ended wrong patient (7) the patient's
-- gate never lets the result through and FB can know it: false. The patient's gate and FA's list answer the same
-- rows' visits as before.
savepoint performing;
create temporary table lrd_answered (seq serial, at text, answer text) on commit drop;
create function pg_temp.lrd_answers(label text, query text) returns void language plpgsql as $f$
declare answer text;
begin
  set local role hid_lab_runtime;
  execute 'select string_agg(x::text, ''|'' order by x::text) from (' || query || ') x' into answer;
  reset role;
  insert into lrd_answered (at, answer) values (label, answer);
end $f$;
-- Rows 7 and 15 as FA's list and as PA's gate answer them, whole but for the event (its time and member).
create function pg_temp.lrd_seen_by_others(label text) returns void language plpgsql as $f$
begin
  perform pg_temp.as_staff(1);
  perform pg_temp.lrd_answers(label || ' FA', format('select l.result_id, l.result_version, l.test_name, '
    || 'l.abnormal_flag, l.finished_visit, l.discussion_state, l.release_id is not null, l.on_merged_record '
    || 'from lab.list_result_discussions(%L, null, 201) l where l.result_id in (%L, %L)', pg_temp.lrd_id(1006, 1),
    pg_temp.r(7), pg_temp.r(15)));
  perform pg_temp.as_patient(1);
  perform pg_temp.lrd_answers(label || ' PA', format('select g.* from %s g where g.result_id in (%L, %L)',
    pg_temp.gates(1), pg_temp.r(7), pg_temp.r(15)));
end $f$;
select pg_temp.as_staff(10);
select pg_temp.lrd_answers('FB mark 15', pg_temp.mark(15, 1, 'lrd-key-0031-record', repeat('d', 64)));
select pg_temp.lrd_answers('FB mark 15 again', pg_temp.mark(15, 1, 'lrd-key-0031-record', repeat('d', 64)));
select pg_temp.lrd_answers('FB mark 7, marked by FA', pg_temp.mark(7, 1, 'lrd-key-0032-record', repeat('d', 64)));
select pg_temp.lrd_answers('FB list', pg_temp.list_rows('l.test_name, l.finished_visit, l.discussion_state'));
select pg_temp.lrd_seen_by_others('marked');
select pg_temp.as_staff(10);
select pg_temp.lrd_answers('FB withdraw 15', pg_temp.withdraw(15, 1, 'other', 'Fictional withdrawal reason fifteen',
  'lrd-key-0122-withdraw', repeat('d', 64)));
select pg_temp.lrd_answers('FB withdraw 15 again', pg_temp.withdraw(15, 1, 'other',
  'Fictional withdrawal reason fifteen', 'lrd-key-0122-withdraw', repeat('d', 64)));
-- The same mark sent by FA instead: FA's list and PA's gate then answer the same rows.
select pg_temp.as_staff(1);
select pg_temp.lrd_answers('FA mark 15', pg_temp.mark(15, 1, 'lrd-key-0033-record', repeat('d', 64)));
select pg_temp.lrd_seen_by_others('marked by FA');
select pg_temp.expect('R16h the ordering facility''s list and the patient''s gate answer the same rows whoever marked '
  || 'them: the visit finished (15), or its route ended wrong patient (7)',
  'marked FA (c1791014-0000-4000-8000-000000000007,1,"Routed Test 7",normal,f,discussed,t,f)'
  || '|(c1791014-0000-4000-8000-000000000015,1,"Routed Test 15",normal,t,discussed,t,f) | '
  || 'marked PA (c1791014-0000-4000-8000-000000000007,1,f,t)|(c1791014-0000-4000-8000-000000000015,1,t,t) | '
  || 'marked by FA FA (c1791014-0000-4000-8000-000000000007,1,"Routed Test 7",normal,f,discussed,t,f)'
  || '|(c1791014-0000-4000-8000-000000000015,1,"Routed Test 15",normal,t,discussed,t,f) | '
  || 'marked by FA PA (c1791014-0000-4000-8000-000000000007,1,f,t)|(c1791014-0000-4000-8000-000000000015,1,t,t)',
  (select string_agg(at || ' ' || answer, ' | ' order by seq) from lrd_answered where at like 'marked%'));
select pg_temp.expect('R16i a doctor at the performing facility marks, repeats, withdraws and lists its own result of a '
  || 'routed order: the visit is not known there, null and never false, but for a route that ended wrong patient (7)',
  'FB mark 15 (1,discussed,,f) | FB mark 15 again (1,discussed,,t) | FB mark 7, marked by FA (1,discussed,f,t) | '
  || 'FB list ("Routed Test 13",,)|("Routed Test 15",,discussed)|("Routed Test 7",f,discussed)'
  || '|("Routed Test 8",,discussed) | FB withdraw 15 (2,withdrawn,,f) | FB withdraw 15 again (2,withdrawn,,t) | '
  || 'FA mark 15 (3,discussed,t,f)',
  (select string_agg(at || ' ' || answer, ' | ' order by seq) from lrd_answered where at not like 'marked%'));
-- The other end that rules a result out: the ordering doctor enters the request in error and 0086's own trigger ends the
-- route entered_in_error (its other triggers run too). From then the patient's gate and FA's list say not finished, and
-- FB says so too, in a repeated mark, a withdrawal, a first mark and the list. An end that rules nothing out (8,
-- receiving_released) leaves the visit not known there, in both commands and in the list.
set local session_replication_role = replica;
update ehr.order_routes set state = 'completed', completed_at = accepted_at + interval '1 hour',
    ended_at = case when id = pg_temp.lrd_id(1019, 8) then accepted_at + interval '2 hours' end,
    ended_kind = case when id = pg_temp.lrd_id(1019, 8) then 'receiving_released' end
 where id in (pg_temp.lrd_id(1019, 8), pg_temp.lrd_id(1019, 15));
set local session_replication_role = origin;
select pg_temp.as_staff(1), set_config('app.change_reason', 'Synthetic order entered in error', true);
update ehr.lab_requests set status = 'entered_in_error' where id = pg_temp.lrd_id(1010, 15);
select pg_temp.as_staff(10);
select pg_temp.lrd_answers('ended: FB mark 15 again', pg_temp.mark(15, 1, 'lrd-key-0031-record', repeat('d', 64)));
select pg_temp.lrd_answers('ended: FB withdraw 15', pg_temp.withdraw(15, 1, 'other',
  'Fictional withdrawal reason fifteen', 'lrd-key-0123-withdraw', repeat('d', 64)));
select pg_temp.lrd_answers('ended: FB first mark 15', pg_temp.mark(15, 1, 'lrd-key-0034-record', repeat('d', 64)));
select pg_temp.lrd_answers('ended: FB withdraw 8', pg_temp.withdraw(8, 1, 'other',
  'Fictional withdrawal reason eight', 'lrd-key-0125-withdraw', repeat('d', 64)));
select pg_temp.lrd_answers('ended: FB mark 8', pg_temp.mark(8, 1, 'lrd-key-0037-record', repeat('d', 64)));
select pg_temp.lrd_answers('ended: FB list', pg_temp.list_rows('l.test_name, l.finished_visit, l.discussion_state'));
select pg_temp.lrd_seen_by_others('ended:');
select pg_temp.expect('R16k the ordering facility enters the request in error (0086 ends the route): the performing '
  || 'facility answers false too, never null, and null still for an open route or another end (13, 8), in a mark and a '
  || 'withdrawal as in the list',
  'completed/entered_in_error | ended: FB mark 15 again (1,discussed,f,t) | ended: FB withdraw 15 (4,withdrawn,f,f) | '
  || 'ended: FB first mark 15 (5,discussed,f,f) | ended: FB withdraw 8 (2,withdrawn,,f) | '
  || 'ended: FB mark 8 (3,discussed,,f) | ended: FB list ("Routed Test 13",,)|("Routed Test 15",f,discussed)'
  || '|("Routed Test 7",f,discussed)|("Routed Test 8",,discussed) | '
  || 'ended: FA (c1791014-0000-4000-8000-000000000007,1,"Routed Test 7",normal,f,discussed,t,f)'
  || '|(c1791014-0000-4000-8000-000000000015,1,"Routed Test 15",normal,f,discussed,t,f) | '
  || 'ended: PA (c1791014-0000-4000-8000-000000000007,1,f,t)|(c1791014-0000-4000-8000-000000000015,1,f,t)',
  (select state || '/' || ended_kind from ehr.order_routes where id = pg_temp.lrd_id(1019, 15)) || ' | '
  || (select string_agg(at || ' ' || answer, ' | ' order by seq) from lrd_answered where at like 'ended:%'));
-- Why a null is exactly the performing facility's: an order is never routed to the facility that ordered it, so a
-- result this facility reports for a route is one another facility ordered.
select pg_temp.expect('R16j no route runs within one facility (0086)', 'CHECK ((receiving_facility_id <> ordering_facility_id))',
  (select pg_get_constraintdef(oid) from pg_constraint where conrelid = 'ehr.order_routes'::regclass
      and conname = 'order_routes_distinct_facilities_ck'));
rollback to savepoint performing;
select pg_temp.as_staff(7);
select pg_temp.lrd_case('R16f a doctor at FC marks FC''s own result', 'ok',
  pg_temp.lrd_q(pg_temp.mark(10, 1, 'lrd-key-0024-record', repeat('c', 64)), '(1,discussed,t,f)'));
select pg_temp.as_patient(1);
select pg_temp.lrd_case('G10e routed marks reach the patient gate; a wrong-patient route stays unfinished', 'ok',
  pg_temp.lrd_q(format('select g.result_id = %L, g.finished_visit, g.discussed from %s g '
    || 'where g.result_id in (%L, %L)', pg_temp.r(8), pg_temp.gates(1), pg_temp.r(7), pg_temp.r(8)),
    '(f,f,t)|(t,t,t)'));

select pg_temp.as_staff(1);
select pg_temp.lrd_case('W1 withdraw: event 2', 'ok',
  pg_temp.lrd_q(pg_temp.withdraw(1, 1, 'not_yet_discussed', 'Fictional withdrawal reason one',
    'lrd-key-0101-withdraw', repeat('1', 64)), '(2,withdrawn,t,f)'));
select pg_temp.as_patient(1);
select pg_temp.lrd_case('G10b withdrawn: not discussed', 'ok', pg_temp.lrd_q(pg_temp.gate(1, 1), '(1,t,f)'));
select pg_temp.as_staff(1);
select pg_temp.lrd_case('R2b a replay of the mark after its withdrawal: refused, never "discussed"',
  'P0001 RESULT_DISCUSSION_CHANGED', pg_temp.mark(1, 1, 'lrd-key-0001-record', repeat('1', 64)));
select pg_temp.lrd_case('W4 replay of the withdrawal', 'ok',
  pg_temp.lrd_q(pg_temp.withdraw(1, 1, 'not_yet_discussed', 'Fictional withdrawal reason one',
    'lrd-key-0101-withdraw', repeat('1', 64)), '(2,withdrawn,t,t)'));
select pg_temp.lrd_case('W4b the withdrawal key reused for a mark', 'P0001 IDEMPOTENCY_KEY_REUSED',
  pg_temp.mark(1, 1, 'lrd-key-0101-withdraw', repeat('1', 64)));
select pg_temp.lrd_case('W2 withdraw when not discussed', 'P0001 RESULT_NOT_DISCUSSED',
  pg_temp.withdraw(1, 1, 'other', 'Fictional withdrawal reason two', 'lrd-key-0102-withdraw', repeat('2', 64)));
select pg_temp.lrd_case('W2b withdraw a result never marked', 'P0001 RESULT_NOT_DISCUSSED',
  pg_temp.withdraw(2, 1, 'other', 'Fictional withdrawal reason two', 'lrd-key-0103-withdraw', repeat('2', 64)));
select pg_temp.lrd_case('W3a an unknown reason code', '22023 RESULT_DISCUSSION_INVALID',
  pg_temp.withdraw(1, 1, 'bored', 'Fictional withdrawal reason two', 'lrd-key-0104-withdraw', repeat('2', 64)));
select pg_temp.lrd_case('W3b a reason of 7 characters', '22023 RESULT_DISCUSSION_INVALID',
  pg_temp.withdraw(1, 1, 'other', 'Seven c', 'lrd-key-0105-withdraw', repeat('2', 64)));
select pg_temp.lrd_case('W3c a reason with outer spaces', '22023 RESULT_DISCUSSION_INVALID',
  pg_temp.withdraw(1, 1, 'other', ' Fictional withdrawal reason ', 'lrd-key-0106-withdraw', repeat('2', 64)));
select pg_temp.lrd_case('W3d a reason of 501 characters', '22023 RESULT_DISCUSSION_INVALID',
  pg_temp.withdraw(1, 1, 'other', repeat('x', 501), 'lrd-key-0107-withdraw', repeat('2', 64)));
select pg_temp.lrd_case('W3e withdraw an unreleased version', 'P0002 RESULT_NOT_FOUND',
  pg_temp.withdraw(11, 2, 'other', 'Fictional withdrawal reason two', 'lrd-key-0108-withdraw', repeat('2', 64)));
select pg_temp.lrd_case('W3g withdraw a routed version never reported back: not found, as an unreleased one (no mark '
  || 'can be on it)', 'P0002 RESULT_NOT_FOUND',
  pg_temp.withdraw(8, 2, 'other', 'Fictional withdrawal reason two', 'lrd-key-0117-withdraw', repeat('2', 64)));
select pg_temp.as_staff(2);
select pg_temp.lrd_case('W3f a nurse may not withdraw', '42501 PERMISSION_DENIED',
  pg_temp.withdraw(1, 1, 'other', 'Fictional withdrawal reason two', 'lrd-key-0109-withdraw', repeat('2', 64)));
select pg_temp.as_staff(1);
select pg_temp.lrd_case('W5 marked again: event 3', 'ok',
  pg_temp.lrd_q(pg_temp.mark(1, 1, 'lrd-key-0110-record', repeat('4', 64)), '(3,discussed,t,f)'));
select pg_temp.lrd_case('W4c a replay of the withdrawal after a new mark: refused, never "withdrawn"',
  'P0001 RESULT_DISCUSSION_CHANGED',
  pg_temp.withdraw(1, 1, 'not_yet_discussed', 'Fictional withdrawal reason one', 'lrd-key-0101-withdraw',
    repeat('1', 64)));
select pg_temp.lrd_case('R2c a replay of the first mark while marked again: its event, discussed', 'ok',
  pg_temp.lrd_q(pg_temp.mark(1, 1, 'lrd-key-0001-record', repeat('1', 64)), '(1,discussed,t,t)'));
select pg_temp.as_patient(1);
select pg_temp.lrd_case('G10c marked again: discussed', 'ok', pg_temp.lrd_q(pg_temp.gate(1, 1), '(1,t,t)'));
-- A released v2 correction of result 1: the v1 mark no longer counts (D-E).
set local session_replication_role = replica;
select pg_temp.lrd_revision(1, 2, 'normal'), pg_temp.lrd_release(1, 2);
update lab.results set current_version = 2 where id = pg_temp.lrd_id(1014, 1);
set local session_replication_role = origin;
select pg_temp.as_patient(1);
select pg_temp.lrd_case('G10d a released v2 correction: not discussed until v2 is marked', 'ok',
  pg_temp.lrd_q(pg_temp.gate(1, 1), '(2,t,f)'));
select pg_temp.as_staff(1);
select pg_temp.lrd_case('R13 a stale version', 'P0001 RESULT_VERSION_CHANGED',
  pg_temp.mark(1, 1, 'lrd-key-0111-record', repeat('5', 64)));
select pg_temp.lrd_case('W1b withdrawing the old version needs no currency check', 'ok',
  pg_temp.lrd_q(pg_temp.withdraw(1, 1, 'marked_in_error', 'Fictional withdrawal reason three',
    'lrd-key-0112-withdraw', repeat('3', 64)), '(4,withdrawn,t,f)'));
select pg_temp.lrd_case('G10f v2 marked', 'ok',
  pg_temp.lrd_q(pg_temp.mark(1, 2, 'lrd-key-0113-record', repeat('6', 64)), '(1,discussed,t,f)'));
select pg_temp.as_patient(1);
select pg_temp.lrd_case('G10g v2 discussed', 'ok', pg_temp.lrd_q(pg_temp.gate(1, 1), '(2,t,t)'));
-- Result 3 (cancelled visit): marked, then withdrawn as wrong patient.
select pg_temp.as_staff(1);
select pg_temp.lrd_case('R17 a result from an unfinished visit may be marked', 'ok',
  pg_temp.lrd_q(pg_temp.mark(3, 1, 'lrd-key-0114-record', repeat('7', 64)), '(1,discussed,f,f)'));
select pg_temp.as_patient(1);
select pg_temp.lrd_case('G10h marked but unfinished: the patient chat still drops it', 'ok',
  pg_temp.lrd_q(pg_temp.gate(1, 3), '(1,f,t)'));
select pg_temp.as_staff(1);
select pg_temp.lrd_case('W6 withdraw as wrong patient', 'ok',
  pg_temp.lrd_q(pg_temp.withdraw(3, 1, 'wrong_patient', 'Fictional withdrawal reason four',
    'lrd-key-0115-withdraw', repeat('4', 64)), '(2,withdrawn,f,f)'));
select pg_temp.lrd_case('W7 routed withdrawal by the ordering facility', 'ok',
  pg_temp.lrd_q(pg_temp.withdraw(7, 1, 'other', 'Fictional withdrawal reason five',
    'lrd-key-0116-withdraw', repeat('5', 64)), '(2,withdrawn,f,f)'));

-- 5b. The note's changes, for patient PC. D-F: an Imported paper records visit is never finished, signed or not
-- (the predicate, not row-level security; under a NOSUPERUSER NOBYPASSRLS owner in section 9, where #177's
-- predicate is shown to call both finished). A name-only result (0166): listed with both codes null and its name,
-- gated like any other result (lab-api's gate reads a null code as '' and matches the name), marked and withdrawn.
select pg_temp.as_patient(3);
select pg_temp.lrd_case('F1 an Imported paper records visit, no signed note: not finished', 'ok',
  pg_temp.lrd_q(pg_temp.gate(3, 31), '(1,f,f)'));
select pg_temp.lrd_case('F2 an Imported paper records visit with a signed note: not finished either', 'ok',
  pg_temp.lrd_q(pg_temp.gate(3, 32), '(1,f,f)'));
select pg_temp.lrd_case('F3 an ordinary completed visit of the same patient: finished', 'ok',
  pg_temp.lrd_q(pg_temp.gate(3, 35), '(1,t,f)'));
select pg_temp.lrd_case('NO1 a name-only "Retroviral screening" from a finished visit: a gate row like any other, not discussed', 'ok',
  pg_temp.lrd_q(pg_temp.gate(3, 33), '(1,t,f)'));
select pg_temp.lrd_case('NO2 a name-only "Full blood count" from a finished visit: finished', 'ok',
  pg_temp.lrd_q(pg_temp.gate(3, 34), '(1,t,f)'));
select pg_temp.as_staff(1);
select pg_temp.lrd_case('NO3 the list: both name-only tests with their codes null and their names; the imported visit '
  || 'not finished', 'ok',
  pg_temp.lrd_q(pg_temp.list_rows('l.result_id = ''' || pg_temp.r(31) || ''', l.test_code_system, l.test_code, '
    || 'l.test_name, l.finished_visit', 3) || format(' where l.result_id in (%L, %L, %L)', pg_temp.r(31), pg_temp.r(33),
    pg_temp.r(34)), '(f,,,"Full blood count",t)|(f,,,"Retroviral screening",t)|(t,http://loinc.org,718-7,Haemoglobin,f)'));
select pg_temp.lrd_case('NO4 the name-only "Retroviral screening" marked', 'ok',
  pg_temp.lrd_q(pg_temp.mark(33, 1, 'lrd-key-0301-record', repeat('1', 64), 3), '(1,discussed,t,f)'));
select pg_temp.as_patient(3);
select pg_temp.lrd_case('NO5 marked: discussed, so lab-api lets it through', 'ok',
  pg_temp.lrd_q(pg_temp.gate(3, 33), '(1,t,t)'));
select pg_temp.as_staff(1);
select pg_temp.lrd_case('NO6 the name-only "Retroviral screening" mark withdrawn', 'ok',
  pg_temp.lrd_q(pg_temp.withdraw(33, 1, 'not_yet_discussed', 'Fictional withdrawal reason seven',
    'lrd-key-0302-withdraw', repeat('2', 64), 3), '(2,withdrawn,t,f)'));
select pg_temp.as_patient(3);
select pg_temp.lrd_case('NO7 withdrawn: not discussed, hidden again', 'ok', pg_temp.lrd_q(pg_temp.gate(3, 33), '(1,t,f)'));
select pg_temp.as_staff(1);
select pg_temp.lrd_case('F4 a result from an unsigned imported visit may be marked; it stays unfinished', 'ok',
  pg_temp.lrd_q(pg_temp.mark(31, 1, 'lrd-key-0303-record', repeat('3', 64), 3), '(1,discussed,f,f)'));
select pg_temp.as_patient(3);
select pg_temp.lrd_case('F5 marked but from an imported visit: the patient chat still drops it', 'ok',
  pg_temp.lrd_q(pg_temp.gate(3, 31), '(1,f,t)'));
select pg_temp.as_staff(7);
select pg_temp.lrd_case('F6 the signed imported visit''s result, as FC''s doctor: listed, not finished', 'ok',
  pg_temp.lrd_q(pg_temp.list_rows('l.finished_visit', 3) || format(' where l.result_id = %L', pg_temp.r(32)), '(f)'));
-- EQ2. S2's equivalence after the marks, staff withdrawals, replays and result 1's released correction.
select pg_temp.equivalent('EQ2 after sections 5 and 5b:');

-- 6. The table (T1, T2), as the suite owner.
select pg_temp.lrd_case('T1a update refused even for the owner', '55000 lab.result_discussion_events is append-only',
  'update lab.result_discussion_events set reason = reason', true, null);
select pg_temp.lrd_case('T1b delete refused even for the owner', '55000 lab.result_discussion_events is append-only',
  'delete from lab.result_discussion_events', true, null);
select pg_temp.lrd_case('T2 an even event_no cannot be a mark',
  '23514 new row for relation "result_discussion_events" violates check constraint "result_discussion_events_alternation_ck"',
  format($s$insert into lab.result_discussion_events (result_id, result_version, patient_id, result_facility_id,
    event_no, kind, actor_account_id, actor_membership_id, actor_facility_id, idempotency_key, request_sha256,
    correlation_id) values (%L, 1, %L, %L, 6, 'discussed', %L, %L, %L, 'lrd-suite-direct-insert', repeat('e', 64),
    'lrd-suite-correlation')$s$, pg_temp.r(2), pg_temp.lrd_id(1006, 1), pg_temp.lrd_id(1002, 1),
    pg_temp.lrd_id(1003, 1), pg_temp.lrd_id(1005, 1), pg_temp.lrd_id(1002, 1)), false, null);
select pg_temp.lrd_case('T3 a withdrawal without a reason',
  '23514 new row for relation "result_discussion_events" violates check constraint "result_discussion_events_reason_ck"',
  format($s$insert into lab.result_discussion_events (result_id, result_version, patient_id, result_facility_id,
    event_no, kind, actor_account_id, actor_membership_id, actor_facility_id, idempotency_key, request_sha256,
    correlation_id) values (%L, 1, %L, %L, 2, 'withdrawn', %L, %L, %L, 'lrd-suite-direct-insert', repeat('e', 64),
    'lrd-suite-correlation')$s$, pg_temp.r(2), pg_temp.lrd_id(1006, 1), pg_temp.lrd_id(1002, 1),
    pg_temp.lrd_id(1003, 1), pg_temp.lrd_id(1005, 1), pg_temp.lrd_id(1002, 1)), false, null);
select pg_temp.lrd_case('T4 a mark of an unreleased version (no release row)',
  '23503 insert or update on table "result_discussion_events" violates foreign key constraint "result_discussion_events_release_fk"',
  format($s$insert into lab.result_discussion_events (result_id, result_version, patient_id, result_facility_id,
    event_no, kind, actor_account_id, actor_membership_id, actor_facility_id, idempotency_key, request_sha256,
    correlation_id) values (%L, 2, %L, %L, 1, 'discussed', %L, %L, %L, 'lrd-suite-direct-insert', repeat('e', 64),
    'lrd-suite-correlation')$s$, pg_temp.r(11), pg_temp.lrd_id(1006, 1), pg_temp.lrd_id(1002, 1),
    pg_temp.lrd_id(1003, 1), pg_temp.lrd_id(1005, 1), pg_temp.lrd_id(1002, 1)), false, null);
-- Who wrote a row (the addendum 7311399070): the actor CHECK, as the suite owner, on result 14 (released v1, never
-- marked). CHECK constraints are tested in name order, so result_discussion_events_actor_ck answers first.
create function pg_temp.direct_event(event_no integer, kind text, reason_code text, reason text, actor_kind text,
  account uuid, membership uuid, facility uuid) returns text language sql as $f$
  select format($s$insert into lab.result_discussion_events (result_id, result_version, patient_id, result_facility_id,
    event_no, kind, reason_code, reason, %s actor_account_id, actor_membership_id, actor_facility_id, idempotency_key,
    request_sha256, correlation_id) values (%L, 1, %L, %L, %s, %L, %L, %L, %s %L, %L, %L, 'lrd-suite-direct-insert',
    repeat('e', 64), 'lrd-suite-correlation')$s$, case when actor_kind is not null then 'actor_kind,' else '' end,
    pg_temp.r(14), pg_temp.lrd_id(1006, 1), pg_temp.lrd_id(1002, 1), event_no, kind, reason_code, reason,
    case when actor_kind is not null then quote_literal(actor_kind) || ',' else '' end, account, membership, facility)
$f$;
select pg_temp.lrd_case('T5 a staff row with a null actor (actor_kind left to its default, staff; no account)',
  '23514 new row for relation "result_discussion_events" violates check constraint "result_discussion_events_actor_ck"',
  pg_temp.direct_event(1, 'discussed', null, null, null, null, pg_temp.lrd_id(1005, 1), pg_temp.lrd_id(1002, 1)),
  false, null);
select pg_temp.lrd_case('T5b a staff withdrawal naming no member (reason code other, as the undo''s)',
  '23514 new row for relation "result_discussion_events" violates check constraint "result_discussion_events_actor_ck"',
  pg_temp.direct_event(2, 'withdrawn', 'other', 'Fictional withdrawal reason ten', 'staff', null, null, null),
  false, null);
select pg_temp.lrd_case('T6 a system row that is a mark',
  '23514 new row for relation "result_discussion_events" violates check constraint "result_discussion_events_actor_ck"',
  pg_temp.direct_event(1, 'discussed', null, null, 'system', null, null, null), false, null);
select pg_temp.lrd_case('T7 a system row with another reason code (marked_in_error)',
  '23514 new row for relation "result_discussion_events" violates check constraint "result_discussion_events_actor_ck"',
  pg_temp.direct_event(2, 'withdrawn', 'marked_in_error', 'Fictional withdrawal reason ten', 'system', null, null,
    null), false, null);
select pg_temp.lrd_case('T8 a system row naming a member (the mark''s actor ids, as the note''s first undo would)',
  '23514 new row for relation "result_discussion_events" violates check constraint "result_discussion_events_actor_ck"',
  pg_temp.direct_event(2, 'withdrawn', 'other', 'Fictional withdrawal reason ten', 'system', pg_temp.lrd_id(1003, 1),
    pg_temp.lrd_id(1005, 1), pg_temp.lrd_id(1002, 1)), false, null);
select pg_temp.lrd_case('T8b another actor kind',
  '23514 new row for relation "result_discussion_events" violates check constraint "result_discussion_events_actor_ck"',
  pg_temp.direct_event(1, 'discussed', null, null, 'patient', pg_temp.lrd_id(1003, 1), pg_temp.lrd_id(1005, 1),
    pg_temp.lrd_id(1002, 1)), false, null);
select pg_temp.lrd_case('T9 a system row as the undo writes it (a withdrawal, reason code other, no member): taken',
  'ok', pg_temp.direct_event(2, 'withdrawn', 'other', 'Withdrawn by the owner-signed undo of 0182', 'system', null,
    null, null), false, null);
select pg_temp.lrd_case('T9b a clinician''s mark as the commands write it (staff, all three ids): taken', 'ok',
  pg_temp.direct_event(1, 'discussed', null, null, 'staff', pg_temp.lrd_id(1003, 1), pg_temp.lrd_id(1005, 1),
    pg_temp.lrd_id(1002, 1)), false, null);

-- 7. The list (L1-L3).
select pg_temp.as_staff(1);
select pg_temp.lrd_case('L1a every visible result at its last released version (local and routed)', 'ok',
  pg_temp.lrd_q(pg_temp.list_rows('count(*), count(distinct l.result_id)'), '(11,11)'));
select pg_temp.lrd_case('L1b result 1: v2, finished, discussed as event 1, by the clinician''s membership', 'ok',
  pg_temp.lrd_q(pg_temp.list_rows('l.result_version, l.finished_visit, l.discussion_state, l.discussion_event_no, '
    || 'l.discussion_by_membership_id = ''' || pg_temp.lrd_id(1005, 1) || ''', l.discussion_by_system, '
    || 'l.withdrawal_reason_code') || ' where l.result_id = ''' || pg_temp.r(1) || '''', '(2,t,discussed,1,t,,)'));
select pg_temp.lrd_case('L1c result 3: withdrawn with its code, unfinished; a clinician''s row, so no system words', 'ok',
  pg_temp.lrd_q(pg_temp.list_rows('l.result_version, l.finished_visit, l.discussion_state, l.discussion_event_no, '
    || 'l.discussion_by_membership_id is not null, l.discussion_by_system, l.withdrawal_reason_code')
    || ' where l.result_id = ''' || pg_temp.r(3) || '''', '(1,f,withdrawn,2,t,,wrong_patient)'));
select pg_temp.lrd_case('L1d routed result 8: the report''s test, discussed', 'ok',
  pg_temp.lrd_q(pg_temp.list_rows('l.test_name, l.finished_visit, l.discussion_state') || ' where l.result_id = '''
    || pg_temp.r(8) || '''', '("Routed Test 8",t,discussed)'));
select pg_temp.lrd_case('L1e result 14: its flag, not discussed', 'ok',
  pg_temp.lrd_q(pg_temp.list_rows('l.abnormal_flag, l.finished_visit, l.discussion_state') || ' where l.result_id = '''
    || pg_temp.r(14) || '''', '(critical_candidate,t,)'));
select pg_temp.lrd_case('L1f no invalidated, unreleased, other patient''s, other facility''s or in-error routed row', 'ok',
  pg_temp.lrd_q(pg_temp.list_rows('count(*)') || format(' where l.result_id in (%L, %L, %L, %L, %L)', pg_temp.r(12),
    pg_temp.r(16), pg_temp.r(9), pg_temp.r(10), pg_temp.r(13)), '(0)'));
select pg_temp.lrd_case('L1g never the reason text', 'ok',
  pg_temp.lrd_q(pg_temp.list_rows('count(*)') || ' where row_to_json(l)::text like ''%Fictional withdrawal%''', '(0)'));
select pg_temp.lrd_case('L1h newest release first', 'ok',
  pg_temp.lrd_q(format('select (array_agg(l.result_id order by l.released_at desc, l.result_id))[1] = %L '
    || 'from lab.list_result_discussions(%L, null, 201) l', pg_temp.r(15), pg_temp.lrd_id(1006, 1)), '(t)'));
select pg_temp.as_staff(2);
select pg_temp.lrd_case('L2 a nurse with lab.result.released.read may list', 'ok',
  pg_temp.lrd_q(pg_temp.list_rows('count(*)'), '(11)'));
select pg_temp.as_staff(5);
select pg_temp.lrd_case('L2b a read grant is enough to list', 'ok', pg_temp.lrd_q(pg_temp.list_rows('count(*)'), '(11)'));
select pg_temp.as_staff(3);
select pg_temp.lrd_case('L3 no grant', '42501 PATIENT_ACCESS_DENIED', pg_temp.list_rows('*'));
select pg_temp.as_staff(6);
select pg_temp.lrd_case('L3b the performing lab, no grant for the patient', '42501 PATIENT_ACCESS_DENIED',
  pg_temp.list_rows('*'));
select pg_temp.as_patient(1);
select pg_temp.lrd_case('L3c the patient''s own session', '42501 PURPOSE_OF_USE_REQUIRED', pg_temp.list_rows('*'));
select pg_temp.as_staff(1, 'direct-care', null);
select pg_temp.lrd_case('L3d no correlation ID', '42501 LAB_CONTEXT_REQUIRED', pg_temp.list_rows('*'));

-- 7b. The list's page: its limit (1-201, what lab-api asks for: its read of 200 and one row more; the clinical owner's call of 4
-- December 2026) and cursor (the release_id of the last row shown; one that is not a release of this patient at this
-- facility, or a released report of a route it ordered for this patient, ends the list).
select pg_temp.as_staff(1);
select pg_temp.lrd_case('L5a a limit of 0', '22023 RESULT_DISCUSSION_INVALID',
  format('select * from lab.list_result_discussions(%L, null, 0)', pg_temp.lrd_id(1006, 1)));
select pg_temp.lrd_case('L5b a limit of 202, one above what lab-api asks for', '22023 RESULT_DISCUSSION_INVALID',
  format('select * from lab.list_result_discussions(%L, null, 202)', pg_temp.lrd_id(1006, 1)));
select pg_temp.lrd_case('L5b2 a limit of 201, what lab-api asks for: every row', 'ok',
  pg_temp.lrd_q(format('select count(*) from lab.list_result_discussions(%L, null, 201) l', pg_temp.lrd_id(1006, 1)),
    '(11)'));
select pg_temp.lrd_case('L5c no limit', '22023 RESULT_DISCUSSION_INVALID',
  format('select * from lab.list_result_discussions(%L, null, null)', pg_temp.lrd_id(1006, 1)));
select pg_temp.lrd_case('L5d a limit of 2: the two newest', 'ok',
  pg_temp.lrd_q(format('select count(*), bool_or(l.result_id = %L) from lab.list_result_discussions(%L, null, 2) l',
    pg_temp.r(15), pg_temp.lrd_id(1006, 1)), '(2,t)'));
select pg_temp.lrd_case('L5e a cursor that is another patient''s release, a result id or another facility''s '
  || 'release: no row', 'ok',
  pg_temp.lrd_q(format('select (select count(*) from lab.list_result_discussions(%1$L, %2$L, 201)), '
    || '(select count(*) from lab.list_result_discussions(%1$L, %3$L, 201)), '
    || '(select count(*) from lab.list_result_discussions(%1$L, %4$L, 201))', pg_temp.lrd_id(1006, 1),
    pg_temp.lrd_id(1017, 91), pg_temp.r(1), pg_temp.lrd_id(1017, 101)), '(0,0,0)'));
select pg_temp.lrd_case('L5f the last row''s release as the cursor: no row', 'ok',
  pg_temp.lrd_q(format('select count(*) from lab.list_result_discussions(%1$L, (select last_row.release_id '
    || 'from lab.list_result_discussions(%1$L, null, 201) with ordinality last_row order by last_row.ordinality desc '
    || 'limit 1), 201) l', pg_temp.lrd_id(1006, 1)), '(0)'));
select pg_temp.lrd_case('L5g the row after the first: the second', 'ok',
  pg_temp.lrd_q(format('select (select array_agg(l.result_id) from lab.list_result_discussions(%1$L, '
    || '(select first_row.release_id from lab.list_result_discussions(%1$L, null, 1) first_row), 1) l) '
    || '= (select array_agg(l.result_id order by l.ordinality) from lab.list_result_discussions(%1$L, null, 2) '
    || 'with ordinality l where l.ordinality = 2)', pg_temp.lrd_id(1006, 1)), '(t)'));
select pg_temp.lrd_case('L5h each row''s release_id: its last release (local) or its last released report (routed)',
  'ok', pg_temp.lrd_q(format('select count(*), count(*) filter (where l.release_id = coalesce('
    || '(select released.id from lab.result_releases released where released.result_id = l.result_id '
    || 'and released.result_version = l.result_version and released.facility_id = %L), '
    || '(select report.id from lab.order_route_result_reports report '
    || 'where report.result_id = l.result_id and report.result_version = l.result_version and report.kind = '
    || '''released''))) from lab.list_result_discussions(%L, null, 201) l', pg_temp.lrd_id(1002, 1),
    pg_temp.lrd_id(1006, 1)), '(11,11)'),
  true, null);

-- 7c. The list pages on a key that never changes (the re-review of 4 December): the cursor is the release (for a
-- routed row, the released report) that the last row of the page before showed, and a release or a report is never
-- changed, so the second page goes on from where the first ended whatever happened to that result in between. Each
-- case pages PA's list at FA as staff 1, changes the data between the two pages as a report or a release would, and
-- compares the second page with the whole list as it was before. A correction released while a clinician pages moves
-- its row to the top: it is not on a later page of that walk, and the next first page shows it first. Each rolled
-- back. With f44e264a's cursor (a result id looked up in the list itself), L6a's second page was empty and L6b's
-- repeated the rows before the cursor.
create function pg_temp.page_ids(cursor_id uuid, page integer) returns uuid[] language sql as $f$
  select coalesce(array_agg(l.result_id order by l.ordinality), '{}')
    from lab.list_result_discussions(pg_temp.lrd_id(1006, 1), cursor_id, page) with ordinality l
$f$;
create function pg_temp.page_cursor(page integer) returns uuid language sql as $f$
  select l.release_id from lab.list_result_discussions(pg_temp.lrd_id(1006, 1), null, page) with ordinality l
   order by l.ordinality desc limit 1
$f$;
-- The rows of the whole list (as it was) after position n, without result r.
create function pg_temp.after_position(whole uuid[], n integer, without uuid default null) returns uuid[]
language sql immutable as $f$
  select coalesce(array_agg(u.id order by u.o), '{}') from unnest(whole) with ordinality u(id, o)
   where u.o > n and u.id is distinct from without
$f$;
-- A verified release of result n's version v at a given time (as lrd_release, with its time).
create function pg_temp.lrd_release_at(n integer, v integer, at timestamptz) returns void language sql as $f$
  insert into lab.result_verifications (id, result_id, execution_id, patient_id, facility_id, result_version,
    verified_by, verified_by_membership_id, verified_at, reason, idempotency_key, request_sha256, correlation_id)
  select pg_temp.lrd_id(1016, n * 10 + v), r.id, r.execution_id, r.patient_id, r.facility_id, v, r.created_by,
         r.created_by_membership_id, at, 'Synthetic verification',
         'lrd-fixture-verify-' || lpad((n * 10 + v)::text, 4, '0'), repeat('a', 64), 'lrd-fixture'
    from lab.results r where r.id = pg_temp.lrd_id(1014, n);
  insert into lab.result_releases (id, verification_id, result_id, execution_id, patient_id, facility_id,
    result_version, released_by, released_by_membership_id, released_at, reason, idempotency_key, request_sha256,
    correlation_id)
  select pg_temp.lrd_id(1017, n * 10 + v), pg_temp.lrd_id(1016, n * 10 + v), r.id, r.execution_id, r.patient_id,
         r.facility_id, v, r.created_by, r.created_by_membership_id, at, 'Synthetic release',
         'lrd-fixture-release-' || lpad((n * 10 + v)::text, 4, '0'), repeat('b', 64), 'lrd-fixture'
    from lab.results r where r.id = pg_temp.lrd_id(1014, n)
$f$;
grant execute on function pg_temp.page_ids(uuid, integer), pg_temp.page_cursor(integer),
  pg_temp.after_position(uuid[], integer, uuid) to public;
select pg_temp.as_staff(1);
set local role hid_lab_runtime;
select pg_temp.page_ids(null, 201) as q180_whole_ids \gset
select array_position(:'q180_whole_ids'::uuid[], pg_temp.r(8)::uuid) as q180_at8,
       array_position(:'q180_whole_ids'::uuid[], pg_temp.r(11)::uuid) as q180_at11,
       cardinality(:'q180_whole_ids'::uuid[]) as q180_whole_count \gset
reset role;
-- L6a: page 1 ends on routed result 8; then the route reports result 8 v1 entered in error.
savepoint list_moves;
set local role hid_lab_runtime;
select pg_temp.page_cursor(:q180_at8) as q180_cursor \gset
reset role;
set local session_replication_role = replica;
select pg_temp.lrd_report(8, 'entered_in_error', 1);
set local session_replication_role = origin;
set local role hid_lab_runtime;
select format('%s rows, as the whole list after 8: %s; 8 listed: %s', cardinality(pg_temp.page_ids(:'q180_cursor', 201)),
         pg_temp.page_ids(:'q180_cursor', 201) = pg_temp.after_position(:'q180_whole_ids', :q180_at8),
         pg_temp.r(8)::uuid = any (pg_temp.page_ids(null, 201))) as q180_l6a \gset
reset role;
rollback to savepoint list_moves;
-- L6b: page 1 ends on result 11 (v1 released, v2 pending); then v2 is released, after every other release.
savepoint list_moves;
set local role hid_lab_runtime;
select pg_temp.page_cursor(:q180_at11) as q180_cursor \gset
reset role;
set local session_replication_role = replica;
select pg_temp.lrd_release_at(11, 2, timestamptz '2026-10-03 08:00+00');
set local session_replication_role = origin;
set local role hid_lab_runtime;
select format('%s rows, as the whole list after 11: %s; next first page begins with 11 at v%s',
         cardinality(pg_temp.page_ids(:'q180_cursor', 201)),
         pg_temp.page_ids(:'q180_cursor', 201) = pg_temp.after_position(:'q180_whole_ids', :q180_at11),
         (select l.result_version from lab.list_result_discussions(pg_temp.lrd_id(1006, 1), null, 1) l
           where l.result_id = pg_temp.r(11)::uuid)) as q180_l6b \gset
reset role;
rollback to savepoint list_moves;
-- L6c: page 1 is the first two rows; then result 5 (further down) gets a correction released after every other
-- release.
savepoint list_moves;
set local role hid_lab_runtime;
select pg_temp.page_cursor(2) as q180_cursor \gset
reset role;
set local session_replication_role = replica;
select pg_temp.lrd_revision(5, 2, 'normal');
select pg_temp.lrd_release_at(5, 2, timestamptz '2026-10-03 09:00+00');
set local session_replication_role = origin;
set local role hid_lab_runtime;
select format('%s rows, as the whole list after the first two but for 5: %s; next first page begins with 5 at v%s',
         cardinality(pg_temp.page_ids(:'q180_cursor', 201)),
         pg_temp.page_ids(:'q180_cursor', 201) = pg_temp.after_position(:'q180_whole_ids', 2, pg_temp.r(5)::uuid),
         (select l.result_version from lab.list_result_discussions(pg_temp.lrd_id(1006, 1), null, 1) l
           where l.result_id = pg_temp.r(5)::uuid)) as q180_l6c \gset
reset role;
rollback to savepoint list_moves;
select pg_temp.as_staff(1);
select pg_temp.lrd_case('L6a the cursor row''s routed report entered in error since page 1: page 2 goes on after it',
  'ok', pg_temp.lrd_q(format('select %L', :'q180_l6a'),
    format('("%s rows, as the whole list after 8: t; 8 listed: f")', :q180_whole_count - :q180_at8)));
select pg_temp.lrd_case('L6b the cursor row''s correction released since page 1: page 2 repeats nothing, and the next '
  || 'first page shows the correction first', 'ok', pg_temp.lrd_q(format('select %L', :'q180_l6b'),
    format('("%s rows, as the whole list after 11: t; next first page begins with 11 at v2")',
      :q180_whole_count - :q180_at11)));
select pg_temp.lrd_case('L6c a later row''s correction released between pages: page 2 skips nothing else, and the next '
  || 'first page shows the correction first', 'ok', pg_temp.lrd_q(format('select %L', :'q180_l6c'),
    format('("%s rows, as the whole list after the first two but for 5: t; next first page begins with 5 at v2")',
      :q180_whole_count - 3)));

-- 7d. A corrected result keeps its hold (0182, D-B): what the two services judge by. Results of PA at FA, each of
-- several versions: 51 to 55 and 57 "Haemoglobin" with a code, 56 "Retroviral screening" (56; a sensitive name) by its
-- name only, and 58 to 64 routed ones that came back to FA. The word lists and the gate are the services' (D-G;
-- scripts/test-patient-evidence-runtime.mjs compares the two services over these cases and more), so the cases here are
-- the facts they read, under the real policies as hid_lab_runtime, and, in section 9, under a non-bypass owner too:
-- C1     the clinician's list gives each result's earlier_flags: the flag of every version released before the one
--        shown, by version, one entered in error since included, one never released not;
-- C2     the patient's own session reads every one of those releases and versions itself, a value's unit included: the
--        patient-self policies ask for the patient and never for a version (were a later file to hide an earlier version
--        there, the patient query would take the result as never held: this case fails first);
-- C3     the two agree for every result of PA that both see, the fixtures' own included;
-- C5     for a routed result the list also gives its own text as it was reported back (value text, unit and range): at
--        the version shown, and at each earlier released one in the order of earlier_flags, one entered in error since
--        included, one never released not; a local one gives none (null and empty arrays);
-- C6     the patient's own session reads the same text at the same versions of the result itself;
-- C7     the ordinary correction of one held by its text is not discussed until a clinician of the facility that ordered
--        it marks that very version, and is then.
create function pg_temp.lrd_versions(n integer, flags text[], released integer[]) returns void language plpgsql as $f$
declare
  v integer;
begin
  update lab.result_revisions set abnormal_flag = flags[1] where result_id = pg_temp.lrd_id(1014, n) and version = 1;
  for v in 2 .. cardinality(flags) loop
    perform pg_temp.lrd_revision(n, v, flags[v]);
  end loop;
  update lab.results set current_version = cardinality(flags) where id = pg_temp.lrd_id(1014, n);
  foreach v in array released loop
    perform pg_temp.lrd_release(n, v);
  end loop;
end $f$;
-- What version v of result n says: a value in words (none: its number stays), its unit and its range, on the version and
-- on the report that brought it back, as lab.return_order_route_result() copies them (0088).
create function pg_temp.lrd_said(n integer, v integer, said text, said_unit text, said_range text) returns void
language sql as $f$
  update lab.result_revisions
     set result_type = case when said is null then result_type else 'text' end,
         numeric_value = case when said is null then numeric_value end,
         text_value = said, unit = said_unit, reference_range = said_range
   where result_id = pg_temp.lrd_id(1014, n) and version = v;
  update lab.order_route_result_reports
     set result_type = case when said is null then result_type else 'text' end,
         numeric_value = case when said is null then numeric_value end,
         text_value = said, unit = said_unit, reference_range = said_range
   where result_id = pg_temp.lrd_id(1014, n) and result_version = v and kind = 'released'
$f$;
create function pg_temp.corrected_fixtures() returns void language plpgsql as $f$
declare
  n integer;
begin
  set local session_replication_role = replica;
  foreach n in array array[51, 52, 53, 54, 55, 57] loop
    perform pg_temp.lrd_chain(n, 1, 1, 1, 'completed', 'active', null, 0, 1, 'normal', false, 'Haemoglobin');
  end loop;
  perform pg_temp.lrd_chain(56, 1, 1, 1, 'completed', 'active', null, 0, 1, 'normal', false, 'Retroviral screening', false, true);
  perform pg_temp.lrd_chain(58, 1, 2, 1, 'completed', 'active', 58, 0, 1, 'normal', false, 'Routed Test 58');
  perform pg_temp.lrd_chain(59, 1, 2, 1, 'completed', 'active', 59, 0, 1, 'normal', false, 'Routed Test 59');
  perform pg_temp.lrd_chain(60, 1, 2, 1, 'completed', 'active', 60, 0, 1, 'normal', false, 'Routed Test 60');
  perform pg_temp.lrd_chain(61, 1, 2, 1, 'completed', 'active', 61, 0, 1, 'normal', false, 'Routed Test 61');
  perform pg_temp.lrd_chain(62, 1, 2, 1, 'completed', 'active', 62, 0, 1, 'normal', false, 'Routed Test 62');
  perform pg_temp.lrd_chain(63, 1, 2, 1, 'completed', 'active', 63, 0, 1, 'normal', false, 'Routed Test 63');
  perform pg_temp.lrd_chain(64, 1, 2, 1, 'completed', 'active', 64, 0, 1, 'normal', false, 'Routed Test 64');
  -- 51 critical, then not; 52 held by its unit's text, then not; 53 critical, entered in error, then corrected; 54 three
  -- versions, the first one critical; 55 a critical version 2 that was never released; 56 name only, twice; 57 one version.
  perform pg_temp.lrd_versions(51, array['critical_candidate', 'normal'], array[1, 2]),
          pg_temp.lrd_versions(52, array['normal', 'low'], array[1, 2]),
          pg_temp.lrd_versions(53, array['critical_candidate', 'normal'], array[1, 2]),
          pg_temp.lrd_versions(54, array['critical_candidate', 'high', 'normal'], array[1, 2, 3]),
          pg_temp.lrd_versions(55, array['normal', 'critical_candidate', 'normal'], array[1, 3]),
          pg_temp.lrd_versions(56, array['normal', 'normal'], array[1, 2]),
          pg_temp.lrd_versions(57, array['normal'], array[1]);
  update lab.result_revisions set unit = 'HIV-1 RNA copies/mL' where result_id = pg_temp.lrd_id(1014, 52) and version = 1;
  insert into lab.result_invalidations (result_id, execution_id, patient_id, facility_id, result_version, disposition,
    actor_id, actor_membership_id, reason, idempotency_key, request_sha256, correlation_id)
  select r.id, r.execution_id, r.patient_id, r.facility_id, 1, 'entered_in_error', r.created_by,
         r.created_by_membership_id, 'Synthetic entered in error', 'lrd-fixture-void-0053', repeat('a', 64), 'lrd-fixture'
    from lab.results r where r.id = pg_temp.lrd_id(1014, 53);
  -- Routed, each release reported back with its flag: 58 critical, then not; 59 critical, reported entered in error, then
  -- corrected; 60 not critical at either.
  perform pg_temp.lrd_versions(58, array['critical_candidate', 'normal'], array[1, 2]),
          pg_temp.lrd_versions(59, array['critical_candidate', 'normal'], array[1, 2]),
          pg_temp.lrd_versions(60, array['high', 'normal'], array[1, 2]);
  perform pg_temp.lrd_route(58, null), pg_temp.lrd_route(59, null), pg_temp.lrd_route(60, null);
  perform pg_temp.lrd_report(58, 'released', 1, 'critical_candidate'), pg_temp.lrd_report(58, 'released', 2),
          pg_temp.lrd_report(59, 'released', 1, 'critical_candidate'), pg_temp.lrd_report(59, 'entered_in_error', 1),
          pg_temp.lrd_report(59, 'released', 2),
          pg_temp.lrd_report(60, 'released', 1, 'high'), pg_temp.lrd_report(60, 'released', 2);
  -- Routed, with no critical flag: 61 held by its value's text, then not; 62 three versions, the first held by its unit,
  -- entered in error since; 63 held by its range now only; 64 a held version 2 that was never released.
  perform pg_temp.lrd_versions(61, array['normal', 'normal'], array[1, 2]),
          pg_temp.lrd_versions(62, array['normal', 'low', 'normal'], array[1, 2, 3]),
          pg_temp.lrd_versions(63, array['normal', 'normal'], array[1, 2]),
          pg_temp.lrd_versions(64, array['normal', 'normal', 'normal'], array[1, 3]);
  perform pg_temp.lrd_route(routed.n, null) from generate_series(61, 64) routed(n);
  perform pg_temp.lrd_report(61, 'released', 1), pg_temp.lrd_report(61, 'released', 2),
          pg_temp.lrd_report(62, 'released', 1), pg_temp.lrd_report(62, 'entered_in_error', 1),
          pg_temp.lrd_report(62, 'released', 2, 'low'), pg_temp.lrd_report(62, 'released', 3),
          pg_temp.lrd_report(63, 'released', 1), pg_temp.lrd_report(63, 'released', 2),
          pg_temp.lrd_report(64, 'released', 1), pg_temp.lrd_report(64, 'released', 3);
  perform pg_temp.lrd_said(61, 1, 'HIV-1/2 antibodies: REACTIVE', null, null),
          pg_temp.lrd_said(61, 2, 'Clear', null, null),
          pg_temp.lrd_said(62, 1, null, 'HIV-1 RNA copies/mL', '0-20'),
          pg_temp.lrd_said(62, 2, null, 'g/dL', '12-16'),
          pg_temp.lrd_said(62, 3, null, 'g/dL', null),
          pg_temp.lrd_said(63, 1, null, 'g/dL', '12-16'),
          pg_temp.lrd_said(63, 2, null, null, 'Non-reactive (HIV-1/2)'),
          pg_temp.lrd_said(64, 2, 'HIV-1/2 antibodies: REACTIVE', null, null);
  set local session_replication_role = origin;
end $f$;
-- Results lo to hi of the list at hand, as "number:version shown:earlier flags".
create function pg_temp.earlier_listed(lo integer, hi integer) returns text language sql as $f$
  select pg_temp.list_rows(format('string_agg(numbered.n || '':'' || l.result_version || '':'' || array_to_string(l.earlier_flags, '','', ''unread''), '
    || ''' '' order by numbered.n)')) || format(' join generate_series(%s, %s) numbered(n) on '
    || 'l.result_id = format(''c1791014-0000-4000-8000-%%s'', lpad(numbered.n::text, 12, ''0''))::uuid', lo, hi)
$f$;
-- The same from the tables themselves, as the session at hand may read them: what the patient's query reads (0182's
-- lab-api, earlierHeldSql), with the unit of an earlier version that is not g/dL after its flag.
create function pg_temp.earlier_read(lo integer, hi integer, units boolean) returns text language sql as $f$
  select format($q$select string_agg(numbered.n || ':' || latest.version || ':' || coalesce((
      select string_agg(coalesce(version.abnormal_flag, 'unread')
                          || case when %3$L and version.unit <> 'g/dL' then ' in ' || version.unit else '' end, ','
                        order by earlier.result_version)
        from lab.result_releases earlier
        left join lab.result_revisions version on version.result_id = earlier.result_id
         and version.version = earlier.result_version and version.patient_id = earlier.patient_id
         and version.facility_id = earlier.facility_id
       where earlier.result_id = result_row.id and earlier.result_version < latest.version), ''), ' ' order by numbered.n)
    from generate_series(%1$s, %2$s) numbered(n)
    join lab.results result_row
      on result_row.id = format('c1791014-0000-4000-8000-%%s', lpad(numbered.n::text, 12, '0'))::uuid
    join lateral (select max(release.result_version) as version from lab.result_releases release
                   where release.result_id = result_row.id) latest on latest.version is not null
    where result_row.patient_id = %4$L$q$, lo, hi, units, pg_temp.lrd_id(1006, 1))
$f$;
-- The own text of results lo to hi, as "number: value/unit/range <- each earlier released version's, oldest first": the
-- routed rows of the list at hand; and the same from the results themselves, as the session at hand may read them.
create function pg_temp.said_listed(lo integer, hi integer) returns text language sql as $f$
  select pg_temp.list_rows(format($q$string_agg(numbered.n || ': ' || concat_ws('/', coalesce(l.reported_text, '-'),
        coalesce(l.reported_unit, '-'), coalesce(l.reported_range, '-'))
      || coalesce((select string_agg(' <- ' || concat_ws('/', coalesce(earlier.said, '-'), coalesce(earlier.unit, '-'),
                                                         coalesce(earlier.said_range, '-')), '' order by earlier.position)
                     from unnest(l.earlier_texts, l.earlier_units, l.earlier_ranges)
                            with ordinality earlier(said, unit, said_range, position)), ''), '; ' order by numbered.n)$q$))
    || format(' join generate_series(%s, %s) numbered(n) on '
    || 'l.result_id = format(''c1791014-0000-4000-8000-%%s'', lpad(numbered.n::text, 12, ''0''))::uuid', lo, hi)
$f$;
create function pg_temp.said_read(lo integer, hi integer) returns text language sql as $f$
  select format($q$select string_agg(told.row_text, '; ' order by told.n) from (
      select numbered.n, numbered.n || ': ' || string_agg(concat_ws('/', coalesce(version.text_value, '-'),
               coalesce(version.unit, '-'), coalesce(version.reference_range, '-')), ' <- '
             order by release.result_version = latest.version desc, release.result_version) as row_text
        from generate_series(%1$s, %2$s) numbered(n)
        join lab.result_releases release
          on release.result_id = format('c1791014-0000-4000-8000-%%s', lpad(numbered.n::text, 12, '0'))::uuid
        join lateral (select max(last.result_version) as version from lab.result_releases last
                       where last.result_id = release.result_id) latest on true
        join lab.result_revisions version on version.result_id = release.result_id
         and version.version = release.result_version
       group by numbered.n) told$q$, lo, hi)
$f$;
create function pg_temp.corrected(stage text) returns void language plpgsql as $f$
declare
  listed text;
  read_by_patient text;
  said constant text := '58: -/g/dL/- <- -/g/dL/-; 59: -/g/dL/- <- -/g/dL/-; 60: -/g/dL/- <- -/g/dL/-; '
    || '61: Clear/-/- <- HIV-1/2 antibodies: REACTIVE/-/-; '
    || '62: -/g/dL/- <- -/HIV-1 RNA copies/mL/0-20 <- -/g/dL/12-16; 63: -/-/Non-reactive (HIV-1/2) <- -/g/dL/12-16; '
    || '64: -/g/dL/- <- -/g/dL/-';
begin
  perform pg_temp.corrected_fixtures();
  perform pg_temp.as_staff(1);
  perform pg_temp.lrd_case(stage || ' C1 the list: the flag of each earlier released version (53''s entered in error, '
    || '55''s version 2 never released, 57 has none)', 'ok', pg_temp.lrd_q(pg_temp.earlier_listed(51, 57),
    '("51:2:critical_candidate 52:2:normal 53:2:critical_candidate 54:3:critical_candidate,high 55:3:normal 56:2:normal 57:1:")'));
  perform pg_temp.lrd_case(stage || ' C1b routed: the flags of the earlier released reports (59''s entered in error)', 'ok',
    pg_temp.lrd_q(pg_temp.earlier_listed(58, 60), '("58:2:critical_candidate 59:2:critical_candidate 60:2:high")'));
  perform pg_temp.lrd_case(stage || ' C1c each on the patient''s own record, unmarked', 'ok',
    pg_temp.lrd_q(pg_temp.list_rows('count(*), count(l.discussion_state)') || format(' where l.result_id = any (%L::uuid[])',
      array(select pg_temp.lrd_id(1014, n) from generate_series(51, 64) n)), '(14,0)'));
  perform pg_temp.lrd_case(stage || ' C5 routed: the text reported back, at the version shown and at each earlier one '
    || '(62''s first entered in error since, 64''s version 2 never released)', 'ok',
    pg_temp.lrd_q(pg_temp.said_listed(58, 64), format('("%s")', said)));
  perform pg_temp.lrd_case(stage || ' C5b one text, unit and range for each earlier flag of a routed row', 'ok',
    pg_temp.lrd_q(pg_temp.list_rows('count(*), bool_and(cardinality(l.earlier_flags) = all (array[cardinality(l.earlier_texts), '
      || 'cardinality(l.earlier_units), cardinality(l.earlier_ranges)]))') || format(' where l.result_id = any (%L::uuid[])',
      array(select pg_temp.lrd_id(1014, n) from generate_series(58, 64) n)), '(7,t)'));
  perform pg_temp.lrd_case(stage || ' C5c a local row gives none, though 52''s earlier unit names a test: null, and '
    || 'empty arrays', 'ok', pg_temp.lrd_q(pg_temp.list_rows('count(*), count(l.reported_text), count(l.reported_unit), '
      || 'count(l.reported_range), string_agg(distinct concat_ws('' '', l.earlier_texts, l.earlier_units, l.earlier_ranges), '
      || ''','')') || format(' where l.result_id = any (%L::uuid[])', array(select pg_temp.lrd_id(1014, n)
      from generate_series(51, 57) n)), '(7,0,0,0,"{} {} {}")'));
  set local role hid_lab_runtime;
  execute pg_temp.earlier_listed(1, 64) into listed;
  reset role;
  perform pg_temp.as_patient(1);
  perform pg_temp.lrd_case(stage || ' C2 the patient''s own session reads every earlier released version, its unit too',
    'ok', pg_temp.lrd_q(pg_temp.earlier_read(51, 60, true),
      '("51:2:critical_candidate 52:2:normal in HIV-1 RNA copies/mL 53:2:critical_candidate 54:3:critical_candidate,high '
      || '55:3:normal 56:2:normal 57:1: 58:2:critical_candidate 59:2:critical_candidate 60:2:high")'));
  perform pg_temp.lrd_case(stage || ' C6 the patient''s own session reads the same text at the same versions of the '
    || 'routed results themselves', 'ok', pg_temp.lrd_q(pg_temp.said_read(58, 64), format('("%s")', said)));
  perform pg_temp.lrd_case(stage || ' C7 61''s correction, not marked', 'ok',
    pg_temp.lrd_q(pg_temp.gate(1, 61), '(2,t,f)'));
  set local role hid_lab_runtime;
  execute pg_temp.earlier_read(1, 64, false) into read_by_patient;
  reset role;
  -- The patient's session also reads what the list leaves out (another facility's result 10, results 12 and 13 entered in
  -- error): compared for the results both have.
  insert into lrd_cases (name, expected, actual)
  select stage || ' C3 the list and the patient''s session read the same earlier versions, for every result both have',
         '25 results, 0 differ', count(*) || ' results, ' || count(*) filter (where of_list.row_text <> of_patient.row_text)
           || ' differ'
    from unnest(string_to_array(listed, ' ')) of_list(row_text)
    join unnest(string_to_array(read_by_patient, ' ')) of_patient(row_text)
      on split_part(of_patient.row_text, ':', 1) = split_part(of_list.row_text, ':', 1);
  perform pg_temp.as_patient(2);
  perform pg_temp.lrd_case(stage || ' C4 another patient''s session reads none of them', 'ok',
    pg_temp.lrd_q(format('select (select count(*) from lab.result_releases r where r.result_id = any (%1$L::uuid[])), '
      || '(select count(*) from lab.result_revisions v where v.result_id = any (%1$L::uuid[]))',
      array(select pg_temp.lrd_id(1014, n) from generate_series(51, 64) n)), '(0,0)'));
  -- FA's clinician marks 61 at the version the list shows: discussed, for the patient. A mark on the held version before
  -- it is refused, as for every version but the last released one.
  perform pg_temp.as_staff(1);
  perform pg_temp.lrd_case(stage || ' C7a a mark on 61''s earlier, held version', 'P0001 RESULT_VERSION_CHANGED',
    pg_temp.mark(61, 1, 'lrd-7d-key-0061-v1', repeat('7', 64)));
  perform pg_temp.lrd_case(stage || ' C7b a mark on 61''s correction', 'ok',
    pg_temp.lrd_q(pg_temp.mark(61, 2, 'lrd-7d-key-0061-v2', repeat('7', 64)), '(1,discussed,t,f)'));
  perform pg_temp.as_patient(1);
  perform pg_temp.lrd_case(stage || ' C7c and it is discussed, for the patient', 'ok',
    pg_temp.lrd_q(pg_temp.gate(1, 61), '(2,t,t)'));
  perform pg_temp.as_nobody();
end $f$;
savepoint corrected_results;
select pg_temp.corrected('7d');
select pg_temp.lrd_outcome('section 7d');
rollback to savepoint corrected_results;

-- 8. What the cases alone do not show, as the suite owner: the stored rows,
-- one per kept call, and no audit row from the database (lab-api writes those).
insert into lrd_cases (name, expected, actual)
select 'S1 result 1''s events are the kept calls', '1:1:discussed:-,1:2:withdrawn:not_yet_discussed,1:3:discussed:-,1:4:withdrawn:marked_in_error,2:1:discussed:-',
       (select string_agg(format('%s:%s:%s:%s', e.result_version, e.event_no, e.kind, coalesce(e.reason_code, '-')), ','
                          order by e.result_version, e.event_no)
          from lab.result_discussion_events e where e.result_id = pg_temp.lrd_id(1014, 1));
insert into lrd_cases (name, expected, actual)
select 'S2 one event per kept call, each with its correlation ID and patient', '12 0',
       (select count(*) || ' ' || count(*) filter (where e.correlation_id <> 'lrd-suite-correlation'
                                                      or e.patient_id <> pg_temp.lrd_id(1006, 1))
          from lab.result_discussion_events e where e.patient_id <> pg_temp.lrd_id(1006, 3));
insert into lrd_cases (name, expected, actual)
select 'S3 a routed mark names the performing lab and the ordering facility''s member', 'true',
       (select bool_and(e.result_facility_id = pg_temp.lrd_id(1002, 2) and e.actor_facility_id = pg_temp.lrd_id(1002, 1)
                        and e.actor_account_id = pg_temp.lrd_id(1003, 1)
                        and e.actor_membership_id = pg_temp.lrd_id(1005, 1))::text
          from lab.result_discussion_events e where e.result_id = pg_temp.lrd_id(1014, 8));
insert into lrd_cases (name, expected, actual)
select 'S4 the commands write no audit row (lab-api does)', current_setting('lrd_suite.audit_before'),
       (select count(*)::text from audit.events);
insert into lrd_cases (name, expected, actual)
select 'S5 every row the commands wrote is a staff row naming its member (none is a system row)',
       '0 system, 0 without a member',
       (select count(*) filter (where e.actor_kind <> 'staff') || ' system, '
               || count(*) filter (where e.actor_account_id is null or e.actor_membership_id is null
                                      or e.actor_facility_id is null) || ' without a member'
          from lab.result_discussion_events e);

-- 9. Another owner, a non-bypass one. On either kind of build the tables involved and the 0182 functions move to a
-- fresh NOSUPERUSER NOBYPASSRLS role for these cases (rolled back after), with no step for the policy on
-- lab.work_items: it asks who owns the table at each statement (0145's form), so it admits the new owner, and the
-- owner then sees only what the policies admit, as production's owner does. identity.patient_merges stays with the
-- owner of the consent gate, which reads it, so the new owner sees no link here; section E runs the joined records
-- under the database's own owner, bypassing or not.
savepoint non_bypass_owner;
select regexp_replace(policy_row.polroles::text || ' ' || pg_get_expr(policy_row.polqual, policy_row.polrelid), '\s+',
         ' ', 'g') as q180_policy_before
  from pg_policy policy_row
 where policy_row.polrelid = 'lab.work_items'::regclass and policy_row.polname = 'lab_work_items_patient_result_gate'
\gset
do $$
declare
  name text;
begin
  create role lrd_suite_owner nosuperuser nobypassrls nologin;
  grant usage on schema lab, ehr, identity, auth, platform, audit to lrd_suite_owner;
  grant execute on all functions in schema lab, ehr, identity, auth, platform to lrd_suite_owner;
  grant select on all tables in schema identity, auth to lrd_suite_owner;
  -- 0133's policies on the lab tables read lab.accessions and others the owner keeps.
  grant select on all tables in schema lab, ehr to lrd_suite_owner;
  foreach name in array array['lab.results', 'lab.result_revisions', 'lab.result_releases', 'lab.result_invalidations',
      'lab.test_executions', 'lab.work_item_requested_tests', 'lab.work_items', 'lab.order_route_result_reports',
      'lab.result_discussion_events', 'ehr.encounters', 'ehr.lab_requests', 'ehr.order_routes'] loop
    execute format('alter table %s owner to lrd_suite_owner', name);
  end loop;
  foreach name in array array['lab.result_visit_finished(uuid,uuid,uuid)', 'lab.result_discussion_target(uuid,uuid)',
      'lab.patient_self_result_gates(uuid,uuid[],uuid[])', 'lab.record_result_discussion(uuid,uuid,bigint,text,text)',
      'lab.withdraw_result_discussion(uuid,uuid,bigint,text,text,text,text)',
      'lab.list_result_discussions(uuid,uuid,integer)', 'lab.result_discussion_link_check(uuid,uuid)',
      'lab.withdraw_marks_on_merge_undo()'] loop
    execute format('alter function %s owner to lrd_suite_owner', name);
  end loop;
  perform pg_temp.copies_owned();
  if (select rolsuper or rolbypassrls from pg_roles r join pg_proc p on p.proowner = r.oid
       where p.oid = 'lab.patient_self_result_gates(uuid,uuid[],uuid[])'::regprocedure) then
    raise exception 'the moved owner still bypasses row-level security';
  end if;
end $$;
select pg_temp.expect('N-O1 the transfer leaves the owner''s policy as it was (for PUBLIC, asking who owns the table), '
  || 'and the new owner bypasses nothing',
  :'q180_policy_before' || ' | lrd_suite_owner nosuperuser nobypassrls',
  (select regexp_replace(policy_row.polroles::text || ' ' || pg_get_expr(policy_row.polqual, policy_row.polrelid),
            '\s+', ' ', 'g')
     from pg_policy policy_row
    where policy_row.polrelid = 'lab.work_items'::regclass and policy_row.polname = 'lab_work_items_patient_result_gate')
  || ' | ' || (select role_row.rolname || case when role_row.rolsuper then ' superuser' else ' nosuperuser' end
                      || case when role_row.rolbypassrls then ' bypassrls' else ' nobypassrls' end
                 from pg_roles role_row
                where role_row.oid = (select relowner from pg_class where oid = 'lab.work_items'::regclass)));
select pg_temp.as_patient(1);
select pg_temp.lrd_case('N-O2 in PA''s patient session the new owner reads PA''s work items through the policy', 'ok',
  pg_temp.lrd_q(format('select count(*) > 0, count(*) filter (where patient_id <> %L) from lab.work_items',
    pg_temp.lrd_id(1006, 1)), '(t,0)'), false, 'lrd_suite_owner');
select pg_temp.lrd_case('N-O3 and no runtime role gets a row through it: the Lab runtime', 'ok',
  pg_temp.lrd_q('select count(*) from lab.work_items', '(0)'), false, 'hid_lab_runtime');
select pg_temp.lrd_case('N-O4 nor the schema test runtime', 'ok',
  pg_temp.lrd_q('select count(*) from lab.work_items', '(0)'), false, 'hid_schema_test_runtime');
select pg_temp.as_nobody();
select pg_temp.equivalent('EQ4 under the new owner:');
savepoint corrected_results;
select pg_temp.corrected('Section 9, under the new owner,');
select pg_temp.lrd_outcome('section 9, corrected results');
rollback to savepoint corrected_results;
select pg_temp.as_patient(1);
select pg_temp.lrd_case('N-G1 non-bypass owner: finished, discussed v2', 'ok', pg_temp.lrd_q(pg_temp.gate(1, 1), '(2,t,t)'));
select pg_temp.lrd_case('N-G2 non-bypass owner: encounter in progress', 'ok', pg_temp.lrd_q(pg_temp.gate(1, 2), '(1,f,f)'));
select pg_temp.lrd_case('N-G9 non-bypass owner: patient A asking for B', 'ok',
  pg_temp.lrd_q(format('select count(*) from %s g', pg_temp.gates(2)), '(0)'));
select pg_temp.lrd_case('N-G11 non-bypass owner: the runtime still sees no work item', 'ok',
  pg_temp.lrd_q('select count(*) from lab.work_items', '(0)'));
select pg_temp.as_staff(1);
select pg_temp.lrd_case('N-R1 non-bypass owner: mark result 14', 'ok',
  pg_temp.lrd_q(pg_temp.mark(14, 1, 'lrd-key-0201-record', repeat('1', 64)), '(1,discussed,t,f)'));
select pg_temp.as_patient(1);
select pg_temp.lrd_case('N-G10a non-bypass owner: discussed', 'ok', pg_temp.lrd_q(pg_temp.gate(1, 14), '(1,t,t)'));
select pg_temp.as_staff(5);
select pg_temp.lrd_case('N-W10 non-bypass owner: withdraw with a read grant only', '42501 PATIENT_ACCESS_DENIED',
  pg_temp.withdraw(14, 1, 'other', 'Fictional withdrawal reason eleven', 'lrd-key-0206-withdraw', repeat('6', 64)));
select pg_temp.as_staff(1);
select pg_temp.lrd_case('N-W1 non-bypass owner: withdraw', 'ok',
  pg_temp.lrd_q(pg_temp.withdraw(14, 1, 'other', 'Fictional withdrawal reason six', 'lrd-key-0202-withdraw',
    repeat('2', 64)), '(2,withdrawn,t,f)'));
select pg_temp.as_patient(1);
select pg_temp.lrd_case('N-G10b non-bypass owner: withdrawn', 'ok', pg_temp.lrd_q(pg_temp.gate(1, 14), '(1,t,f)'));
select pg_temp.as_staff(1);
select pg_temp.lrd_case('N-R16 non-bypass owner: routed mark', 'ok',
  pg_temp.lrd_q(pg_temp.mark(15, 1, 'lrd-key-0203-record', repeat('3', 64)), '(1,discussed,t,f)'));
select pg_temp.lrd_case('N-R15 non-bypass owner: invalidated', 'P0001 RESULT_ENTERED_IN_ERROR',
  pg_temp.mark(12, 1, 'lrd-key-0204-record', repeat('4', 64)));
select pg_temp.lrd_case('N-R11 non-bypass owner: another patient''s result', 'P0002 RESULT_NOT_FOUND',
  pg_temp.mark(9, 1, 'lrd-key-0205-record', repeat('5', 64)));
select pg_temp.lrd_case('N-L1 non-bypass owner: the list', 'ok', pg_temp.lrd_q(pg_temp.list_rows('count(*)'), '(11)'));
select pg_temp.as_patient(1);
select pg_temp.lrd_case('N-G8 non-bypass owner: routed result finished, discussed', 'ok',
  pg_temp.lrd_q(pg_temp.gate(1, 15), '(1,t,t)'));
-- A later migration narrowing what the owner sees of ehr.order_routes (here:
-- staff sessions only) hides the route from the patient gate. The visit check
-- must then read "not finished", never "the route did not end wrong_patient":
-- result 7's route ended wrong_patient, result 8's did not.
alter policy order_routes_command_read on ehr.order_routes
  using (nullif(current_setting('app.facility_id', true), '') is not null);
select pg_temp.lrd_case('N-G7x a route the owner cannot see: not finished (wrong-patient route)', 'ok',
  pg_temp.lrd_q(pg_temp.gate(1, 7), '(1,f,f)'));
select pg_temp.lrd_case('N-G8x a route the owner cannot see: not finished (ordinary route)', 'ok',
  pg_temp.lrd_q(pg_temp.gate(1, 8), '(1,f,t)'));
alter policy order_routes_command_read on ehr.order_routes using (true);
select pg_temp.lrd_case('N-G8y the route seen again: finished', 'ok', pg_temp.lrd_q(pg_temp.gate(1, 8), '(1,t,t)'));
-- D-F under the non-bypass owner, which sees every encounter (0131's encounters_owner_read): the predicate keeps
-- both imported visits unfinished; with #177's predicate (the completed test alone) both read as finished, so the
-- change is what keeps them out of the patient chat.
select pg_temp.as_patient(3);
select pg_temp.lrd_case('N-F1 non-bypass owner: imported visit, no signed note (marked in F4): not finished', 'ok',
  pg_temp.lrd_q(pg_temp.gate(3, 31), '(1,f,t)'));
select pg_temp.lrd_case('N-F2 non-bypass owner: imported visit, signed note: not finished', 'ok',
  pg_temp.lrd_q(pg_temp.gate(3, 32), '(1,f,f)'));
select pg_temp.lrd_outcome('section 9 before #177''s predicate');
savepoint predicate_177;
create or replace function lab.result_visit_finished(p_encounter_id uuid, p_lab_request_id uuid, p_route_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
  select coalesce(
    exists (select 1 from ehr.encounters encounter
             where encounter.id = p_encounter_id and encounter.status = 'completed')
    and exists (select 1 from ehr.lab_requests request
                 where request.id = p_lab_request_id and request.status in ('active', 'on_hold', 'completed'))
    and (p_route_id is null
         or exists (select 1 from ehr.order_routes route
                     where route.id = p_route_id
                       and (route.ended_kind is null or route.ended_kind not in ('wrong_patient', 'entered_in_error')))),
    false)
$$;
select pg_temp.lrd_case('N-F3 with #177''s predicate the unsigned imported visit reads as finished (the case fails '
  || 'without the change)', 'ok', pg_temp.lrd_q(pg_temp.gate(3, 31), '(1,t,t)'));
select pg_temp.lrd_case('N-F4 with #177''s predicate the signed one too', 'ok', pg_temp.lrd_q(pg_temp.gate(3, 32), '(1,t,f)'));
select pg_temp.lrd_outcome('section 9, #177''s predicate');
rollback to savepoint predicate_177;
select pg_temp.as_patient(1);
-- Without the owner-only policy the owner cannot reach the work item in a
-- patient session, so the gate loses the row and the patient chat drops the
-- result (fail-safe, but every result would vanish): the policy is needed.
drop policy lab_work_items_patient_result_gate on lab.work_items;
select pg_temp.lrd_case('N-G1x without the policy the gate loses the row', 'ok',
  pg_temp.lrd_q(format('select count(*) from %s g', pg_temp.gates(1)),
    '(0)'));
-- The rollback below also undoes this section's rows in lrd_cases, so they are
-- checked here, before it.
select pg_temp.lrd_outcome('sections 3-9');
rollback to savepoint non_bypass_owner;

-- 9b. The list returns every released result (no cut before lab-api's
-- sensitive and critical gate): 40 newer released results of patient 1
-- leave the older result 1 (v2) in the list. (#177's case made 520, past
-- its lab-api's 500; as a NOSUPERUSER owner the list then runs for minutes, past
-- the rehearsal's 180 s a suite. The function has no LIMIT outside its
-- one-row lateral subqueries, which 0182's post-check pins by its body's md5.)
savepoint long_list;
set local session_replication_role = replica;
select pg_temp.lrd_chain(n, 1, 1, 1, 'completed', 'active', null, 1, 1, 'normal', false, 'Haemoglobin')
  from generate_series(2001, 2040) n;
set local session_replication_role = origin;
select pg_temp.as_staff(1);
select pg_temp.lrd_case('L4 a long history: every released result, the oldest included', 'ok',
  pg_temp.lrd_q(pg_temp.list_rows(format('count(*), bool_or(l.result_id = %L and l.result_version = 2)',
    pg_temp.r(1))), '(51,t)'));
select pg_temp.lrd_case('L4b the long history walked in pages of 3 and 200: every row, in the whole list''s order',
  'ok', pg_temp.lrd_q(pg_temp.walks(1, array[3, 200]), pg_temp.walked(51, array[3, 200])));
select pg_temp.as_patient(1);
select pg_temp.lrd_case('L4c and the gate over 54 released results: bounded as whole', 'ok',
  pg_temp.lrd_q(pg_temp.gate_same(1), '(54,t,t,t,t)'));
select pg_temp.lrd_outcome('section 9b');
rollback to savepoint long_list;
-- 9c. The 201-row edge (the backend review of #404, nit): lab-api asks for 201 rows, its 200 and one more that says
-- the list goes on. With 202 rows for patient 1 (its 11 and 191 more), the first page of 201 ends one row short of the
-- list, and the page after the 201st row's release is that one row; with 201 rows, one page has them all.
savepoint edge_201;
set local session_replication_role = replica;
select pg_temp.lrd_chain(n, 1, 1, 1, 'completed', 'active', null, 1, 1, 'normal', false, 'Haemoglobin')
  from generate_series(2001, 2191) n;
set local session_replication_role = origin;
select pg_temp.as_staff(1);
set local role hid_lab_runtime;
select count(*) as q180_edge_first, max(page.release_id::text) filter (where page.position = 201) as q180_edge_cursor
  from (select l.release_id, row_number() over () as position
          from lab.list_result_discussions(pg_temp.lrd_id(1006, 1), null, 201) l) page \gset
select count(*) as q180_edge_rest from lab.list_result_discussions(pg_temp.lrd_id(1006, 1), :'q180_edge_cursor', 201) \gset
reset role;
set local session_replication_role = replica;
delete from lab.result_releases where id = (select id from lab.result_releases
                                             where result_id = pg_temp.lrd_id(1014, 2191) and result_version = 1);
set local session_replication_role = origin;
select pg_temp.as_staff(1);
set local role hid_lab_runtime;
select count(*) as q180_edge_all from lab.list_result_discussions(pg_temp.lrd_id(1006, 1), null, 201) \gset
reset role;
rollback to savepoint edge_201;
select pg_temp.expect('L5 the 201-row edge: of 202 rows the first page has 201 and the page after them the last one; '
  || 'of 201 rows one page has them all',
  '201 | 1 | 201', :'q180_edge_first' || ' | ' || :'q180_edge_rest' || ' | ' || :'q180_edge_all');

-- 10. S2 (0182's header): every owner-run function and trigger that reads lab.work_items, run in patient PA's own
-- patient-self session (PA has work items) as the runtime that may call it, with the owner-only policy and without
-- it (dropped in a subtransaction): a refusal or no row either way, and nothing written. A count is asked as "(0)",
-- so 'ok' means no row. Under an owner that bypasses row-level security the policy changes nothing, so the answer
-- without it is the answer with it. Under a NOSUPERUSER NOBYPASSRLS owner (production's) three BEFORE INSERT
-- triggers run before row-level security refuses the insert (PostgreSQL checks WITH CHECK after BEFORE ROW
-- triggers), and with the policy they find PA's work item, so the refusal's words differ: the insert is refused
-- either way.
create function pg_temp.s2(case_name text, expected text, expected_without text, run_as text, statement text)
returns void language plpgsql
as $f$
declare
  with_policy text;
  without_policy text;
begin
  with_policy := pg_temp.lrd_try(run_as, statement, false);
  begin
    drop policy lab_work_items_patient_result_gate on lab.work_items;
    without_policy := pg_temp.lrd_try(run_as, statement, false);
    raise exception using errcode = 'P0001', message = 'lrd-suite: the policy back';
  exception when others then
    if sqlerrm <> 'lrd-suite: the policy back' then
      raise;
    end if;
  end;
  insert into lrd_cases (name, expected, actual)
  values (case_name, expected || ' | without the policy: '
            || case when current_setting('lrd_suite.owner_bypasses_rls')::boolean or expected_without is null then expected
                    else expected_without end,
          with_policy || ' | without the policy: ' || coalesce(without_policy, 'null'));
end
$f$;
create function pg_temp.wi(n integer) returns text language sql immutable as $$ select pg_temp.lrd_id(1011, n)::text $$;
select pg_temp.as_patient(1);
-- The triggers: each fires on a write the patient-self session cannot make.
select pg_temp.s2('S2-1 lab.validate_work_item_child() (a requested test)',
  '23514 Requested-test snapshot differs from accepted EHR order',
  '23514 Lab work-item evidence does not match its parent', 'hid_lab_runtime',
  format($s$insert into lab.work_item_requested_tests (id, work_item_id, facility_id, patient_id, ordinal, code_system,
    code, name) values (gen_random_uuid(), %L, %L, %L, 2, 'http://loinc.org', '718-7', 'Haemoglobin')$s$,
    pg_temp.wi(1), pg_temp.lrd_id(1002, 1), pg_temp.lrd_id(1006, 1)));
select pg_temp.s2('S2-2 lab.validate_work_item_child() (a work item event)',
  '42501 new row violates row-level security policy for table "work_item_events"',
  '23514 Lab work-item evidence does not match its parent', 'hid_lab_runtime',
  format($s$insert into lab.work_item_events (work_item_id, facility_id, patient_id, event_version, event_type,
    actor_id, actor_membership_id, reason, correlation_id) values (%L, %L, %L, 2, 'accepted', %L, %L,
    'Synthetic S2 event', 'lrd-suite-s2')$s$,
    pg_temp.wi(1), pg_temp.lrd_id(1002, 1), pg_temp.lrd_id(1006, 1), pg_temp.lrd_id(1003, 8), pg_temp.lrd_id(1005, 8)));
select pg_temp.s2('S2-3 lab.validate_accession_insert()',
  '23514 Accession does not match accepted Lab work and actor context', null, 'hid_lab_runtime',
  format($s$insert into lab.accessions (work_item_id, patient_id, facility_id, priority, created_by,
    created_by_membership_id, idempotency_key, request_sha256, correlation_id) values (%L, %L, %L, 'routine', %L, %L,
    'lrd-suite-s2-accession', repeat('a', 64), 'lrd-suite-s2')$s$,
    pg_temp.wi(1), pg_temp.lrd_id(1006, 1), pg_temp.lrd_id(1002, 1), pg_temp.lrd_id(1003, 8), pg_temp.lrd_id(1005, 8)));
select pg_temp.s2('S2-4 lab.validate_outbox_aggregate_reference()',
  '42501 new row violates row-level security policy for table "outbox_events"',
  '23503 Lab outbox aggregate does not exist for the declared event type', 'hid_lab_runtime',
  format($s$insert into lab.outbox_events (event_type, aggregate_id, aggregate_version, facility_id, patient_id,
    correlation_id, payload) values ('LabWorkItemCreated', %L, 1, %L, %L, 'lrd-suite-s2', '{}')$s$,
    pg_temp.wi(1), pg_temp.lrd_id(1002, 1), pg_temp.lrd_id(1006, 1)));
select pg_temp.s2('S2-5 lab.return_order_route_result() (after a release, which the session cannot write)',
  '23514 Governance command must bind the exact current result version', null, 'hid_lab_runtime',
  format($s$insert into lab.result_releases (id, verification_id, result_id, execution_id, patient_id, facility_id,
    result_version, released_by, released_by_membership_id, released_at, reason, idempotency_key, request_sha256,
    correlation_id) values (gen_random_uuid(), %L, %L, %L, %L, %L, 3, %L, %L, clock_timestamp(), 'Synthetic S2',
    'lrd-suite-s2-release', repeat('b', 64), 'lrd-suite-s2')$s$,
    pg_temp.lrd_id(1016, 81), pg_temp.r(8), pg_temp.lrd_id(1013, 8), pg_temp.lrd_id(1006, 1), pg_temp.lrd_id(1002, 1),
    pg_temp.lrd_id(1003, 8), pg_temp.lrd_id(1005, 8)));
-- S2-6's insert would also fire Billing's AFTER INSERT trigger zz_billing_lab_work_item
-- (commercial.hook_lab_work_item(), 0162, releases H and I); a BEFORE trigger refuses it first, so neither runs.
select pg_temp.s2('S2-6 identity.list_own_work_patient() and Billing''s commercial.hook_lab_work_item() (0162) (after '
  || 'a work item insert)',
  '23514 Lab work item does not match the exact active EHR order version and actor context', null, 'hid_lab_runtime',
  format($s$insert into lab.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_order_id,
    source_ehr_order_version, source_encounter_id, priority, test_code_system, test_code, test_name, requested_by,
    requested_at, accepted_by, accepted_by_membership_id, idempotency_key, request_sha256, correlation_id)
    values (gen_random_uuid(), %L, %L, %L, %L, 2, %L, 'routine', 'http://loinc.org', '718-7', 'S2 Test', %L,
    clock_timestamp(), %L, %L, 'lrd-suite-s2-work-item', repeat('a', 64), 'lrd-suite-s2')$s$,
    pg_temp.lrd_id(1006, 1), pg_temp.lrd_id(1002, 1), pg_temp.lrd_id(1002, 1), pg_temp.lrd_id(1010, 16),
    pg_temp.lrd_id(1009, 16), pg_temp.lrd_id(1003, 1), pg_temp.lrd_id(1003, 8), pg_temp.lrd_id(1005, 8)));
select pg_temp.s2('S2-7 identity.list_own_work_patient() (after a work item update)',
  '42501 permission denied for table work_items', null, 'hid_lab_runtime',
  format('update lab.work_items set priority = priority where id = %L', pg_temp.wi(1)));
-- The Lab runtime's readers and commands.
select pg_temp.s2('S2-8 lab.work_item_patient_cards(uuid[])', 'ok', null, 'hid_lab_runtime',
  pg_temp.lrd_q(format('select count(*) from lab.work_item_patient_cards(array[%L]::uuid[])', pg_temp.wi(1)), '(0)'));
select pg_temp.s2('S2-9 lab.own_work_item_bases(uuid[])', 'ok', null, 'hid_lab_runtime',
  pg_temp.lrd_q(format('select count(*) from lab.own_work_item_bases(array[%L]::uuid[])', pg_temp.wi(1)), '(0)'));
select pg_temp.s2('S2-10 lab.own_work_access_for(text, uuid, text)', 'ok', null, 'hid_lab_runtime',
  pg_temp.lrd_q(format('select count(*) from lab.own_work_access_for(%L, %L, %L) access_row where access_row is not null',
    'work_item', pg_temp.wi(1), 'read_records'), '(0)'));
select pg_temp.s2('S2-11 lab.order_route_access_for(text, uuid, text)', '42501 Order route staff context is required',
  null, 'hid_lab_runtime',
  pg_temp.lrd_q(format('select count(*) from lab.order_route_access_for(%L, %L, %L) access_row where access_row is not null',
    'work_item', pg_temp.wi(8), 'read_records'), '(0)'));
select pg_temp.s2('S2-12 lab.order_route_cards(uuid[]) (through ehr.receiving_order_route_cards)',
  '42501 Order route staff context is required', null, 'hid_lab_runtime',
  pg_temp.lrd_q(format('select count(*) from lab.order_route_cards(array[%L, %L]::uuid[])', pg_temp.wi(8), pg_temp.wi(1)),
    '(0)'));
select pg_temp.s2('S2-13 lab.accept_order_route (through ehr.accept_receiving_order_route)',
  '42501 Order route staff context is required', null, 'hid_lab_runtime',
  format('select * from lab.accept_order_route(%L, 1, %L, %L, %L, %L)', pg_temp.lrd_id(1019, 8), 'hid', 'HID-LRDPATA',
    'lrd-suite-s2-accept-0001', repeat('a', 64)));
-- The EHR runtime's.
select pg_temp.s2('S2-14 ehr.send_order_route', '42501 Order route staff context is required', null,
  'hid_ehr_runtime',
  format('select * from ehr.send_order_route(%L, %L, %L, %L, %L, 1, %L, %L, %L, %L)', gen_random_uuid(), 'lab_request',
    pg_temp.lrd_id(1006, 1), pg_temp.lrd_id(1010, 1), pg_temp.lrd_id(1009, 1), pg_temp.lrd_id(1002, 2),
    'order-route-lab-attestation-v1', 'lrd-suite-s2-send-0001', repeat('a', 64)));
select pg_temp.s2('S2-15 ehr.list_order_routes_for_order (through ehr.order_route_resend_allowed)',
  '42501 Order route staff context is required', null, 'hid_ehr_runtime',
  pg_temp.lrd_q(format('select count(*) from ehr.list_order_routes_for_order(%L, %L, %L)', 'lab_request',
    pg_temp.lrd_id(1006, 1), pg_temp.lrd_id(1010, 8)), '(0)'));
select pg_temp.s2('S2-16 ehr.order_route_summaries (through ehr.order_route_resend_allowed)',
  '42501 Order route staff context is required', null, 'hid_ehr_runtime',
  pg_temp.lrd_q(format('select count(*) from ehr.order_route_summaries(%L, %L, array[%L]::uuid[])', 'lab_request',
    pg_temp.lrd_id(1006, 1), pg_temp.lrd_id(1010, 8)), '(0)'));
-- The sealed demo's installer: no runtime may execute it.
select pg_temp.s2('S2-17 identity.demo_story_install(text)', '42501 permission denied for function demo_story_install',
  null, 'hid_lab_runtime', 'select identity.demo_story_install(''lrd-suite'')');
-- On this tree since release J: ORD-11's two notice triggers (0168; AFTER INSERT, so a refused insert never reaches
-- them; ehr.order_notice_from_release() fires after S2-5's insert too), and ID-8b's approve (0175).
select pg_temp.s2('S2-18 ehr.order_notice_from_invalidation() (after an entered-in-error report)',
  '23514 Governance command must bind the exact current result version', null, 'hid_lab_runtime',
  format($s$insert into lab.result_invalidations (id, result_id, execution_id, patient_id, facility_id, result_version,
    disposition, actor_id, actor_membership_id, reason, idempotency_key, request_sha256, correlation_id)
    values (gen_random_uuid(), %L, %L, %L, %L, 3, 'entered_in_error', %L, %L, 'Synthetic S2',
    'lrd-suite-s2-invalidation', repeat('b', 64), 'lrd-suite-s2')$s$,
    pg_temp.r(8), pg_temp.lrd_id(1013, 8), pg_temp.lrd_id(1006, 1), pg_temp.lrd_id(1002, 1),
    pg_temp.lrd_id(1003, 8), pg_temp.lrd_id(1005, 8)));
select pg_temp.s2('S2-19 identity.approve_patient_merge', '42501 MERGE_DENIED', null, 'hid_identity_runtime',
  format('select * from identity.approve_patient_merge(%L, 1, %L, repeat(''a'', 64))', pg_temp.lrd_id(1041, 9),
    'lrd-suite-s2-merge-0001'));
select pg_temp.lrd_outcome('section 10 (S2)');

-- C. The undo of 0182's header, as the tables' owner: the block's body word for word (pg_temp.undo_0182(), made in
-- A2; dry-run-attempts.test.mjs compares them).
-- The active marks, each as (result, version, mark event, actor membership); the step after the undo counts them.
create function pg_temp.active_marks() returns text language sql as $f$
  select coalesce(string_agg(format('%s:%s', latest.result_id, latest.result_version), ',' order by latest.result_id,
                             latest.result_version), 'none')
    from (select distinct on (event.result_id, event.result_version) event.*
            from lab.result_discussion_events event
           order by event.result_id, event.result_version, event.event_no desc) latest
   where latest.kind = 'discussed';
$f$;
-- Two gated results marked before the undo, so the undo is seen to hide them: PA's critical result 14
-- (critical_candidate) and PC's name-only "Retroviral screening" 33 (a sensitive name), both from finished visits. lab-api's gate
-- (finished_visit and (discussed or not gated)) shows each while it is marked.
select pg_temp.as_staff(1);
select pg_temp.expect('C0a PA''s critical result 14 and PC''s name-only "Retroviral screening" marked by a doctor at FA',
  'ok | ok',
  pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.mark(14, 1, 'lrd-key-0601-record', repeat('1', 64)),
    '(1,discussed,t,f)'), true) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.mark(33, 1, 'lrd-key-0602-record', repeat('2', 64), 3),
    '(3,discussed,t,f)'), true));
select pg_temp.as_patient(1);
select pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.gate(1, 14), '(1,t,t)'), false) as q180_gate14_before \gset
select pg_temp.as_patient(3);
select pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.gate(3, 33), '(1,t,t)'), false) as q180_gate33_before \gset
select pg_temp.as_nobody();
select pg_temp.expect('C0b before the undo the gate shows both: finished and discussed (lab-api lets them through)',
  'ok | ok', :'q180_gate14_before' || ' | ' || :'q180_gate33_before');
create temporary table undo_marks on commit drop as
  select latest.* from (select distinct on (event.result_id, event.result_version) event.*
                          from lab.result_discussion_events event
                         order by event.result_id, event.result_version, event.event_no desc) latest
   where latest.kind = 'discussed';
select pg_temp.expect('C0 before the undo: active marks on both patients'' results (PA''s and PC''s)', 'PA 5 PC 2',
  (select 'PA ' || count(*) filter (where patient_id = pg_temp.lrd_id(1006, 1)) || ' PC '
          || count(*) filter (where patient_id = pg_temp.lrd_id(1006, 3)) from undo_marks));
-- C1. A withdrawal in flight: another session holds a marked version's advisory lock, and the undo refuses,
-- nothing changed. (This transaction holds the advisory lock of every version its own commands marked, until it
-- ends, so the version here is marked by the owner's insert, which takes none: PC's result 35.)
\if :q180_dblink_available
savepoint undo_busy;
insert into lab.result_discussion_events (result_id, result_version, patient_id, result_facility_id, event_no, kind,
  actor_account_id, actor_membership_id, actor_facility_id, idempotency_key, request_sha256, correlation_id)
values (pg_temp.lrd_id(1014, 35), 1, pg_temp.lrd_id(1006, 3), pg_temp.lrd_id(1002, 1), 1, 'discussed',
  pg_temp.lrd_id(1003, 1), pg_temp.lrd_id(1005, 1), pg_temp.lrd_id(1002, 1), 'lrd-key-0501-in-flight',
  repeat('5', 64), 'lrd-suite-correlation');
select pg_temp.active_marks() as q180_marks_in_flight \gset
select public.dblink_connect('q180_flight',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_exec('q180_flight', 'begin') as began \gset
select public.dblink_exec('q180_flight', format('do $do$ begin perform pg_advisory_xact_lock(hashtextextended(%L, 0)); end $do$',
  'lab.result_discussion:' || pg_temp.r(35) || ':1')) as in_flight \gset
set local role :"q180_owner";
select pg_temp.outcome('select pg_temp.undo_0182()') as q180_undo_busy \gset
reset role;
select pg_temp.active_marks() = :'q180_marks_in_flight' as q180_unchanged \gset
select public.dblink_exec('q180_flight', 'rollback') as ended \gset
select public.dblink_disconnect('q180_flight') as disconnected \gset
rollback to savepoint undo_busy;
select pg_temp.expect('C1 a withdrawal in flight on a marked version: the undo refuses, nothing changed',
  '55P03 undo 0182: a mark or withdrawal is in flight; nothing changed; run the undo again | t',
  :'q180_undo_busy' || ' | ' || :'q180_unchanged');
\endif
-- C2. The undo.
savepoint undo;
select count(*) as q180_audit_before from audit.events \gset
set local role :"q180_owner";
select pg_temp.outcome('select pg_temp.undo_0182()') as q180_undone \gset
reset role;
select pg_temp.expect('C2a the undo: every active mark withdrawn by a system row naming no member (the next event, '
  || 'reason code other, the undo''s words, no account, membership or facility, never the marking clinician''s; a key '
  || 'and digest from the mark''s id), one system audit row each; then the two role rows out with their audit rows',
  'ok | 7 withdrawals, system rows naming no member | 7 lab.result.discussion.withdraw, 2 auth.role-permission.remove, '
  || 'system, hid-0182-undo | role rows 0 | active marks none',
  :'q180_undone' || ' | '
  || (select count(*) || ' withdrawals, '
             || case when bool_and(withdrawal.kind = 'withdrawn' and withdrawal.event_no = mark.event_no + 1
                                   and withdrawal.actor_kind = 'system'
                                   and withdrawal.actor_account_id is null and withdrawal.actor_membership_id is null
                                   and withdrawal.actor_facility_id is null
                                   and withdrawal.reason_code = 'other'
                                   and withdrawal.reason = 'Withdrawn by the owner-signed undo of 0182'
                                   and withdrawal.idempotency_key = 'undo-0182:' || mark.id
                                   and withdrawal.request_sha256
                                       = encode(sha256(convert_to('undo-0182:' || mark.id, 'UTF8')), 'hex')
                                   and withdrawal.correlation_id = 'undo-0182-lab-result-discussions')
                     then 'system rows naming no member'
                     when bool_or(withdrawal.actor_account_id = mark.actor_account_id
                                  or withdrawal.actor_membership_id = mark.actor_membership_id)
                     then 'rows naming the marking clinician'
                     else 'not as the undo writes them' end
        from undo_marks mark
        join lab.result_discussion_events withdrawal
          on withdrawal.result_id = mark.result_id and withdrawal.result_version = mark.result_version
         and withdrawal.event_no = mark.event_no + 1)
  || ' | ' || (select count(*) filter (where action = 'lab.result.discussion.withdraw') || ' '
                      || 'lab.result.discussion.withdraw, '
                      || count(*) filter (where action = 'auth.role-permission.remove') || ' auth.role-permission.remove, '
                      || case when bool_and(actor_type = 'system' and actor_account_id is null
                                            and actor_membership_id is null and provenance = 'migration')
                              then 'system' else 'not system' end || ', ' || min(source_system)
                 from audit.events where correlation_id = 'undo-0182-lab-result-discussions')
  || ' | role rows ' || (select count(*) from auth.role_permissions where permission_code = 'lab.result.discuss')
  || ' | active marks ' || pg_temp.active_marks());
select pg_temp.as_patient(1);
select pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.gate(1, 14), '(1,t,f)'), false) as q180_gate14_after \gset
select pg_temp.as_patient(3);
select pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.gate(3, 33), '(1,t,f)'), false) as q180_gate33_after \gset
select pg_temp.as_nobody();
select pg_temp.expect('C2a2 the gate then hides the result: PA''s critical 14 and PC''s "Retroviral screening" finished but no longer '
  || 'discussed, so lab-api''s gate (finished and (discussed or not gated)) leaves both out',
  'ok | ok', :'q180_gate14_after' || ' | ' || :'q180_gate33_after');
select pg_temp.as_staff(1);
select pg_temp.expect('C2a3 the list shows each system row as "Withdrawn by the owner-signed undo of 0182": withdrawn, '
  || 'reason code other, no membership',
  'ok | ok',
  pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.list_rows('l.result_id, l.result_version, '
    || 'l.discussion_state, l.discussion_by_membership_id, l.discussion_by_system, l.withdrawal_reason_code')
    || format(' where l.result_id in (%L, %L)', pg_temp.r(1), pg_temp.r(14)),
    format('(%s,2,withdrawn,,"Withdrawn by the owner-signed undo of 0182",other)|'
           || '(%s,1,withdrawn,,"Withdrawn by the owner-signed undo of 0182",other)', pg_temp.r(1), pg_temp.r(14))),
    false) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.list_rows('l.discussion_state, '
    || 'l.discussion_by_membership_id, l.discussion_by_system, l.withdrawal_reason_code', 3)
    || format(' where l.result_id = %L', pg_temp.r(33)),
    '(withdrawn,,"Withdrawn by the owner-signed undo of 0182",other)'), false));
select pg_temp.expect('C2b the audit rows name ids and the reason code only, never the reason text',
  'none',
  coalesce((select string_agg(event_row.resource_id, ',') from audit.events event_row
             where event_row.correlation_id = 'undo-0182-lab-result-discussions'
               and (event_row.details::text like '%Withdrawn by the owner-signed%'
                    or (event_row.action = 'lab.result.discussion.withdraw'
                        and (event_row.patient_id is null or event_row.details ->> 'reasonCode' <> 'other')))), 'none'));
select pg_temp.as_staff(1);
select pg_temp.expect('C2c after the undo the commands refuse: no doctor or clinician holds lab.result.discuss',
  '42501 PERMISSION_DENIED | 42501 PERMISSION_DENIED',
  pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(1, 2, 'lrd-key-0401-record', repeat('1', 64)), false) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.withdraw(1, 2, 'other', 'Fictional withdrawal reason eight',
       'lrd-key-0402-withdraw', repeat('2', 64)), false));
select pg_temp.as_patient(1);
select pg_temp.expect('C2d every gate row of PA reads not discussed', '0',
  (select count(*)::text from lab.patient_self_result_gates(pg_temp.lrd_id(1006, 1), pg_temp.ids()::uuid[]) gate
    where gate.discussed));
select pg_temp.as_patient(3);
select pg_temp.expect('C2e and of PC', '0',
  (select count(*)::text from lab.patient_self_result_gates(pg_temp.lrd_id(1006, 3), pg_temp.ids()::uuid[]) gate
    where gate.discussed));
select pg_temp.as_nobody();
select pg_temp.expect('C2f the step after the undo (the header''s count): no active mark', '0',
  (select count(*)::text from (select distinct on (event.result_id, event.result_version) event.kind
                                 from lab.result_discussion_events event
                                order by event.result_id, event.result_version, event.event_no desc) latest
    where latest.kind = 'discussed'));
select count(*) as q180_events_after_undo from lab.result_discussion_events \gset
select count(*) as q180_audit_after_undo from audit.events \gset
set local role :"q180_owner";
select pg_temp.outcome('select pg_temp.undo_0182()') as q180_undone_again \gset
reset role;
select pg_temp.expect('C2g run again, it writes nothing', 'ok | 0 events, 0 audit rows',
  :'q180_undone_again' || ' | ' || (select count(*) from lab.result_discussion_events) - :q180_events_after_undo
  || ' events, ' || (select count(*) from audit.events) - :q180_audit_after_undo || ' audit rows');
select pg_temp.expect('C2h the table, the functions and the ledger row stay',
  'table lab.result_discussion_events | functions 8 | trigger 1 | policy 1 | permission 1 | role rows 0',
  pg_temp.made());
-- EQ3. S2's equivalence after the undo's system withdrawals (the cases' outcome is checked before the rollback).
select pg_temp.equivalent('EQ3 after the undo:');
select pg_temp.lrd_outcome('the undo''s equivalence');
rollback to savepoint undo;
-- C3. The other order is why the marks go first: with the role rows gone, a clinician cannot withdraw a mark.
savepoint other_order;
delete from auth.role_permissions where permission_code = 'lab.result.discuss';
select pg_temp.as_staff(1);
select pg_temp.expect('C3 the role rows taken out first: the active mark on result 1 v2 can no longer be withdrawn',
  '42501 PERMISSION_DENIED | active',
  pg_temp.lrd_try('hid_lab_runtime', pg_temp.withdraw(1, 2, 'other', 'Fictional withdrawal reason nine',
    'lrd-key-0403-withdraw', repeat('3', 64)), false) || ' | '
  || case when pg_temp.active_marks() like '%' || pg_temp.r(1) || ':2%' then 'active' else 'gone' end);
rollback to savepoint other_order;
-- C4. The header's removal refuses once an event is recorded: the events are never dropped.
savepoint removal_refused;
set local role :"q180_owner";
select pg_temp.outcome('select pg_temp.remove_0182()') as q180_removal_refused \gset
reset role;
rollback to savepoint removal_refused;
select pg_temp.expect('C4 the removal with events recorded: refused, nothing changed',
  '55000 remove 0182: a mark or withdrawal is recorded, and the events are never dropped; 0182 stays, and 0166 is not '
  || 'undone | table lab.result_discussion_events | functions 8 | trigger 1 | policy 1 | permission 1 | role rows 2',
  :'q180_removal_refused' || ' | ' || pg_temp.made());

-- D. The QA tenant is a real facility (the clinical owner's call A5; the owner rule of 2 December 2026, #258 7348046670: acceptance
-- happens at QA Hospital with the QA logins, and nothing skips or degrades there; the seal stays). On 0123's sealed
-- QA fixtures, installed as 0123's and 0134's suites install them (as the suite owner; inserts only, so nothing on a
-- database that has them), with the QA Clinician (doctor at QA Hospital) and QA Patient One active as after their
-- first sign-in: a finished QA Hospital visit with a name-only "Retroviral screening" result, released by 0134's QA
-- Lab Scientist at QA Hospital. As hid_lab_runtime, with the app.* settings as lab-api sets them, the QA Clinician,
-- through QA Patient One's own share (0123's direct-care write grant), lists, marks and withdraws it, and QA Patient
-- One's gate reads it not discussed, then discussed while it is marked, then not discussed again; both rows are staff
-- rows naming the QA Clinician. No crossing: a real facility's doctor cannot list QA Patient One, and the QA
-- Clinician cannot list a real patient. Rolled back.
savepoint qa_tenant;
-- After an ownership transfer, staging's owner policies stop admitting the owner, and 0123's install is refused (the clinical owner's
-- call of 4 December 2026, question 5). After the rehearsal's transfer, 50 policies on this tree name the old owner
-- (the backend review of #404, minor): 29 from 0095 and a family of other files (0061 to 0137), whose USING is
-- exactly (CURRENT_USER = '<the owner then>'::name), as 0095's patient_consent_shares_owner's is, and 21 Billing and
-- stock facility_owner_rows policies (0158-0161), whose USING is that test AND the session's facility. Section D needs
-- only the 29 and re-points only those; the 21 stay as they are (nothing here reads Billing or stock). Once the tables move to another owner (as the rehearsal's non-superuser
-- ownership check moves every object to a NOLOGIN NOSUPERUSER NOBYPASSRLS owner), those policies no longer match it,
-- and identity.sealed_qa_install(), a SECURITY DEFINER function now running as the new owner, is refused by row-level
-- security ("new row violates row-level security policy for table patient_consent_shares"). Those policies are
-- staging's, not 0182's, and an ownership transfer in production would strand all 50; that is outside 0182. So here,
-- inside this savepoint and nowhere else, each policy whose USING is exactly (CURRENT_USER = '<x>'::name), with <x> not
-- the table's current owner, is re-pointed to the current owner, with its WITH CHECK re-pointed when it is the same
-- clause and kept as it is otherwise. With the owner the policies name (any build the runner made), nothing matches and
-- nothing changes. The rollback below undoes it with the rest of section D.
do $repoint$
declare
  stranded record;
  repointed integer := 0;
begin
  for stranded in
    select policy_row.polname, policy_row.polrelid::regclass::text as relation_name, owner_row.rolname as owner_name,
           pg_get_expr(policy_row.polqual, policy_row.polrelid) as using_clause,
           pg_get_expr(policy_row.polwithcheck, policy_row.polrelid) as check_clause
      from pg_policy policy_row
      join pg_class relation on relation.oid = policy_row.polrelid
      join pg_roles owner_row on owner_row.oid = relation.relowner
     where pg_get_expr(policy_row.polqual, policy_row.polrelid) ~ '^\(CURRENT_USER = ''[a-z0-9_]+''::name\)$'
       and pg_get_expr(policy_row.polqual, policy_row.polrelid) <> format('(CURRENT_USER = %L::name)', owner_row.rolname)
     order by 2, 1
  loop
    execute format('alter policy %I on %s using (current_user = %L::name)%s', stranded.polname,
      stranded.relation_name, stranded.owner_name,
      case when stranded.check_clause = stranded.using_clause
           then format(' with check (current_user = %L::name)', stranded.owner_name) else '' end);
    repointed := repointed + 1;
  end loop;
  raise notice '0182 suite, section D: % stranded owner policies re-pointed to the current owner, inside the savepoint; '
    '% other policies still name another owner and are left as they are (Billing''s and stock''s facility_owner_rows)',
    repointed,
    (select count(*) from pg_policy policy_row
       join pg_class relation on relation.oid = policy_row.polrelid
       join pg_roles owner_row on owner_row.oid = relation.relowner
      where pg_get_expr(policy_row.polqual, policy_row.polrelid) ~ 'CURRENT_USER = ''[a-z0-9_]+''::name'
        and pg_get_expr(policy_row.polqual, policy_row.polrelid) !~ format('CURRENT_USER = %L::name', owner_row.rolname));
end
$repoint$;
update platform.control_settings set enabled = true where control_key = 'outreach_organiser_signup_enabled';
select identity.sealed_qa_install() is not null as q180_qa_installed \gset
select identity.sealed_qa_hospital_work_staff_install() is not null as q180_qa_staff \gset
update auth.accounts set status = 'active'
 where id in ('c0a00003-0000-4000-8000-000000000001', 'c0a00008-0000-4000-8000-000000000001');
-- 0123's direct-care code is seeded by its suites, not by 0123.
insert into identity.purpose_of_use_codes (code, display, source_system) values
  ('direct-care', 'Direct patient care', 'lab-result-discussions-suite')
on conflict (code) do update set active = true;
set local session_replication_role = replica;
-- QA Patient One's share was written in this transaction (starts_at its clock time); the consent test reads the
-- transaction's time, so it starts an hour back.
update identity.consent_grants set starts_at = starts_at - interval '1 hour'
 where patient_id = 'c0a00009-0000-4000-8000-000000000001'
   and membership_id = 'c0a00005-0000-4000-8000-000000000011';
insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type, status,
  started_at, ended_at)
values (pg_temp.lrd_id(1040, 1), 'c0a00009-0000-4000-8000-000000000001', 'c0a00002-0000-4000-8000-000000000001',
  'c0a00003-0000-4000-8000-000000000001', 'c0a00005-0000-4000-8000-000000000011', 'ambulatory', 'completed',
  clock_timestamp() - interval '2 days', clock_timestamp() - interval '1 day');
insert into ehr.lab_requests (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  test_code_system, test_code, test_display, priority, status, clinical_information, created_at)
values (pg_temp.lrd_id(1040, 2), pg_temp.lrd_id(1040, 1), 'c0a00009-0000-4000-8000-000000000001',
  'c0a00002-0000-4000-8000-000000000001', 'c0a00003-0000-4000-8000-000000000001',
  'c0a00005-0000-4000-8000-000000000011', null, null, 'Retroviral screening', 'routine', 'active',
  'Synthetic QA acceptance order', clock_timestamp() - interval '2 days');
insert into lab.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_order_id,
  source_ehr_order_version, source_encounter_id, priority, test_code_system, test_code, test_name, requested_by,
  requested_at, accepted_by, accepted_by_membership_id, idempotency_key, request_sha256, correlation_id, order_route_id)
values (pg_temp.lrd_id(1040, 3), 'c0a00009-0000-4000-8000-000000000001', 'c0a00002-0000-4000-8000-000000000001',
  'c0a00002-0000-4000-8000-000000000001', pg_temp.lrd_id(1040, 2), 1, pg_temp.lrd_id(1040, 1), 'routine', null, null,
  'Retroviral screening', 'c0a00003-0000-4000-8000-000000000001', clock_timestamp() - interval '2 days',
  'c0a00003-0000-4000-8000-000000000003', 'c0a00005-0000-4000-8000-000000000032', 'lrd-qa-work-0001', repeat('a', 64),
  'lrd-qa-fixture', null);
insert into lab.work_item_requested_tests (id, work_item_id, facility_id, patient_id, ordinal, code_system, code, name)
values (pg_temp.lrd_id(1040, 4), pg_temp.lrd_id(1040, 3), 'c0a00002-0000-4000-8000-000000000001',
  'c0a00009-0000-4000-8000-000000000001', 1, null, null, 'Retroviral screening');
insert into lab.test_executions (id, accession_id, specimen_id, requested_test_id, patient_id, facility_id, status,
  started_by, started_by_membership_id, started_at, completed_by, completed_by_membership_id, completed_at,
  idempotency_key, request_sha256, correlation_id, row_version)
values (pg_temp.lrd_id(1040, 5), gen_random_uuid(), gen_random_uuid(), pg_temp.lrd_id(1040, 4),
  'c0a00009-0000-4000-8000-000000000001', 'c0a00002-0000-4000-8000-000000000001', 'completed',
  'c0a00003-0000-4000-8000-000000000003', 'c0a00005-0000-4000-8000-000000000032', clock_timestamp(),
  'c0a00003-0000-4000-8000-000000000003', 'c0a00005-0000-4000-8000-000000000032', clock_timestamp(),
  'lrd-qa-execution-0001', repeat('a', 64), 'lrd-qa-fixture', 2);
insert into lab.results (id, execution_id, patient_id, facility_id, created_by, created_by_membership_id,
  current_version)
values (pg_temp.lrd_id(1040, 6), pg_temp.lrd_id(1040, 5), 'c0a00009-0000-4000-8000-000000000001',
  'c0a00002-0000-4000-8000-000000000001', 'c0a00003-0000-4000-8000-000000000003',
  'c0a00005-0000-4000-8000-000000000032', 1);
insert into lab.result_revisions (id, result_id, execution_id, patient_id, facility_id, version, result_type,
  numeric_value, unit, abnormal_flag, entered_by, entered_by_membership_id, idempotency_key, request_sha256,
  correlation_id, revision_kind, supersedes_version, correction_reason)
values (pg_temp.lrd_id(1040, 7), pg_temp.lrd_id(1040, 6), pg_temp.lrd_id(1040, 5),
  'c0a00009-0000-4000-8000-000000000001', 'c0a00002-0000-4000-8000-000000000001', 1, 'numeric', 0.4, 'index',
  'normal', 'c0a00003-0000-4000-8000-000000000003', 'c0a00005-0000-4000-8000-000000000032', 'lrd-qa-revision-0001',
  repeat('a', 64), 'lrd-qa-fixture', 'original', null, null);
insert into lab.result_verifications (id, result_id, execution_id, patient_id, facility_id, result_version,
  verified_by, verified_by_membership_id, verified_at, reason, idempotency_key, request_sha256, correlation_id)
values (pg_temp.lrd_id(1040, 8), pg_temp.lrd_id(1040, 6), pg_temp.lrd_id(1040, 5),
  'c0a00009-0000-4000-8000-000000000001', 'c0a00002-0000-4000-8000-000000000001', 1,
  'c0a00003-0000-4000-8000-000000000003', 'c0a00005-0000-4000-8000-000000000032', clock_timestamp(),
  'Synthetic verification', 'lrd-qa-verify-0001', repeat('a', 64), 'lrd-qa-fixture');
insert into lab.result_releases (id, verification_id, result_id, execution_id, patient_id, facility_id,
  result_version, released_by, released_by_membership_id, released_at, reason, idempotency_key, request_sha256,
  correlation_id)
values (pg_temp.lrd_id(1040, 9), pg_temp.lrd_id(1040, 8), pg_temp.lrd_id(1040, 6), pg_temp.lrd_id(1040, 5),
  'c0a00009-0000-4000-8000-000000000001', 'c0a00002-0000-4000-8000-000000000001', 1,
  'c0a00003-0000-4000-8000-000000000003', 'c0a00005-0000-4000-8000-000000000032', clock_timestamp(),
  'Synthetic release', 'lrd-qa-release-0001', repeat('b', 64), 'lrd-qa-fixture');
insert into auth.sessions (id, account_id, family_id, refresh_token_sha256, access_jti, account_token_version,
  authentication_method, issued_at, expires_at, absolute_expires_at, session_kind, patient_id)
select pg_temp.lrd_id(1040, 10), account.id, pg_temp.lrd_id(1040, 10), md5('lrd-qa-session') || md5('lrd-qa-session'),
       gen_random_uuid(), account.token_version, 'password', clock_timestamp() - interval '1 minute',
       clock_timestamp() + interval '1 hour', clock_timestamp() + interval '2 hours', 'patient',
       'c0a00009-0000-4000-8000-000000000001'
  from auth.accounts account where account.id = 'c0a00008-0000-4000-8000-000000000001';
set local session_replication_role = origin;
-- lab-api's settings for the QA Clinician at QA Hospital, and for QA Patient One's own session.
create function pg_temp.as_qa_doctor() returns void language sql as $f$
  select set_config('app.actor_subject', 'sealed-qa:c0a00003-0000-4000-8000-000000000001', true),
    set_config('app.facility_id', 'c0a00002-0000-4000-8000-000000000001', true),
    set_config('app.correlation_id', 'lrd-suite-qa-doctor', true),
    set_config('app.membership_id', 'c0a00005-0000-4000-8000-000000000011', true),
    set_config('app.purpose_of_use', 'direct-care', true),
    set_config('app.account_id', '', true), set_config('app.patient_id', '', true),
    set_config('app.session_id', '', true), set_config('app.self_authorized_until', '', true);
$f$;
create function pg_temp.as_qa_patient() returns void language sql as $f$
  select set_config('app.actor_subject', 'patient:c0a00008-0000-4000-8000-000000000001', true),
    set_config('app.account_id', 'c0a00008-0000-4000-8000-000000000001', true),
    set_config('app.patient_id', 'c0a00009-0000-4000-8000-000000000001', true),
    set_config('app.session_id', pg_temp.lrd_id(1040, 10)::text, true),
    set_config('app.self_authorized_until', (clock_timestamp() + interval '1 minute')::text, true),
    set_config('app.correlation_id', 'lrd-suite-qa-patient', true),
    set_config('app.purpose_of_use', 'patient-self', true),
    set_config('app.facility_id', '', true), set_config('app.membership_id', '', true);
$f$;
-- QA Patient One's gate row for the result: (released version, finished visit, discussed), or none.
create function pg_temp.qa_gate() returns text language sql as $f$
  select coalesce(string_agg(format('(%s,%s,%s)', g.released_version, g.finished_visit, g.discussed), ','), 'none')
    from lab.patient_self_result_gates('c0a00009-0000-4000-8000-000000000001', array[pg_temp.lrd_id(1040, 6)]) g
$f$;
grant execute on function pg_temp.as_qa_doctor(), pg_temp.as_qa_patient(), pg_temp.qa_gate() to public;
set local role hid_lab_runtime;
select pg_temp.as_qa_patient();
select pg_temp.qa_gate() as q180_qa_gate_before \gset
select pg_temp.as_qa_doctor();
select coalesce(string_agg(format('%s|%s|%s|%s|%s', l.test_name, l.test_code_system is null and l.test_code is null,
         l.finished_visit, coalesce(l.discussion_state, 'none'), l.result_id = pg_temp.lrd_id(1040, 6)), ','), 'none')
  as q180_qa_listed
  from lab.list_result_discussions('c0a00009-0000-4000-8000-000000000001', null, 201) l \gset
select format('%s|%s|%s|%s', r.state, r.event_no, r.finished_visit, r.replayed) as q180_qa_marked
  from lab.record_result_discussion('c0a00009-0000-4000-8000-000000000001', pg_temp.lrd_id(1040, 6), 1,
    'lrd-qa-key-0001-record', repeat('7', 64)) r \gset
select pg_temp.as_qa_patient();
select pg_temp.qa_gate() as q180_qa_gate_marked \gset
select pg_temp.as_qa_doctor();
select format('%s|%s|%s', w.state, w.event_no, w.replayed) as q180_qa_withdrawn
  from lab.withdraw_result_discussion('c0a00009-0000-4000-8000-000000000001', pg_temp.lrd_id(1040, 6), 1,
    'not_yet_discussed', 'Fictional QA acceptance withdrawal', 'lrd-qa-key-0002-withdraw', repeat('8', 64)) w \gset
select format('%s|%s|%s', l.discussion_state, l.withdrawal_reason_code,
         l.discussion_by_membership_id = 'c0a00005-0000-4000-8000-000000000011') as q180_qa_listed_after
  from lab.list_result_discussions('c0a00009-0000-4000-8000-000000000001', null, 201) l
 where l.result_id = pg_temp.lrd_id(1040, 6) \gset
select pg_temp.as_qa_patient();
select pg_temp.qa_gate() as q180_qa_gate_after \gset
-- No crossing: a real facility's doctor (staff 1 at FA, grants for PA, PB and PC only) and the QA Clinician (a grant
-- for QA Patient One only) each list only their own patient.
reset role;
select pg_temp.as_staff(1);
set local role hid_lab_runtime;
select pg_temp.outcome(format('select * from lab.list_result_discussions(%L, null, 201)',
  'c0a00009-0000-4000-8000-000000000001')) as q180_qa_real_doctor \gset
select pg_temp.as_qa_doctor();
select pg_temp.outcome(format('select * from lab.list_result_discussions(%L, null, 201)', pg_temp.lrd_id(1006, 1)))
  as q180_qa_real_patient \gset
reset role;
select pg_temp.as_nobody();
select string_agg(format('%s|%s|%s|%s|%s', e.event_no, e.kind, e.actor_kind,
         e.actor_account_id = 'c0a00003-0000-4000-8000-000000000001'
           and e.actor_membership_id = 'c0a00005-0000-4000-8000-000000000011'
           and e.actor_facility_id = 'c0a00002-0000-4000-8000-000000000001', e.result_facility_id
           = 'c0a00002-0000-4000-8000-000000000001'), ',' order by e.event_no) as q180_qa_events
  from lab.result_discussion_events e where e.result_id = pg_temp.lrd_id(1040, 6) \gset
rollback to savepoint qa_tenant;
select pg_temp.expect('D1 the QA tenant: QA Hospital''s doctor lists a name-only sensitive result of QA Patient One '
  || 'from a finished QA Hospital visit, marks it and withdraws the mark; QA Patient One''s gate reads it discussed '
  || 'only while it is marked; both rows are staff rows naming the QA Clinician',
  'listed Retroviral screening|t|t|none|t | gate before (1,t,f) | marked discussed|1|t|f | gate marked (1,t,t) | '
  || 'withdrawn withdrawn|2|f | listed after withdrawn|not_yet_discussed|t | gate after (1,t,f) | '
  || 'events 1|discussed|staff|t|t,2|withdrawn|staff|t|t',
  'listed ' || :'q180_qa_listed' || ' | gate before ' || :'q180_qa_gate_before' || ' | marked ' || :'q180_qa_marked'
  || ' | gate marked ' || :'q180_qa_gate_marked' || ' | withdrawn ' || :'q180_qa_withdrawn' || ' | listed after '
  || :'q180_qa_listed_after' || ' | gate after ' || :'q180_qa_gate_after' || ' | events ' || :'q180_qa_events');
select pg_temp.expect('D2 the seal holds: a real facility''s doctor cannot list QA Patient One, nor the QA Clinician '
  || 'a real patient',
  '42501 PATIENT_ACCESS_DENIED | 42501 PATIENT_ACCESS_DENIED',
  :'q180_qa_real_doctor' || ' | ' || :'q180_qa_real_patient');

-- E. Joined records (D-C; ID-8b's 0175, Release 6 of 28 December 2026).
-- Fixtures, as the suite owner: patient PS (4), the merged record (no login, status merged, as 0175's approve leaves
-- it), and patient PT (5), the kept record, with its own login and session; the link, an identity.patient_merges row
-- 'merged' from PS to PT. Released results at FA (finished visits unless said): PS's 41 (marked by staff 1 before the
-- merge, on PS's own grant), 42 (critical_candidate, so lab-api holds it back; unmarked), 44 (from a visit in
-- progress) and 45 (marked before the merge); PS's 46 at FC; PT's own 43. Grants (direct care): staff 1 write on PT
-- and on PS (0175's approve revokes a grant on PS; kept here to show it opens nothing), staff 4 write on PT, staff 5
-- read on PT, staff 3 write on PS only; staff 9, an organization administrator at FA, undoes the merge. As
-- hid_lab_runtime, with the app.* settings as lab-api sets them, and as hid_identity_runtime for 0175's own undo:
-- E1-E4   asked by the merged record's own id: mark and withdraw refused, whoever holds a grant; the list answers on
--         PT's grant, a grant on PS alone opens nothing; and a session that names PS as a correction (which lab-api
--         never does) is answered on PT's write grant, its event naming the link;
-- E5-E6   the kept record's doctor finds PS's results in PT's list, each on its own record, page by page, and marks and
--         withdraws them by PT's id: on a write grant only, a deny directive of either record refuses, another
--         facility's result stays out, a repeated request answers the same mark;
-- E7      PT's own session: the gate answers PT's own results only, never PS's, marked or not; a mark made through the
--         link opens nothing even in a session that is PS's own; PS has no session;
-- E8-E10  0175's own undo: every mark made through the link is withdrawn by the system in the undo's transaction, with
--         its words, its audit row and nothing else changed; the marks made on PS's own chart before the merge and on
--         PT's own result stay; PT's doctors no longer see, mark or withdraw PS's results, nor by a repeated request;
--         PS's own doctor marks afresh and withdraws;
-- E11     a merge asked for, refused, or undone with no mark through its link writes nothing.
-- A mark or a withdrawal that meets an undo still open, and the other way round, needs two sessions:
-- services/ehr-api/scripts/lab-result-discussion-race-checks.mjs.
savepoint merge_link;
-- Race fixture: begin
set local session_replication_role = replica;
insert into auth.accounts (id, subject, email, display_name, status)
select pg_temp.lrd_id(1003, n), 'synthetic:lrd-' || n, 'lrd-' || n || '@example.invalid', 'Discussion Suite ' || n,
       'active' from (values (9), (14), (15)) s(n);
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
values (pg_temp.lrd_id(1004, 9), pg_temp.lrd_id(1003, 9), 'Discussion Suite 9', 'lrd-9@example.invalid', 'verified',
  'org_admin');
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, active)
values (pg_temp.lrd_id(1005, 9), pg_temp.lrd_id(1004, 9), pg_temp.lrd_id(1003, 9), pg_temp.lrd_id(1001, 1),
  pg_temp.lrd_id(1002, 1), 'org_admin', 'org_admin', true);
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
values (pg_temp.lrd_id(1021, 9), pg_temp.lrd_id(1003, 9), 'org_admin', 'facility', pg_temp.lrd_id(1005, 9),
  pg_temp.lrd_id(1002, 1), 'Synthetic discussion suite role');
insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, gender, dob, status) values
  (pg_temp.lrd_id(1006, 4), null, 'HID-LRDPATS', 'Unknown', 'Fictional', 'Unknown Fictional', 'female', '1990-04-04',
   'active'),
  (pg_temp.lrd_id(1006, 5), pg_temp.lrd_id(1003, 15), 'HID-LRDPATT', 'Ebele', 'Fictional', 'Ebele Fictional',
   'female', '1990-04-04', 'active');
insert into auth.sessions (id, account_id, family_id, refresh_token_sha256, access_jti, account_token_version,
  authentication_method, issued_at, expires_at, absolute_expires_at, session_kind, patient_id)
select pg_temp.lrd_id(1007, n), pg_temp.lrd_id(1003, 10 + n), pg_temp.lrd_id(1007, n),
       md5('lrd-session-' || n) || md5('lrd-session-' || n), gen_random_uuid(), 1, 'password',
       clock_timestamp() - interval '1 minute', clock_timestamp() + interval '1 hour',
       clock_timestamp() + interval '2 hours', 'patient', pg_temp.lrd_id(1006, n)
  from (values (4), (5)) s(n);
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope,
  status, reason, starts_at, expires_at, break_glass, purpose_of_use)
select pg_temp.lrd_id(1008, g.n), pg_temp.lrd_id(1006, g.patient), pg_temp.lrd_id(1004, g.staff),
       pg_temp.lrd_id(1003, g.staff), pg_temp.lrd_id(1005, g.staff), pg_temp.lrd_id(1002, 1), g.scope, 'active',
       'Synthetic discussion suite grant', clock_timestamp() - interval '1 hour', clock_timestamp() + interval '1 day',
       false, 'direct-care'
  from (values (21, 5, 1, 'write_records'), (22, 4, 1, 'write_records'), (23, 5, 5, 'read_records'),
               (24, 4, 3, 'write_records'), (25, 5, 4, 'write_records')) g(n, patient, staff, scope);
select pg_temp.lrd_chain(41, 4, 1, 1, 'completed', 'active', null, 1, 1, 'normal', false, 'Haemoglobin');
select pg_temp.lrd_chain(42, 4, 1, 1, 'completed', 'active', null, 1, 1, 'critical_candidate', false, 'Potassium');
select pg_temp.lrd_chain(43, 5, 1, 1, 'completed', 'active', null, 1, 1, 'normal', false, 'Haemoglobin');
select pg_temp.lrd_chain(44, 4, 1, 1, 'in_progress', 'active', null, 1, 1, 'normal', false, 'Haemoglobin');
select pg_temp.lrd_chain(45, 4, 1, 1, 'completed', 'active', null, 1, 1, 'normal', false, 'Haemoglobin');
select pg_temp.lrd_chain(46, 4, 3, 3, 'completed', 'active', null, 1, 1, 'normal', false, 'Haemoglobin');
set local session_replication_role = origin;
-- Race fixture: end
-- The results by number, for the cases' expected texts; the events of results 41 to 46, in order, each as
-- (result, event_no, kind, actor kind, asked through the link).
create function pg_temp.rn(result_id uuid) returns text language sql stable as $f$
  select coalesce((select n::text from generate_series(41, 46) n where pg_temp.lrd_id(1014, n) = result_id), 'other')
$f$;
create function pg_temp.lrd_events() returns text language sql as $f$
  select string_agg(format('%s:%s:%s:%s:%s', pg_temp.rn(e.result_id), e.event_no, e.kind, e.actor_kind,
                           case when e.merge_id is null then 'own' when e.merge_id = pg_temp.lrd_id(1041, 1) then 'link'
                                else 'other link' end),
                    ' ' order by pg_temp.rn(e.result_id), e.event_no)
    from lab.result_discussion_events e where e.patient_id in (pg_temp.lrd_id(1006, 4), pg_temp.lrd_id(1006, 5))
$f$;
-- The list of patient p as (result number, the record it is on, state).
create function pg_temp.lrd_listed(p integer) returns text language sql as $f$
  select pg_temp.list_rows('string_agg(pg_temp.rn(l.result_id) || '':'' || case l.record_patient_id when '
    || quote_literal(pg_temp.lrd_id(1006, 4)) || ' then ''PS'' when ' || quote_literal(pg_temp.lrd_id(1006, 5))
    || ' then ''PT'' else ''other'' end || '':'' || coalesce(l.discussion_state, ''none''), '' '' order by '
    || 'pg_temp.rn(l.result_id))', p)
$f$;
-- Two of the tables lab-api's own-text lookup of the list reads (a result's revision and its execution; the third, the
-- execution's specimen, has the same read policy and no row in these fixtures), as the session may read them itself: the
-- results of 41 to 45 it finds, each with the record it is on.
create function pg_temp.lrd_tables() returns text language sql as $f$
  select format('select string_agg(pg_temp.rn(v.result_id) || case v.patient_id when %L then '':PS'' else '':PT'' end, '' '' '
    || 'order by pg_temp.rn(v.result_id)) from lab.result_revisions v join lab.test_executions e on e.id = v.execution_id '
    || 'where v.result_id = any (array[%L, %L, %L, %L, %L]::uuid[])',
    pg_temp.lrd_id(1006, 4), pg_temp.r(41), pg_temp.r(42), pg_temp.r(43), pg_temp.r(44), pg_temp.r(45))
$f$;
-- Before the merge: staff 1 marks PS's results 41 and 45 on PS's own grant.
select pg_temp.as_staff(1);
select pg_temp.lrd_case('E0 before the merge: staff 1 marks PS''s results 41 and 45 on PS''s own grant', 'ok',
  pg_temp.lrd_q(pg_temp.mark(41, 1, 'lrd-e-key-0001-premerge', repeat('e', 64), 4) || ' union all '
    || pg_temp.mark(45, 1, 'lrd-e-key-0014-premerge', repeat('d', 64), 4), '(1,discussed,t,f)|(1,discussed,t,f)'));
-- The link, as 0175's approve leaves it: the merge row 'merged' (decided by staff 3, not the member who asked), PS's
-- status merged.
reset role;
-- Race fixture: begin
set local session_replication_role = replica;
insert into identity.patient_merges (id, facility_id, source_patient_id, target_patient_id, requested_by_account_id,
  requested_by_membership_id, reason, status, version, request_idempotency_key, request_sha256, decided_by_account_id,
  decided_by_membership_id, decided_at, decision_idempotency_key, decision_request_sha256, merged_at, undo_until)
select pg_temp.lrd_id(1041, 1), pg_temp.lrd_id(1002, 1), pg_temp.lrd_id(1006, 4), pg_temp.lrd_id(1006, 5),
  pg_temp.lrd_id(1003, 1), pg_temp.lrd_id(1005, 1), 'Synthetic duplicate record', 'merged', 2,
  'lrd-e-merge-request-0001', repeat('f', 64), pg_temp.lrd_id(1003, 3), pg_temp.lrd_id(1005, 3), linked.at,
  'lrd-e-merge-approve-0001', repeat('f', 64), linked.at, linked.at + interval '30 days'
  from (select clock_timestamp() - interval '1 hour' as at) linked;
update identity.patients set status = 'merged' where id = pg_temp.lrd_id(1006, 4);
set local session_replication_role = origin;
-- Race fixture: end
-- E1-E3. Asked by the merged record's own id.
select pg_temp.as_staff(1);
select pg_temp.lrd_case('E1 by the merged record''s own id: mark refused (write on a merged record outside a named '
  || 'correction), though staff 1 holds write grants on both records', '42501 PATIENT_ACCESS_DENIED',
  pg_temp.mark(42, 1, 'lrd-e-key-0002-mark', repeat('e', 64), 4), false);
select pg_temp.lrd_case('E2 and a withdrawal of its pre-merge mark the same', '42501 PATIENT_ACCESS_DENIED',
  pg_temp.withdraw(41, 1, 'marked_in_error', 'Fictional withdrawal on a merged record', 'lrd-e-key-0003-withdraw',
    repeat('e', 64), 4), false);
select pg_temp.expect('E2b the pre-merge marks stay, the only events', '41:1:discussed:staff:own 45:1:discussed:staff:own',
  pg_temp.lrd_events());
select pg_temp.lrd_case('E3 the list asked for by the merged record''s own id, on the kept record''s write grant: its own '
  || 'results at FA, with the pre-merge marks',
  'ok', pg_temp.lrd_q(pg_temp.lrd_listed(4), '("41:PS:discussed 42:PS:none 44:PS:none 45:PS:discussed")'));
select pg_temp.as_staff(5);
select pg_temp.expect('E3b on the kept record''s read grant: the same rows; mark refused', 'ok | 42501 PATIENT_ACCESS_DENIED',
  pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.lrd_listed(4),
    '("41:PS:discussed 42:PS:none 44:PS:none 45:PS:discussed")'), true)
  || ' | ' || pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(42, 1, 'lrd-e-key-0004-mark', repeat('e', 64), 4), false));
select pg_temp.as_staff(3);
select pg_temp.expect('E3c a grant on the merged record alone (staff 3) opens nothing, by either id: list, mark and '
  || 'withdraw refused',
  '42501 PATIENT_ACCESS_DENIED | 42501 PATIENT_ACCESS_DENIED | 42501 PATIENT_ACCESS_DENIED | 42501 PATIENT_ACCESS_DENIED '
  || '| 42501 PATIENT_ACCESS_DENIED | 42501 PATIENT_ACCESS_DENIED',
  (select string_agg(pg_temp.lrd_try('hid_lab_runtime', pg_temp.list_rows('l.result_id', p), false) || ' | '
     || pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(42, 1, 'lrd-e-key-0005-mark', repeat('e', 64), p), false) || ' | '
     || pg_temp.lrd_try('hid_lab_runtime', pg_temp.withdraw(41, 1, 'marked_in_error',
          'Fictional withdrawal on a merged record', 'lrd-e-key-0006-withdraw', repeat('e', 64), p), false), ' | ' order by p)
     from generate_series(4, 5) p));
select pg_temp.as_staff(1);
select pg_temp.expect('E3d which rows are on a merged record: all of the merged record''s own list, though asked for by '
  || 'its own id (no patient''s session reads one), and in the kept record''s list the merged record''s only',
  'ok | ok',
  pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.list_rows('string_agg(pg_temp.rn(l.result_id) || '':'' '
    || '|| l.on_merged_record, '' '' order by pg_temp.rn(l.result_id))', 4),
    '("41:true 42:true 44:true 45:true")'), true)
  || ' | ' || pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.list_rows('string_agg(pg_temp.rn(l.result_id) || '':'' '
    || '|| l.on_merged_record, '' '' order by pg_temp.rn(l.result_id))', 5),
    '("41:true 42:true 43:false 44:true 45:true")'), true));
-- E4. A session that names PS as a correction (ehr-api's five named corrections do; lab-api never does).
select pg_temp.as_staff(1);
select set_config('app.merged_record_correction', pg_temp.lrd_id(1006, 4)::text, true);
savepoint named_correction;
select pg_temp.lrd_case('E4 named as a correction: the mark is answered on the kept record''s write grant (staff 1)',
  'ok', pg_temp.lrd_q(pg_temp.mark(42, 1, 'lrd-e-key-0007-mark', repeat('e', 64), 4), '(1,discussed,t,f)'));
select pg_temp.lrd_events() || ' | ' || (current_setting('app.merged_record_correction') = pg_temp.lrd_id(1006, 4)::text)
  as q180_named \gset
select pg_temp.lrd_outcome('E4');
rollback to savepoint named_correction;
select pg_temp.expect('E4a its event names the link too, and the session''s own setting is as it was',
  '41:1:discussed:staff:own 42:1:discussed:staff:link 45:1:discussed:staff:own | true', :'q180_named');
select pg_temp.as_staff(5);
select set_config('app.merged_record_correction', pg_temp.lrd_id(1006, 4)::text, true);
select pg_temp.lrd_case('E4b named as a correction: not on the kept record''s read grant (staff 5)',
  '42501 PATIENT_ACCESS_DENIED', pg_temp.mark(42, 1, 'lrd-e-key-0008-mark', repeat('e', 64), 4), false);
select pg_temp.as_staff(3);
select set_config('app.merged_record_correction', pg_temp.lrd_id(1006, 4)::text, true);
select pg_temp.lrd_case('E4c named as a correction: never on the merged record''s own grant (staff 3)',
  '42501 PATIENT_ACCESS_DENIED', pg_temp.mark(42, 1, 'lrd-e-key-0009-mark', repeat('e', 64), 4), false);
select set_config('app.merged_record_correction', '', true);
-- E5. The kept record's doctor finds the merged record's results.
select pg_temp.as_staff(4);
select pg_temp.lrd_case('E5 the kept record''s list: its own result and the merged record''s at FA (46, at FC, is not), '
  || 'each on its own record, the held one (42, critical) unmarked',
  'ok', pg_temp.lrd_q(pg_temp.lrd_listed(5),
    '("41:PS:discussed 42:PS:none 43:PT:none 44:PS:none 45:PS:discussed")'));
select pg_temp.lrd_case('E5a and page by page: one row a page, the cursor the row before''s release, whichever record '
  || 'it is on', 'ok', pg_temp.lrd_q(format(
    'with recursive page as (select 1 as n, l.release_id, l.result_id from lab.list_result_discussions(%1$L, null, 1) l '
    || 'union all select page.n + 1, l.release_id, l.result_id from page, '
    || 'lab.list_result_discussions(%1$L, page.release_id, 1) l) '
    || 'select count(*), string_agg(page.result_id::text, '','' order by page.n) = (select string_agg(l.result_id::text, '
    || ''','' order by l.position) from lab.list_result_discussions(%1$L, null, 201) with ordinality '
    || 'l(result_id, result_version, test_code_system, test_code, test_name, abnormal_flag, released_at, finished_visit, '
    || 'discussion_state, discussion_event_no, discussion_at, discussion_by_membership_id, discussion_by_system, '
    || 'withdrawal_reason_code, release_id, record_patient_id, on_merged_record, earlier_flags, reported_text, '
    || 'reported_unit, reported_range, earlier_texts, earlier_units, earlier_ranges, position)) from page', pg_temp.lrd_id(1006, 5)), '(5,t)'));
select pg_temp.as_staff(5);
select pg_temp.expect('E5b a read grant on the kept record (staff 5) lists them and marks or withdraws nothing',
  'ok | 42501 PATIENT_ACCESS_DENIED | 42501 PATIENT_ACCESS_DENIED',
  pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.lrd_listed(5),
    '("41:PS:discussed 42:PS:none 43:PT:none 44:PS:none 45:PS:discussed")'), true) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(42, 1, 'lrd-e-key-0010-mark', repeat('e', 64), 5), false) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.withdraw(41, 1, 'wrong_patient', 'Fictional withdrawal on a read grant',
       'lrd-e-key-0011-withdraw', repeat('e', 64), 5), false));
select pg_temp.expect('E5f the tables the list''s own-text lookup reads, by row-level security alone: on a read grant on '
  || 'the kept record (staff 5) the merged record''s rows too, on that record',
  'ok', pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.lrd_tables(), '("41:PS 42:PS 43:PT 44:PS 45:PS")'), true));
-- A corrected result on the merged record keeps its hold as one on the patient's own does (0182, D-B): PS's critical 42,
-- corrected and released again without the flag, is in the kept record's list with its earlier version's flag, and the
-- list's own lookup of the versions (the session's own read) finds the same.
savepoint corrected_on_merged;
set local session_replication_role = replica;
select pg_temp.lrd_versions(42, array['critical_candidate', 'normal'], array[2]);
set local session_replication_role = origin;
select pg_temp.as_staff(4);
select pg_temp.lrd_case('E5g a corrected result on the merged record: the kept record''s list has its earlier version''s '
  || 'flag', 'ok', pg_temp.lrd_q(pg_temp.list_rows('l.result_version, l.abnormal_flag, l.earlier_flags, l.on_merged_record', 5)
    || format(' where l.result_id = %L', pg_temp.r(42)), '(2,normal,{critical_candidate},t)'));
select pg_temp.lrd_case('E5h and the doctor''s own session reads that version', 'ok',
  pg_temp.lrd_q(format('select r.result_version, v.abnormal_flag from lab.result_releases r join lab.result_revisions v '
    || 'on v.result_id = r.result_id and v.version = r.result_version where r.result_id = %L', pg_temp.r(42)),
    '(1,critical_candidate)|(2,normal)'));
select pg_temp.lrd_outcome('E5, corrected');
rollback to savepoint corrected_on_merged;
-- A deny directive of either record: on the merged record, for everything or for writing only, and on the kept one.
create function pg_temp.lrd_denied(p integer, denied_actions text[]) returns text language plpgsql as $f$
declare answer text;
begin
  begin
    set local session_replication_role = replica;
    insert into identity.consent_directives (id, patient_id) values (pg_temp.lrd_id(1042, 1), pg_temp.lrd_id(1006, p));
    insert into identity.consent_directive_versions (id, directive_id, patient_id, version_no, status, provision_type,
      grantee_type, grantee_id, actions, starts_at, source_reference, reason, content_sha256)
    values (pg_temp.lrd_id(1043, 1), pg_temp.lrd_id(1042, 1), pg_temp.lrd_id(1006, p), 1, 'active', 'deny', 'staff',
      pg_temp.lrd_id(1004, 4), denied_actions, clock_timestamp() - interval '1 hour', 'lrd-suite',
      'Synthetic deny directive', repeat('a', 64));
    set local session_replication_role = origin;
    answer := pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.lrd_listed(5), '(43:PT:none)'), true) || ' | '
      || pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.lrd_listed(5),
           '("41:PS:discussed 42:PS:none 43:PT:none 44:PS:none 45:PS:discussed")'), true) || ' | '
      || pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(42, 1, 'lrd-e-key-0015-mark', repeat('e', 64), 5), false) || ' | '
      || pg_temp.lrd_try('hid_lab_runtime', pg_temp.withdraw(41, 1, 'wrong_patient', 'Fictional withdrawal under a deny',
           'lrd-e-key-0016-withdraw', repeat('e', 64), 5), false);
    raise exception using errcode = 'P0001', message = 'lrd-suite: undo';
  exception when others then
    if sqlerrm <> 'lrd-suite: undo' then raise; end if;
  end;
  return regexp_replace(answer, 'P0001 got [^|]*[^| ]', 'otherwise', 'g');
end $f$;
select pg_temp.as_staff(4);
select pg_temp.expect('E5c a deny directive on the merged record, for staff 4: its results leave the kept record''s list, and '
  || 'are not found to mark or to withdraw',
  'ok | otherwise | P0002 RESULT_NOT_FOUND | P0002 RESULT_NOT_FOUND', pg_temp.lrd_denied(4, '{}'));
select pg_temp.expect('E5d one for writing only: listed, and refused to mark or to withdraw',
  'otherwise | ok | 42501 PATIENT_ACCESS_DENIED | 42501 PATIENT_ACCESS_DENIED',
  pg_temp.lrd_denied(4, array['write_records']));
select pg_temp.expect('E5e one on the kept record: nothing of either',
  '42501 PATIENT_ACCESS_DENIED | 42501 PATIENT_ACCESS_DENIED | 42501 PATIENT_ACCESS_DENIED | 42501 PATIENT_ACCESS_DENIED',
  pg_temp.lrd_denied(5, '{}'));
-- E6. And marks and withdraws them, by the kept record's id.
select pg_temp.as_staff(4);
select pg_temp.lrd_case('E6 the held result of the merged record marked by the kept record''s id: on its own record',
  'ok', pg_temp.lrd_q(format('select m.event_no, m.state, m.finished_visit, m.replayed, m.record_patient_id = %L '
    || 'from lab.record_result_discussion(%L, %L, 1, %L, %L) m', pg_temp.lrd_id(1006, 4), pg_temp.lrd_id(1006, 5),
    pg_temp.r(42), 'lrd-e-key-0017-mark', repeat('e', 64)), '(1,discussed,t,f,t)'));
select pg_temp.lrd_case('E6a the same request again: the same mark',
  'ok', pg_temp.lrd_q(pg_temp.mark(42, 1, 'lrd-e-key-0017-mark', repeat('e', 64), 5), '(1,discussed,t,t)'));
select pg_temp.lrd_case('E6b the key again for another result: refused', 'P0001 IDEMPOTENCY_KEY_REUSED',
  pg_temp.mark(44, 1, 'lrd-e-key-0017-mark', repeat('e', 64), 5), false);
select pg_temp.lrd_case('E6c one from the unfinished visit may be marked, and is told apart (D-F)',
  'ok', pg_temp.lrd_q(pg_temp.mark(44, 1, 'lrd-e-key-0018-mark', repeat('e', 64), 5), '(1,discussed,f,f)'));
select pg_temp.lrd_case('E6d a version that is not released: refused', 'P0001 RESULT_NOT_RELEASED',
  pg_temp.mark(42, 2, 'lrd-e-key-0019-mark', repeat('e', 64), 5), false);
select pg_temp.lrd_case('E6e another facility''s result on the merged record: not found', 'P0002 RESULT_NOT_FOUND',
  pg_temp.mark(46, 1, 'lrd-e-key-0020-mark', repeat('e', 64), 5), false);
select pg_temp.lrd_case('E6f a result already marked on the merged record''s own chart: that mark, unchanged',
  'ok', pg_temp.lrd_q(pg_temp.mark(41, 1, 'lrd-e-key-0021-mark', repeat('e', 64), 5), '(1,discussed,t,t)'));
select pg_temp.lrd_case('E6g and one marked there withdrawn by the kept record''s id',
  'ok', pg_temp.lrd_q(pg_temp.withdraw(45, 1, 'not_yet_discussed', 'Fictional withdrawal through the link',
    'lrd-e-key-0022-withdraw', repeat('e', 64), 5), '(2,withdrawn,t,f)'));
select pg_temp.lrd_case('E6h the kept record''s own result: marked as before',
  'ok', pg_temp.lrd_q(pg_temp.mark(43, 1, 'lrd-e-key-0012-mark', repeat('e', 64), 5), '(1,discussed,t,f)'));
select pg_temp.expect('E6i the events: on each result''s own record, naming the link only when a merged record''s result was '
  || 'asked for through it; and no command leaves the correction setting behind',
  '41:1:discussed:staff:own 42:1:discussed:staff:link 43:1:discussed:staff:own 44:1:discussed:staff:link '
  || '45:1:discussed:staff:own 45:2:withdrawn:staff:link | ' || repeat('t', 6) || ' | ',
  pg_temp.lrd_events() || ' | '
  || (select string_agg(left((e.patient_id = r.patient_id)::text, 1), '' order by e.result_id, e.event_no)
        from lab.result_discussion_events e join lab.results r on r.id = e.result_id
       where e.patient_id in (pg_temp.lrd_id(1006, 4), pg_temp.lrd_id(1006, 5)))
  || ' | ' || coalesce(current_setting('app.merged_record_correction', true), ''));
-- E7. The patients' own sessions. PT's asks for every result; PS has no login, and even a session that were PS's own
-- (a made-up one: an account given to PS for these cases only) finds no mark made through the link.
select pg_temp.as_patient(5);
select pg_temp.lrd_case('E7 the kept record''s own session: its own result, discussed; the merged record''s results '
  || '(41, 42 and 44 marked, 45 not) give no row',
  'ok', pg_temp.lrd_q(format('select pg_temp.rn(g.result_id) || '':'' || g.released_version || '':'' || g.finished_visit '
    || '|| '':'' || g.discussed from lab.patient_self_result_gates(%L, array[%L, %L, %L, %L, %L]::uuid[]) g',
    pg_temp.lrd_id(1006, 5), pg_temp.r(41), pg_temp.r(42), pg_temp.r(43), pg_temp.r(44), pg_temp.r(45)),
    '(43:1:true:true)'));
select pg_temp.lrd_case('E7b the kept record''s own session asking for the merged record: no row',
  'ok', pg_temp.lrd_q(format('select count(*) from lab.patient_self_result_gates(%L, array[%L, %L]::uuid[])',
    pg_temp.lrd_id(1006, 4), pg_temp.r(41), pg_temp.r(42)), '(0)'));
select pg_temp.lrd_case('E7e nor do the tables themselves give it one: its own result''s rows only',
  'ok', pg_temp.lrd_q(pg_temp.lrd_tables(), '(43:PT)'));
select pg_temp.as_patient(4);
select pg_temp.lrd_case('E7c the merged record has no session of its own: no row',
  'ok', pg_temp.lrd_q(format('select count(*) from lab.patient_self_result_gates(%L, array[%L, %L]::uuid[])',
    pg_temp.lrd_id(1006, 4), pg_temp.r(41), pg_temp.r(42)), '(0)'));
create function pg_temp.ps_session_gate() returns text language plpgsql as $f$
declare answer text;
begin
  begin
    perform set_config('app.patient_id', '', true);
    set local session_replication_role = replica;
    update identity.patients set account_id = pg_temp.lrd_id(1003, 14), status = 'active' where id = pg_temp.lrd_id(1006, 4);
    set local session_replication_role = origin;
    perform pg_temp.as_patient(4);
    set local role hid_lab_runtime;
    select string_agg(format('%s:%s:%s', pg_temp.rn(g.result_id), g.finished_visit, g.discussed), ' '
                      order by pg_temp.rn(g.result_id)) into answer
      from lab.patient_self_result_gates(pg_temp.lrd_id(1006, 4), array[pg_temp.lrd_id(1014, 41), pg_temp.lrd_id(1014, 42),
             pg_temp.lrd_id(1014, 44), pg_temp.lrd_id(1014, 45)]) g;
    raise exception using errcode = 'P0001', message = 'lrd-suite: undo';
  exception when others then
    if sqlerrm <> 'lrd-suite: undo' then raise; end if;
  end;
  return coalesce(answer, 'no row');
end $f$;
select pg_temp.expect('E7d and a session that were the merged record''s own: only the mark made on its own chart (41) reads '
  || 'as discussed, never those made through the link (42, 44)',
  '41:t:t 42:t:f 44:f:f 45:t:f', pg_temp.ps_session_gate());
-- E8. 0175's own undo, by staff 9.
reset role;
select count(*) as q180_audit_before from audit.events \gset
select pg_temp.as_staff(9, 'healthcare-operations', 'lrd-suite-undo-of-merge');
select pg_temp.lrd_case('E8 0175''s own undo of the merge, by the hospital''s administrator', 'ok',
  pg_temp.lrd_q(format('select u.merge ->> ''status'', u.replayed from identity.undo_patient_merge(%L, 2, %L, %L, %L) u',
    pg_temp.lrd_id(1041, 1), 'Synthetic undo of the merge', 'lrd-e-merge-undo-0001', repeat('f', 64)), '(undone,f)'),
  true, 'hid_identity_runtime');
select pg_temp.lrd_outcome('E8');
select pg_temp.expect('E8a every mark made through the link is withdrawn by the system, in the undo; the marks on each '
  || 'record''s own chart (41, 43) stay, and a withdrawal made through the link (45) too',
  '41:1:discussed:staff:own 42:1:discussed:staff:link 42:2:withdrawn:system:link 43:1:discussed:staff:own '
  || '44:1:discussed:staff:link 44:2:withdrawn:system:link 45:1:discussed:staff:own 45:2:withdrawn:staff:link',
  pg_temp.lrd_events());
select pg_temp.expect('E8b the system rows: no member, reason code other, Health ID''s own words, the undo''s correlation '
  || 'id, a key from the mark',
  'PS f f f other | Withdrawn by Health ID: the two joined patient records were separated again | lrd-suite-undo-of-merge '
  || '| t t x2',
  (select string_agg(distinct format('%s %s %s %s %s | %s | %s | %s %s',
                              case e.patient_id when pg_temp.lrd_id(1006, 4) then 'PS' else 'other' end,
                              left((e.actor_account_id is not null)::text, 1), left((e.actor_membership_id is not null)::text, 1),
                              left((e.actor_facility_id is not null)::text, 1), e.reason_code, e.reason, e.correlation_id,
                              left((e.idempotency_key = 'merge-undone:' || mark.id)::text, 1),
                              left((e.request_sha256 = encode(sha256(convert_to(e.idempotency_key, 'UTF8')), 'hex'))::text, 1)),
                     ' / ') || ' x' || count(*)
     from lab.result_discussion_events e
     join lab.result_discussion_events mark on mark.result_id = e.result_id and mark.result_version = e.result_version
      and mark.event_no = e.event_no - 1
    where e.actor_kind = 'system' and e.merge_id = pg_temp.lrd_id(1041, 1)));
select pg_temp.expect('E8c one audit row each: by the system, on the merged record, ids and codes only',
  '42 withdraw success lab-result healthcare-operations "Patient record merge undone" system identity-api '
  || 'lrd-suite-undo-of-merge FA PS nobody eventId,markEventId,mergeId,reasonCode,resultVersion | '
  || '44 withdraw success lab-result healthcare-operations "Patient record merge undone" system identity-api '
  || 'lrd-suite-undo-of-merge FA PS nobody eventId,markEventId,mergeId,reasonCode,resultVersion',
  (select string_agg(format('%s %s %s %s %s "%s" %s %s %s %s %s %s %s', pg_temp.rn(a.resource_id::uuid),
                            replace(a.action, 'lab.result.discussion.', ''), a.outcome, a.resource_type, a.purpose_of_use,
                            a.reason, a.provenance, a.source_system, a.correlation_id,
                            case a.facility_id when pg_temp.lrd_id(1002, 1) then 'FA' else 'other' end,
                            case a.patient_id when pg_temp.lrd_id(1006, 4) then 'PS' else 'other' end,
                            coalesce(a.actor_subject, 'nobody'),
                            (select string_agg(k, ',' order by k) from jsonb_object_keys(a.details) k)),
                     ' | ' order by pg_temp.rn(a.resource_id::uuid))
     from audit.events a where a.action = 'lab.result.discussion.withdraw' and a.actor_type = 'system'
      and a.patient_id in (pg_temp.lrd_id(1006, 4), pg_temp.lrd_id(1006, 5))));
-- E9. After it, each record on its own.
select pg_temp.as_staff(4);
select pg_temp.expect('E9 the kept record''s doctor (staff 4): the list has the kept record''s own result only, still discussed; '
  || 'the other record''s results are not found to mark or to withdraw, nor by the request that marked one; by the other '
  || 'record''s id: refused',
  'ok | P0002 RESULT_NOT_FOUND | P0002 RESULT_NOT_FOUND | P0002 RESULT_NOT_FOUND | 42501 PATIENT_ACCESS_DENIED | '
  || '42501 PATIENT_ACCESS_DENIED',
  pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(pg_temp.lrd_listed(5), '(43:PT:discussed)'), true) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(42, 1, 'lrd-e-key-0023-mark', repeat('e', 64), 5), false) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.withdraw(41, 1, 'wrong_patient', 'Fictional withdrawal after the undo',
       'lrd-e-key-0024-withdraw', repeat('e', 64), 5), false) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(42, 1, 'lrd-e-key-0017-mark', repeat('e', 64), 5), false) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.list_rows('l.result_id', 4), false) || ' | '
  || pg_temp.lrd_try('hid_lab_runtime', pg_temp.mark(42, 1, 'lrd-e-key-0025-mark', repeat('e', 64), 4), false));
select pg_temp.lrd_case('E9d and reads none of its rows', 'ok', pg_temp.lrd_q(pg_temp.lrd_tables(), '(43:PT)'));
select pg_temp.expect('E9a a cursor on the other record''s release, from before the undo: the list ends',
  'ok', pg_temp.lrd_try('hid_lab_runtime', pg_temp.lrd_q(format('select count(*) from lab.list_result_discussions(%L, %L, 201)',
    pg_temp.lrd_id(1006, 5), (select release.id from lab.result_releases release where release.result_id = pg_temp.lrd_id(1014, 44))),
    '(0)'), false));
select pg_temp.as_patient(5);
select pg_temp.lrd_case('E9b the kept record''s own session: as before, its own result only',
  'ok', pg_temp.lrd_q(format('select pg_temp.rn(g.result_id), g.discussed from lab.patient_self_result_gates(%L, '
    || 'array[%L, %L, %L, %L, %L]::uuid[]) g', pg_temp.lrd_id(1006, 5), pg_temp.r(41), pg_temp.r(42), pg_temp.r(43),
    pg_temp.r(44), pg_temp.r(45)), '(43,t)'));
select pg_temp.expect('E9c a session of the other record''s own: the mark made on its own chart (41), nothing discussed '
  || 'through the link', '41:t:t 42:t:f 44:f:f 45:t:f', pg_temp.ps_session_gate());
-- E10. The other record's own doctor, on a grant given after the undo (0175's undo ends the old ones).
select pg_temp.as_staff(1);
select pg_temp.lrd_case('E10 the grants on the merged record ended with the undo: refused until a new one',
  '42501 PATIENT_ACCESS_DENIED', pg_temp.list_rows('l.result_id', 4), false);
reset role;
set local session_replication_role = replica;
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope,
  status, reason, starts_at, expires_at, break_glass, purpose_of_use)
values (pg_temp.lrd_id(1008, 26), pg_temp.lrd_id(1006, 4), pg_temp.lrd_id(1004, 1), pg_temp.lrd_id(1003, 1),
  pg_temp.lrd_id(1005, 1), pg_temp.lrd_id(1002, 1), 'write_records', 'active', 'Synthetic discussion suite grant',
  clock_timestamp() - interval '1 hour', clock_timestamp() + interval '1 day', false, 'direct-care');
set local session_replication_role = origin;
select pg_temp.as_staff(1);
select pg_temp.lrd_case('E10a its list: its own results, the system''s withdrawals with their words and no member',
  'ok', pg_temp.lrd_q(pg_temp.list_rows('pg_temp.rn(l.result_id), l.discussion_state, l.discussion_event_no, '
    || 'l.discussion_by_membership_id is null, left(l.discussion_by_system, 23), l.withdrawal_reason_code', 4),
    '(41,discussed,1,f,,)|(42,withdrawn,2,t,"Withdrawn by Health ID:",other)|'
    || '(44,withdrawn,2,t,"Withdrawn by Health ID:",other)|(45,withdrawn,2,f,,not_yet_discussed)'));
select pg_temp.lrd_case('E10b and it marks afresh, on its own chart',
  'ok', pg_temp.lrd_q(pg_temp.mark(42, 1, 'lrd-e-key-0026-mark', repeat('e', 64), 4), '(3,discussed,t,f)'));
select pg_temp.lrd_case('E10c and withdraws the mark from before the merge',
  'ok', pg_temp.lrd_q(pg_temp.withdraw(41, 1, 'not_yet_discussed', 'Fictional withdrawal after the undo',
    'lrd-e-key-0013-withdraw', repeat('e', 64), 4), '(2,withdrawn,t,f)'));
select pg_temp.expect('E10d a session of that record''s own then reads the fresh mark (42) and no other',
  '41:t:f 42:t:t 44:f:f 45:t:f', pg_temp.ps_session_gate());
-- E11. The trigger on the other changes of a merge row: nothing written.
reset role;
select count(*) as q180_events_before from lab.result_discussion_events \gset
do $$ begin
  set local session_replication_role = replica;
  insert into identity.patient_merges (id, facility_id, source_patient_id, target_patient_id, requested_by_account_id,
    requested_by_membership_id, reason, status, version, request_idempotency_key, request_sha256)
  values (pg_temp.lrd_id(1041, 2), pg_temp.lrd_id(1002, 1), pg_temp.lrd_id(1006, 4), pg_temp.lrd_id(1006, 5),
    pg_temp.lrd_id(1003, 1), pg_temp.lrd_id(1005, 1), 'Synthetic duplicate again', 'requested', 1,
    'lrd-e-merge-request-0002', repeat('f', 64));
  set local session_replication_role = origin;
end $$;
update identity.patient_merges
   set status = 'merged', version = 2, decided_by_account_id = pg_temp.lrd_id(1003, 3),
       decided_by_membership_id = pg_temp.lrd_id(1005, 3), decided_at = clock_timestamp(),
       decision_idempotency_key = 'lrd-e-merge-approve-0002', decision_request_sha256 = repeat('f', 64),
       merged_at = stamp.at, undo_until = stamp.at + interval '30 days'
  from (select clock_timestamp() as at) stamp
 where id = pg_temp.lrd_id(1041, 2);
update identity.patient_merges
   set status = 'undone', version = 3, undone_at = clock_timestamp(), undone_by_account_id = pg_temp.lrd_id(1003, 9),
       undone_by_membership_id = pg_temp.lrd_id(1005, 9), undo_reason = 'Synthetic undo again',
       undo_idempotency_key = 'lrd-e-merge-undo-0002', undo_request_sha256 = repeat('f', 64)
 where id = pg_temp.lrd_id(1041, 2);
select pg_temp.expect('E11 a second merge and its undo with no mark through that link: no event written (the mark of E10b, on '
  || 'its own chart, stays)', '0', ((select count(*) from lab.result_discussion_events) - :'q180_events_before')::text);
reset role;
select pg_temp.as_nobody();
select pg_temp.lrd_outcome('section E (joined records)');
rollback to savepoint merge_link;

-- 11. The outcome.
select pg_temp.lrd_outcome('lab result discussion suite');
do $$
begin
  raise notice '0182 lab result discussions suite: % part A, C, D and E cases passed', currval('pg_temp.q180_passed');
end $$;

rollback;
\if :q180_dblink_available
\if :q180_dblink_create
drop extension dblink;
\endif
\endif
