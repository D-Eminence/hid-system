\set ON_ERROR_STOP on
-- QA class B item B1 (provisional 0219): NIN at QA through the real QoreID.
-- The file itself, run as written (psql \ir), the way the runner runs it
-- inside its transaction. Rollback-only, apart from the dblink extension
-- below. On a migrated database 0219 has run already. Every case stops the
-- suite when it fails. Run as the superuser and as the NOSUPERUSER migrator
-- that owns everything; the cases only a superuser can run (a second
-- session, another owner, another applier) are skipped with an echo, and the
-- row-level security reads need Identity's runtime role (as the applier
-- otherwise, which the tables' owner reads around).
--   1. locks (superuser, dblink): with every other table the bodies use held
--      ACCESS EXCLUSIVE by a second session, 0219 takes its locks at once;
--      with identity.patients, identity.patient_identifiers or
--      identity.registration_cases written by another session (ROW
--      EXCLUSIVE), or identity.sealed_qa_members, identity.patient_nin_links,
--      identity.verification_evidence or platform.qoreid_quota_counters held
--      (the four it locks in ACCESS SHARE mode up front), it tries for about 5
--      seconds (timed) and refuses with 55P03 "0219: ... stayed busy for 5
--      seconds; nothing applied; run the release again at a quieter time",
--      or at once ("... so it does not wait; ...") when this transaction
--      already holds another file's strong lock; the side setting is
--      transaction-local (a committed transaction leaves none behind);
--   2. a second run answers "0219: already applied" and changes nothing;
--      0219's locks, measured from a transaction that holds no table lock
--      yet (0219 taken away and applied again in a savepoint): exactly the
--      header's list; and, before anything in this session has set
--      hid.nin_lookup_side (current_setting is null, as on a fresh pooled
--      connection of an Identity that never declares), a real account's own
--      NIN quota, a real desk's NIN case and a real patient's NIN identifier
--      are admitted;
--   3. 0219 taken away for this transaction (the triggers and functions
--      dropped, the three bodies back to their before-md5s by the reverse
--      replacement, the comments back to none): half states and every
--      precondition (markers, 0215 not applied, each body, each pinned
--      helper, SECURITY DEFINER, search_path, EXECUTE for PUBLIC or with
--      grant option, the members table, the two quota triggers, a QA NIN
--      identifier, case, link (a QA patient's at a real facility, a real
--      patient's at a QA facility) or evidence on the real side, and, superuser
--      only, another owner and an applier that does not inherit the owner)
--      refuse, nothing applied;
--   4. 0219 applies on the before bodies with a QA patient and a QA
--      registration without a NIN in place, adding no lock outside the
--      header's list (2e measures the list itself); the bodies, settings,
--      comments and triggers the migrated database had; near-complete states
--      are not "already applied";
--   5. behaviour, with identity-api's statements word for word (as Identity's
--      runtime role in each desk's context, as the applier when it cannot
--      take that role): G6q (a QA patient's NIN check with the QA side
--      declared, the QA administrator's CAC check, the mismatches, the
--      operations still refused, demo refused); a QA desk's case, approval
--      (the patient sealed by the end of its insert statement) and review
--      link on the QA side; a QA desk's NIN link; N4 at the demo facility, on
--      a failed insert and with ON CONFLICT DO NOTHING; N5 and N6 refusing a
--      write keyed on the other side and admitting an undeclared real write;
--      enrolment refused at a QA facility (before the case is read, and for a
--      QA desk's case resolved to a real patient) and for a QA patient at a
--      real desk; cross-side leakage both ways (open cases, holders, 0137's
--      stored answers, ID-6's "on another record", the sign-up's bound read,
--      the patient's own eligibility, the desk's holder read); 0215's desk
--      registration unchanged; a seeded QA login's own eligibility and bind on
--      the QA side, a forged real or demo login still denied (N2);
--   6. the callers: no role may run the three new functions.
-- Fictional data only; ids start e219. The NIN lookups of X and Y below are
-- identity-api's real and QA lookups of two fictional NINs under its test key.
set plpgsql.variable_conflict = error;

select (select rolsuper from pg_roles where rolname = current_user) as qn_superuser,
       exists (select 1 from pg_available_extensions where name = 'dblink')
         and (select rolsuper from pg_roles where rolname = current_user) as qn_dblink_usable,
       not exists (select 1 from pg_extension where extname = 'dblink') as qn_dblink_create,
       pg_has_role(current_user, 'hid_identity_api_runtime', 'SET') as qn_as_runtime \gset
-- dblink is created before the transaction and dropped again at the end.
\if :qn_dblink_usable
\if :qn_dblink_create
create extension dblink with schema public;
\endif
\endif

begin;

\set run0219 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0219_qa_nin_through_qoreid.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'

-- A case: stops the suite at once when it fails.
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception 'qa nin migration suite failed: %: expected [%] got [%]', case_name, expected,
      coalesce(actual, 'null');
  end if;
  raise notice 'qanin suite: % passed', case_name;
end
$$;
-- The runner's test for a file's own busy refusal (dry-run-attempts.mjs), or the answer.
create function pg_temp.answer(sqlstate text, message text) returns text language sql immutable as $$
  select case when sqlstate = '55P03' and message ~ '^0219: '
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              when sqlstate = '00000' then 'applied'
              else sqlstate || ' ' || message end;
$$;
-- The bodies 0219 replaces (key, signature, md5 before and after), and what it creates.
create function pg_temp.keys() returns text[] language sql immutable as $$
  select array['quota', 'enrol', 'eligibility'];
$$;
create function pg_temp.targets() returns text[] language sql immutable as $$
  select array['identity.qoreid_quota_counters_sealed_qa()',
    'identity.enroll_registered_patient(uuid,bigint,text,text,text,character)',
    'identity.patient_self_nin_eligibility(text,uuid,character)'];
$$;
create function pg_temp.pins() returns text[] language sql immutable as $$
  select array[['a7b7ea103bc3228cf932f4c8538c9f17', '8f36c65dec9bd9eb41fc314ba6cc1999'],
               ['a5e4ad2f5ee81f554eea59c8ba1ee117', '9e7092d1dd87bad18c3349d0310e7971'],
               ['2d454e5cf6a0a8dd1305148b24ff446d', 'b55b3acc34da3df0a7808fce575657db']];
$$;
create function pg_temp.new_functions() returns text[] language sql immutable as $$
  select array['identity.patients_sealed_qa_nin_registration()', 'identity.patient_identifiers_nin_lookup_side()',
    'identity.registration_cases_nin_lookup_side()'];
$$;
create function pg_temp.new_triggers() returns text[] language sql immutable as $$
  select array['patients_sealed_qa_nin_registration', 'patient_identifiers_nin_lookup_side',
    'registration_cases_nin_lookup_side'];
$$;
create function pg_temp.trigger_tables() returns text[] language sql immutable as $$
  select array['identity.patients', 'identity.patient_identifiers', 'identity.registration_cases'];
$$;
-- Where 0219 stands: each body before, after or other, and how many of its functions and enabled triggers exist.
create function pg_temp.made0219() returns text language sql as $$
  select string_agg(keyed.key || ' ' || case md5(proc.prosrc) when (pg_temp.pins())[keyed.n][1] then 'before'
                                          when (pg_temp.pins())[keyed.n][2] then 'after' else 'other' end,
                    ', ' order by keyed.n)
         || ', functions ' || (select count(*) from unnest(pg_temp.new_functions()) made(signature)
                                where to_regprocedure(made.signature) is not null)
         || ', triggers ' || (select count(*) from pg_trigger trigger_row
                               where trigger_row.tgname = any (pg_temp.new_triggers()) and trigger_row.tgenabled = 'O')
    from unnest(pg_temp.keys()) with ordinality keyed(key, n)
    join pg_proc proc on proc.oid = to_regprocedure((pg_temp.targets())[keyed.n]);
$$;
-- The bodies (md5), owners, ACLs, SECURITY DEFINER, volatility, language and settings, and comments (md5) of the
-- replaced and the created functions; the triggers of the four tables 0219 touches or reads.
create function pg_temp.bodies() returns text language sql as $$
  select string_agg(coalesce(md5(proc.prosrc), 'missing'), ',' order by signature.n)
    from unnest(pg_temp.targets() || pg_temp.new_functions()) with ordinality signature(name, n)
    left join pg_proc proc on proc.oid = to_regprocedure(signature.name);
$$;
create function pg_temp.settings() returns text language sql as $$
  select string_agg(coalesce(proc.proowner::regrole::text || ':' || coalesce(proc.proacl::text, '') || ':'
                    || proc.prosecdef || ':' || proc.provolatile::text || ':' || proc.prolang::regproc::text || ':'
                    || coalesce(proc.proconfig::text, ''), 'missing'), ',' order by signature.n)
    from unnest(pg_temp.targets() || pg_temp.new_functions()) with ordinality signature(name, n)
    left join pg_proc proc on proc.oid = to_regprocedure(signature.name);
$$;
create function pg_temp.comments() returns text language sql as $$
  select string_agg(md5(coalesce(obj_description(to_regprocedure(signature.name), 'pg_proc'), '')), ','
                    order by signature.n)
    from unnest(pg_temp.targets() || pg_temp.new_functions()) with ordinality signature(name, n);
$$;
create function pg_temp.triggers() returns text language sql as $$
  select string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; '
                    order by trigger_row.tgrelid::regclass::text, trigger_row.tgname collate "C")
    from pg_trigger trigger_row
   where trigger_row.tgrelid in ('identity.patients'::regclass, 'identity.patient_identifiers'::regclass,
                                 'identity.registration_cases'::regclass, 'platform.qoreid_quota_counters'::regclass)
     and not trigger_row.tgisinternal;
$$;
-- identity.sealed_qa_members' owner, ACL, row-level security, policies and triggers, in one line.
create function pg_temp.members_table() returns text language sql as $$
  select relation.relowner::regrole::text || ' ' || coalesce(relation.relacl::text, '') || ' '
         || relation.relrowsecurity || '/' || relation.relforcerowsecurity || ' '
         || (select string_agg(policy.polname || ':' || policy.polcmd::text || ':' || policy.polroles::text || ':'
                               || pg_get_expr(policy.polqual, policy.polrelid) || ':'
                               || pg_get_expr(policy.polwithcheck, policy.polrelid), ';' order by policy.polname)
               from pg_policy policy where policy.polrelid = relation.oid) || ' '
         || (select string_agg(trigger_row.tgname || ':' || trigger_row.tgenabled::text, ';' order by trigger_row.tgname)
               from pg_trigger trigger_row where trigger_row.tgrelid = relation.oid and not trigger_row.tgisinternal)
    from pg_class relation where relation.oid = 'identity.sealed_qa_members'::regclass;
$$;
-- 0219's replacements, word for word as the file holds them: the body's key, the text found, the text put in its
-- place.
create function pg_temp.edits() returns text[] language sql immutable as $$
  select array[
    -- N1 G6q.
    ['quota',
     E'  if identity.sealed_qa_account(new.scope_id) then\n'
     || E'    raise exception using errcode = ''42501'', message = ''QOREID_QUOTA_PERMISSION_DENIED'';\n'
     || E'  end if;\n',
     E'  -- A patient NIN check reaches QoreID only on the side Identity declares, and that side must be the account''s:\n'
     || E'  -- an Identity that keys a QA patient''s NIN on the real side (or a real patient''s on the QA side) is refused here,\n'
     || E'  -- before QoreID is asked. Any session can set the setting, so it guards against a mismatch, not a forger: the\n'
     || E'  -- lookup key itself is Identity''s.\n'
     || E'  if new.operation = ''patient_nin''\n'
     || E'     and (current_setting(''hid.nin_lookup_side'', true) is not distinct from ''sealed_qa'')\n'
     || E'         is distinct from identity.sealed_qa_account(new.scope_id) then\n'
     || E'    raise exception using errcode = ''42501'', message = ''QOREID_QUOTA_SIDE_MISMATCH'';\n'
     || E'  end if;\n'
     || E'  -- A QA account''s own NIN and CAC checks are paid QoreID checks, as a real account''s; nothing else. The NIN\n'
     || E'  -- check is for a seeded QA login only: a login a QA group made for a person outside starts nothing that is paid.\n'
     || E'  if identity.sealed_qa_account(new.scope_id)\n'
     || E'     and (new.operation not in (''patient_nin'', ''existing_cac'')\n'
     || E'          or (new.operation = ''patient_nin''\n'
     || E'              and not exists (select 1 from identity.patient_assurance_states assurance\n'
     || E'                               where assurance.account_id = new.scope_id\n'
     || E'                                 and assurance.source_system = ''hid-sealed-qa''))) then\n'
     || E'    raise exception using errcode = ''42501'', message = ''QOREID_QUOTA_PERMISSION_DENIED'';\n'
     || E'  end if;\n'],
    -- N3 the enrolment.
    ['enrol',
     E'    raise exception using errcode = ''42501'', message = ''PATIENT_ENROLLMENT_DENIED'';\n'
     || E'  end if;\n'
     || E'  if requested_email is null',
     E'    raise exception using errcode = ''42501'', message = ''PATIENT_ENROLLMENT_DENIED'';\n'
     || E'  end if;\n'
     || E'  -- A QA facility''s desk makes no app login: the new account would be a real account for a sealed QA patient.\n'
     || E'  if identity.sealed_qa_facility(actor_facility) then\n'
     || E'    raise exception using errcode = ''42501'', message = ''PATIENT_ENROLLMENT_SEALED_FACILITY'';\n'
     || E'  end if;\n'
     || E'  if requested_email is null'],
    ['enrol',
     E'  if not found or patient.status <> ''active'' or patient.account_id is not null then\n'
     || E'    raise exception using errcode = ''23505'', message = ''PATIENT_ENROLLMENT_CONFLICT'';\n'
     || E'  end if;\n',
     E'  if not found or patient.status <> ''active'' or patient.account_id is not null then\n'
     || E'    raise exception using errcode = ''23505'', message = ''PATIENT_ENROLLMENT_CONFLICT'';\n'
     || E'  end if;\n'
     || E'  -- Nor for a sealed QA patient at any desk (a case that resolved across the seals is a fault, not a login).\n'
     || E'  if identity.sealed_qa_patient(patient.id) then\n'
     || E'    raise exception using errcode = ''42501'', message = ''PATIENT_ENROLLMENT_SEALED_FACILITY'';\n'
     || E'  end if;\n'],
    -- N2 a seeded QA login's eligibility.
    ['eligibility',
     E'  if assurance_state = ''CONTACT_VERIFIED'' and assurance_source = ''hid-public-signup''\n',
     E'  -- A seeded sealed QA login (''hid-sealed-qa'') binds a NIN as a sign-up does. A QA patient whose login was made\n'
     || E'  -- any other way (a QA outreach group''s Health ID has the sign-up''s source) does not: the check is paid. Nor does\n'
     || E'  -- a demo login.\n'
     || E'  if assurance_state = ''CONTACT_VERIFIED''\n'
     || E'    and (assurance_source = case when identity.sealed_qa_patient(patient_id_value)\n'
     || E'                                 then ''hid-sealed-qa'' else ''hid-public-signup'' end)\n']]::text[];
$$;
-- 0219 taken away: its triggers and functions dropped, each body from its definition with the replacements reversed
-- (each inserted text found once), and the comments back to none.
create function pg_temp.drop0219() returns void language plpgsql as $$
declare
  all_edits constant text[] := pg_temp.edits();
  source text;
begin
  for t in 1 .. 3 loop
    execute format('drop trigger if exists %I on %s', (pg_temp.new_triggers())[t], (pg_temp.trigger_tables())[t]);
    execute format('drop function if exists %s', (pg_temp.new_functions())[t]);
  end loop;
  for t in 1 .. array_length(pg_temp.keys(), 1) loop
    source := pg_get_functiondef((pg_temp.targets())[t]::regprocedure);
    for e in reverse array_length(all_edits, 1) .. 1 loop
      continue when all_edits[e][1] <> (pg_temp.keys())[t];
      if (length(source) - length(replace(source, all_edits[e][3], ''))) / length(all_edits[e][3]) <> 1 then
        raise exception 'qanin suite: % does not hold one of 0219''s texts once', (pg_temp.targets())[t];
      end if;
      source := replace(source, all_edits[e][3], all_edits[e][2]);
    end loop;
    execute source;
    execute format('comment on function %s is null', (pg_temp.targets())[t]);
  end loop;
end
$$;
-- One body with 0219's replacements (all of them, or its first few).
create function pg_temp.apply_edits(target_key text, upto integer default null) returns void language plpgsql as $$
declare
  all_edits constant text[] := pg_temp.edits();
  source text;
  done integer := 0;
begin
  source := pg_get_functiondef((pg_temp.targets())[array_position(pg_temp.keys(), target_key)]::regprocedure);
  for e in 1 .. array_length(all_edits, 1) loop
    continue when all_edits[e][1] <> target_key;
    exit when upto is not null and done >= upto;
    source := replace(source, all_edits[e][2], all_edits[e][3]);
    done := done + 1;
  end loop;
  execute source;
end
$$;
-- A function's text changed at its first match (or everywhere).
create function pg_temp.edit_function(signature text, pattern text, replacement text, flags text default '')
returns void language plpgsql as $$
begin
  execute regexp_replace(pg_get_functiondef(signature::regprocedure), pattern, replacement, flags);
end
$$;

-- The real and the QA lookup of the fictional NINs X (12345678901) and Y (98765432109) under identity-api's test
-- key (32 bytes of 0x01): nin-identifier-protector.spec.ts holds these four to lookup(nin, 'real') and lookup(nin,
-- 'sealed_qa'), so the cross-side cases below run on Identity's own lookups, not on any two strings.
create function pg_temp.lookup(nin text, side text) returns char(64) language sql immutable as $$
  select (case nin || '/' || side
    when 'X/real' then 'b38917f52468ce1cd082ccd11e52bf57d32830b90af4b2431b55a242af4dddbd'
    when 'X/sealed_qa' then '78574eb193818ec23d54749c66a7aced0b18079404f3a2d3b0dfddbda220d82c'
    when 'Y/real' then 'c50e496ee8854b19f6182804cda2f7aab84fa53255487eadb14b1b0474b50ef6'
    when 'Y/sealed_qa' then '63b0754d7f8f354326b1883434f50ed7093911f8a8429ab0bf1d33f4a4a143ce'
    else md5(nin || '/' || side) || md5(side || '/' || nin) end)::char(64);
$$;

-- 1. Locks. 0219 locks identity.patients, identity.patient_identifiers and identity.registration_cases in SHARE ROW
-- EXCLUSIVE mode and four tables in ACCESS SHARE mode, NOWAIT, before anything else (on the migrated database it
-- then answers "already applied"). lock_timeout makes any other wait fail the case rather than hang the suite.
\if :qn_dblink_usable
set local lock_timeout = '8s';
-- How long since the time read before the run: 'waited' (at least 4.5 s), 'at once' (under 1 s), or the seconds.
create function pg_temp.elapsed(started double precision) returns text language sql as $$
  select case when extract(epoch from clock_timestamp()) - started >= 4.5 then 'waited'
              when extract(epoch from clock_timestamp()) - started < 1 then 'at once'
              else round((extract(epoch from clock_timestamp()) - started)::numeric, 1)::text || ' s' end;
$$;
select pg_temp.expect('1a 0219 is applied and this transaction holds no lock on a relation outside the catalogs yet',
  'quota after, enrol after, eligibility after, functions 3, triggers 3 | 0',
  pg_temp.made0219() || ' | ' || (select count(*)::text from pg_locks held
     join pg_class relation on relation.oid = held.relation
     join pg_namespace namespace on namespace.oid = relation.relnamespace
    where held.pid = pg_backend_pid() and held.locktype = 'relation'
      and namespace.nspname not in ('pg_catalog', 'information_schema') and namespace.nspname not like 'pg_temp%'
      and namespace.nspname not like 'pg_toast%'));
select public.dblink_connect('qn_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_exec('qn_blocker', 'begin') as began \gset
select public.dblink_exec('qn_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qn_blocker', 'lock table auth.accounts, identity.patient_enrollments, '
  || 'identity.patient_assurance_states, identity.qoreid_nin_checks, identity.sealed_demo_members, identity.facilities, '
  || 'identity.organizations, identity.unknown_patients, identity.staff_facility_memberships, audit.events, '
  || 'migration.legacy_nin_crosswalk, platform.control_settings in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0219
select pg_temp.expect('1b every other table the bodies use held ACCESS EXCLUSIVE by another session: 0219 takes its locks at once',
  '55000 0219: already applied | at once',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started));
select public.dblink_exec('qn_blocker', 'rollback') as ended \gset
-- A writer of each table 0219 adds a trigger to (ROW EXCLUSIVE), and a schema change of the members table.
select public.dblink_exec('qn_blocker', 'begin') as began \gset
select public.dblink_exec('qn_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qn_blocker', 'lock table identity.patients in row exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0219
select pg_temp.expect('1c identity.patients written by another session: 0219 tries for 5 seconds, then refuses, nothing applied',
  'busy refusal: stayed busy for 5 seconds | waited | quota after, enrol after, eligibility after, functions 3, triggers 3',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made0219());
savepoint holding;
lock table ehr.appointments in share mode;
select extract(epoch from clock_timestamp()) as started \gset
:run0219
select pg_temp.elapsed(:started) as elapsed_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1d the same while this transaction holds an earlier file''s lock: 0219 refuses at once',
  'busy refusal: so it does not wait | at once',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'elapsed_holding');
savepoint holding;
lock table ehr.appointments in access exclusive mode;
select extract(epoch from clock_timestamp()) as started \gset
:run0219
select pg_temp.elapsed(:started) as elapsed_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1e the same while this transaction holds an earlier file''s ACCESS EXCLUSIVE lock: 0219 refuses at once',
  'busy refusal: so it does not wait | at once',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'elapsed_holding');
select public.dblink_exec('qn_blocker', 'rollback') as ended \gset
select public.dblink_exec('qn_blocker', 'begin') as began \gset
select public.dblink_exec('qn_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qn_blocker', 'lock table identity.patient_identifiers in row exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0219
select pg_temp.expect('1f identity.patient_identifiers written by another session: 0219 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started));
select public.dblink_exec('qn_blocker', 'rollback') as ended \gset
select public.dblink_exec('qn_blocker', 'begin') as began \gset
select public.dblink_exec('qn_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qn_blocker', 'lock table identity.registration_cases in row exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0219
select pg_temp.expect('1g identity.registration_cases written by another session: 0219 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started));
select public.dblink_exec('qn_blocker', 'rollback') as ended \gset
select public.dblink_exec('qn_blocker', 'begin') as began \gset
select public.dblink_exec('qn_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qn_blocker', 'lock table identity.sealed_qa_members in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0219
select pg_temp.expect('1h the members table held by another session: 0219 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started));
select public.dblink_exec('qn_blocker', 'rollback') as ended \gset
select public.dblink_exec('qn_blocker', 'begin') as began \gset
select public.dblink_exec('qn_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qn_blocker', 'lock table identity.patient_nin_links in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0219
select pg_temp.expect('1ha the NIN links held by another session: 0219 tries for 5 seconds, then refuses (its ACCESS SHARE lock, NOWAIT, up front)',
  'busy refusal: stayed busy for 5 seconds | waited',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started));
select public.dblink_exec('qn_blocker', 'rollback') as ended \gset
select public.dblink_exec('qn_blocker', 'begin') as began \gset
select public.dblink_exec('qn_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qn_blocker', 'lock table identity.verification_evidence in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0219
select pg_temp.expect('1hb the verification evidence held by another session: 0219 tries for 5 seconds, then refuses (its ACCESS SHARE lock, NOWAIT, up front)',
  'busy refusal: stayed busy for 5 seconds | waited',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started));
select public.dblink_exec('qn_blocker', 'rollback') as ended \gset
select public.dblink_exec('qn_blocker', 'begin') as began \gset
select public.dblink_exec('qn_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qn_blocker', 'lock table platform.qoreid_quota_counters in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0219
select pg_temp.expect('1hc the QoreID quota counters held by another session: 0219 tries for 5 seconds, then refuses (its ACCESS SHARE lock, NOWAIT, up front)',
  'busy refusal: stayed busy for 5 seconds | waited',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started));
select public.dblink_exec('qn_blocker', 'rollback') as ended \gset
-- The side Identity declares is transaction-local: a pooled connection never carries it to the next request.
select public.dblink_exec('qn_blocker', 'begin') as began \gset
select side as declared
  from public.dblink('qn_blocker', 'select set_config(''hid.nin_lookup_side'', ''sealed_qa'', true)') answer(side text)
\gset
select public.dblink_exec('qn_blocker', 'commit') as committed \gset
select pg_temp.expect('1i after a transaction that declared the QA side commits, the connection declares nothing',
  'sealed_qa | none', :'declared' || ' | ' || (select coalesce(nullif(side, ''), 'none')
             from public.dblink('qn_blocker', 'select current_setting(''hid.nin_lookup_side'', true)') answer(side text)));
select public.dblink_disconnect('qn_blocker') as disconnected \gset
\else
\echo 'qanin suite: not a superuser, or no dblink: 1 (the second session) is skipped; 2e and 4b measure the locks'
\endif

-- 2. Already applied.
select pg_temp.expect('2a the migrated database holds 0219', 'quota after, enrol after, eligibility after, functions 3, triggers 3',
  pg_temp.made0219());
select pg_temp.bodies() as bodies_applied \gset
select pg_temp.settings() as settings_applied \gset
select pg_temp.comments() as comments_applied \gset
-- (Printing a table's policies or triggers can open it: read in a savepoint, so 4b sees 0219's own locks.)
savepoint s2;
select pg_temp.members_table() as members_applied \gset
select pg_temp.triggers() as triggers_applied \gset
rollback to savepoint s2;
:run0219
select pg_temp.expect('2b a second run: already applied, nothing changed',
  '55000 0219: already applied | quota after, enrol after, eligibility after, functions 3, triggers 3 | true | true | true',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0219() || ' | '
  || (pg_temp.bodies() = :'bodies_applied')::text || ' | ' || (pg_temp.settings() = :'settings_applied')::text
  || ' | ' || (pg_temp.comments() = :'comments_applied')::text);
select pg_temp.expect('2c the comments say what 0219 does',
  'true|true|true|true|true|true',
  (strpos(obj_description((pg_temp.targets())[1]::regprocedure, 'pg_proc'), 'lifted by QA item B1') > 0
   and strpos(obj_description((pg_temp.targets())[1]::regprocedure, 'pg_proc'), 'QOREID_QUOTA_SIDE_MISMATCH') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.targets())[2]::regprocedure, 'pg_proc'),
                    'PATIENT_ENROLLMENT_SEALED_FACILITY') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.new_functions())[1]::regprocedure, 'pg_proc'),
                    'ON CONFLICT DO NOTHING fires no AFTER row trigger') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.new_functions())[2]::regprocedure, 'pg_proc'),
                    'NIN_LOOKUP_SIDE_MISMATCH') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.new_functions())[3]::regprocedure, 'pg_proc'),
                    'its facility''s side') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.targets())[3]::regprocedure, 'pg_proc'),
                    'a sealed QA login') > 0)::text);
select pg_temp.expect('2d the three new functions: owner only, SECURITY DEFINER, volatile, search_path pg_catalog, pg_temp',
  'true',
  ((select count(*) from unnest(pg_temp.new_functions()) made(signature)
      join pg_proc proc on proc.oid = to_regprocedure(made.signature)
     where proc.proacl::text = format('{%s=X/%1$s}', pg_get_userbyid(proc.proowner)) and proc.prosecdef
       and proc.provolatile = 'v' and proc.proconfig = array['search_path=pg_catalog, pg_temp']
       and proc.proowner = (select relation.relowner from pg_class relation
                             where relation.oid = 'identity.sealed_qa_members'::regclass)) = 3)::text);

-- 2e. 0219's locks on tables, from a transaction that holds none yet (nothing above keeps one: each run of the file
-- is rolled back, and the reads that open a table are in savepoints). In a savepoint 0219 is taken away (DROP TRIGGER
-- takes ACCESS EXCLUSIVE and ACCESS SHARE on the three tables it adds a trigger to, and no other table lock) and
-- applied again, and pg_locks is read before and after; rolling back to the savepoint lets every one of them go. So
-- each lock the run adds is this file's own (section 4 applies it again in a transaction that has written the
-- fixtures, where it can only show that nothing outside the header's list is added). Any ACCESS SHARE the file takes
-- on the three trigger tables (its step 1d reads two of them) is weaker than its SHARE ROW EXCLUSIVE on them, so
-- nothing turns on it. platform.qoreid_quota_counters is locked by nothing but the file's LOCK TABLE (it reads the
-- table's triggers from the catalog, which opens no table), so that line's ACCESS SHARE locks are measured here.
create function pg_temp.table_locks() returns text language sql as $$
  select coalesce(string_agg(namespace.nspname || '.' || relation.relname || ' ' || held.mode, ', '
                             order by namespace.nspname, relation.relname, held.mode), 'none')
    from pg_locks held
    join pg_class relation on relation.oid = held.relation
    join pg_namespace namespace on namespace.oid = relation.relnamespace
   where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
     and relation.relkind in ('r', 'p')
     and namespace.nspname not in ('pg_catalog', 'information_schema')
     and namespace.nspname not like 'pg_temp%' and namespace.nspname not like 'pg_toast%';
$$;
select pg_temp.table_locks() as locks_at_start \gset
savepoint clean_locks;
select pg_temp.drop0219();
select pg_temp.table_locks() as locks_taken_away \gset
:run0219
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as clean_answer,
       pg_temp.table_locks() as locks_applied \gset
rollback to savepoint clean_locks;
select pg_temp.expect('2e from a transaction holding no table lock: 0219 adds SHARE ROW EXCLUSIVE on the three tables it adds a trigger to and ACCESS SHARE on the four it locks up front, nothing else; the rollback lets every lock go',
  'none | identity.patient_identifiers AccessExclusiveLock, identity.patient_identifiers AccessShareLock, '
  || 'identity.patients AccessExclusiveLock, identity.patients AccessShareLock, '
  || 'identity.registration_cases AccessExclusiveLock, identity.registration_cases AccessShareLock | applied | '
  || 'added identity.patient_identifiers ShareRowExclusiveLock, identity.patient_nin_links AccessShareLock, '
  || 'identity.patients ShareRowExclusiveLock, identity.registration_cases ShareRowExclusiveLock, '
  || 'identity.sealed_qa_members AccessShareLock, identity.verification_evidence AccessShareLock, '
  || 'platform.qoreid_quota_counters AccessShareLock | '
  || 'quota after, enrol after, eligibility after, functions 3, triggers 3 | none',
  :'locks_at_start' || ' | ' || :'locks_taken_away' || ' | ' || :'clean_answer' || ' | '
  || (select coalesce('added ' || string_agg(held.lock, ', ' order by held.lock), 'added nothing')
        from unnest(string_to_array(:'locks_applied', ', ')) held(lock)
       where held.lock <> all (string_to_array(:'locks_taken_away', ', '))) || ' | '
  || pg_temp.made0219() || ' | ' || pg_temp.table_locks());

-- The fixtures (as the tables' owner). A real facility (R1), a QA facility (Q1: organisation, facility and member
-- accounts sealed QA) and the demo facility (D: sealed demo), each with a desk (receptionist) and an approver
-- (admin).
create function pg_temp.uid(prefix text, k integer) returns uuid language sql immutable as $$
  select (prefix || '-0000-4000-8000-' || lpad(k::text, 12, '0'))::uuid;
$$;
create function pg_temp.hid_of(label text) returns text language sql immutable as $$
  select 'HID-QN' || translate(upper(substr(md5('qanin-hid:' || label), 1, 8)), '01IO', 'WXYZ');
$$;
create temporary table qn_facilities (label text primary key, organization uuid, facility uuid, side text);
insert into qn_facilities values
  ('R1', pg_temp.uid('e2190000', 1), pg_temp.uid('e2190000', 2), 'real'),
  ('Q1', pg_temp.uid('e2190000', 21), pg_temp.uid('e2190000', 22), 'qa'),
  ('D', pg_temp.uid('e2190000', 41), pg_temp.uid('e2190000', 42), 'demo');
create temporary table qn_members (n integer primary key, facility_label text, role_code text, name text);
insert into qn_members values
  (1, 'R1', 'receptionist', 'Ada Deskreal'), (2, 'R1', 'admin', 'Bola Approverreal'),
  (3, 'Q1', 'receptionist', 'Efe Deskqa'), (4, 'Q1', 'admin', 'Femi Approverqa'),
  (5, 'D', 'receptionist', 'Ife Deskdemo'), (6, 'D', 'admin', 'Jide Approverdemo');
-- Patients with an app login: QL a seeded QA login (patient and account sealed QA, assurance from hid-sealed-qa), RL
-- a real sign-up login, DL a demo login, RF a real patient with a forged hid-sealed-qa assurance, QU a QA patient
-- whose login is not sealed (a login route that sealed the patient only), QO a login a QA outreach group made for
-- somebody (QA item B3: patient and account sealed QA, the sign-up's assurance source).
create temporary table qn_logins (label text primary key, k integer, patient_side text, account_side text,
  source_system text, first_name text, last_name text, born date);
insert into qn_logins values
  ('QL', 1, 'qa', 'qa', 'hid-sealed-qa', 'Qala', 'Loginone', '1991-01-01'),
  ('RL', 2, 'real', 'real', 'hid-public-signup', 'Rela', 'Logintwo', '1992-02-02'),
  ('DL', 3, 'demo', 'demo', 'hid-sealed-qa', 'Dela', 'Loginthree', '1993-03-03'),
  ('RF', 4, 'real', 'real', 'hid-sealed-qa', 'Rofa', 'Loginfour', '1994-04-04'),
  ('QU', 5, 'qa', 'real', 'hid-sealed-qa', 'Quna', 'Loginfive', '1995-05-05'),
  ('QO', 6, 'qa', 'qa', 'hid-public-signup', 'Qora', 'Loginsix', '1996-06-06');
create temporary table qn_patients (label text primary key, id uuid not null);
grant select on qn_facilities, qn_members, qn_logins, qn_patients to public;

insert into identity.organizations (id, name, slug)
select facility.organization, 'QA NIN suite group ' || facility.label, 'qa-nin-suite-group-' || lower(facility.label)
  from qn_facilities facility;
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
select facility.facility, facility.organization, 'QA NIN suite clinic ' || facility.label, 'QNS-' || facility.label,
       'Africa/Lagos', true, 'verified'
  from qn_facilities facility;
insert into identity.sealed_qa_members (member_kind, member_id)
select 'organization', facility.organization from qn_facilities facility where facility.side = 'qa'
union all select 'facility', facility.facility from qn_facilities facility where facility.side = 'qa'
union all select 'account', pg_temp.uid('e2190100', member.n)
            from qn_members member join qn_facilities facility on facility.label = member.facility_label
           where facility.side = 'qa';
insert into identity.sealed_demo_members (member_kind, member_id)
select 'organization', facility.organization from qn_facilities facility where facility.side = 'demo'
union all select 'facility', facility.facility from qn_facilities facility where facility.side = 'demo'
union all select 'account', pg_temp.uid('e2190100', member.n)
            from qn_members member join qn_facilities facility on facility.label = member.facility_label
           where facility.side = 'demo';
insert into auth.accounts (id, subject, email, display_name, status)
select pg_temp.uid('e2190100', member.n), 'synthetic:qanin-member-' || member.n,
       'qanin-member-' || member.n || '@example.invalid', member.name, 'active'
  from qn_members member;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select pg_temp.uid('e2190200', member.n), pg_temp.uid('e2190100', member.n), member.name,
       'qanin-member-' || member.n || '@example.invalid', 'verified', member.role_code
  from qn_members member;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active)
select pg_temp.uid('e2190300', member.n), pg_temp.uid('e2190200', member.n), pg_temp.uid('e2190100', member.n),
       facility.organization, facility.facility, member.role_code, member.role_code, true, true
  from qn_members member join qn_facilities facility on facility.label = member.facility_label;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select gen_random_uuid(), pg_temp.uid('e2190100', member.n), member.role_code, 'facility',
       pg_temp.uid('e2190300', member.n), facility.facility, 'Synthetic QA NIN suite role'
  from qn_members member join qn_facilities facility on facility.label = member.facility_label;
-- The logins: account, patient, assurance and a live patient session.
insert into identity.sealed_qa_members (member_kind, member_id)
select 'account', pg_temp.uid('e2190500', login.k) from qn_logins login where login.account_side = 'qa'
union all select 'patient', pg_temp.uid('e2190400', 10 + login.k) from qn_logins login where login.patient_side = 'qa';
insert into identity.sealed_demo_members (member_kind, member_id)
select 'account', pg_temp.uid('e2190500', login.k) from qn_logins login where login.account_side = 'demo'
union all select 'patient', pg_temp.uid('e2190400', 10 + login.k) from qn_logins login where login.patient_side = 'demo';
insert into auth.accounts (id, subject, email, display_name, status)
select pg_temp.uid('e2190500', login.k), 'patient:' || pg_temp.uid('e2190500', login.k),
       'qanin-login-' || login.k || '@example.invalid', login.first_name || ' ' || login.last_name, 'active'
  from qn_logins login;
insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, dob, status)
select pg_temp.uid('e2190400', 10 + login.k), pg_temp.uid('e2190500', login.k), pg_temp.hid_of(login.label),
       login.first_name, login.last_name, login.first_name || ' ' || login.last_name, login.born, 'active'
  from qn_logins login;
insert into qn_patients select login.label, pg_temp.uid('e2190400', 10 + login.k) from qn_logins login;
insert into identity.patient_assurance_states (patient_id, account_id, state, source_system)
select pg_temp.uid('e2190400', 10 + login.k), pg_temp.uid('e2190500', login.k), 'CONTACT_VERIFIED', login.source_system
  from qn_logins login;
insert into auth.sessions (id, account_id, family_id, refresh_token_sha256, access_jti, account_token_version,
  authentication_method, issued_at, expires_at, absolute_expires_at, session_kind, patient_id)
select pg_temp.uid('e2190600', login.k), pg_temp.uid('e2190500', login.k), pg_temp.uid('e2190600', login.k),
       md5('qanin-session:' || login.label) || md5('qanin-session-two:' || login.label), gen_random_uuid(), 1,
       'password', clock_timestamp(), clock_timestamp() + interval '1 hour', clock_timestamp() + interval '2 hours',
       'patient', pg_temp.uid('e2190400', 10 + login.k)
  from qn_logins login;
-- Patients without a login: RP real, QC a QA candidate for a review link.
insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status) values
  (pg_temp.uid('e2190400', 1), pg_temp.hid_of('RP'), 'Remi', 'Realpatient', 'Remi Realpatient', '1970-07-07',
   'female', 'active'),
  (pg_temp.uid('e2190400', 2), pg_temp.hid_of('QC'), 'Chika', 'Qacandidate', 'Chika Qacandidate', '1980-08-08',
   'female', 'active');
insert into identity.sealed_qa_members (member_kind, member_id) values ('patient', pg_temp.uid('e2190400', 2));
insert into qn_patients values ('RP', pg_temp.uid('e2190400', 1)), ('QC', pg_temp.uid('e2190400', 2));

-- The context Identity sets for a member, for a patient login and for the system.
create function pg_temp.as_member(n integer, purpose text default 'healthcare-operations') returns void language sql as $$
  select set_config('app.actor_subject', 'synthetic:qanin-member-' || n, true),
    set_config('app.membership_id', pg_temp.uid('e2190300', n)::text, true),
    set_config('app.facility_id', (select facility.facility::text from pg_temp.qn_members member
                                     join pg_temp.qn_facilities facility on facility.label = member.facility_label
                                    where member.n = as_member.n), true),
    set_config('app.correlation_id', 'qanin-suite-' || n || '-' || (random() * 1e9)::bigint, true),
    set_config('app.purpose_of_use', purpose, true), set_config('app.patient_id', '', true),
    set_config('app.account_id', '', true), set_config('app.session_id', '', true);
$$;
create function pg_temp.as_login(label text) returns void language sql as $$
  select set_config('app.actor_subject', 'patient:' || pg_temp.uid('e2190500', login.k), true),
    set_config('app.membership_id', '', true), set_config('app.facility_id', '', true),
    set_config('app.correlation_id', 'qanin-suite-login-' || login.k || '-' || (random() * 1e9)::bigint, true),
    set_config('app.purpose_of_use', '', true), set_config('app.patient_id', '', true),
    set_config('app.account_id', '', true), set_config('app.session_id', '', true)
    from pg_temp.qn_logins login where login.label = as_login.label;
$$;
create function pg_temp.as_system() returns void language sql as $$
  select set_config('app.actor_subject', 'system:auth', true), set_config('app.membership_id', '', true),
    set_config('app.facility_id', '', true),
    set_config('app.correlation_id', 'qanin-suite-system-' || (random() * 1e9)::bigint, true),
    set_config('app.purpose_of_use', '', true), set_config('app.patient_id', '', true),
    set_config('app.account_id', '', true), set_config('app.session_id', '', true);
$$;
-- Read as the suite's owner: a patient's side, a label's patient, whether a patient is a QA member.
create function pg_temp.side_of(patient uuid) returns text language sql security definer as $$
  select case when patient is null then 'no patient' when identity.sealed_qa_patient(patient) then 'QA patient'
              when identity.sealed_demo_patient(patient) then 'demo patient' else 'real patient' end;
$$;
create function pg_temp.patient_of(label text) returns uuid language sql security definer as $$
  select patient.id from pg_temp.qn_patients patient where patient.label = patient_of.label;
$$;
create function pg_temp.remember(label text, patient uuid) returns void language sql security definer as $$
  insert into pg_temp.qn_patients values (label, patient);
$$;
create function pg_temp.members_of(patient uuid) returns text language sql security definer as $$
  select count(*)::text from identity.sealed_qa_members member
   where member.member_kind = 'patient' and member.member_id = patient;
$$;
create function pg_temp.case_status(registration uuid) returns text language sql security definer as $$
  select coalesce((select registration_row.status from identity.registration_cases registration_row
                    where registration_row.id = registration), 'no case');
$$;

-- identity-api's statements, word for word (each held to these texts by its spec).
-- nin-side.ts, NIN_SIDE_DECLARATION_SQL: the side Identity keyed a NIN lookup on, in each transaction that stores a
-- lookup or charges a patient's NIN check.
create function pg_temp.nin_side_declaration(text) returns text language sql as $$
select set_config('hid.nin_lookup_side', $1, true)
$$;
-- The suite's helpers declare through it. null declares nothing at all (no set_config, as an Identity before 0219,
-- or a path that does not declare); '' clears an earlier declaration. current_setting(..., true) is null only until
-- the session first sets the setting, and '' after that whenever nothing is declared: 2f is the one case run before
-- the first, and every later "nothing declared" case reads ''. Identity's code treats the two alike.
create function pg_temp.declare_side(side text) returns text language sql as $$
  select case when side is null then current_setting('hid.nin_lookup_side', true)
              else pg_temp.nin_side_declaration(side) end;
$$;
-- nin-registration.service.ts, NIN_CASE_INSERT_SQL: resolve's case.
create function pg_temp.case_insert(uuid, uuid, uuid, uuid, text, text, text, text, text, text, bytea, char(64),
  text, text, text, text, timestamptz, text, char(64), uuid) returns text language sql as $$
insert into identity.registration_cases (
  id, facility_id, created_by_account_id, created_by_membership_id,
  status, first_name, last_name, full_name, dob, gender,
  nin_ciphertext, nin_lookup_hmac, nin_last4, nin_key_version,
  verification_provider, verification_reference, verified_at,
  idempotency_key, request_sha256, resolved_patient_id
) values (
  $1, $2, $3, $4, $5, $6, $7, $8, $9::date, $10,
  $11, $12, $13, $14, $15, $16, $17, $18, $19, $20
) returning id::text
$$;
-- nin-registration.service.ts, NIN_CASE_CANDIDATE_INSERT_SQL: resolve's candidates.
create function pg_temp.candidate_insert(uuid, uuid, integer, text) returns void language sql as $$
insert into identity.registration_case_candidates (case_id, patient_id, match_score, match_reasons)
values ($1, $2, $3, $4::jsonb)
$$;
-- nin-registration.service.ts, NIN_REGISTRATION_PATIENT_INSERT_SQL: approveNew's patient (no RETURNING: the new
-- row is not yet visible to the QA desk's registration read when an insert's own check runs).
create function pg_temp.patient_insert(uuid, text, text, text, text, text, text) returns void language sql as $$
insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system)
values ($1, $2, $3, $4, $5, $6::date, $7, 'active', 'hid-nin-registration')
$$;
-- nin-registration.service.ts, NIN_IDENTIFIER_INSERT_SQL: approveNew's and linkExisting's NIN identifier.
create function pg_temp.identifier_insert(uuid, uuid, bytea, char(64), text, text, timestamptz, text, text, uuid)
returns void language sql as $$
insert into identity.patient_identifiers (
  id, patient_id, identifier_type, value_ciphertext, lookup_hmac,
  encryption_key_version, display_hint, verified, verified_at,
  verification_provider, verification_reference, registration_case_id
) values ($1, $2, 'nin', $3, $4, $5, $6, true, $7, $8, $9, $10)
$$;
-- nin-registration.service.ts, the Q110 holder read (readNinHolder).
create function pg_temp.holder_read(char(64)) returns table (patient_id text) language sql as $$
select patient.id::text as patient_id
  from identity.patient_identifiers identifier
  join identity.patients patient on patient.id = identifier.patient_id
 where identifier.identifier_type = 'nin'
   and identifier.lookup_hmac = $1
   and identifier.verified
   and identifier.revoked_at is null
   and patient.status = 'active'
 limit 1
$$;
grant execute on all functions in schema pg_temp to public;

-- A NIN case at a member's desk, as resolve writes it (the side declared first; null declares nothing, as an older
-- Identity), with its candidate when given: the case id, or the refusal. Kept. Every helper leaves nothing declared.
create function pg_temp.open_case(n integer, label text, lookup char(64), side text, first_name text,
  last_name text, born date, status text default 'pending_new_identity_approval', candidate uuid default null)
returns text language plpgsql as $$
declare
  member_facility uuid := (select facility.facility from pg_temp.qn_members member
                             join pg_temp.qn_facilities facility on facility.label = member.facility_label
                            where member.n = open_case.n);
  opened text;
begin
  perform pg_temp.as_member(n);
  perform pg_temp.declare_side(side);
  opened := pg_temp.case_insert(md5('qanin-case:' || label)::uuid, member_facility, pg_temp.uid('e2190100', n),
    pg_temp.uid('e2190300', n), status, first_name, last_name, first_name || ' ' || last_name, born::text, 'female',
    decode(repeat('5a', 40), 'hex'), lookup, '8901', 'k1', 'qoreid', 'qanin-ref-' || md5(label), clock_timestamp(),
    'qanin-case-' || md5(label), (md5(label) || md5(label || '/'))::char(64), null);
  if candidate is not null then
    perform pg_temp.candidate_insert(md5('qanin-case:' || label)::uuid, candidate, 90, '["name_dob"]');
  end if;
  perform pg_temp.declare_side('');
  return opened;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
-- approveNew at a member's desk for an open case: the patient insert, the side declared, the identifier insert and
-- the case's update (each statement as identity-api runs it). Returns the patient's side after its insert
-- statement / after the identifier / the case's status, or the refusal. Kept.
create function pg_temp.approve(n integer, label text, side text) returns text language plpgsql as $$
declare
  registration identity.registration_cases%rowtype;
  new_patient uuid := md5('qanin-patient:' || label)::uuid;
  sealed_after_insert text;
begin
  perform pg_temp.as_member(n);
  select * into registration from identity.registration_cases where id = md5('qanin-case:' || label)::uuid for update;
  if not found then
    return 'no case';
  end if;
  perform pg_temp.patient_insert(new_patient, pg_temp.hid_of(label), registration.first_name,
    registration.last_name, registration.full_name, registration.dob::text, registration.gender);
  sealed_after_insert := pg_temp.side_of(new_patient);
  perform pg_temp.declare_side(side);
  perform pg_temp.identifier_insert(md5('qanin-identifier:' || label)::uuid, new_patient,
    registration.nin_ciphertext, registration.nin_lookup_hmac, registration.nin_key_version,
    '****' || registration.nin_last4, registration.verified_at, registration.verification_provider,
    registration.verification_reference, registration.id);
  update identity.registration_cases
     set status = 'approved_new_identity', resolved_patient_id = new_patient,
         reviewed_by_account_id = pg_temp.uid('e2190100', n), reviewed_by_membership_id = pg_temp.uid('e2190300', n),
         review_reason = 'Checked the person against the NIN record', review_idempotency_key = 'qanin-approve-' || md5(label),
         review_request_sha256 = md5(label || 'approve') || md5('approve' || label),
         row_version = row_version + 1, updated_at = clock_timestamp()
   where id = registration.id;
  perform pg_temp.remember(label, new_patient);
  perform pg_temp.declare_side('');
  return sealed_after_insert || ' / ' || pg_temp.side_of(new_patient) || ' / ' || pg_temp.case_status(registration.id);
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
-- linkExisting at a member's desk: the side declared, the identifier for the candidate, the case's update.
create function pg_temp.link_existing(n integer, label text, candidate uuid, side text) returns text
language plpgsql as $$
declare
  registration identity.registration_cases%rowtype;
begin
  perform pg_temp.as_member(n);
  select * into registration from identity.registration_cases where id = md5('qanin-case:' || label)::uuid for update;
  perform pg_temp.declare_side(side);
  perform pg_temp.identifier_insert(md5('qanin-identifier:' || label)::uuid, candidate,
    registration.nin_ciphertext, registration.nin_lookup_hmac, registration.nin_key_version,
    '****' || registration.nin_last4, registration.verified_at, registration.verification_provider,
    registration.verification_reference, registration.id);
  update identity.registration_cases
     set status = 'linked_existing', resolved_patient_id = candidate,
         reviewed_by_account_id = pg_temp.uid('e2190100', n), reviewed_by_membership_id = pg_temp.uid('e2190300', n),
         review_reason = 'Checked the person against the record', review_idempotency_key = 'qanin-link-' || md5(label),
         review_request_sha256 = md5(label || 'link') || md5('link' || label),
         row_version = row_version + 1, updated_at = clock_timestamp()
   where id = registration.id;
  perform pg_temp.declare_side('');
  return pg_temp.side_of(candidate) || ' / ' || pg_temp.case_status(registration.id);
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
-- 0215's desk registration without a NIN (kept): the patient's side, or the refusal.
create function pg_temp.register_without_nin(n integer, label text, first_name text, last_name text, born date)
returns text language plpgsql as $$
declare
  answer record;
begin
  perform pg_temp.as_member(n);
  select * into answer from identity.register_patient_without_nin(md5('qanin-nonin:' || label)::uuid, first_name,
    last_name, born, 'female', 'no_nin', md5('qanin-phone:' || label) || md5('qanin-phone-two:' || label),
    decode(repeat('11', 40), 'hex'), decode(repeat('22', 60), 'hex'), 'k1', null, 'qanin-nonin-' || md5(label),
    md5(label) || md5(label || '/nonin'), pg_temp.hid_of(label));
  perform pg_temp.remember(label, answer.subject_patient_id);
  return answer.case_status || ' / ' || pg_temp.side_of(answer.subject_patient_id) || ' / members '
    || pg_temp.members_of(answer.subject_patient_id);
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
-- ID-6 at a member's desk: the precheck, the side declared, the link (as identity-api calls them).
create function pg_temp.link_nin(n integer, label text, patient uuid, lookup char(64), side text) returns text
language plpgsql as $$
declare
  decision text;
  outcome text;
begin
  perform pg_temp.as_member(n);
  select precheck.decision into decision
    from identity.patient_nin_link_precheck(patient, lookup, 'qanin-link-' || md5(label),
      (md5(label) || md5(label || '/link'))::char(64)) precheck;
  if decision <> 'eligible' then
    return 'precheck ' || decision;
  end if;
  perform pg_temp.declare_side(side);
  select linked.outcome into outcome
    from identity.link_patient_nin(patient, md5('qanin-link:' || label)::uuid, lookup, decode(repeat('6b', 40), 'hex'),
      'k1', '8901', 'qanin-ref-' || md5(label), true, 'qanin-link-' || md5(label),
      (md5(label) || md5(label || '/link'))::char(64)) linked;
  perform pg_temp.declare_side('');
  return outcome;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
-- 0137's begin as the system: what a check of this lookup is told ('call' or 'stored'). Undone after.
create function pg_temp.begin_check(lookup char(64)) returns text language plpgsql as $$
declare
  decision text;
begin
  begin
    perform pg_temp.as_system();
    select began.decision into decision
      from identity.begin_qoreid_nin_check(lookup, null, false, 'k1', gen_random_uuid(), 60) began;
    raise exception using errcode = 'QN001', message = 'qanin suite: undo';
  exception when sqlstate 'QN001' then
    return decision;
  end;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
-- 0137: an answered record kept under this lookup, as identity-api's guard keeps one (begin, then finish).
create function pg_temp.keep_answer(lookup char(64)) returns text language plpgsql as $$
declare
  attempt uuid := gen_random_uuid();
  decision text;
  recorded boolean;
begin
  perform pg_temp.as_system();
  select began.decision into decision from identity.begin_qoreid_nin_check(lookup, null, false, 'k1', attempt, 60) began;
  select identity.finish_qoreid_nin_check(lookup, attempt, 'record', null, true, decode(repeat('7c', 48), 'hex'), 'k1',
    3600) into recorded;
  return decision || ' / ' || recorded::text;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
-- The sign-up's "already bound" read, as the system.
create function pg_temp.signup_bound(lookup char(64)) returns text language plpgsql as $$
begin
  perform pg_temp.as_system();
  return identity.public_patient_nin_already_bound(lookup)::text;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
-- A patient login's own eligibility for a lookup.
create function pg_temp.eligibility(label text, lookup char(64)) returns text language plpgsql as $$
begin
  perform pg_temp.as_login(label);
  return identity.patient_self_nin_eligibility('patient:' || (select pg_temp.uid('e2190500', login.k)
                                                                  from pg_temp.qn_logins login
                                                                 where login.label = eligibility.label),
    (select pg_temp.uid('e2190600', login.k) from pg_temp.qn_logins login where login.label = eligibility.label),
    lookup);
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
-- A patient login's own NIN bind (identity.bind_my_verified_nin, as qoreid-verification.service.ts calls it, the side
-- declared first unless null): its NIN identifiers on the lookup after the bind, or the refusal. Undone after.
create function pg_temp.nin_rows(patient uuid, lookup char(64)) returns text language sql security definer as $$
  select count(*)::text from identity.patient_identifiers identifier
   where identifier.patient_id = patient and identifier.identifier_type = 'nin' and identifier.lookup_hmac = lookup;
$$;
create function pg_temp.bind_self(label text, lookup char(64), side text) returns text language plpgsql as $$
declare
  login_row record;
  written text;
  profile bytea := decode(repeat('5a', 40), 'hex');
begin
  select * into login_row from pg_temp.qn_logins login where login.label = bind_self.label;
  begin
    perform pg_temp.as_login(label);
    perform pg_temp.declare_side(side);
    perform identity.bind_my_verified_nin('patient:' || pg_temp.uid('e2190500', login_row.k),
      pg_temp.uid('e2190600', login_row.k), gen_random_uuid(), lookup, decode(repeat('4e', 40), 'hex'), 'k1', '0001',
      'qanin-bind-' || login_row.k, profile, encode(public.digest(profile, 'sha256'), 'hex'));
    written := pg_temp.nin_rows(pg_temp.uid('e2190400', 10 + login_row.k), lookup);
    raise exception using errcode = 'QN001', message = 'qanin suite: undo';
  exception when sqlstate 'QN001' then
    return 'bound ' || written;
  end;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
-- A patient login's QoreID quota for its own NIN check, as consumePatientQuota runs it (the side declared first
-- unless null): the rows written for this account, or the refusal. Undone after.
create function pg_temp.patient_quota(label text, side text) returns text language plpgsql as $$
declare
  login_row record;
  written text;
begin
  select * into login_row from pg_temp.qn_logins login where login.label = patient_quota.label;
  begin
    perform pg_temp.as_login(label);
    perform pg_temp.declare_side(side);
    perform platform.consume_qoreid_quota('patient_nin', null, pg_temp.uid('e2190600', login_row.k), null, null);
    written := pg_temp.quota_rows(pg_temp.uid('e2190500', login_row.k), null);
    raise exception using errcode = 'QN001', message = 'qanin suite: undo';
  exception when sqlstate 'QN001' then
    return written;
  end;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
create function pg_temp.quota_rows(account uuid, target uuid) returns text language sql security definer as $$
  select coalesce(string_agg(counter.operation || ':' || counter.scope_type || ':' || counter.bucket_period, ','
                             order by counter.scope_type, counter.bucket_period), 'none')
    from platform.qoreid_quota_counters counter
   where counter.scope_id = account or counter.scope_id = target;
$$;
-- A row G6 or G6q reads, as the owner writes it: 'admitted', or the refusal. Undone after.
create function pg_temp.quota_row(operation text, account uuid, side text default null) returns text
language plpgsql as $$
begin
  begin
    perform pg_temp.declare_side(side);
    insert into platform.qoreid_quota_counters (operation, scope_type, scope_id, bucket_period, bucket_start,
      attempt_count)
    values (operation, 'account', account, 'day', date_trunc('day', clock_timestamp()), 1);
    raise exception using errcode = 'QN001', message = 'qanin suite: undo';
  exception when sqlstate 'QN001' then
    return 'admitted';
  end;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
-- Enrolment at a member's desk (identity.enroll_registered_patient): the patient's side and replayed, or the
-- refusal. Undone after.
create function pg_temp.enrol(n integer, registration uuid) returns text language plpgsql as $$
declare
  answer record;
  outcome text;
begin
  begin
    perform pg_temp.as_member(n);
    select * into answer from identity.enroll_registered_patient(registration,
      (select registration_row.row_version from identity.registration_cases registration_row
        where registration_row.id = registration), 'qanin-enrol@example.invalid', 'The patient asked for an app login',
      'qanin-enrol-' || md5(registration::text), md5(registration::text) || md5(registration::text || '/enrol'));
    outcome := pg_temp.side_of(answer.patient_id) || ' / replayed ' || answer.replayed::text;
    raise exception using errcode = 'QN001', message = 'qanin suite: undo';
  exception when sqlstate 'QN001' then
    return outcome;
  end;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
grant execute on all functions in schema pg_temp to public;

-- 2f. Nothing declared yet on this connection: the setting does not exist (current_setting(..., true) is null, not
-- ''), as on a fresh pooled connection of an Identity that never declares (today's), whose first write is this.
-- The real login RL's own NIN quota (G6q), a real desk's NIN case (N6) and its approval's NIN identifier for a real
-- patient (N5), each statement as identity-api runs it, are admitted, and nothing is declared after them. (No helper
-- has run yet that sets the setting; each one after this leaves it set, if only to ''.) Undone after.
create function pg_temp.never_declared() returns text language plpgsql as $$
declare
  before_side constant text := coalesce(current_setting('hid.nin_lookup_side', true), 'null');
  registration identity.registration_cases%rowtype;
  new_patient constant uuid := md5('qanin-patient:never-declared')::uuid;
  outcome text;
begin
  begin
    -- N6: resolve's case at the real desk.
    perform pg_temp.as_member(1);
    outcome := pg_temp.case_insert(md5('qanin-case:never-declared')::uuid, pg_temp.uid('e2190000', 2),
      pg_temp.uid('e2190100', 1), pg_temp.uid('e2190300', 1), 'pending_new_identity_approval', 'Nana',
      'Neverdeclared', 'Nana Neverdeclared', '1972-02-02', 'female', decode(repeat('5a', 40), 'hex'),
      pg_temp.lookup('V', 'real'), '8901', 'k1', 'qoreid', 'qanin-ref-never-declared', clock_timestamp(),
      'qanin-case-never-declared', (md5('never-declared') || md5('never-declared/'))::char(64), null);
    -- N5: approveNew's patient and NIN identifier at the real desk.
    perform pg_temp.as_member(2);
    select * into registration from identity.registration_cases
     where id = md5('qanin-case:never-declared')::uuid for update;
    perform pg_temp.patient_insert(new_patient, pg_temp.hid_of('never-declared'), registration.first_name,
      registration.last_name, registration.full_name, registration.dob::text, registration.gender);
    perform pg_temp.identifier_insert(md5('qanin-identifier:never-declared')::uuid, new_patient,
      registration.nin_ciphertext, registration.nin_lookup_hmac, registration.nin_key_version,
      '****' || registration.nin_last4, registration.verified_at, registration.verification_provider,
      registration.verification_reference, registration.id);
    outcome := outcome || ' | ' || pg_temp.side_of(new_patient) || ' / nin '
      || pg_temp.nin_rows(new_patient, registration.nin_lookup_hmac);
    -- G6q: RL's own NIN check, as consumePatientQuota runs it.
    perform pg_temp.as_login('RL');
    perform platform.consume_qoreid_quota('patient_nin', null, pg_temp.uid('e2190600', 2), null, null);
    outcome := outcome || ' | ' || pg_temp.quota_rows(pg_temp.uid('e2190500', 2), null) || ' | '
      || coalesce(current_setting('hid.nin_lookup_side', true), 'null');
    raise exception using errcode = 'QN001', message = 'qanin suite: undo';
  exception when sqlstate 'QN001' then
    return before_side || ' | ' || outcome;
  end;
exception when others then
  return before_side || ' | ' || sqlstate || ' ' || sqlerrm;
end
$$;
grant execute on function pg_temp.never_declared() to public;
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('2f nothing ever declared on this connection (the setting is null): a real desk''s NIN case, its approval''s identifier for a real patient and a real login''s own NIN quota are admitted',
  'null | ' || md5('qanin-case:never-declared')::uuid::text || ' | real patient / nin 1 | '
  || 'patient_nin:account:day,patient_nin:account:hour | null',
  pg_temp.never_declared());
reset role;

-- 3. 0219 taken away for this transaction.
select pg_temp.drop0219();
select pg_temp.expect('3a the state before 0219: the three bodies at their before-md5s, no comment, no function or trigger',
  'quota before, enrol before, eligibility before, functions 0, triggers 0 | ' || md5('') || ',' || md5('') || ','
  || md5(''),
  pg_temp.made0219() || ' | ' || (select string_agg(md5(coalesce(obj_description(to_regprocedure(signature), 'pg_proc'),
                                                                 '')), ',')
                                     from unnest(pg_temp.targets()) signature));
-- A QA patient (QN) and a QA registration without a NIN exist before 0219 applies (section 4); 0215's register runs
-- as the desk's runtime when it can take that role.
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('3b 0215''s QA desk registers a QA patient without a NIN (its own member row, once)',
  'approved_new_identity / QA patient / members 1',
  pg_temp.register_without_nin(3, 'QN', 'Nneka', 'Qalinkone', '1985-05-15'));
select pg_temp.expect('3c a real desk registers a real patient without a NIN (RN)',
  'approved_new_identity / real patient / members 0',
  pg_temp.register_without_nin(1, 'RN', 'Rotimi', 'Reallinkone', '1986-06-16'));
reset role;
create function pg_temp.refused(kind text, detail text default null) returns text language sql immutable as $$
  select case kind
    when 'markers' then '55000 0219: 0123, 0137, 0138 and 0215 must be applied first'
    when 'reviewed' then '55000 0219: the schema is not in the reviewed state (a body this file replaces holds its '
                         || 'text or is at its after-md5, or a function or trigger this file creates exists, with '
                         || 'other content than this file leaves); nothing applied'
    when 'functions' then '55000 0219: these functions are not as this file reads or replaces them: ' || detail
                          || '; nothing applied'
    when 'members' then '55000 0219: identity.sealed_qa_members is not as 0123 made it (its columns, keys, row-level '
                        || 'security, owner-only policy, triggers or privileges); nothing applied'
    when 'quota triggers' then '55000 0219: the quota triggers qoreid_quota_counters_sealed_demo and '
                               || 'qoreid_quota_counters_sealed_qa are not 0098''s and 0123''s, enabled; nothing applied'
    when 'qa data' then '55000 0219: the QA tenant already holds NIN data keyed on the real side (' || detail
                        || '); nothing applied; ask the owner'
  end;
$$;
savepoint s3;
-- Half states.
select pg_temp.apply_edits('quota');
:run0219
rollback to savepoint s3;
select pg_temp.expect('3d G6q alone at its after-md5: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.apply_edits('enrol');
:run0219
rollback to savepoint s3;
select pg_temp.expect('3e the enrolment alone at its after-md5: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.apply_edits('enrol', 1);
:run0219
rollback to savepoint s3;
select pg_temp.expect('3f the enrolment with its first edit only: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.apply_edits('eligibility');
:run0219
rollback to savepoint s3;
select pg_temp.expect('3fa the eligibility alone at its after-md5: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
create function identity.patients_sealed_qa_nin_registration() returns trigger language plpgsql as
  $fn$ begin return null; end $fn$;
:run0219
rollback to savepoint s3;
select pg_temp.expect('3g one of 0219''s functions alone (other content): not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
create trigger registration_cases_nin_lookup_side before insert on identity.registration_cases
  for each row execute function identity.validate_registration_case_write();
:run0219
rollback to savepoint s3;
select pg_temp.expect('3h a trigger named as 0219''s alone: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- Markers.
alter table identity.qoreid_nin_checks rename to qanin_suite_renamed;
:run0219
rollback to savepoint s3;
select pg_temp.expect('3i 0137''s table missing: refused', pg_temp.refused('markers'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter table identity.patient_nin_links rename to qanin_suite_renamed;
:run0219
rollback to savepoint s3;
select pg_temp.expect('3j 0138''s table missing: refused', pg_temp.refused('markers'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function('identity.register_patient_without_nin(uuid,text,text,date,text,text,text,bytea,bytea,text,text,text,text,text)',
  'qa_desk', 'qa_dsk', 'g');
:run0219
rollback to savepoint s3;
select pg_temp.expect('3k 0215 not applied (the register body without qa_desk): refused', pg_temp.refused('markers'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter function identity.qoreid_quota_counters_sealed_qa() rename to qanin_suite_renamed;
:run0219
rollback to savepoint s3;
select pg_temp.expect('3l G6q missing: refused', pg_temp.refused('markers'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- Each body, each pinned helper, the settings.
select pg_temp.edit_function((pg_temp.targets())[1], '\mbegin\M', 'begin /* changed */');
:run0219
rollback to savepoint s3;
select pg_temp.expect('3m G6q changed: refused', pg_temp.refused('functions', (pg_temp.targets())[1]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function((pg_temp.targets())[2], '\mbegin\M', 'begin /* changed */');
:run0219
rollback to savepoint s3;
select pg_temp.expect('3n the enrolment changed: refused', pg_temp.refused('functions', (pg_temp.targets())[2]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function((pg_temp.targets())[3], '\mbegin\M', 'begin /* changed */');
:run0219
rollback to savepoint s3;
select pg_temp.expect('3na the eligibility changed: refused', pg_temp.refused('functions', (pg_temp.targets())[3]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function('identity.sealed_qa_account(uuid)', '\mselect\M', 'select /* changed */');
:run0219
rollback to savepoint s3;
select pg_temp.expect('3o identity.sealed_qa_account changed: refused',
  pg_temp.refused('functions', 'identity.sealed_qa_account(uuid)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function('identity.sealed_qa_facility(uuid)', '\mselect\M', 'select /* changed */');
select pg_temp.edit_function('identity.sealed_qa_patient(uuid)', '\mselect\M', 'select /* changed */');
:run0219
rollback to savepoint s3;
select pg_temp.expect('3p identity.sealed_qa_facility and sealed_qa_patient changed: refused',
  pg_temp.refused('functions', 'identity.sealed_qa_facility(uuid), identity.sealed_qa_patient(uuid)'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function('identity.sealed_demo_facility(uuid)', '\mselect\M', 'select /* changed */');
select pg_temp.edit_function('identity.sealed_qa_members_not_demo()', '\mbegin\M', 'begin /* changed */');
:run0219
rollback to savepoint s3;
select pg_temp.expect('3q identity.sealed_demo_facility and the members'' not-demo trigger function changed: refused',
  pg_temp.refused('functions', 'identity.sealed_demo_facility(uuid), identity.sealed_qa_members_not_demo()'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function('platform.current_facility_id()', '\mbegin\M', 'begin /* changed */');
select pg_temp.edit_function('identity.qoreid_quota_counters_sealed_demo()', '\mbegin\M', 'begin /* changed */');
select pg_temp.edit_function('platform.consume_qoreid_quota(text,uuid,uuid,character,character)', '\mbegin\M',
  'begin /* changed */');
:run0219
rollback to savepoint s3;
select pg_temp.expect('3r platform.current_facility_id, G6 and platform.consume_qoreid_quota changed: refused',
  pg_temp.refused('functions', 'platform.current_facility_id(), identity.qoreid_quota_counters_sealed_demo(), '
    || 'platform.consume_qoreid_quota(text,uuid,uuid,character,character)'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter function identity.enroll_registered_patient(uuid, bigint, text, text, text, char) security invoker;
:run0219
rollback to savepoint s3;
select pg_temp.expect('3s the enrolment no longer SECURITY DEFINER: refused',
  pg_temp.refused('functions', (pg_temp.targets())[2]), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter function identity.qoreid_quota_counters_sealed_qa() set search_path = pg_catalog, identity, pg_temp;
:run0219
rollback to savepoint s3;
select pg_temp.expect('3t G6q''s search_path changed: refused', pg_temp.refused('functions', (pg_temp.targets())[1]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.enroll_registered_patient(uuid, bigint, text, text, text, char) to public;
:run0219
rollback to savepoint s3;
select pg_temp.expect('3u the enrolment granted to PUBLIC: refused', pg_temp.refused('functions', (pg_temp.targets())[2]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.enroll_registered_patient(uuid, bigint, text, text, text, char)
  to hid_identity_runtime with grant option;
:run0219
rollback to savepoint s3;
select pg_temp.expect('3v the runtime''s grant on the enrolment made WITH GRANT OPTION: refused',
  pg_temp.refused('functions', (pg_temp.targets())[2]), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.qoreid_quota_counters_sealed_qa() to hid_identity_runtime;
:run0219
rollback to savepoint s3;
select pg_temp.expect('3w G6q granted to a runtime: refused', pg_temp.refused('functions', (pg_temp.targets())[1]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- A fresh build applies every file before runtime-grants.sql, while the runtime roles already exist in the
-- cluster: the enrolment and the eligibility then hold no grant at all. 0219 accepts that state, and only that
-- one besides runtime-grants.sql's own grants.
revoke execute on function identity.enroll_registered_patient(uuid, bigint, text, text, text, char)
  from hid_identity_runtime;
revoke execute on function identity.patient_self_nin_eligibility(text, uuid, char)
  from hid_identity_runtime, hid_schema_test_runtime;
:run0219
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0219() as fresh_answer \gset
rollback to savepoint s3;
select pg_temp.expect('3wa the enrolment and the eligibility with no grant (a fresh build, before runtime-grants.sql): applies',
  'applied | quota after, enrol after, eligibility after, functions 3, triggers 3', :'fresh_answer');
revoke execute on function identity.patient_self_nin_eligibility(text, uuid, char) from hid_schema_test_runtime;
:run0219
rollback to savepoint s3;
select pg_temp.expect('3wb the eligibility granted to the Identity runtime alone (neither runtime-grants.sql''s grants nor none): refused',
  pg_temp.refused('functions', (pg_temp.targets())[3]), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- The members table and the two quota triggers.
alter table identity.sealed_qa_members force row level security;
:run0219
rollback to savepoint s3;
select pg_temp.expect('3x the members table''s row-level security forced: refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter table identity.sealed_qa_members disable trigger sealed_qa_members_not_demo;
:run0219
rollback to savepoint s3;
select pg_temp.expect('3y the members'' not-demo trigger disabled: refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter table platform.qoreid_quota_counters disable trigger qoreid_quota_counters_sealed_qa;
:run0219
rollback to savepoint s3;
select pg_temp.expect('3z G6q''s trigger disabled: refused', pg_temp.refused('quota triggers'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
drop trigger qoreid_quota_counters_sealed_demo on platform.qoreid_quota_counters;
:run0219
rollback to savepoint s3;
select pg_temp.expect('3za G6''s trigger dropped: refused', pg_temp.refused('quota triggers'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- 1d: NIN data of the QA tenant keyed on the real side (owner SQL standing in for rows no path can write today).
-- A real case at R1 with a lookup (no seal: before 0219), and a QA patient's NIN identifier on it.
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.open_case(1, 'r1-case-for-qa', pg_temp.lookup('Z1', 'real'), null, 'Remi', 'Realpatient', '1970-07-07')
  as opened \gset
reset role;
select pg_temp.expect('3zb a real desk''s NIN case (the fixture''s)', md5('qanin-case:r1-case-for-qa')::uuid::text,
  :'opened');
insert into identity.patient_identifiers (id, patient_id, identifier_type, value_ciphertext, lookup_hmac,
  encryption_key_version, display_hint, verified, verified_at, verification_provider, verification_reference,
  registration_case_id)
values (gen_random_uuid(), pg_temp.patient_of('QC'), 'nin', decode(repeat('5a', 40), 'hex'),
  pg_temp.lookup('Z1', 'real'), 'k1', '****8901', true, clock_timestamp(), 'qoreid', 'qanin-ref-z1',
  md5('qanin-case:r1-case-for-qa')::uuid);
:run0219
rollback to savepoint s3;
select pg_temp.expect('3zc a QA patient holds a NIN identifier: refused',
  pg_temp.refused('qa data', 'a NIN identifier of a sealed QA patient'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.open_case(3, 'q1-case-before', pg_temp.lookup('Z2', 'real'), null, 'Chika', 'Qacandidate', '1980-08-08')
  as opened \gset
reset role;
:run0219
rollback to savepoint s3;
select pg_temp.expect('3zd a NIN case at a QA facility: refused',
  md5('qanin-case:q1-case-before')::uuid::text || ' | ' || pg_temp.refused('qa data', 'a NIN registration case at a QA facility'),
  :'opened' || ' | ' || pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- The link read has two branches, each held alone: a QA patient's link at a real facility, and a real patient's
-- link at a QA facility.
insert into identity.patient_nin_links (id, patient_id, facility_id, membership_id, actor_account_id, nin_lookup_hmac,
  encryption_key_version, provider, provider_reference, qoreid_called, idempotency_key, request_sha256, correlation_id)
values (gen_random_uuid(), pg_temp.patient_of('QN'), pg_temp.uid('e2190000', 2), pg_temp.uid('e2190300', 1),
  pg_temp.uid('e2190100', 1), pg_temp.lookup('Z3', 'real'), 'k1', 'qoreid', 'qanin-ref-z3', true, 'qanin-link-z3',
  pg_temp.lookup('Z3', 'sha'), 'qanin-suite-link-z3');
:run0219
rollback to savepoint s3;
select pg_temp.expect('3ze a NIN link of a QA patient at a real facility: refused',
  pg_temp.refused('qa data', 'a NIN link of a QA patient or at a QA facility'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
insert into identity.patient_nin_links (id, patient_id, facility_id, membership_id, actor_account_id, nin_lookup_hmac,
  encryption_key_version, provider, provider_reference, qoreid_called, idempotency_key, request_sha256, correlation_id)
values (gen_random_uuid(), pg_temp.patient_of('RN'), pg_temp.uid('e2190000', 22), pg_temp.uid('e2190300', 3),
  pg_temp.uid('e2190100', 3), pg_temp.lookup('Z5', 'real'), 'k1', 'qoreid', 'qanin-ref-z5', true, 'qanin-link-z5',
  pg_temp.lookup('Z5', 'sha'), 'qanin-suite-link-z5');
:run0219
rollback to savepoint s3;
select pg_temp.expect('3zea a NIN link of a real patient at a QA facility: refused',
  pg_temp.refused('qa data', 'a NIN link of a QA patient or at a QA facility'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
insert into identity.verification_evidence (subject_type, patient_id, verification_type, provider, provider_reference,
  result, verified_at, correlation_id, actor_account_id)
values ('patient', pg_temp.patient_of('QL'), 'nin', 'qoreid', 'qanin-ref-z4', 'verified', clock_timestamp(),
  'qanin-suite-evidence-z4', pg_temp.uid('e2190500', 1));
:run0219
rollback to savepoint s3;
select pg_temp.expect('3zf verified NIN evidence of a QA patient: refused',
  pg_temp.refused('qa data', 'verified NIN evidence of a QA patient'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- Another owner, and an applier that neither owns nor inherits the owner (roles the migrator cannot act as: the
-- superuser pass only).
\if :qn_superuser
select pg_get_userbyid(relowner) as qn_owner from pg_class where oid = 'identity.patients'::regclass \gset
alter table identity.patient_identifiers owner to hid_identity_runtime;
:run0219
rollback to savepoint s3;
select pg_temp.expect('3zg identity.patient_identifiers owned by another role: refused (42501)',
  format('42501 0219: these are not owned by %s, the owner of identity.patients: identity.patient_identifiers',
    :'qn_owner'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter function identity.enroll_registered_patient(uuid, bigint, text, text, text, char) owner to hid_identity_runtime;
:run0219
rollback to savepoint s3;
select pg_temp.expect('3zh the enrolment owned by another role: refused (42501)',
  format('42501 0219: these are not owned by %s, the owner of identity.patients: %s', :'qn_owner',
    (pg_temp.targets())[2]), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
set local role hid_identity_api_runtime;
:run0219
reset role;
rollback to savepoint s3;
select pg_temp.expect('3zi an applier that neither owns nor inherits the owner: refused (42501)',
  format('42501 0219: hid_identity_api_runtime must own, or inherit from, %s', :'qn_owner'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
\else
\echo 'qanin suite: not a superuser: 3zg-3zi (another owner, another applier) are skipped'
\endif
select pg_temp.expect('3zj nothing of 0219 is left after the refusals', 'quota before, enrol before, eligibility before, functions 0, triggers 0',
  pg_temp.made0219());

-- 4. 0219 on the before bodies (a QA patient and a QA registration without a NIN in place), measuring the locks on
-- tables (an index read takes its own lock, by plan).
create temporary table qn_locks (label text, table_name text, mode text);
create function pg_temp.record_locks(label text) returns void language sql as $$
  insert into qn_locks
  select label, namespace.nspname || '.' || relation.relname, held.mode
    from pg_locks held
    join pg_class relation on relation.oid = held.relation
    join pg_namespace namespace on namespace.oid = relation.relnamespace
   where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
     and relation.relkind in ('r', 'p')
     and namespace.nspname not in ('pg_catalog', 'information_schema')
     and namespace.nspname not like 'pg_temp%' and namespace.nspname not like 'pg_toast%';
$$;
select pg_temp.record_locks('before');
:run0219
select pg_temp.record_locks('after');
select pg_temp.expect('4a 0219 applies', 'applied | quota after, enrol after, eligibility after, functions 3, triggers 3',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0219());
-- The fixtures above already hold some of these tables' weaker locks in this transaction (a lock held twice is one
-- pg_locks row), so here: every lock the header lists is held after the run, and the run added no lock on any other
-- table or in any other mode. That each listed lock is 0219's own is measured in 2e, from a transaction holding none.
create temporary table qn_listed_locks (table_name text, mode text);
insert into qn_listed_locks values
  ('identity.patients', 'ShareRowExclusiveLock'), ('identity.patient_identifiers', 'ShareRowExclusiveLock'),
  ('identity.registration_cases', 'ShareRowExclusiveLock'), ('identity.sealed_qa_members', 'AccessShareLock'),
  ('identity.patient_nin_links', 'AccessShareLock'), ('identity.verification_evidence', 'AccessShareLock'),
  ('platform.qoreid_quota_counters', 'AccessShareLock'),
  -- the step 1d reads of the two tables it also holds in SHARE ROW EXCLUSIVE mode
  ('identity.patient_identifiers', 'AccessShareLock'), ('identity.registration_cases', 'AccessShareLock');
select pg_temp.expect('4b 0219''s locks on tables, in a transaction that wrote the fixtures: the header''s list held, nothing else added',
  'identity.patient_identifiers AccessShareLock, identity.patient_identifiers ShareRowExclusiveLock, '
  || 'identity.patient_nin_links AccessShareLock, identity.patients ShareRowExclusiveLock, '
  || 'identity.registration_cases AccessShareLock, identity.registration_cases ShareRowExclusiveLock, '
  || 'identity.sealed_qa_members AccessShareLock, identity.verification_evidence AccessShareLock, '
  || 'platform.qoreid_quota_counters AccessShareLock | added nothing else',
  (select coalesce(string_agg(held.table_name || ' ' || held.mode, ', ' order by held.table_name, held.mode), '')
     from (select table_name, mode from qn_locks where label = 'after'
           intersect select table_name, mode from qn_listed_locks) held)
  || ' | ' || (select coalesce('added ' || string_agg(added.table_name || ' ' || added.mode, ', '
                                                      order by added.table_name, added.mode), 'added nothing else')
                 from (select table_name, mode from qn_locks where label = 'after'
                       except select table_name, mode from qn_locks where label = 'before'
                       except select table_name, mode from qn_listed_locks) added));
select pg_temp.expect('4c the bodies, settings, comments and triggers are exactly what the runner left; the members table unchanged',
  :'bodies_applied' || '|' || :'settings_applied' || '|' || :'comments_applied' || '|' || :'triggers_applied' || '|'
  || :'members_applied',
  pg_temp.bodies() || '|' || pg_temp.settings() || '|' || pg_temp.comments() || '|' || pg_temp.triggers() || '|'
  || pg_temp.members_table());
:run0219
select pg_temp.expect('4d a second run: already applied', '55000 0219: already applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- Near-complete states: everything 0219 leaves but one piece is not "already applied".
savepoint s4;
alter table identity.patient_identifiers disable trigger patient_identifiers_nin_lookup_side;
:run0219
rollback to savepoint s4;
select pg_temp.expect('4e all of 0219 with N5''s trigger disabled: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
comment on function identity.patients_sealed_qa_nin_registration() is 'Changed.';
:run0219
rollback to savepoint s4;
select pg_temp.expect('4f all of 0219 but N4''s comment: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.registration_cases_nin_lookup_side() to public;
:run0219
rollback to savepoint s4;
select pg_temp.expect('4g all of 0219 with N6''s function granted to PUBLIC: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
comment on function identity.enroll_registered_patient(uuid, bigint, text, text, text, char) is null;
:run0219
rollback to savepoint s4;
select pg_temp.expect('4h all of 0219 but the enrolment''s comment: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.patient_self_nin_eligibility(text, uuid, char) to hid_ehr_runtime;
:run0219
rollback to savepoint s4;
select pg_temp.expect('4i all of 0219 with the eligibility granted to another runtime: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));

-- 5. Behaviour.
-- 5a. G6q: the QoreID quota.
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5a a QA login''s own NIN check with the QA side declared: charged, hour and day rows',
  'patient_nin:account:day,patient_nin:account:hour', pg_temp.patient_quota('QL', 'sealed_qa'));
select pg_temp.expect('5b a QA login with no side declared (an older Identity), or the real side: refused before QoreID',
  '42501 QOREID_QUOTA_SIDE_MISMATCH | 42501 QOREID_QUOTA_SIDE_MISMATCH',
  pg_temp.patient_quota('QL', null) || ' | ' || pg_temp.patient_quota('QL', 'real'));
select pg_temp.expect('5c a real login: charged with nothing declared (as today) or the real side; refused when it declares the QA side',
  'patient_nin:account:day,patient_nin:account:hour | patient_nin:account:day,patient_nin:account:hour | 42501 QOREID_QUOTA_SIDE_MISMATCH',
  pg_temp.patient_quota('RL', null) || ' | ' || pg_temp.patient_quota('RL', 'real') || ' | '
  || pg_temp.patient_quota('RL', 'sealed_qa'));
select pg_temp.expect('5d a QA patient whose login is not sealed, with the QA side Identity takes from the patient: refused (never charged); a demo login: refused (G6)',
  '42501 QOREID_QUOTA_SIDE_MISMATCH | 42501 QOREID_QUOTA_PERMISSION_DENIED',
  pg_temp.patient_quota('QU', 'sealed_qa') || ' | ' || pg_temp.patient_quota('DL', 'sealed_qa'));
select pg_temp.expect('5da a login a QA outreach group made for somebody: no paid check, whichever side is declared',
  '42501 QOREID_QUOTA_PERMISSION_DENIED | 42501 QOREID_QUOTA_SIDE_MISMATCH | 42501 QOREID_QUOTA_SIDE_MISMATCH',
  pg_temp.patient_quota('QO', 'sealed_qa') || ' | ' || pg_temp.patient_quota('QO', null) || ' | '
  || pg_temp.patient_quota('QO', 'real'));
-- The QA administrator's CAC check at QA Hospital's stand-in (Q1): its account and target rows.
create function pg_temp.cac_quota(n integer) returns text language plpgsql as $$
declare
  organization constant uuid := (select facility.organization from pg_temp.qn_facilities facility
                                   join pg_temp.qn_members member on member.facility_label = facility.label
                                  where member.n = cac_quota.n);
  written text;
begin
  begin
    perform pg_temp.as_member(n);
    perform platform.consume_qoreid_quota('existing_cac', organization, null, null, null);
    written := pg_temp.quota_rows(pg_temp.uid('e2190100', n), organization);
    raise exception using errcode = 'QN001', message = 'qanin suite: undo';
  exception when sqlstate 'QN001' then
    return written;
  end;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
grant execute on function pg_temp.cac_quota(integer) to public;
select pg_temp.expect('5e the QA administrator''s CAC check: charged (account hour and day, organisation day); the demo one refused',
  'existing_cac:account:day,existing_cac:account:hour,existing_cac:target:day | 42501 QOREID_QUOTA_PERMISSION_DENIED',
  pg_temp.cac_quota(4) || ' | ' || pg_temp.cac_quota(6));
reset role;
select pg_temp.expect('5f a QA account''s other operations stay refused (owner SQL); existing_cac and a declared patient_nin row are admitted',
  '42501 QOREID_QUOTA_PERMISSION_DENIED | 42501 QOREID_QUOTA_PERMISSION_DENIED | admitted | admitted | 42501 QOREID_QUOTA_SIDE_MISMATCH',
  pg_temp.quota_row('application_cac', pg_temp.uid('e2190100', 4)) || ' | '
  || pg_temp.quota_row('connection_test', pg_temp.uid('e2190100', 4)) || ' | '
  || pg_temp.quota_row('existing_cac', pg_temp.uid('e2190100', 4)) || ' | '
  || pg_temp.quota_row('patient_nin', pg_temp.uid('e2190500', 1), 'sealed_qa') || ' | '
  || pg_temp.quota_row('patient_nin', pg_temp.uid('e2190500', 1)));
select pg_temp.expect('5g a demo account is refused every operation (G6), whatever side is declared',
  '42501 QOREID_QUOTA_PERMISSION_DENIED | 42501 QOREID_QUOTA_PERMISSION_DENIED | 42501 QOREID_QUOTA_PERMISSION_DENIED | 42501 QOREID_QUOTA_PERMISSION_DENIED',
  pg_temp.quota_row('existing_cac', pg_temp.uid('e2190100', 6)) || ' | '
  || pg_temp.quota_row('patient_nin', pg_temp.uid('e2190500', 3)) || ' | '
  || pg_temp.quota_row('patient_nin', pg_temp.uid('e2190500', 3), 'sealed_qa') || ' | '
  || pg_temp.quota_row('connection_test', pg_temp.uid('e2190100', 5)));
select pg_temp.expect('5h a real account''s rows are admitted as before 0219 (CAC; NIN with nothing declared)',
  'admitted | admitted', pg_temp.quota_row('existing_cac', pg_temp.uid('e2190100', 2)) || ' | '
  || pg_temp.quota_row('patient_nin', pg_temp.uid('e2190500', 2)));

-- 5i. The mirror first (real to QA): with a real holder of real(X), a real case open on real(Y) and a real answer
-- kept under real(X), every QA path on QA(X) and QA(Y) answers as if X and Y were new. Undone after.
savepoint mirror;
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5i the real side: a real desk''s case on real(X), approved with nothing declared (an older Identity''s write)',
  md5('qanin-case:real-x')::uuid::text || ' | real patient / real patient / approved_new_identity',
  pg_temp.open_case(1, 'real-x', pg_temp.lookup('X', 'real'), null, 'Tola', 'Realholder', '1975-05-05') || ' | '
  || pg_temp.approve(2, 'real-x', null));
select pg_temp.expect('5j the real side: a real desk''s case open on real(Y), declaring the real side',
  md5('qanin-case:real-y')::uuid::text,
  pg_temp.open_case(1, 'real-y', pg_temp.lookup('Y', 'real'), 'real', 'Uche', 'Realopen', '1976-06-06'));
reset role;
select pg_temp.expect('5k the real side: an answer kept under real(X)', 'call / true',
  pg_temp.keep_answer(pg_temp.lookup('X', 'real')));
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5l at QA: a case on QA(Y) opens (no "in progress"), and QA(X) is checked afresh (call)',
  md5('qanin-case:qa-y-mirror')::uuid::text || ' | call',
  pg_temp.open_case(3, 'qa-y-mirror', pg_temp.lookup('Y', 'sealed_qa'), 'sealed_qa', 'Vera', 'Qaopen', '1977-07-07')
  || ' | ' || pg_temp.begin_check(pg_temp.lookup('X', 'sealed_qa')));
savepoint mirror_link;
select pg_temp.expect('5m at QA: ID-6 links QA(X) to QN (no "on another record")', 'nin_linked',
  pg_temp.link_nin(3, 'qa-x-link-mirror', pg_temp.patient_of('QN'), pg_temp.lookup('X', 'sealed_qa'), 'sealed_qa'));
rollback to savepoint mirror_link;
select pg_temp.expect('5n at QA: a case on QA(X) approved binds QA(X) (no NIN_ALREADY_LINKED); the patient is sealed by the end of its insert',
  md5('qanin-case:qa-x-mirror')::uuid::text || ' | QA patient / QA patient / approved_new_identity',
  pg_temp.open_case(3, 'qa-x-mirror', pg_temp.lookup('X', 'sealed_qa'), 'sealed_qa', 'Wale', 'Qaholder', '1978-08-08')
  || ' | ' || pg_temp.approve(4, 'qa-x-mirror', 'sealed_qa'));
\if :qn_as_runtime
select pg_temp.as_member(3);
select pg_temp.expect('5o at QA, the desk''s holder read (row-level security): no holder for real(X); its own for QA(X)',
  '0 | 1', (select count(*)::text from pg_temp.holder_read(pg_temp.lookup('X', 'real'))) || ' | '
  || (select count(*)::text from pg_temp.holder_read(pg_temp.lookup('X', 'sealed_qa'))));
\else
\echo 'qanin suite: not Identity''s runtime: 5o (the holder read under row-level security) is skipped'
\endif
reset role;
rollback to savepoint mirror;

-- 5p. A QA desk on the QA side, kept for the rest: a case on QA(X) approved (the patient QX is a sealed QA patient by
-- the end of its insert statement, the identifier passes the desk's row-level security and N5, the case resolves);
-- a case left open on QA(Y); an answer kept under QA(X).
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5p a QA desk''s case on QA(X), the QA side declared', md5('qanin-case:QX')::uuid::text,
  pg_temp.open_case(3, 'QX', pg_temp.lookup('X', 'sealed_qa'), 'sealed_qa', 'Xola', 'Qaholder', '1979-09-09'));
select pg_temp.expect('5q its approval: sealed after the patient insert, the identifier written, the case resolved',
  'QA patient / QA patient / approved_new_identity', pg_temp.approve(4, 'QX', 'sealed_qa'));
select pg_temp.expect('5r a QA case left open on QA(Y)', md5('qanin-case:QY')::uuid::text,
  pg_temp.open_case(3, 'QY', pg_temp.lookup('Y', 'sealed_qa'), 'sealed_qa', 'Yemi', 'Qaopen', '1981-01-11'));
reset role;
select pg_temp.expect('5s an answer kept under QA(X)', 'call / true', pg_temp.keep_answer(pg_temp.lookup('X', 'sealed_qa')));
-- QA to real: each real path on real(X) and real(Y) answers as if X and Y were new. Each undone.
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
savepoint leak;
select pg_temp.expect('5t at a real desk: a case on real(Y) opens (no NIN_REGISTRATION_IN_PROGRESS)',
  md5('qanin-case:real-y-open')::uuid::text,
  pg_temp.open_case(1, 'real-y-open', pg_temp.lookup('Y', 'real'), null, 'Zara', 'Realopen', '1982-02-12'));
rollback to savepoint leak;
select pg_temp.expect('5u at a real desk: real(X) approved onto a real patient (no patient_identifiers_lookup_uq)',
  md5('qanin-case:real-x-bind')::uuid::text || ' | real patient / real patient / approved_new_identity',
  pg_temp.open_case(1, 'real-x-bind', pg_temp.lookup('X', 'real'), null, 'Ayo', 'Realbind', '1983-03-13') || ' | '
  || pg_temp.approve(2, 'real-x-bind', null));
rollback to savepoint leak;
select pg_temp.expect('5v at a real desk: ID-6 links real(X) to RN (nin_linked, not on_another_record)', 'nin_linked',
  pg_temp.link_nin(1, 'real-x-link', pg_temp.patient_of('RN'), pg_temp.lookup('X', 'real'), null));
rollback to savepoint leak;
reset role;
select pg_temp.expect('5w 0137 checks real(X) afresh (call, not stored); the sign-up''s bound read is false for real(X)',
  'call | false', pg_temp.begin_check(pg_temp.lookup('X', 'real')) || ' | ' || pg_temp.signup_bound(pg_temp.lookup('X', 'real')));
select pg_temp.expect('5x and both still answer for the QA side''s own lookups (stored; bound)',
  'stored | true', pg_temp.begin_check(pg_temp.lookup('X', 'sealed_qa')) || ' | '
  || pg_temp.signup_bound(pg_temp.lookup('X', 'sealed_qa')));
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5y a real login''s own eligibility for real(X) is not denied by the QA holder', 'legacy_unbound',
  pg_temp.eligibility('RL', pg_temp.lookup('X', 'real')));
\if :qn_as_runtime
select pg_temp.as_member(1);
select pg_temp.expect('5z at a real desk, the holder read (row-level security) finds no holder, even given QA(X)',
  '0 | 0', (select count(*)::text from pg_temp.holder_read(pg_temp.lookup('X', 'sealed_qa'))) || ' | '
  || (select count(*)::text from pg_temp.holder_read(pg_temp.lookup('X', 'real'))));
\else
\echo 'qanin suite: not Identity''s runtime: 5z (the holder read under row-level security) is skipped'
\endif

-- 5za. The QA desk's other writes on the QA side: a review link to a QA candidate and an ID-6 link.
select pg_temp.expect('5za a QA case for review with QC as its candidate, linked by the approver, the QA side declared',
  md5('qanin-case:QR')::uuid::text || ' | QA patient / linked_existing',
  pg_temp.open_case(3, 'QR', pg_temp.lookup('R', 'sealed_qa'), 'sealed_qa', 'Chika', 'Qacandidate', '1980-08-08',
    'review_required', pg_temp.patient_of('QC')) || ' | '
  || pg_temp.link_existing(4, 'QR', pg_temp.patient_of('QC'), 'sealed_qa'));
select pg_temp.expect('5zb ID-6 at a QA desk: with nothing declared (an older Identity) refused and nothing linked; on the QA side QN''s NIN is linked',
  '42501 NIN_LOOKUP_SIDE_MISMATCH | nin_linked',
  pg_temp.link_nin(3, 'QN-link-undeclared', pg_temp.patient_of('QN'), pg_temp.lookup('N', 'sealed_qa'), null) || ' | '
  || pg_temp.link_nin(3, 'QN-link', pg_temp.patient_of('QN'), pg_temp.lookup('N', 'sealed_qa'), 'sealed_qa'));

-- 5zc. N5 and N6: a write keyed on the other side is refused, nothing written; an undeclared real write passes.
-- (Made by the applier, so it reads every patient whatever desk context is set.)
reset role;
create function pg_temp.patient_exists(patient uuid) returns text language sql security definer as $$
  select case when exists (select 1 from identity.patients where id = patient) then 'patient' else 'no patient' end
         || ' / members ' || pg_temp.members_of(patient);
$$;
grant execute on function pg_temp.patient_exists(uuid) to public;
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
savepoint sides;
select pg_temp.expect('5zc a QA desk''s case with nothing declared, or the real side: refused, no case',
  '42501 NIN_LOOKUP_SIDE_MISMATCH | 42501 NIN_LOOKUP_SIDE_MISMATCH | no case | no case',
  pg_temp.open_case(3, 'qa-undeclared', pg_temp.lookup('U1', 'sealed_qa'), null, 'Ugo', 'Qaundeclared', '1984-04-14')
  || ' | ' || pg_temp.open_case(3, 'qa-real', pg_temp.lookup('U2', 'sealed_qa'), 'real', 'Ugo', 'Qareal', '1984-04-14')
  || ' | ' || pg_temp.case_status(md5('qanin-case:qa-undeclared')::uuid) || ' | '
  || pg_temp.case_status(md5('qanin-case:qa-real')::uuid));
select pg_temp.expect('5zd a real desk''s case declaring the QA side: refused; with nothing declared, or the real side, it opens',
  '42501 NIN_LOOKUP_SIDE_MISMATCH | ' || md5('qanin-case:real-undeclared')::uuid::text || ' | '
  || md5('qanin-case:real-real')::uuid::text,
  pg_temp.open_case(1, 'real-qa', pg_temp.lookup('U3', 'real'), 'sealed_qa', 'Uju', 'Realqa', '1985-05-15') || ' | '
  || pg_temp.open_case(1, 'real-undeclared', pg_temp.lookup('U4', 'real'), null, 'Uju', 'Realundeclared', '1985-05-15')
  || ' | ' || pg_temp.open_case(1, 'real-real', pg_temp.lookup('U5', 'real'), 'real', 'Uju', 'Realreal', '1985-05-15'));
select pg_temp.expect('5ze a QA approval writing its identifier with nothing declared, or the real side: refused, no patient or member left',
  md5('qanin-case:qa-approve')::uuid::text || ' | 42501 NIN_LOOKUP_SIDE_MISMATCH | 42501 NIN_LOOKUP_SIDE_MISMATCH | no patient / members 0',
  pg_temp.open_case(3, 'qa-approve', pg_temp.lookup('U6', 'sealed_qa'), 'sealed_qa', 'Ufe', 'Qaapprove', '1986-06-16')
  || ' | ' || pg_temp.approve(4, 'qa-approve', null) || ' | ' || pg_temp.approve(4, 'qa-approve', 'real') || ' | '
  || pg_temp.patient_exists(md5('qanin-patient:qa-approve')::uuid));
select pg_temp.expect('5zf a real approval declaring the QA side: refused, no patient left',
  md5('qanin-case:real-approve')::uuid::text || ' | 42501 NIN_LOOKUP_SIDE_MISMATCH | no patient / members 0',
  pg_temp.open_case(1, 'real-approve', pg_temp.lookup('U7', 'real'), null, 'Uzo', 'Realapprove', '1987-07-17')
  || ' | ' || pg_temp.approve(2, 'real-approve', 'sealed_qa') || ' | '
  || pg_temp.patient_exists(md5('qanin-patient:real-approve')::uuid));
select pg_temp.expect('5zg ID-6 at a real desk declaring the QA side: refused, nothing linked',
  '42501 NIN_LOOKUP_SIDE_MISMATCH', pg_temp.link_nin(1, 'RN-link-qa', pg_temp.patient_of('RN'),
    pg_temp.lookup('U8', 'real'), 'sealed_qa'));
reset role;
-- A Health ID identifier and a registration without a NIN fire neither trigger, at either kind of desk.
with written as (insert into identity.patient_identifiers (id, patient_id, identifier_type, public_value)
                 values (gen_random_uuid(), pg_temp.patient_of('QC'), 'hid_code', pg_temp.hid_of('QC'))
                 returning 1)
select pg_temp.expect('5zh a QA patient''s Health ID identifier (owner SQL, nothing declared) is written',
  '1', (select count(*)::text from written));
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5zi registrations without a NIN after 0219: QA (0215''s own member row, once) and real, nothing declared',
  'approved_new_identity / QA patient / members 1 | approved_new_identity / real patient / members 0',
  pg_temp.register_without_nin(3, 'QN2', 'Nkem', 'Qalinktwo', '1988-08-18') || ' | '
  || pg_temp.register_without_nin(1, 'RN2', 'Rasaq', 'Reallinktwo', '1989-09-19'));
reset role;
rollback to savepoint sides;
-- (The savepoint was made as Identity's runtime role: back to the applier.)
reset role;

-- 5zj. N4: the demo facility, a failed insert, and ON CONFLICT DO NOTHING.
create function pg_temp.demo_nin_patient() returns text language plpgsql as $$
begin
  perform pg_temp.as_member(6);
  insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system)
  values (md5('qanin-demo-patient')::uuid, pg_temp.hid_of('demo-nin'), 'Dami', 'Demonin', 'Dami Demonin',
          '1987-07-17', 'female', 'active', 'hid-nin-registration');
  return 'inserted';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
select pg_temp.expect('5zj a NIN registration''s patient at the demo facility (owner SQL): refused, nothing written',
  '42501 NIN_REGISTRATION_SEALED_FACILITY | no patient / members 0',
  pg_temp.demo_nin_patient() || ' | ' || pg_temp.patient_exists(md5('qanin-demo-patient')::uuid));
-- The insert approveNew makes, with the patient's id or Health ID already taken: fails, or with ON CONFLICT DO
-- NOTHING writes nothing; either way no member row, and the real patient stays real and visible to a real desk.
create function pg_temp.taken_insert(n integer, label text, patient uuid, hid text, skip_conflict boolean)
returns text language plpgsql as $$
declare
  registration identity.registration_cases%rowtype;
  written integer;
begin
  perform pg_temp.as_member(n);
  select * into registration from identity.registration_cases where id = md5('qanin-case:' || label)::uuid;
  if skip_conflict then
    insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system)
    values (patient, hid, registration.first_name, registration.last_name, registration.full_name, registration.dob,
            registration.gender, 'active', 'hid-nin-registration')
    on conflict do nothing;
    get diagnostics written = row_count;
    return written || ' rows';
  end if;
  perform pg_temp.patient_insert(patient, hid, registration.first_name, registration.last_name, registration.full_name,
    registration.dob::text, registration.gender);
  return 'inserted';
exception when others then
  return sqlstate;
end
$$;
grant execute on function pg_temp.taken_insert(integer, text, uuid, text, boolean) to public;
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5zk a pending QA case for the taken-insert cases', md5('qanin-case:qa-taken')::uuid::text,
  pg_temp.open_case(3, 'qa-taken', pg_temp.lookup('T', 'sealed_qa'), 'sealed_qa', 'Kemi', 'Qataken', '1990-10-10'));
select pg_temp.expect('5zl the patient insert with a Health ID already held: fails (23505), no member row for its id',
  '23505 | no patient / members 0',
  pg_temp.taken_insert(4, 'qa-taken', md5('qanin-taken-one')::uuid, pg_temp.hid_of('QX'), false) || ' | '
  || pg_temp.patient_exists(md5('qanin-taken-one')::uuid));
select pg_temp.expect('5zm ON CONFLICT DO NOTHING with a real patient''s id: 0 rows, the real patient not sealed',
  '0 rows | real patient | patient / members 0',
  pg_temp.taken_insert(4, 'qa-taken', pg_temp.patient_of('RP'), pg_temp.hid_of('qa-taken'), true) || ' | '
  || pg_temp.side_of(pg_temp.patient_of('RP')) || ' | ' || pg_temp.patient_exists(pg_temp.patient_of('RP')));
select pg_temp.expect('5zn ON CONFLICT DO NOTHING with a new id and a Health ID already held: 0 rows, no member row',
  '0 rows | no patient / members 0',
  pg_temp.taken_insert(4, 'qa-taken', md5('qanin-taken-two')::uuid, pg_temp.hid_of('QX'), true) || ' | '
  || pg_temp.patient_exists(md5('qanin-taken-two')::uuid));
\if :qn_as_runtime
select pg_temp.as_member(1);
select pg_temp.expect('5zo the real patient is still read by a real desk''s registration read', '1',
  (select count(*)::text from identity.patients where id = pg_temp.patient_of('RP')));
\else
\echo 'qanin suite: not Identity''s runtime: 5zo (the registration read under row-level security) is skipped'
\endif

-- 5zp. N3: no app login at a QA facility, nor for a QA patient at a real desk.
select pg_temp.expect('5zp enrolment at a QA facility (QX''s resolved case): refused',
  '42501 PATIENT_ENROLLMENT_SEALED_FACILITY', pg_temp.enrol(4, md5('qanin-case:QX')::uuid));
-- QX is a QA patient, so the patient refusal would refuse 5zp too; only the QA-facility refusal comes before the
-- input is checked and the case is read.
select pg_temp.expect('5zpa enrolment by QA Hospital''s approver of a case its desk does not have (no version): refused at the QA facility before the input or the case',
  '42501 PATIENT_ENROLLMENT_SEALED_FACILITY', pg_temp.enrol(4, md5('qanin-case:no-such-case')::uuid));
savepoint enrolment;
select pg_temp.expect('5zq a real desk''s case approved onto a real patient (the fixture)',
  md5('qanin-case:real-enrol')::uuid::text || ' | real patient / real patient / approved_new_identity',
  pg_temp.open_case(1, 'real-enrol', pg_temp.lookup('E', 'real'), null, 'Bisi', 'Realenrol', '1991-11-11') || ' | '
  || pg_temp.approve(2, 'real-enrol', null));
select pg_temp.expect('5zr its enrolment at the real desk: an app login, as before 0219', 'real patient / replayed false',
  pg_temp.enrol(2, md5('qanin-case:real-enrol')::uuid));
reset role;
-- The patient made a QA patient by owner SQL (a case resolved across the seals is a fault, not a login).
insert into identity.sealed_qa_members (member_kind, member_id) values ('patient', pg_temp.patient_of('real-enrol'));
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5zs the same case once its patient is a QA patient: refused at the real desk',
  '42501 PATIENT_ENROLLMENT_SEALED_FACILITY', pg_temp.enrol(2, md5('qanin-case:real-enrol')::uuid));
reset role;
rollback to savepoint enrolment;
reset role;
-- 5zsa. The mirror of 5zs: a QA desk's case resolved to the real patient RP, with RP's verified NIN identifier on the
-- case's (QA) lookup, as an approval writes one (owner SQL standing in for a cross-seal fault no path makes). RP is
-- real, so the patient refusal does not answer it: only the QA-facility refusal does, and without it the QA desk
-- would give RP an app login. Undone after.
savepoint cross_seal;
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.open_case(3, 'qa-to-real', pg_temp.lookup('F', 'sealed_qa'), 'sealed_qa', 'Remi', 'Realpatient',
  '1970-07-07') as opened \gset
reset role;
select pg_temp.as_member(4);
update identity.registration_cases
   set status = 'approved_new_identity', resolved_patient_id = pg_temp.patient_of('RP'),
       reviewed_by_account_id = pg_temp.uid('e2190100', 4), reviewed_by_membership_id = pg_temp.uid('e2190300', 4),
       review_reason = 'Owner SQL: a case resolved across the seals', review_idempotency_key = 'qanin-cross-seal',
       review_request_sha256 = md5('qanin-cross-seal') || md5('seal-cross-qanin'), row_version = row_version + 1,
       updated_at = clock_timestamp()
 where id = md5('qanin-case:qa-to-real')::uuid;
insert into identity.patient_identifiers (id, patient_id, identifier_type, value_ciphertext, lookup_hmac,
  encryption_key_version, display_hint, verified, verified_at, verification_provider, verification_reference,
  registration_case_id)
select gen_random_uuid(), registration.resolved_patient_id, 'nin', registration.nin_ciphertext,
       registration.nin_lookup_hmac, registration.nin_key_version, '****' || registration.nin_last4, true,
       registration.verified_at, registration.verification_provider, registration.verification_reference,
       registration.id
  from identity.registration_cases registration
 where registration.id = md5('qanin-case:qa-to-real')::uuid and registration.status = 'approved_new_identity';
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5zsa a QA desk''s case resolved to a real patient (owner SQL): refused at the QA desk, the patient real and without a login',
  md5('qanin-case:qa-to-real')::uuid::text || ' | approved_new_identity / real patient / nin 1 | '
  || '42501 PATIENT_ENROLLMENT_SEALED_FACILITY',
  :'opened' || ' | ' || pg_temp.case_status(md5('qanin-case:qa-to-real')::uuid) || ' / '
  || pg_temp.side_of(pg_temp.patient_of('RP')) || ' / nin '
  || pg_temp.nin_rows(pg_temp.patient_of('RP'), pg_temp.lookup('F', 'sealed_qa')) || ' | '
  || pg_temp.enrol(4, md5('qanin-case:qa-to-real')::uuid));
reset role;
rollback to savepoint cross_seal;
reset role;

-- 5zt. Identity's seal reads, word for word, as Identity's runtime role: the desk's seals
-- (nin-registration.service.ts, DESK_SEALS_SQL) and a patient's side (qoreid-verification.service.ts,
-- PATIENT_NIN_SIDE_SQL).
create function pg_temp.desk_seals(uuid, uuid)
returns table (demo boolean, qa_facility boolean, qa_account boolean, qa_ready boolean)
language sql stable as $$
select coalesce(identity.sealed_demo_facility($1::uuid) or $2::uuid = any(identity.sealed_demo_ids('account')), false) as demo,
       coalesce(identity.sealed_qa_facility($1::uuid), false) as qa_facility,
       coalesce($2::uuid = any(identity.sealed_qa_ids('account')), false) as qa_account,
       (select count(*) = 3 from pg_catalog.pg_trigger t
         where (t.tgrelid, t.tgname) in (('identity.patients'::regclass, 'patients_sealed_qa_nin_registration'),
                                         ('identity.patient_identifiers'::regclass, 'patient_identifiers_nin_lookup_side'),
                                         ('identity.registration_cases'::regclass, 'registration_cases_nin_lookup_side'))
           and t.tgenabled in ('O', 'A')) as qa_ready
$$;
create function pg_temp.patient_nin_side(uuid) returns table (qa boolean, demo boolean) language sql stable as $$
select $1::uuid = any(identity.sealed_qa_ids('patient')) as qa, $1::uuid = any(identity.sealed_demo_ids('patient')) as demo
$$;
-- The answers as text: demo / QA facility / QA account / QA ready; QA / demo.
create function pg_temp.seals_of(facility uuid, account uuid) returns text language sql as $$
  select concat_ws('/', seal.demo::text, seal.qa_facility::text, seal.qa_account::text, seal.qa_ready::text)
    from pg_temp.desk_seals(facility, account) seal;
$$;
create function pg_temp.side_read(patient uuid) returns text language sql as $$
  select concat_ws('/', side.qa::text, side.demo::text) from pg_temp.patient_nin_side(patient) side;
$$;
grant execute on all functions in schema pg_temp to public;
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5zt the desk seals: a real desk; the demo facility; a demo account; a QA desk; a QA facility with a real account',
  'false/false/false/true | true/false/false/true | true/false/false/true | false/true/true/true | false/true/false/true',
  pg_temp.seals_of(pg_temp.uid('e2190000', 2), pg_temp.uid('e2190100', 1)) || ' | '
  || pg_temp.seals_of(pg_temp.uid('e2190000', 42), pg_temp.uid('e2190100', 1)) || ' | '
  || pg_temp.seals_of(pg_temp.uid('e2190000', 2), pg_temp.uid('e2190100', 5)) || ' | '
  || pg_temp.seals_of(pg_temp.uid('e2190000', 22), pg_temp.uid('e2190100', 3)) || ' | '
  || pg_temp.seals_of(pg_temp.uid('e2190000', 22), pg_temp.uid('e2190100', 1)));
select pg_temp.expect('5zu a patient''s side: QA (QL), real (RL), demo (DL)',
  'true/false | false/false | false/true',
  pg_temp.side_read(pg_temp.patient_of('QL')) || ' | ' || pg_temp.side_read(pg_temp.patient_of('RL')) || ' | '
  || pg_temp.side_read(pg_temp.patient_of('DL')));
reset role;
-- QA ready only while all three of 0219's triggers are in place and fire in an ordinary session (enabled, 'O', or
-- enabled always, 'A'): not disabled, dropped, or enabled for replication only ('R', which fires only when
-- session_replication_role is replica, so Identity's writes would pass them by).
savepoint ready;
alter table identity.patients disable trigger patients_sealed_qa_nin_registration;
select pg_temp.seals_of(pg_temp.uid('e2190000', 22), pg_temp.uid('e2190100', 3)) as n4_disabled \gset
rollback to savepoint ready;
drop trigger patient_identifiers_nin_lookup_side on identity.patient_identifiers;
select pg_temp.seals_of(pg_temp.uid('e2190000', 22), pg_temp.uid('e2190100', 3)) as n5_dropped \gset
rollback to savepoint ready;
alter table identity.registration_cases disable trigger registration_cases_nin_lookup_side;
select pg_temp.seals_of(pg_temp.uid('e2190000', 22), pg_temp.uid('e2190100', 3)) as n6_disabled \gset
rollback to savepoint ready;
alter table identity.patients enable replica trigger patients_sealed_qa_nin_registration;
select pg_temp.seals_of(pg_temp.uid('e2190000', 22), pg_temp.uid('e2190100', 3)) as n4_replica \gset
rollback to savepoint ready;
alter table identity.patient_identifiers enable replica trigger patient_identifiers_nin_lookup_side;
select pg_temp.seals_of(pg_temp.uid('e2190000', 22), pg_temp.uid('e2190100', 3)) as n5_replica \gset
rollback to savepoint ready;
alter table identity.registration_cases enable replica trigger registration_cases_nin_lookup_side;
select pg_temp.seals_of(pg_temp.uid('e2190000', 22), pg_temp.uid('e2190100', 3)) as n6_replica \gset
rollback to savepoint ready;
alter table identity.patients enable always trigger patients_sealed_qa_nin_registration;
alter table identity.patient_identifiers enable always trigger patient_identifiers_nin_lookup_side;
alter table identity.registration_cases enable always trigger registration_cases_nin_lookup_side;
select pg_temp.seals_of(pg_temp.uid('e2190000', 22), pg_temp.uid('e2190100', 3)) as all_always \gset
rollback to savepoint ready;
select pg_temp.expect('5zv QA not ready with N4 disabled, N5 dropped or N6 disabled, nor with any one of them enabled for replication only; ready with all three enabled always',
  'false/true/true/false | false/true/true/false | false/true/true/false | false/true/true/false | '
  || 'false/true/true/false | false/true/true/false | false/true/true/true',
  :'n4_disabled' || ' | ' || :'n5_dropped' || ' | ' || :'n6_disabled' || ' | ' || :'n4_replica' || ' | '
  || :'n5_replica' || ' | ' || :'n6_replica' || ' | ' || :'all_always');

-- 5zw. The public sign-up (0058's identity.activate_public_patient_enrollment: a new real patient, its NIN identifier
-- written in the body) declares nothing, which N5 reads as the real side: it binds its NIN as before 0219. The same
-- activation under a declared QA side is refused (N5), nothing written. Undone after.
savepoint signup;
create function pg_temp.signup_nin_profile(n integer) returns text language sql immutable as $$
  select format('{"nin":"1112223334%s","firstName":"Sani","lastName":"Signupnin","dateOfBirth":"1990-01-0%s",'
    || '"gender":"female","providerReference":"qanin-signup-ref-%s"}', n, n, n);
$$;
-- (The sign-up tables admit only Identity's system context, whoever writes: forced row-level security.)
select pg_temp.as_system();
insert into identity.public_patient_enrollments (id, nin_lookup_hmac, nin_last4, nin_ciphertext, profile_ciphertext,
  profile_sha256, key_version, provider_reference, request_hmac, token_hmac, state, contact_channel, contact_hmac,
  contact_ciphertext, contact_verified_at, verified_challenge_id, contact_lookup_hmac)
select pg_temp.uid('e2190900', n), pg_temp.lookup('S' || n, 'real'), '334' || n, decode(repeat('4e', 40), 'hex'),
       decode(repeat('b1', 32), 'hex'), encode(public.digest(pg_temp.signup_nin_profile(n), 'sha256'), 'hex'), 'k1',
       'qanin-signup-ref-' || n, repeat('1', 63) || n, repeat('2', 63) || n, 'set_password', 'email',
       repeat('3', 63) || n, decode(repeat('e1', 32), 'hex'), clock_timestamp(), pg_temp.uid('e2190910', n),
       repeat('4', 63) || n
  from generate_series(1, 2) n;
insert into identity.public_patient_enrollment_otps (id, enrollment_id, recipient_hmac, channel, verifier_hmac,
  verifier_key_version, expires_at, max_attempts, delivery_outcome, verified_at, consumed_at)
select pg_temp.uid('e2190910', n), pg_temp.uid('e2190900', n), repeat('3', 63) || n, 'email', repeat('7', 64), 'k1',
       clock_timestamp() + interval '10 minutes', 5, 'accepted', clock_timestamp(), clock_timestamp()
  from generate_series(1, 2) n;
create function pg_temp.signup_nin_rows(n integer) returns text language sql security definer as $$
  select pg_temp.side_of(enrollment.patient_id) || ' / nin ' || count(identifier.id)::text
    from identity.public_patient_enrollments enrollment
    left join identity.patient_identifiers identifier
      on identifier.patient_id = enrollment.patient_id and identifier.identifier_type = 'nin'
         and identifier.lookup_hmac = enrollment.nin_lookup_hmac
   where enrollment.id = pg_temp.uid('e2190900', n) and enrollment.patient_id is not null
   group by enrollment.patient_id;
$$;
create function pg_temp.activate_signup_nin(n integer, side text) returns text language plpgsql as $$
declare
  outcome record;
begin
  perform pg_temp.as_system();
  perform pg_temp.declare_side(side);
  select * into outcome from identity.activate_public_patient_enrollment(pg_temp.uid('e2190900', n),
    repeat('2', 63) || n, pg_temp.signup_nin_profile(n), 'qanin-signup-' || n || '@example.invalid',
    'HID-QNSGN' || translate(n::text, '0123456789', 'ABCDEFGHJK') || 'AA',
    '$argon2id$v=19$m=65536,t=3,p=1$c3ludGhldGljLXNhbHQ$synthetic-password-digest-not-an-operational-secret',
    repeat('4', 63) || n);
  perform pg_temp.declare_side('');
  return 'activated ' || pg_temp.signup_nin_rows(n);
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
grant execute on all functions in schema pg_temp to public;
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5zw the public sign-up binds its NIN with nothing declared (a real patient); declaring the QA side it is refused, nothing written',
  'activated real patient / nin 1 | 42501 NIN_LOOKUP_SIDE_MISMATCH | no patient / nin 0',
  pg_temp.activate_signup_nin(1, null) || ' | ' || pg_temp.activate_signup_nin(2, 'sealed_qa') || ' | '
  || coalesce(pg_temp.signup_nin_rows(2), 'no patient / nin 0'));
reset role;
rollback to savepoint signup;
reset role;

-- N2: a seeded QA login's own NIN, on the QA side (each bind undone).
\if :qn_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5zx eligibility: a seeded QA login binds like a sign-up, and so does a QA patient whose login is not sealed (the quota refuses that one); a real patient with a forged hid-sealed-qa assurance, a demo login and a login a QA outreach group made stay denied',
  'legacy_unbound | legacy_unbound | denied | denied | denied',
  pg_temp.eligibility('QL', pg_temp.lookup('W', 'sealed_qa')) || ' | '
  || pg_temp.eligibility('QU', pg_temp.lookup('W', 'sealed_qa')) || ' | '
  || pg_temp.eligibility('RF', pg_temp.lookup('W', 'real')) || ' | '
  || pg_temp.eligibility('DL', pg_temp.lookup('W', 'real')) || ' | '
  || pg_temp.eligibility('QO', pg_temp.lookup('W', 'sealed_qa')));
select pg_temp.expect('5zy a seeded QA login is denied QA(X), which another QA patient holds on the QA side',
  'denied', pg_temp.eligibility('QL', pg_temp.lookup('X', 'sealed_qa')));
select pg_temp.expect('5zz the bind: a seeded QA login binds QA(W) with the QA side declared; with nothing or the real side declared it is refused (N5), nothing written',
  'bound 1 | 42501 NIN_LOOKUP_SIDE_MISMATCH | 42501 NIN_LOOKUP_SIDE_MISMATCH',
  pg_temp.bind_self('QL', pg_temp.lookup('W', 'sealed_qa'), 'sealed_qa') || ' | '
  || pg_temp.bind_self('QL', pg_temp.lookup('W', 'sealed_qa'), null) || ' | '
  || pg_temp.bind_self('QL', pg_temp.lookup('W', 'sealed_qa'), 'real'));
select pg_temp.expect('5zza the bind: a real login binds real(W) with nothing declared (as today) or the real side, not with the QA side; the forged and demo logins are refused by their eligibility',
  'bound 1 | bound 1 | 42501 NIN_LOOKUP_SIDE_MISMATCH | 23505 PATIENT_NIN_BINDING_CONFLICT | 23505 PATIENT_NIN_BINDING_CONFLICT',
  pg_temp.bind_self('RL', pg_temp.lookup('W', 'real'), null) || ' | '
  || pg_temp.bind_self('RL', pg_temp.lookup('W', 'real'), 'real') || ' | '
  || pg_temp.bind_self('RL', pg_temp.lookup('W', 'real'), 'sealed_qa') || ' | '
  || pg_temp.bind_self('RF', pg_temp.lookup('W', 'real'), null) || ' | '
  || pg_temp.bind_self('DL', pg_temp.lookup('W', 'real'), null));
reset role;

-- 6. The callers.
select pg_temp.expect('6a no role may run the three new functions (they run only as triggers, as their owner)',
  'false',
  (select bool_or(has_function_privilege(runtime, signature, 'execute'))::text
     from unnest(array['public', 'hid_identity_runtime', 'hid_identity_api_runtime', 'hid_ehr_runtime',
                       'hid_outreach_runtime', 'hid_schema_test_runtime']) runtime
     cross join unnest(pg_temp.new_functions()) signature
    where exists (select 1 from pg_roles where rolname = runtime) or runtime = 'public'));
select pg_temp.expect('6b EXECUTE on the enrolment for Identity''s runtime, as before; G6q for no role',
  'true|false', has_function_privilege('hid_identity_runtime', (pg_temp.targets())[2], 'execute')::text || '|'
  || has_function_privilege('hid_identity_runtime', (pg_temp.targets())[1], 'execute')::text);
\if :qn_as_runtime
set local role hid_identity_api_runtime;
create function pg_temp.try(statement text) returns text language plpgsql as $$
begin
  execute statement;
  return 'ran';
exception when others then
  return sqlstate;
end
$$;
select pg_temp.expect('6c Identity''s runtime cannot write a member itself', '42501',
  pg_temp.try('insert into identity.sealed_qa_members (member_kind, member_id) values (''patient'', gen_random_uuid())'));
reset role;
\endif

rollback;

\if :qn_dblink_usable
\if :qn_dblink_create
drop extension dblink;
\endif
\endif
