\set ON_ERROR_STOP on
-- QA item 5 (provisional 0216): QA Hospital, QA Laboratory and QA Pharmacy
-- are self-service facilities in the reviewed state; G10q lets a QA facility
-- invite only the owner's addresses and seals the account its acceptance
-- creates before its membership is written; support's self-service list
-- leaves QA out. The file itself, run as written (psql \ir), the way the
-- runner runs it inside its transaction. Rollback-only, apart from the dblink
-- extension below. On a migrated database 0216 has run already, without the
-- QA tenant (every database but Amazon RDS), so it wrote no row. Every case
-- stops the suite when it fails. It runs on 0216's own branch (0001-0169
-- plus 0216) and after release J and 0215 (0170-0174, 0215, then 0216):
-- release J changes four bodies 0216 reads, whose pins accept two md5s
-- each; 0b says which state the database is in, and the cases that read
-- those bodies (the invitable roles, 0170's counts) expect that state.
--   1. busy refusals, first, before this transaction locks any table, on
--      the migrated database (the locks are 0216's first step, before the
--      already-applied check) with a second session (dblink; superuser only,
--      since dblink connects without a password only for a superuser): with
--      identity.staff_facility_memberships held ROW EXCLUSIVE (0216's SHARE
--      ROW EXCLUSIVE cannot be had), 0216 tries for about 5 seconds (timed)
--      and refuses with 55P03 "0216: ... stayed busy for 5 seconds; nothing
--      applied; run the release again at a quieter time", or at once ("... so
--      it does not wait; ...") when this transaction already holds another
--      file's strong lock; the same for 0123's install lock held by the
--      second session; both messages are the ones the runner's dry run
--      retries, and nothing is applied;
--   2. a second run answers "0216: already applied" and changes nothing;
--   3. 0216 taken away for this transaction (both triggers and functions
--      dropped, the list back by the reverse replacement): half states and
--      every precondition refuse, nothing applied: the markers (0114's profile
--      read; 0171, 0174 and 0215 are no longer markers), each pinned body
--      changed by one byte; for each of the four bodies release J changes, the
--      other accepted body (dc90a888's or release J's, made by the lane's own
--      replacement or its reverse) applies and a third body (that one changed
--      by one byte) is refused; the list's body, SECURITY DEFINER and grants,
--      the two tables' triggers, the columns, the application checks and the
--      open CAC index, the members table's policy, row-level security,
--      triggers and privileges, the QA tenant's shape (the admin's membership
--      ended or on a migration hold at one QA facility, a role revoked or of
--      another kind, an organisation renamed), a QA organisation already
--      self-service, an id or a CAC and product pair taken, an invitation at a
--      QA facility, and, superuser only, another owner, an applier that cannot
--      SET ROLE to the owner, and an applier that inherits it and may (which
--      applies, the functions owned by the members table's owner);
--   4. 0216 applies: without the QA tenant (no application or audit row), also
--      where QA Hospital's rows exist but are not sealed (the schema part
--      only), and with it (identity.sealed_qa_install() in the transaction):
--      the three rows and three audit rows exactly, each organisation
--      reviewed with its type and product, not on probation, QA Laboratory's
--      and QA Pharmacy's order destination answers unchanged, the locks equal
--      the declared set; near-complete states are not "already applied"; a
--      second sealed_qa_install() inserts nothing;
--   5. behaviour, with Identity's runtime role in each context (as the
--      applier when it cannot take that role) and staff invitations on: the
--      QA admin at each QA facility reads the Staff page (reviewed, not on
--      probation, its type and invitable roles) and reads and saves the
--      facility profile; invites an owner-domain address, which opens as a
--      new account, and the acceptance creates a sealed QA account at the QA
--      facility (with the seal trigger dropped the same acceptance is refused
--      42501 SEALED_QA_MEMBERSHIP_REFUSED: the seal is what admits it, and it
--      comes first); a non-owner-domain address (outside, a look-alike,
--      another domain ending in the owner's name, a subdomain, a local part
--      the helper refuses) is refused 22023 STAFF_INVITATION_EMAIL_NOT_ALLOWED
--      and nothing is written, an owner-domain address in any case and with
--      blanks, or with a plus, is invited, and a changed invitee address or
--      an invitation moved to a QA facility is refused too; an outside address
--      that slipped past the rule is not sealed on acceptance; the seal's
--      conditions one at a time, by direct inserts at QA Hospital (an account
--      that meets every one is sealed and joins; with any one broken nothing
--      is sealed and G2q refuses it); a real login cannot join
--      (existing real staff on the owner's domain, signed in; a dormant real
--      staff account, accountless) and stays unsealed; a QA login (ehr@)
--      cannot join a real facility; outreach@ (dormant QA) joins QA
--      Laboratory; a real facility's invitation and acceptance are unchanged
--      (the same answers and rows with G10q dropped), and an owner-domain
--      address it invites becomes a real account; the demo facility stays
--      refused; support's self-service list shows no QA row in any state and
--      still shows a real one, the open list none, the platform overview
--      (and 0170's three counts, where 0170 is applied) is the same after a
--      QA acceptance and a real acceptance moves active memberships by one;
--   6. the callers: the two trigger functions executable by no role but
--      their owner, and (read against literals) plpgsql, volatile, SECURITY
--      DEFINER with search_path pg_catalog, pg_temp, owned by the members
--      table's owner with EXECUTE for it alone; no runtime privilege on
--      identity.sealed_qa_members, the list's ACL unchanged, a staff session
--      refused the list.
-- Fictional data only; ids start e216; real people's addresses end
-- .invalid; the QA addresses are the owner's domain.
set plpgsql.variable_conflict = error;

select (select rolsuper from pg_roles where rolname = current_user) as qo_superuser,
       exists (select 1 from pg_available_extensions where name = 'dblink')
         and (select rolsuper from pg_roles where rolname = current_user) as qo_dblink_usable,
       not exists (select 1 from pg_extension where extname = 'dblink') as qo_dblink_create,
       pg_has_role(current_user, 'hid_identity_api_runtime', 'SET') as qo_as_runtime,
       to_regprocedure('identity.admin_activity_counts(integer)') is not null as qo_has0170 \gset
-- dblink is created before the transaction and dropped again at the end.
\if :qo_dblink_usable
\if :qo_dblink_create
create extension dblink with schema public;
\endif
\endif

begin;

\set run0216 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0216_qa_self_service_organisations.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'

-- A case: stops the suite at once when it fails.
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception 'qa self-service organisations migration suite failed: %: expected [%] got [%]', case_name,
      expected, coalesce(actual, 'null');
  end if;
  raise notice 'qaorgs suite: % passed', case_name;
end
$$;
-- The runner's test for a file's own busy refusal (dry-run-attempts.mjs), or the answer.
create function pg_temp.answer(sqlstate text, message text) returns text language sql immutable as $$
  select case when sqlstate = '55P03' and message ~ '^0216: '
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              when sqlstate = '00000' then 'applied'
              else sqlstate || ' ' || message end;
$$;
-- Where 0216 stands: its two functions (at their md5s, absent, or other), its two triggers, the list.
create function pg_temp.made0216() returns text language sql as $$
  select 'functions ' || case
           when (select count(*) from pg_proc proc
                  where (proc.oid = to_regprocedure('identity.staff_invitations_sealed_qa()')
                         and md5(proc.prosrc) = 'ef2956ae80c3d54a530b20f01049c557')
                     or (proc.oid = to_regprocedure('identity.staff_memberships_invited_sealed_qa()')
                         and md5(proc.prosrc) = '7c964666ccb20e805fef860993fa93a3')) = 2 then 'after'
           when to_regprocedure('identity.staff_invitations_sealed_qa()') is null
                and to_regprocedure('identity.staff_memberships_invited_sealed_qa()') is null then 'none'
           else 'other' end
      || ', triggers ' || case (select count(*) from pg_trigger trigger_row
                                 where trigger_row.tgname in ('staff_invitations_sealed_qa',
                                                              'staff_memberships_invited_sealed_qa'))
                            when 2 then 'both' when 0 then 'none' else 'one' end
      || ', list ' || case (select md5(proc.prosrc) from pg_proc proc
                             where proc.oid = 'identity.admin_list_self_service_facilities(text)'::regprocedure)
                        when '27073246bcd377acf82c19174b0ae761' then 'before'
                        when 'cbc08a994bfce51b278732160b38b22a' then 'after' else 'other' end;
$$;
-- The two functions' and the list's bodies, owners, ACLs, settings and comments, in one line.
create function pg_temp.objects() returns text language sql as $$
  select string_agg(proc.oid::regprocedure::text || ' ' || md5(proc.prosrc) || ' ' || proc.proowner::regrole::text
                    || ' ' || coalesce(proc.proacl::text, '') || ' ' || proc.prosecdef || ' ' || proc.provolatile::text
                    || ' ' || coalesce(proc.proconfig::text, '') || ' '
                    || md5(coalesce(obj_description(proc.oid, 'pg_proc'), '')), '; ' order by proc.oid::regprocedure::text)
    from pg_proc proc
   where proc.oid in (to_regprocedure('identity.staff_invitations_sealed_qa()'),
                      to_regprocedure('identity.staff_memberships_invited_sealed_qa()'),
                      to_regprocedure('identity.admin_list_self_service_facilities(text)'));
$$;
-- The two tables' triggers by name, enabled, calling which function.
create function pg_temp.table_triggers() returns text language sql as $$
  select string_agg(trigger_row.tgrelid::regclass::text || ':' || trigger_row.tgname || ':' || trigger_row.tgenabled::text
                    || ':' || trigger_row.tgfoid::regprocedure::text, ', '
                    order by trigger_row.tgrelid::regclass::text, trigger_row.tgname collate "C")
    from pg_trigger trigger_row
   where trigger_row.tgrelid in ('identity.staff_invitations'::regclass, 'identity.staff_facility_memberships'::regclass)
     and not trigger_row.tgisinternal;
$$;
-- 0216 taken away: both triggers and functions dropped, the list back from its definition with the clause taken out.
create function pg_temp.drop0216() returns void language plpgsql as $$
declare
  anchor constant text := E'        and app.reviewed_by_account_id is null\n';
  clause constant text :=
    E'        -- Never a facility of the sealed QA tenant: the owner''s test facilities are not support''s to\n'
    || E'        -- review or watch on probation (read once per call, as the platform overview leaves QA out).\n'
    || E'        and (app.facility_id = any ((select identity.sealed_qa_ids(''facility''))::uuid[])) is not true\n';
  source text := pg_get_functiondef('identity.admin_list_self_service_facilities(text)'::regprocedure);
begin
  drop trigger if exists staff_invitations_sealed_qa on identity.staff_invitations;
  drop trigger if exists staff_memberships_invited_sealed_qa on identity.staff_facility_memberships;
  drop function if exists identity.staff_invitations_sealed_qa();
  drop function if exists identity.staff_memberships_invited_sealed_qa();
  if (length(source) - length(replace(source, anchor || clause, ''))) / length(anchor || clause) <> 1 then
    raise exception 'qaorgs suite: the list does not hold 0216''s clause once';
  end if;
  execute replace(source, anchor || clause, anchor);
end
$$;
-- A function's body changed by one byte (a blank at its start).
create function pg_temp.touch_function(signature text) returns void language plpgsql as $$
begin
  execute regexp_replace(pg_get_functiondef(signature::regprocedure), '\$function\$', '$function$ ');
end
$$;
create function pg_temp.refused(kind text, detail text default null) returns text language sql immutable as $$
  select case kind
    when 'markers' then '55000 0216: 0001-0169 must be applied first'
    when 'reviewed' then '55000 0216: the schema is not in the reviewed state (a function, trigger, list clause, '
                         || 'application or audit row of this file, a self-service application of a QA organisation '
                         || 'or an invitation at a QA facility exists, with other content than this file leaves); '
                         || 'nothing applied'
    when 'functions' then '55000 0216: these functions are not as this file reads or replaces them: ' || detail
                          || '; nothing applied'
    when 'triggers' then '55000 0216: the triggers of identity.staff_facility_memberships or '
                         || 'identity.staff_invitations are not 0086''s, 0098''s and 0123''s, enabled; nothing applied'
    when 'columns' then '55000 0216: a column this file writes or reads is missing or of another type: ' || detail
                        || '; nothing applied'
    when 'checks' then '55000 0216: the checks of identity.organization_applications the new rows rely on are not '
                       || 'as this file reads them; nothing applied'
    when 'members' then '55000 0216: identity.sealed_qa_members is not as 0123 made it (its columns, keys, row-level '
                        || 'security, owner-only policy, triggers or privileges); nothing applied'
    when 'tenant' then '55000 0216: the QA tenant is not as 0123 made it; nothing applied'
  end;
$$;
-- The QA tenant's ids (0123) and this file's application ids.
create function pg_temp.qa(kind text, n integer) returns uuid language sql immutable as $$
  select (case kind when 'organization' then 'c0a00001' when 'facility' then 'c0a00002' when 'account' then 'c0a00003'
                    when 'membership' then 'c0a00005' when 'application' then 'c0a00007' end
          || '-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid;
$$;
-- This suite's own ids.
create function pg_temp.uid(prefix text, k integer) returns uuid language sql immutable as $$
  select ('e216' || prefix || '-0000-4000-8000-' || lpad(k::text, 12, '0'))::uuid;
$$;
-- The four bodies release J changes and 0216 reads: 0216's two md5s for each (after 0174 and 0215, and on dc90a888),
-- and the text the lane replaces (0171: the inviter's name; 0174: community_health_worker added), dc90a888's first.
create function pg_temp.lane_pins() returns table (signature text, release_md5 text, staging_md5 text,
  staging_text text, release_text text) language sql immutable as $$
  values
    ('identity.open_staff_invitation(uuid,character,text,character,character)',
     '9f6dbc514110914a7366d3f5310e7da8', '8a39a4a40ad3bd81a5a4b74c348df04f',
     E'  select account.display_name into name_of_inviter from auth.accounts account\n',
     E'  select identity.staff_record_name(account.display_name, staff.full_name) into name_of_inviter\n'
     || E'    from auth.accounts account\n    left join identity.staff staff on staff.account_id = account.id\n'),
    ('identity.signed_in_staff_invitation(uuid,text,uuid,character,character,boolean)',
     'ff158664d28d58bd8fdef520e713b54d', '39df85ee6659f2bc08cf5733ff060fa2',
     E'  select account.display_name into name_of_inviter from auth.accounts account\n',
     E'  select identity.staff_record_name(account.display_name, staff.full_name) into name_of_inviter\n'
     || E'    from auth.accounts account\n    left join identity.staff staff on staff.account_id = account.id\n'),
    ('identity.attach_invited_member(identity.staff_invitations,uuid,uuid,boolean)',
     'd292f4069703a4ebfab5d1df1bdf6caf', '692051178a30671c722b4cc7e99de451',
     '(''receptionist'', ''cashier'', ''billing_officer'')',
     '(''receptionist'', ''cashier'', ''billing_officer'', ''community_health_worker'')'),
    ('identity.staff_invitable_roles(text,text)',
     '8595866fb40b2538aab0864e64104593', 'd43c8b94981d500263462d0ae2664b8a',
     '''receptionist'', ''cashier'', ''billing_officer'']',
     '''receptionist'', ''cashier'', ''billing_officer'', ''community_health_worker'']');
$$;
-- Where each of the four stands: 'dc90a888' (the branch alone), 'release J' (after 0174 and 0215), or its md5.
create function pg_temp.lane_state(signature text) returns text language sql as $$
  select case md5(proc.prosrc) when pin.staging_md5 then 'dc90a888' when pin.release_md5 then 'release J'
                               else coalesce(md5(proc.prosrc), 'absent') end
    from pg_temp.lane_pins() pin
    left join pg_proc proc on proc.oid = to_regprocedure(pin.signature)
   where pin.signature = lane_state.signature;
$$;
-- The database's state: one of the two when all four agree (the branch alone, or after release J), else each one.
create function pg_temp.lanes() returns text language sql as $$
  select case when count(distinct pg_temp.lane_state(pin.signature)) = 1 then min(pg_temp.lane_state(pin.signature))
              else string_agg(pg_temp.lane_state(pin.signature), ', ' order by pin.signature) end
    from pg_temp.lane_pins() pin;
$$;
-- One of the four replaced by its other accepted body (the lane's replacement, or its reverse, found exactly once),
-- with touch also changed by one byte. The answer: what it now is.
create function pg_temp.lane_swap(signature text, touch boolean default false) returns text language plpgsql as $$
declare
  pin record;
  source text := pg_get_functiondef(signature::regprocedure);
  before text := pg_temp.lane_state(signature);
  replaced text;
  replacement text;
begin
  select * into pin from pg_temp.lane_pins() listed where listed.signature = lane_swap.signature;
  if before = 'dc90a888' then
    replaced := pin.staging_text; replacement := pin.release_text;
  elsif before = 'release J' then
    replaced := pin.release_text; replacement := pin.staging_text;
  else
    raise exception 'qaorgs suite: % is at neither pinned body: %', signature, before;
  end if;
  if (length(source) - length(replace(source, replaced, ''))) / length(replaced) <> 1 then
    raise exception 'qaorgs suite: % does not hold the lane''s text once', signature;
  end if;
  source := replace(source, replaced, replacement);
  if touch then
    source := regexp_replace(source, '\$function\$', '$function$ ');
  end if;
  execute source;
  return case pg_temp.lane_state(signature)
           when before then 'unchanged'
           when 'dc90a888' then 'the other pinned body'
           when 'release J' then 'the other pinned body'
           else 'a third body' end;
end
$$;

-- (Reading audit.events opens it: read in a savepoint, so 1a sees no lock yet.)
savepoint s0;
select pg_temp.expect('0 the migrated database ran 0216 without the QA tenant (no audit row)',
  'functions after, triggers both, list after | 0',
  pg_temp.made0216() || ' | '
  || (select count(*)::text from audit.events where correlation_id = 'qa-self-service-organisations'));
rollback to savepoint s0;
select pg_temp.lanes() as qo_lanes \gset
\echo 'qaorgs suite: the four bodies release J changes are at' :'qo_lanes'
select pg_temp.expect('0b each of the four bodies release J changes is at dc90a888''s md5 or release J''s', 'true',
  (select bool_and(pg_temp.lane_state(pin.signature) in ('dc90a888', 'release J'))::text from pg_temp.lane_pins() pin));

-- 1. Locks. lock_timeout makes any other wait fail the case rather than hang the suite.
\if :qo_dblink_usable
set local lock_timeout = '8s';
-- How long since the time read before the run: 'waited' (at least 4.5 s), 'at once' (under 1 s), or the seconds.
create function pg_temp.elapsed(started double precision) returns text language sql as $$
  select case when extract(epoch from clock_timestamp()) - started >= 4.5 then 'waited'
              when extract(epoch from clock_timestamp()) - started < 1 then 'at once'
              else round((extract(epoch from clock_timestamp()) - started)::numeric, 1)::text || ' s' end;
$$;
select pg_temp.expect('1a this transaction holds no lock on a relation outside the catalogs yet', '0',
  (select count(*)::text from pg_locks held
     join pg_class relation on relation.oid = held.relation
     join pg_namespace namespace on namespace.oid = relation.relnamespace
    where held.pid = pg_backend_pid() and held.locktype = 'relation'
      and namespace.nspname not in ('pg_catalog', 'information_schema') and namespace.nspname not like 'pg_temp%'
      and namespace.nspname not like 'pg_toast%'));
-- The locks come before every other step, so the applied database shows them (dropping 0216's triggers here
-- would lock the very tables the second session holds).
savepoint s1;
select public.dblink_connect('qo_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_exec('qo_blocker', 'begin') as began \gset
select public.dblink_exec('qo_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qo_blocker', 'lock table identity.staff_facility_memberships in row exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0216
select pg_temp.expect('1b staff memberships held ROW EXCLUSIVE by another session: 0216 tries for 5 seconds, then refuses, nothing applied',
  'busy refusal: stayed busy for 5 seconds | waited | functions after, triggers both, list after',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made0216());
savepoint holding;
lock table ehr.appointments in share mode;
select extract(epoch from clock_timestamp()) as started \gset
:run0216
select pg_temp.elapsed(:started) as elapsed_holding \gset
select pg_temp.made0216() as made_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1c the same while this transaction holds an earlier file''s lock: 0216 refuses at once',
  'busy refusal: so it does not wait | at once | functions after, triggers both, list after',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'elapsed_holding' || ' | '
  || :'made_holding');
select public.dblink_exec('qo_blocker', 'rollback') as ended \gset
select public.dblink_exec('qo_blocker', 'begin') as began \gset
select public.dblink_exec('qo_blocker',
  'do $do$ begin perform pg_advisory_xact_lock(hashtextextended(''hid-sealed-qa-install'', 0)); end $do$')
  as install_held \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0216
select pg_temp.expect('1d 0123''s install lock held by another session: 0216 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | functions after, triggers both, list after',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made0216());
select public.dblink_exec('qo_blocker', 'rollback') as ended \gset
select public.dblink_disconnect('qo_blocker') as disconnected \gset
rollback to savepoint s1;
\else
\echo 'qaorgs suite: not a superuser, or no dblink: 1 (the second session) is skipped; 4b measures the locks'
\endif

-- 2. Already applied.
select pg_temp.objects() as objects_applied \gset
select pg_temp.table_triggers() as triggers_applied \gset
:run0216
select pg_temp.expect('2a a second run: already applied, nothing changed',
  '55000 0216: already applied | functions after, triggers both, list after | true | true',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0216() || ' | '
  || (pg_temp.objects() = :'objects_applied')::text || ' | ' || (pg_temp.table_triggers() = :'triggers_applied')::text);
select pg_temp.expect('2b the membership trigger fires first, by name; G2q and the demo rule after it',
  'identity.staff_facility_memberships:staff_memberships_invited_sealed_qa:O:identity.staff_memberships_invited_sealed_qa(), '
  || 'identity.staff_facility_memberships:staff_memberships_sealed_demo:O:identity.staff_memberships_sealed_demo(), '
  || 'identity.staff_facility_memberships:staff_memberships_sealed_qa:O:identity.staff_memberships_sealed_qa(), '
  || 'identity.staff_invitations:staff_invitations_immutable:O:identity.guard_staff_invitation_mutation(), '
  || 'identity.staff_invitations:staff_invitations_sealed_qa:O:identity.staff_invitations_sealed_qa()',
  pg_temp.table_triggers());

-- 3. 0216 taken away for this transaction.
select (select coalesce(proc.proacl::text, '') from pg_proc proc
         where proc.oid = 'identity.admin_list_self_service_facilities(text)'::regprocedure) as list_acl_applied \gset
select pg_temp.drop0216();
select pg_temp.expect('3a the state before 0216: no G10q function or trigger, the list as 0086 made it, its ACL kept',
  'functions none, triggers none, list before | ' || :'list_acl_applied',
  pg_temp.made0216() || ' | ' || (select coalesce(proc.proacl::text, '') from pg_proc proc
                                   where proc.oid = 'identity.admin_list_self_service_facilities(text)'::regprocedure));
savepoint s3;
-- Half states: 0216 applied, then one piece taken away; or one of its rows alone.
:run0216
drop trigger staff_memberships_invited_sealed_qa on identity.staff_facility_memberships;
drop function identity.staff_memberships_invited_sealed_qa();
:run0216
rollback to savepoint s3;
select pg_temp.expect('3b 0216 without the acceptance seal: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
:run0216
drop trigger staff_invitations_sealed_qa on identity.staff_invitations;
:run0216
rollback to savepoint s3;
select pg_temp.expect('3c 0216 without the invitation trigger: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
:run0216
do $$
begin
  execute replace(pg_get_functiondef('identity.admin_list_self_service_facilities(text)'::regprocedure),
    E'        and (app.facility_id = any ((select identity.sealed_qa_ids(''facility''))::uuid[])) is not true\n', '');
end $$;
:run0216
rollback to savepoint s3;
select pg_temp.expect('3d 0216 with the list''s clause taken out (its comment left): not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
insert into audit.events (correlation_id, actor_type, action, outcome, provenance, source_system, details)
values ('qa-self-service-organisations', 'system', 'identity.sealed-qa.self-service-add', 'success', 'migration',
  'hid-sealed-qa', '{}');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3e an audit row of 0216''s alone: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- With the QA tenant: a QA organisation already self-service, or an invitation at a QA facility.
select identity.sealed_qa_install() is not null as installed \gset
savepoint s3t;
insert into identity.organization_applications (id, product_code, organization_name, organization_type,
  cac_registration_number, administrator_name, administrator_email, status, verification_result, verified_at,
  organization_id, facility_id, first_admin_account_id, review_reason, reviewed_at, verified_organization_name,
  approval_mode)
values (pg_temp.uid('0007', 1), 'laboratory', 'QA Laboratory', 'laboratory', 'RC9921600001', 'QA Facility Admin',
  'admin@healthidentitydirectory.com', 'approved', 'verified', clock_timestamp(), pg_temp.qa('organization', 2),
  pg_temp.qa('facility', 2), pg_temp.qa('account', 6), 'An earlier self-service row', clock_timestamp(),
  'QA Laboratory', 'self_service');
:run0216
rollback to savepoint s3t;
select pg_temp.expect('3f a QA organisation already holds a self-service application: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
insert into identity.staff_invitations (id, organization_id, facility_id, invited_by_account_id,
  invited_by_membership_id, invitee_name, invitee_email, role_code, attestation_version, attested_at,
  link_token_hmac, email_code_hmac, key_version, last_sent_at, last_send_id, expires_at, idempotency_key,
  request_sha256, correlation_id)
values (pg_temp.uid('0097', 1), pg_temp.qa('organization', 1), pg_temp.qa('facility', 1), pg_temp.qa('account', 6),
  pg_temp.qa('membership', 61), 'Earlier Invitee', 'earlier@healthidentitydirectory.com', 'receptionist',
  'facility-staff-attestation-v1', clock_timestamp(), repeat('a', 64), repeat('b', 64), 'v1', clock_timestamp(),
  pg_temp.uid('0096', 1), clock_timestamp() + interval '7 days', 'qaorgs-suite-key-000001', repeat('c', 64),
  'qaorgs-suite-earlier');
:run0216
rollback to savepoint s3t;
select pg_temp.expect('3g an invitation at a QA facility: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- The QA tenant's shape.
update identity.staff_facility_memberships set active = false where id = pg_temp.qa('membership', 62);
:run0216
rollback to savepoint s3t;
select pg_temp.expect('3h the QA admin''s membership at QA Laboratory ended: refused', pg_temp.refused('tenant'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
update auth.account_roles set revoked_at = clock_timestamp(), revoked_by = pg_temp.qa('account', 6),
  revocation_reason = 'Suite revokes the QA admin role'
 where id = pg_temp.qa('membership', 63);
:run0216
rollback to savepoint s3t;
select pg_temp.expect('3i the QA admin''s role at QA Pharmacy revoked: refused', pg_temp.refused('tenant'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
update identity.organizations set name = 'QA Hospital Renamed' where id = pg_temp.qa('organization', 1);
:run0216
rollback to savepoint s3t;
select pg_temp.expect('3j QA Hospital renamed: refused', pg_temp.refused('tenant'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
update auth.accounts set status = 'deleted' where id = pg_temp.qa('account', 6);
:run0216
rollback to savepoint s3t;
select pg_temp.expect('3k the QA admin''s account deleted: refused', pg_temp.refused('tenant'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
update identity.staff_facility_memberships set migration_hold_reason = 'Suite holds the QA admin''s membership'
 where id = pg_temp.qa('membership', 62);
:run0216
rollback to savepoint s3t;
select pg_temp.expect('3k2 the QA admin''s membership at QA Laboratory on a migration hold: refused',
  pg_temp.refused('tenant'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
update auth.account_roles set role_code = 'doctor' where id = pg_temp.qa('membership', 63);
:run0216
rollback to savepoint s3t;
select pg_temp.expect('3k3 the QA admin''s role row at QA Pharmacy of another role: refused', pg_temp.refused('tenant'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- An id, or a CAC and product pair, held by another application.
insert into identity.organization_applications (id, product_code, organization_type, cac_registration_number,
  administrator_name, administrator_email)
values (pg_temp.qa('application', 12), 'laboratory', 'laboratory', 'RC9921600002', 'Someone Else',
  'someone@example.invalid');
:run0216
rollback to savepoint s3t;
select pg_temp.expect('3l an application id held by another row: QA_SELF_SERVICE_ID_TAKEN',
  '55000 0216: QA_SELF_SERVICE_ID_TAKEN', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
insert into identity.organization_applications (id, product_code, organization_type, cac_registration_number,
  administrator_name, administrator_email)
values (pg_temp.uid('0007', 2), 'pharmacy', 'pharmacy', 'RC00000000000000123013', 'Someone Else',
  'someone@example.invalid');
:run0216
rollback to savepoint s3t;
select pg_temp.expect('3m QA Pharmacy''s CAC and product held by an open application: QA_SELF_SERVICE_KEY_TAKEN',
  '55000 0216: QA_SELF_SERVICE_KEY_TAKEN', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
insert into identity.organization_applications (id, product_code, organization_type, cac_registration_number,
  administrator_name, administrator_email, status, review_reason, reviewed_at, reviewed_by_account_id)
values (pg_temp.uid('0007', 3), 'pharmacy', 'pharmacy', 'RC00000000000000123013', 'Someone Else',
  'someone@example.invalid', 'rejected', 'Refused by the suite', clock_timestamp(), pg_temp.qa('account', 6));
:run0216
select pg_temp.expect('3n the same pair held by a rejected application only: applies', 'applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint s3t;
rollback to savepoint s3;
-- Markers (0171, 0174 and 0215 are not markers: the pins of the four bodies they change accept both states).
alter function identity.read_facility_profile() rename to qaorgs_suite_renamed;
:run0216
rollback to savepoint s3;
select pg_temp.expect('3r 0114''s profile read missing: refused', pg_temp.refused('markers'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- The list.
select pg_temp.touch_function('identity.admin_list_self_service_facilities(text)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3s the list changed by one byte: refused',
  pg_temp.refused('functions', 'identity.admin_list_self_service_facilities(text)'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter function identity.admin_list_self_service_facilities(text) security invoker;
:run0216
rollback to savepoint s3;
select pg_temp.expect('3t the list no longer SECURITY DEFINER: refused',
  pg_temp.refused('functions', 'identity.admin_list_self_service_facilities(text)'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.admin_list_self_service_facilities(text) to public;
:run0216
rollback to savepoint s3;
select pg_temp.expect('3u the list granted to PUBLIC: refused',
  pg_temp.refused('functions', 'identity.admin_list_self_service_facilities(text)'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.admin_list_self_service_facilities(text) to hid_ehr_runtime;
:run0216
rollback to savepoint s3;
select pg_temp.expect('3v the list granted to another runtime: refused',
  pg_temp.refused('functions', 'identity.admin_list_self_service_facilities(text)'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- Each pinned body changed by one byte.
select pg_temp.touch_function('identity.sealed_qa_facility(uuid)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin01 identity.sealed_qa_facility changed by one byte: refused',
  pg_temp.refused('functions', 'identity.sealed_qa_facility(uuid)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.sealed_qa_account(uuid)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin02 identity.sealed_qa_account changed by one byte: refused',
  pg_temp.refused('functions', 'identity.sealed_qa_account(uuid)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.sealed_qa_recipient(text)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin03 identity.sealed_qa_recipient changed by one byte: refused',
  pg_temp.refused('functions', 'identity.sealed_qa_recipient(text)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.sealed_qa_ids(text)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin04 identity.sealed_qa_ids changed by one byte: refused',
  pg_temp.refused('functions', 'identity.sealed_qa_ids(text)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.sealed_qa_members_not_demo()');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin05 identity.sealed_qa_members_not_demo changed by one byte: refused',
  pg_temp.refused('functions', 'identity.sealed_qa_members_not_demo()'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.staff_memberships_sealed_qa()');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin06 identity.staff_memberships_sealed_qa changed by one byte: refused',
  pg_temp.refused('functions', 'identity.staff_memberships_sealed_qa()'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.staff_memberships_sealed_demo()');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin07 identity.staff_memberships_sealed_demo changed by one byte: refused',
  pg_temp.refused('functions', 'identity.staff_memberships_sealed_demo()'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.accept_staff_invitation_with_password(character,text)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin08 identity.accept_staff_invitation_with_password changed by one byte: refused',
  pg_temp.refused('functions', 'identity.accept_staff_invitation_with_password(character,text)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.prepare_staff_invitation_acceptance(character)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin09 identity.prepare_staff_invitation_acceptance changed by one byte: refused',
  pg_temp.refused('functions', 'identity.prepare_staff_invitation_acceptance(character)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.staff_invitation_account_case(text,uuid)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin10 identity.staff_invitation_account_case changed by one byte: refused',
  pg_temp.refused('functions', 'identity.staff_invitation_account_case(text,uuid)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.create_staff_invitation(uuid,uuid,text,text,text,text,text,text,text,character,character,character,text)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin11 identity.create_staff_invitation changed by one byte: refused',
  pg_temp.refused('functions', 'identity.create_staff_invitation(uuid,uuid,text,text,text,text,text,text,text,character,character,character,text)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.guard_staff_invitation_mutation()');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin12 identity.guard_staff_invitation_mutation changed by one byte: refused',
  pg_temp.refused('functions', 'identity.guard_staff_invitation_mutation()'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.open_staff_invitation(uuid,character,text,character,character)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin13 identity.open_staff_invitation changed by one byte: refused',
  pg_temp.refused('functions', 'identity.open_staff_invitation(uuid,character,text,character,character)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.signed_in_staff_invitation(uuid,text,uuid,character,character,boolean)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin14 identity.signed_in_staff_invitation changed by one byte: refused',
  pg_temp.refused('functions', 'identity.signed_in_staff_invitation(uuid,text,uuid,character,character,boolean)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.attach_invited_member(identity.staff_invitations,uuid,uuid,boolean)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin15 identity.attach_invited_member changed by one byte: refused',
  pg_temp.refused('functions', 'identity.attach_invited_member(identity.staff_invitations,uuid,uuid,boolean)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- The four bodies release J changes accept exactly two md5s: the other one applies, a third is refused (one changed
-- by one byte above is a third body too). staff_invitable_roles is read by the post-check only.
select pg_temp.lane_swap('identity.open_staff_invitation(uuid,character,text,character,character)') as lane_now \gset
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin13a identity.open_staff_invitation at its other accepted body: applies',
  'the other pinned body | applied', :'lane_now' || ' | ' || pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.lane_swap('identity.open_staff_invitation(uuid,character,text,character,character)', true) as lane_now \gset
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin13b identity.open_staff_invitation at a third body (the other one changed by one byte): refused',
  'a third body | ' || pg_temp.refused('functions', 'identity.open_staff_invitation(uuid,character,text,character,character)'),
  :'lane_now' || ' | ' || pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.lane_swap('identity.signed_in_staff_invitation(uuid,text,uuid,character,character,boolean)') as lane_now \gset
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin14a identity.signed_in_staff_invitation at its other accepted body: applies',
  'the other pinned body | applied', :'lane_now' || ' | ' || pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.lane_swap('identity.signed_in_staff_invitation(uuid,text,uuid,character,character,boolean)', true)
       as lane_now \gset
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin14b identity.signed_in_staff_invitation at a third body (the other one changed by one byte): refused',
  'a third body | '
  || pg_temp.refused('functions', 'identity.signed_in_staff_invitation(uuid,text,uuid,character,character,boolean)'),
  :'lane_now' || ' | ' || pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.lane_swap('identity.attach_invited_member(identity.staff_invitations,uuid,uuid,boolean)') as lane_now \gset
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin15a identity.attach_invited_member at its other accepted body: applies',
  'the other pinned body | applied', :'lane_now' || ' | ' || pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.lane_swap('identity.attach_invited_member(identity.staff_invitations,uuid,uuid,boolean)', true)
       as lane_now \gset
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin15b identity.attach_invited_member at a third body (the other one changed by one byte): refused',
  'a third body | '
  || pg_temp.refused('functions', 'identity.attach_invited_member(identity.staff_invitations,uuid,uuid,boolean)'),
  :'lane_now' || ' | ' || pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.staff_invitable_roles(text,text)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin28 identity.staff_invitable_roles changed by one byte: refused by the post-check',
  '55000 0216: post-check failed: a pinned function, identity.staff_invitable_roles or identity.sealed_qa_members',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.lane_swap('identity.staff_invitable_roles(text,text)') as lane_now \gset
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin28a identity.staff_invitable_roles at its other accepted body: applies',
  'the other pinned body | applied', :'lane_now' || ' | ' || pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.lane_swap('identity.staff_invitable_roles(text,text)', true) as lane_now \gset
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin28b identity.staff_invitable_roles at a third body (the other one changed by one byte): refused by the post-check',
  'a third body | 55000 0216: post-check failed: a pinned function, identity.staff_invitable_roles or '
  || 'identity.sealed_qa_members',
  :'lane_now' || ' | ' || pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.organization_self_service_state(uuid)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin16 identity.organization_self_service_state changed by one byte: refused',
  pg_temp.refused('functions', 'identity.organization_self_service_state(uuid)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.facility_self_service_state(uuid)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin17 identity.facility_self_service_state changed by one byte: refused',
  pg_temp.refused('functions', 'identity.facility_self_service_state(uuid)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.lock_self_service_application(uuid)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin18 identity.lock_self_service_application changed by one byte: refused',
  pg_temp.refused('functions', 'identity.lock_self_service_application(uuid)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.self_service_review_state(identity.organization_applications)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin19 identity.self_service_review_state changed by one byte: refused',
  pg_temp.refused('functions', 'identity.self_service_review_state(identity.organization_applications)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.self_service_on_probation(uuid)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin20 identity.self_service_on_probation changed by one byte: refused',
  pg_temp.refused('functions', 'identity.self_service_on_probation(uuid)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.staff_management_actor(boolean)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin21 identity.staff_management_actor changed by one byte: refused',
  pg_temp.refused('functions', 'identity.staff_management_actor(boolean)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.staff_invitation_still_valid(identity.staff_invitations)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin22 identity.staff_invitation_still_valid changed by one byte: refused',
  pg_temp.refused('functions', 'identity.staff_invitation_still_valid(identity.staff_invitations)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.enforce_review_before_facility_role()');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin23 identity.enforce_review_before_facility_role changed by one byte: refused',
  pg_temp.refused('functions', 'identity.enforce_review_before_facility_role()'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.organization_staff_kinds(uuid)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin24 identity.organization_staff_kinds changed by one byte: refused',
  pg_temp.refused('functions', 'identity.organization_staff_kinds(uuid)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.order_route_destination_eligible(uuid,text)');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin25 identity.order_route_destination_eligible changed by one byte: refused',
  pg_temp.refused('functions', 'identity.order_route_destination_eligible(uuid,text)'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.admin_platform_overview()');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin26 identity.admin_platform_overview changed by one byte: refused',
  pg_temp.refused('functions', 'identity.admin_platform_overview()'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.touch_function('identity.sealed_qa_install()');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3pin27 identity.sealed_qa_install changed by one byte: refused',
  pg_temp.refused('functions', 'identity.sealed_qa_install()'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- The two tables' triggers.
alter table identity.staff_facility_memberships disable trigger staff_memberships_sealed_qa;
:run0216
rollback to savepoint s3;
select pg_temp.expect('3w G2q disabled: refused', pg_temp.refused('triggers'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter table identity.staff_facility_memberships disable trigger staff_memberships_sealed_demo;
:run0216
rollback to savepoint s3;
select pg_temp.expect('3x the demo''s membership rule disabled: refused', pg_temp.refused('triggers'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
create trigger qaorgs_suite_third before insert on identity.staff_facility_memberships
  for each row execute function identity.staff_memberships_sealed_qa();
:run0216
rollback to savepoint s3;
select pg_temp.expect('3y a third trigger on staff memberships: refused', pg_temp.refused('triggers'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter table identity.staff_invitations disable trigger staff_invitations_immutable;
:run0216
rollback to savepoint s3;
select pg_temp.expect('3z the invitations'' immutability trigger disabled: refused', pg_temp.refused('triggers'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- Columns and checks.
alter table identity.staff_invitations rename column session_account_case to qaorgs_suite_renamed;
:run0216
rollback to savepoint s3;
select pg_temp.expect('3za an invitation column renamed: refused',
  pg_temp.refused('columns', 'identity.staff_invitations.session_account_case text'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter table identity.organization_applications alter column self_service_review_note type varchar(500);
:run0216
rollback to savepoint s3;
select pg_temp.expect('3zb an application column of another type: refused',
  pg_temp.refused('columns', 'identity.organization_applications.self_service_review_note text'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
do $$
declare definition text := (select pg_get_constraintdef(oid) from pg_constraint
                             where conrelid = 'identity.organization_applications'::regclass
                               and conname = 'organization_applications_self_service_probation_ck');
begin
  alter table identity.organization_applications drop constraint organization_applications_self_service_probation_ck;
  execute format('alter table identity.organization_applications add constraint '
    || 'organization_applications_self_service_probation_ck %s not valid', definition);
end $$;
:run0216
rollback to savepoint s3;
select pg_temp.expect('3zc the probation check not validated: refused', pg_temp.refused('checks'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter table identity.organization_applications drop constraint organization_applications_self_service_review_ck;
alter table identity.organization_applications add constraint organization_applications_self_service_review_ck
  check (self_service_reviewed_at is null or approval_mode = 'self_service');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3zd the self-service review check loosened: refused', pg_temp.refused('checks'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
drop index identity.organization_applications_open_cac_product_uq;
:run0216
rollback to savepoint s3;
select pg_temp.expect('3ze the open CAC and product index dropped: refused', pg_temp.refused('checks'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- The members table.
alter table identity.sealed_qa_members force row level security;
:run0216
rollback to savepoint s3;
select pg_temp.expect('3zf the members table''s row-level security forced: refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
drop policy sealed_qa_members_owner on identity.sealed_qa_members;
create policy sealed_qa_members_owner on identity.sealed_qa_members for all
  using (current_user = 'hid_identity_runtime') with check (current_user = 'hid_identity_runtime');
:run0216
rollback to savepoint s3;
select pg_temp.expect('3zg the members policy naming another role: refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter table identity.sealed_qa_members disable trigger sealed_qa_members_not_demo;
:run0216
rollback to savepoint s3;
select pg_temp.expect('3zh the members'' not-demo trigger disabled: refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant insert (member_kind, member_id) on identity.sealed_qa_members to hid_identity_runtime;
:run0216
rollback to savepoint s3;
select pg_temp.expect('3zi a runtime granted INSERT on the members table''s columns: refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- Another owner, an applier that cannot act as the owner, and one that can (roles the migrator cannot act as or
-- create: the superuser pass only).
\if :qo_superuser
alter table identity.staff_invitations owner to hid_identity_runtime;
:run0216
rollback to savepoint s3;
select pg_temp.expect('3zj staff invitations owned by another role: refused (42501)',
  '42501 0216: these are not owned by relb_migrator, the owner of identity.sealed_qa_members: identity.staff_invitations',
  regexp_replace(pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'),
    'not owned by [a-z_0-9]+,', 'not owned by relb_migrator,'));
set local role hid_identity_api_runtime;
:run0216
reset role;
rollback to savepoint s3;
select pg_temp.expect('3zk an applier that neither owns nor inherits the owner: refused (42501)', '42501',
  split_part(pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'), ' ', 1));
select pg_temp.expect('3zk2 in these words', 'true',
  (:'LAST_ERROR_MESSAGE' ~ '^0216: hid_identity_api_runtime must own, or inherit from and be able to SET ROLE to, '
    '[a-z_0-9]+, the owner of identity.sealed_qa_members$')::text);
select relation.relowner::regrole::text as qo_owner from pg_class relation
 where relation.oid = 'identity.sealed_qa_members'::regclass \gset
create role qaorgs_suite_applier nologin;
grant :"qo_owner" to qaorgs_suite_applier;
set local role qaorgs_suite_applier;
:run0216
select pg_temp.expect('3zl an applier that inherits the owner and may SET ROLE to it: applies, the functions the owner''s, its role back',
  'applied | functions after, triggers both, list after | ' || :'qo_owner' || ' | qaorgs_suite_applier',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0216() || ' | '
  || (select string_agg(distinct proc.proowner::regrole::text, ',') from pg_proc proc
       where proc.oid in ('identity.staff_invitations_sealed_qa()'::regprocedure,
                          'identity.staff_memberships_invited_sealed_qa()'::regprocedure))
  || ' | ' || current_user);
reset role;
rollback to savepoint s3;
\endif
select pg_temp.expect('3zm nothing of 0216 is left after the refusals', 'functions none, triggers none, list before',
  pg_temp.made0216());

-- 4. 0216 on the state before it, measuring the locks: without the QA tenant, then with it.
create temporary table qo_locks (label text, table_name text, mode text);
create function pg_temp.record_locks(label text) returns void language sql as $$
  insert into qo_locks
  select label, namespace.nspname || '.' || relation.relname, held.mode
    from pg_locks held
    join pg_class relation on relation.oid = held.relation
    join pg_namespace namespace on namespace.oid = relation.relnamespace
   where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted and relation.relkind in ('r', 'p')
     and namespace.nspname not in ('pg_catalog', 'information_schema')
     and namespace.nspname not like 'pg_temp%' and namespace.nspname not like 'pg_toast%';
$$;
-- The strongest mode taken on each table, between two labels.
create function pg_temp.locks_added(before_label text, after_label text) returns text language sql as $$
  select coalesce(string_agg(strongest.table_name || ' ' || strongest.mode, ', ' order by strongest.table_name), '')
    from (select distinct on (added.table_name) added.table_name, added.mode
            from (select table_name, mode from qo_locks where label = after_label
                  except select table_name, mode from qo_locks where label = before_label) added
           order by added.table_name,
                    array_position(array['AccessExclusiveLock', 'ExclusiveLock', 'ShareRowExclusiveLock', 'ShareLock',
                                         'ShareUpdateExclusiveLock', 'RowExclusiveLock', 'RowShareLock',
                                         'AccessShareLock'], added.mode)) strongest;
$$;
create function pg_temp.declared_locks() returns text language sql immutable as $$
  select 'audit.events RowExclusiveLock, auth.account_roles AccessShareLock, auth.accounts RowShareLock, '
    || 'identity.facilities RowShareLock, identity.organization_applications RowExclusiveLock, '
    || 'identity.organizations RowShareLock, identity.patients RowShareLock, identity.sealed_qa_members AccessShareLock, '
    || 'identity.staff_facility_memberships ShareRowExclusiveLock, identity.staff_invitations ShareRowExclusiveLock';
$$;
-- Each table and mode taken between two labels that the declared set does not cover (no table, or a weaker mode).
create function pg_temp.locks_beyond(before_label text, after_label text) returns text language sql as $$
  select coalesce(string_agg(added.table_name || ' ' || added.mode, ', ' order by added.table_name, added.mode), '')
    from (select table_name, mode from qo_locks where label = after_label
          except select table_name, mode from qo_locks where label = before_label) added
   where not exists (
     select 1 from unnest(string_to_array(pg_temp.declared_locks(), ', ')) declared(entry)
      where split_part(declared.entry, ' ', 1) = added.table_name
        and array_position(array['AccessShareLock', 'RowShareLock', 'RowExclusiveLock', 'ShareUpdateExclusiveLock',
                                 'ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock'], added.mode)
            <= array_position(array['AccessShareLock', 'RowShareLock', 'RowExclusiveLock', 'ShareUpdateExclusiveLock',
                                    'ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock'],
                              split_part(declared.entry, ' ', 2)));
$$;
savepoint s4;
select pg_temp.record_locks('before');
:run0216
select pg_temp.record_locks('after');
select pg_temp.expect('4a without the QA tenant: 0216 applies, writing no application or audit row',
  'applied | functions after, triggers both, list after | 0 | 0',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0216() || ' | '
  || (select count(*)::text from identity.organization_applications where id::text like 'c0a00007-%-00000000001_')
  || ' | ' || (select count(*)::text from audit.events where correlation_id = 'qa-self-service-organisations'));
select pg_temp.expect('4b without the QA tenant: the locks are exactly the declared ones (strongest per table)',
  pg_temp.declared_locks(), pg_temp.locks_added('before', 'after'));
select pg_temp.expect('4c the functions, list and triggers are exactly what the runner left',
  :'objects_applied' || '|' || :'triggers_applied', pg_temp.objects() || '|' || pg_temp.table_triggers());
-- Near-complete states without the tenant are not "already applied".
savepoint s4n;
comment on function identity.staff_invitations_sealed_qa() is 'Changed.';
:run0216
rollback to savepoint s4n;
select pg_temp.expect('4d all of 0216 but a function''s comment: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.staff_memberships_invited_sealed_qa() to public;
:run0216
rollback to savepoint s4n;
select pg_temp.expect('4e all of 0216 with a G10q function granted to PUBLIC: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.admin_list_self_service_facilities(text) to hid_ehr_runtime;
:run0216
rollback to savepoint s4n;
select pg_temp.expect('4f all of 0216 with the list granted to another runtime: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter table identity.staff_invitations disable trigger staff_invitations_sealed_qa;
:run0216
rollback to savepoint s4n;
select pg_temp.expect('4g all of 0216 with the invitation trigger disabled: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
rollback to savepoint s4;
-- QA Hospital's organisation and facility rows without the QA tenant (no member row): the tenant is not installed,
-- so the schema part applies and no application or audit row is written.
insert into identity.organizations (id, name, slug)
values (pg_temp.qa('organization', 1), 'QA Hospital', 'qaorgs-suite-unsealed-qa-hospital');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
values (pg_temp.qa('facility', 1), pg_temp.qa('organization', 1), 'QA Hospital', 'QAORGS-UNSEALED', 'Africa/Lagos',
  true, 'verified');
:run0216
select pg_temp.expect('4g2 QA Hospital''s rows present but not sealed: the schema part applies, no application or audit row',
  'applied | functions after, triggers both, list after | false | 0 | 0',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0216() || ' | '
  || identity.sealed_qa_facility(pg_temp.qa('facility', 1))::text || ' | '
  || (select count(*)::text from identity.organization_applications where id::text like 'c0a00007-%-00000000001_')
  || ' | ' || (select count(*)::text from audit.events where correlation_id = 'qa-self-service-organisations'));
rollback to savepoint s4;

-- With the QA tenant (0123's install, as its suite calls it). QA Laboratory's and QA Pharmacy's order destination
-- answers are read before and after.
select identity.sealed_qa_install() is not null as installed \gset
select (select string_agg(identity.order_route_destination_eligible(facility_id, kind)::text, ',' order by facility_id)
          from (values (pg_temp.qa('facility', 2), 'lab'), (pg_temp.qa('facility', 3), 'pharmacy')) destination(facility_id, kind))
       as destinations_before \gset
delete from qo_locks;
select pg_temp.record_locks('before');
:run0216
select pg_temp.record_locks('after');
select pg_temp.expect('4h with the QA tenant: 0216 applies', 'applied | functions after, triggers both, list after',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0216());
select pg_temp.expect('4i with the QA tenant (whose install took its own locks first): no lock beyond the declared ones',
  '', pg_temp.locks_beyond('before', 'after'));
select pg_temp.expect('4j the three applications, each as written',
  'c0a00007-0000-4000-8000-000000000011 ehr hospital QA Hospital RC00000000000000123011 approved verified self_service none other t t t t; '
  || 'c0a00007-0000-4000-8000-000000000012 laboratory laboratory QA Laboratory RC00000000000000123012 approved verified self_service none other t t t t; '
  || 'c0a00007-0000-4000-8000-000000000013 pharmacy pharmacy QA Pharmacy RC00000000000000123013 approved verified self_service none other t t t t',
  (select string_agg(concat_ws(' ', app.id, app.product_code, app.organization_type, app.organization_name,
            app.cac_registration_number, app.status, app.verification_result, app.approval_mode,
            app.self_service_granted_role, app.self_service_verification_method,
            app.reviewed_by_account_id is null,
            app.first_admin_account_id = pg_temp.qa('account', 6)
              and app.self_service_reviewed_by_account_id = pg_temp.qa('account', 6)
              and app.self_service_probation_ended_by_account_id = pg_temp.qa('account', 6),
            app.organization_id = pg_temp.qa('organization', right(app.id::text, 1)::integer)
              and app.facility_id = pg_temp.qa('facility', right(app.id::text, 1)::integer),
            app.verified_at = app.self_service_reviewed_at and app.verified_at = app.self_service_probation_ended_at
              and app.self_service_released_at is null and app.profile_state is null), '; ' order by app.id)
     from identity.organization_applications app where app.id::text like 'c0a00007-%-00000000001_'));
select pg_temp.expect('4k each QA organisation reviewed with its own type and product, not on probation; staff kinds',
  'hospital ehr reviewed reviewed f {hospital}; laboratory laboratory reviewed reviewed f {laboratory}; '
  || 'pharmacy pharmacy reviewed reviewed f {pharmacy}',
  (select string_agg(concat_ws(' ', state.organization_type, state.product_code, state.review_state,
            identity.facility_self_service_state(pg_temp.qa('facility', n)),
            identity.self_service_on_probation(pg_temp.qa('facility', n)),
            (identity.organization_staff_kinds(pg_temp.qa('organization', n))).organization_kinds), '; ' order by n)
     from generate_series(1, 3) n
     cross join lateral identity.organization_self_service_state(pg_temp.qa('organization', n)) state));
select pg_temp.expect('4l three audit rows, as the system actor at each facility, no name or address',
  '3 | identity.sealed-qa.self-service-add organization-application healthcare-operations migration hid-sealed-qa system '
  || '{"decision": "QA item 5 (owner through the coordinator, 5 December 2026)", "productCode": "ehr", "reviewState": "reviewed", "applicationId": "c0a00007-0000-4000-8000-000000000011", "probationEnded": true, "organizationType": "hospital"}',
  (select count(*)::text from audit.events event_row
    where event_row.correlation_id = 'qa-self-service-organisations' and event_row.actor_type = 'system'
      and event_row.actor_account_id is null and event_row.actor_membership_id is null
      and event_row.organization_id is null and event_row.patient_id is null
      and event_row.facility_id = pg_temp.qa('facility', right(event_row.resource_id, 1)::integer))
  || ' | ' || (select concat_ws(' ', event_row.action, event_row.resource_type, event_row.purpose_of_use,
                 event_row.provenance, event_row.source_system, event_row.actor_type, event_row.details::text)
                 from audit.events event_row where event_row.correlation_id = 'qa-self-service-organisations'
                  and event_row.resource_id = 'c0a00007-0000-4000-8000-000000000011'));
select pg_temp.expect('4m QA Laboratory''s and QA Pharmacy''s order destination answers unchanged', :'destinations_before',
  (select string_agg(identity.order_route_destination_eligible(facility_id, kind)::text, ',' order by facility_id)
     from (values (pg_temp.qa('facility', 2), 'lab'), (pg_temp.qa('facility', 3), 'pharmacy')) destination(facility_id, kind)));
:run0216
select pg_temp.expect('4n with the QA tenant, a second run: already applied', '55000 0216: already applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.expect('4o a second 0123 install inserts nothing beside the self-service rows', '0',
  (identity.sealed_qa_install()->>'inserted'));
savepoint s4t;
delete from identity.organization_applications where id = pg_temp.qa('application', 13);
:run0216
rollback to savepoint s4t;
select pg_temp.expect('4p all of 0216 but one application: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
update identity.organization_applications set self_service_granted_role = 'doctor'
 where id = pg_temp.qa('application', 11);
:run0216
rollback to savepoint s4t;
select pg_temp.expect('4q all of 0216 with an application changed: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
insert into audit.events (correlation_id, actor_type, action, outcome, provenance, source_system, details)
values ('qa-self-service-organisations', 'system', 'identity.sealed-qa.self-service-add', 'success', 'migration',
  'hid-sealed-qa', '{}');
:run0216
rollback to savepoint s4t;
select pg_temp.expect('4r all of 0216 with a fourth audit row: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));

-- 5. Behaviour. The QA tenant is installed and 0216 applied with it (4h). A platform super admin opens staff
-- invitations and facility sign-up; the QA admin and ehr@ have set their passwords (status active); a governed real
-- facility (G) holds existing staff and a dormant account on the owner's domain; a real self-service facility (R) is
-- signed up and reviewed; the demo tenant is installed (0098).
do $$
begin
  if not (select role_row.rolsuper or role_row.rolbypassrls from pg_proc proc
            join pg_roles role_row on role_row.oid = proc.proowner
           where proc.oid = 'platform.control_enabled(text)'::regprocedure) then
    alter table platform.control_settings no force row level security;
  end if;
end $$;
insert into auth.accounts (id, subject, email, display_name, status) values
  (pg_temp.uid('0001', 1), 'synthetic:qaorgs:super', 'super@qaorgs.invalid', 'Qaorgs Super Admin', 'active');
insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason) values
  (pg_temp.uid('0002', 1), pg_temp.uid('0001', 1), 'platform_super_admin', 'platform', 'Qaorgs suite super admin');
update auth.accounts set status = 'active'
 where id in (pg_temp.qa('account', 6), pg_temp.qa('account', 1), pg_temp.qa('account', 7));
-- G: a governed real organisation; person 1 existing staff there with an owner-domain address, person 2 dormant
-- (an ended membership) with an owner-domain address.
insert into identity.organizations (id, name, slug) values (pg_temp.uid('0003', 1), 'Qaorgs Governed Org', 'qaorgs-governed-org');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  (pg_temp.uid('0004', 1), pg_temp.uid('0003', 1), 'Qaorgs Governed Facility', 'QAORGS-GOVERNED', 'Africa/Lagos', true,
   'verified');
insert into auth.accounts (id, subject, email, display_name, status, password_hash, password_algorithm)
select pg_temp.uid('0001', 10 + n), 'synthetic:qaorgs:person-' || n,
       case n when 1 then 'real.staff@healthidentitydirectory.com' else 'real.dormant@healthidentitydirectory.com' end,
       'Real Person ' || chr(64 + n), 'active',
       '$argon2id$v=19$m=65536,t=3,p=1$' || repeat('o', 22) || '$' || repeat('l', 43), 'argon2id'
  from generate_series(1, 2) n;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active)
select pg_temp.uid('0005', 10 + n), pg_temp.uid('0001', 10 + n), 'Real Person ' || chr(64 + n),
       case n when 1 then 'real.staff@healthidentitydirectory.com' else 'real.dormant@healthidentitydirectory.com' end,
       'verified', 'receptionist', true
  from generate_series(1, 2) n;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active)
select pg_temp.uid('0006', 10 + n), pg_temp.uid('0005', 10 + n), pg_temp.uid('0001', 10 + n), pg_temp.uid('0003', 1),
       pg_temp.uid('0004', 1), 'receptionist', 'receptionist', true, n = 1
  from generate_series(1, 2) n;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
values (pg_temp.uid('0002', 11), pg_temp.uid('0001', 11), 'receptionist', 'facility', pg_temp.uid('0006', 11),
  pg_temp.uid('0004', 1), 'Qaorgs suite governed receptionist');
select identity.sealed_demo_install() is not null as demo_installed \gset
update auth.accounts set status = 'active' where id = '98d00003-0000-4000-8000-000000000001';

create function pg_temp.as_super(correlation text) returns void language sql as $f$
  select set_config('app.actor_subject', 'synthetic:qaorgs:super', true), set_config('app.membership_id', '', true),
    set_config('app.facility_id', '', true), set_config('app.correlation_id', correlation, true),
    set_config('app.purpose_of_use', 'healthcare-operations', true);
$f$;
create function pg_temp.as_public(correlation text) returns void language sql as $f$
  select set_config('app.actor_subject', 'system:auth', true), set_config('app.membership_id', '', true),
    set_config('app.facility_id', '', true), set_config('app.correlation_id', correlation, true),
    set_config('app.purpose_of_use', '', true);
$f$;
-- The QA admin at QA facility n (1 Hospital, 2 Laboratory, 3 Pharmacy).
create function pg_temp.as_qa_admin(n integer, correlation text) returns void language sql as $f$
  select set_config('app.actor_subject', 'sealed-qa:' || pg_temp.qa('account', 6), true),
    set_config('app.membership_id', pg_temp.qa('membership', 60 + n)::text, true),
    set_config('app.facility_id', pg_temp.qa('facility', n)::text, true),
    set_config('app.correlation_id', correlation, true), set_config('app.purpose_of_use', 'healthcare-operations', true);
$f$;
create function pg_temp.as_staff(subject text, membership uuid, facility uuid, correlation text) returns void
language sql as $f$
  select set_config('app.actor_subject', subject, true), set_config('app.membership_id', membership::text, true),
    set_config('app.facility_id', facility::text, true), set_config('app.correlation_id', correlation, true),
    set_config('app.purpose_of_use', 'healthcare-operations', true);
$f$;
create function pg_temp.as_person(subject text, correlation text) returns void language sql as $f$
  select set_config('app.actor_subject', subject, true), set_config('app.membership_id', '', true),
    set_config('app.facility_id', '', true), set_config('app.correlation_id', correlation, true),
    set_config('app.purpose_of_use', 'healthcare-operations', true);
$f$;
create function pg_temp.hmac(label text) returns char(64) language sql as $f$
  select encode(sha256(('qaorgs-' || label)::bytea), 'hex')::char(64)
$f$;
-- An invitation by the current staff context, k its number.
create function pg_temp.invite(k integer, invitee_email text, role_code text default 'receptionist',
  licence_body text default null, licence_number text default null) returns uuid language sql as $f$
  select created.invitation_id from identity.create_staff_invitation(pg_temp.uid('0097', k), pg_temp.uid('0096', k),
    'Invited Person', invitee_email, role_code, licence_body, licence_number, 'facility-staff-attestation-v1',
    'qaorgs-suite-key-' || lpad(k::text, 6, '0'), pg_temp.hmac('request-' || k), pg_temp.hmac('link-' || k),
    pg_temp.hmac('code-' || k), 'v1') created
$f$;
-- Open by link, prepare and accept with a password: the answers, joined.
create function pg_temp.open_prepare(k integer) returns text language plpgsql as $f$
declare opened record; prepared record;
begin
  select * into opened from identity.open_staff_invitation(pg_temp.uid('0097', k), pg_temp.hmac('link-' || k), null,
    null, pg_temp.hmac('session-' || k));
  if opened.result <> 'ready' then return 'open ' || opened.result; end if;
  select * into prepared from identity.prepare_staff_invitation_acceptance(pg_temp.hmac('session-' || k));
  return 'open ready ' || opened.account_case || ', prepare ' || prepared.result || ' ' || coalesce(prepared.account_case, '');
end
$f$;
create function pg_temp.accept(k integer) returns text language plpgsql as $f$
declare accepted record;
begin
  select * into accepted from identity.accept_staff_invitation_with_password(pg_temp.hmac('session-' || k),
    '$argon2id$v=19$m=65536,t=3,p=1$' || repeat('q', 22) || '$' || repeat('r', 43));
  return 'accepted ' || accepted.account_case || ' ' || accepted.role_code;
exception when others then
  return 'refused ' || sqlstate || ' ' || sqlerrm;
end
$f$;
-- A command's answer: 'ok', or the SQLSTATE and message it raised.
create function pg_temp.try(statement text) returns text language plpgsql as $f$
begin
  execute statement;
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$f$;
create function pg_temp.profile(trading text) returns jsonb language sql as $f$
  select jsonb_build_object(
    'trading_name', trading, 'ownership', 'private', 'care_level', 'secondary',
    'address_line', '1 Test Road, Ikeja', 'city', 'Lagos', 'state_code', 'LA', 'lga', 'Ikeja',
    'gps_latitude', 6.6018, 'gps_longitude', 3.3515, 'phone_e164', '+2348000000216',
    'email', 'front.desk@healthidentitydirectory.com', 'bed_count', 10, 'operating_hours', 'Mon-Sun 24 hours',
    'emergency_24h', false, 'departments', jsonb_build_array('general_outpatient', 'laboratory'),
    'services_offered', 'Test services for the owner''s testing',
    'smoh_licence_number', 'LSMOH/2026/0216', 'has_registry_id', false, 'registry_id', null,
    'has_nhia_accreditation', false, 'nhia_accreditation_number', null,
    'medical_director_name', 'Dr Test Director', 'medical_director_mdcn', 'MDCN/00216',
    'expected_staff', 5, 'migrating_records', false, 'needs_interoperability', false)
$f$;
-- Identity's counts: the platform overview and, where 0170 is applied, its three, as the super admin, in one line.
\if :qo_has0170
create function pg_temp.platform_counts() returns text language sql as $f$
  select (select row_to_json(overview)::text from identity.admin_platform_overview() overview) || ' | '
    || (select coalesce(string_agg(row_to_json(counts)::text, ',' order by counts.day), '')
          from identity.admin_activity_counts(7) counts) || ' | '
    || (select row_to_json(summary)::text from identity.admin_activity_summary(7) summary) || ' | '
    || (select coalesce(string_agg(row_to_json(failure_row)::text, ',' order by failure_row.code), '')
          from identity.admin_message_failures(7) failure_row)
$f$;
\else
create function pg_temp.platform_counts() returns text language sql as $f$
  select (select row_to_json(overview)::text from identity.admin_platform_overview() overview) || ' | no 0170'
$f$;
\endif
grant execute on function pg_temp.as_super(text), pg_temp.as_public(text), pg_temp.as_qa_admin(integer, text),
  pg_temp.as_staff(text, uuid, uuid, text), pg_temp.as_person(text, text), pg_temp.hmac(text),
  pg_temp.invite(integer, text, text, text, text), pg_temp.open_prepare(integer), pg_temp.accept(integer),
  pg_temp.try(text), pg_temp.profile(text), pg_temp.qa(text, integer), pg_temp.uid(text, integer),
  pg_temp.expect(text, text, text), pg_temp.platform_counts(), pg_temp.lane_pins(), pg_temp.lane_state(text)
  to hid_identity_api_runtime;

\if :qo_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.as_super('qaorgs-open-controls');
select platform.admin_set_control('provider_self_service_enabled', true,
  (select control.row_version from platform.admin_list_controls() control
    where control.control_key = 'provider_self_service_enabled'), 'Qaorgs suite opens facility sign-up');
select platform.admin_set_control('staff_invitations_enabled', true,
  (select control.row_version from platform.admin_list_controls() control
    where control.control_key = 'staff_invitations_enabled'), 'Qaorgs suite opens staff invitations');
-- R: a real hospital signs up and is reviewed, its first 30 days ended.
select pg_temp.as_public('qaorgs-signup-0001');
do $$
declare
  application_id uuid;
  current_application record;
  activated record;
begin
  application_id := identity.submit_self_service_organization_application('ehr', 'hospital', 'RC9921600010',
    'Ronke Real Admin', 'ronke@qaorgs-real.invalid');
  select * into current_application from identity.public_get_organization_application('RC9921600010',
    'ronke@qaorgs-real.invalid', 'ehr');
  perform identity.public_record_organization_cac_result(application_id, current_application.row_version, 'verified',
    '921610', 'RC9921600010', 'Ronke Real Hospital Ltd', 'Private Company Limited by Shares', '2019-03-04',
    '4 Real Street, Lagos', 'active');
  perform identity.begin_self_service_provider_enrollment('RC9921600010', 'ronke@qaorgs-real.invalid', 'ehr',
    pg_temp.uid('0090', 1), pg_temp.hmac('otp-real'), 'Ronke Real Admin', 'hospital');
  perform identity.verify_organization_profile_completion_challenge(pg_temp.uid('0090', 1), pg_temp.hmac('otp-real'),
    pg_temp.hmac('signup-session-real'));
  select * into activated from identity.activate_self_service_provider_enrollment(pg_temp.hmac('signup-session-real'),
    '$argon2id$v=19$m=65536,t=3,p=1$' || repeat('a', 22) || '$' || repeat('b', 43));
  perform set_config('hid.test.r_app', application_id::text, true);
  perform set_config('hid.test.r_facility', activated.facility_id::text, true);
  perform set_config('hid.test.r_account', activated.account_id::text, true);
end $$;
select pg_temp.as_super('qaorgs-review-0001');
do $$
declare listed record; reviewed record;
begin
  select * into listed from identity.admin_list_self_service_facilities('unreviewed') item
   where item.application_id = current_setting('hid.test.r_app')::uuid;
  select * into reviewed from identity.admin_review_self_service_facility(listed.application_id, listed.row_version,
    'Checked the company and its administrator', 'none', 'cac_registered_contact', null, null);
  perform identity.admin_end_self_service_probation(listed.application_id, reviewed.row_version,
    'Qaorgs suite needs the normal limits');
end $$;
reset role;
select set_config('hid.test.r_membership', (select membership.id::text from identity.staff_facility_memberships membership
  where membership.account_id = current_setting('hid.test.r_account')::uuid), true) as r_membership \gset
\if :qo_as_runtime
set local role hid_identity_api_runtime;
\endif

-- 5a. The QA admin's Staff page and facility profile at each QA facility.
do $$
declare state record; read_back record; saved record;
begin
  for n in 1 .. 3 loop
    perform pg_temp.as_qa_admin(n, 'qaorgs-staff-page-' || n);
    select * into state from identity.facility_staff_management_state();
    perform pg_temp.expect('5a' || n || ' the QA admin''s Staff page at QA facility ' || n,
      (array['hospital ehr', 'laboratory laboratory', 'pharmacy pharmacy'])[n] || ' reviewed f t '
        || (array[case pg_temp.lane_state('identity.staff_invitable_roles(text,text)')
                    when 'release J' then '{doctor,nurse,lab,pharmacist,receptionist,cashier,billing_officer,community_health_worker}'
                    when 'dc90a888' then '{doctor,nurse,lab,pharmacist,receptionist,cashier,billing_officer}'
                    else 'neither pinned body' end,
                  '{lab,receptionist,cashier}', '{pharmacist,receptionist,cashier}'])[n],
      concat_ws(' ', state.organization_type, state.product_code, state.review_state, state.on_probation,
        state.invitations_open, state.invitable_roles::text));
    select * into read_back from identity.read_facility_profile();
    select * into saved from identity.set_facility_profile(0, pg_temp.profile('QA Facility ' || n),
      'qaorgs-profile-' || n, encode(sha256(('qaorgs-profile-' || n)::bytea), 'hex'));
    perform pg_temp.expect('5a' || n || 'b the QA admin reads and saves the facility profile',
      pg_temp.qa('facility', n)::text || ' reviewed 1 f',
      concat_ws(' ', read_back.facility_id, read_back.review_state, saved.row_version, saved.replayed));
  end loop;
end $$;

-- 5b. An owner-domain address invited at QA Hospital: a new account, sealed by its acceptance before G2q reads it.
select pg_temp.as_qa_admin(1, 'qaorgs-invite-1');
select pg_temp.invite(1, 'qa5.receptionist@healthidentitydirectory.com') is not null as invited \gset
select pg_temp.as_public('qaorgs-accept-1');
select pg_temp.expect('5b the QA invitation opens for a new account and is ready to accept',
  'open ready new, prepare ready new', pg_temp.open_prepare(1));
savepoint s5;
reset role;
drop trigger staff_memberships_invited_sealed_qa on identity.staff_facility_memberships;
\if :qo_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5c with the seal trigger dropped, the same acceptance is refused by G2q',
  'refused 42501 SEALED_QA_MEMBERSHIP_REFUSED', pg_temp.accept(1));
reset role;
rollback to savepoint s5;
\if :qo_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.expect('5d with it, the acceptance creates the account', 'accepted new receptionist', pg_temp.accept(1));
reset role;
select pg_temp.expect('5e the new account is a sealed QA account, at QA Hospital only, made by the invitation',
  'true | ' || pg_temp.qa('facility', 1)::text || ' | receptionist | true | accepted',
  (select identity.sealed_qa_account(account.id)::text || ' | '
          || (select string_agg(membership.facility_id::text, ',') from identity.staff_facility_memberships membership
               where membership.account_id = account.id) || ' | '
          || (select string_agg(assignment.role_code, ',') from auth.account_roles assignment
               where assignment.account_id = account.id) || ' | '
          || (account.subject = 'staff-invitation:' || account.id)::text || ' | '
          || (select invitation.status from identity.staff_invitations invitation
               where invitation.id = pg_temp.uid('0097', 1) and invitation.accepted_account_id = account.id)
     from auth.accounts account where account.email = 'qa5.receptionist@healthidentitydirectory.com'));
select pg_temp.expect('5f the seal was written in the acceptance, before the role row', 'true',
  (select (member.recorded_at <= assignment.granted_at)::text
     from auth.accounts account
     join identity.sealed_qa_members member on member.member_kind = 'account' and member.member_id = account.id
     join auth.account_roles assignment on assignment.account_id = account.id
    where account.email = 'qa5.receptionist@healthidentitydirectory.com'));
\if :qo_as_runtime
set local role hid_identity_api_runtime;
\endif

-- 5g. A non-owner-domain address at a QA facility is refused and nothing is written; an owner-domain address in any
-- case and with blanks is invited.
select pg_temp.as_qa_admin(1, 'qaorgs-invite-2');
select pg_temp.try($q$select pg_temp.invite(2, 'someone@example.invalid')$q$) as answer_outside \gset
select pg_temp.try($q$select pg_temp.invite(3, 'someone@healthidentitydirectory.com.example.invalid')$q$)
       as answer_lookalike \gset
select pg_temp.try($q$select pg_temp.invite(14, 'someone@nothealthidentitydirectory.com')$q$) as answer_suffix \gset
select pg_temp.try($q$select pg_temp.invite(15, 'someone@mail.healthidentitydirectory.com')$q$) as answer_subdomain \gset
select pg_temp.try($q$select pg_temp.invite(16, 'a!b@healthidentitydirectory.com')$q$) as answer_local_part \gset
select pg_temp.try($q$select pg_temp.invite(17, 'qa5+x@healthidentitydirectory.com')$q$) as answer_plus \gset
select pg_temp.as_qa_admin(2, 'qaorgs-invite-4');
select pg_temp.try($q$select pg_temp.invite(4, '  QA5.Mixed@HealthIdentityDirectory.COM ')$q$) as answer_mixed \gset
reset role;
select pg_temp.expect('5g a QA facility invites an address outside the owner''s domain: refused, nothing written',
  '22023 STAFF_INVITATION_EMAIL_NOT_ALLOWED | 0 | 0',
  :'answer_outside' || ' | '
  || (select count(*)::text from identity.staff_invitations where invitee_email = 'someone@example.invalid') || ' | '
  || (select count(*)::text from identity.staff_invitation_sends where invitee_email = 'someone@example.invalid'));
select pg_temp.expect('5h a look-alike domain is refused too', '22023 STAFF_INVITATION_EMAIL_NOT_ALLOWED',
  :'answer_lookalike');
select pg_temp.expect('5h2 another domain ending in the owner''s name, a subdomain and a local part the helper refuses: each refused, nothing written',
  '22023 STAFF_INVITATION_EMAIL_NOT_ALLOWED | 22023 STAFF_INVITATION_EMAIL_NOT_ALLOWED | '
  || '22023 STAFF_INVITATION_EMAIL_NOT_ALLOWED | 0 | 0',
  :'answer_suffix' || ' | ' || :'answer_subdomain' || ' | ' || :'answer_local_part' || ' | '
  || (select count(*)::text from identity.staff_invitations
       where invitee_email in ('someone@nothealthidentitydirectory.com', 'someone@mail.healthidentitydirectory.com',
                               'a!b@healthidentitydirectory.com')) || ' | '
  || (select count(*)::text from identity.staff_invitation_sends
       where invitee_email in ('someone@nothealthidentitydirectory.com', 'someone@mail.healthidentitydirectory.com',
                               'a!b@healthidentitydirectory.com')));
select pg_temp.expect('5h3 a plus-address on the owner''s domain is invited',
  'ok | qa5+x@healthidentitydirectory.com',
  :'answer_plus' || ' | ' || (select invitee_email from identity.staff_invitations where id = pg_temp.uid('0097', 17)));
select pg_temp.expect('5i an owner-domain address in capitals and with blanks is invited, stored lower case',
  'ok | qa5.mixed@healthidentitydirectory.com',
  :'answer_mixed' || ' | ' || (select invitee_email from identity.staff_invitations where id = pg_temp.uid('0097', 4)));
select pg_temp.expect('5j changing a QA invitation''s address: refused by 0086''s guard, first',
  '55000 STAFF_INVITATION_IMMUTABLE',
  pg_temp.try($q$update identity.staff_invitations set invitee_email = 'someone@example.invalid'
                 where id = pg_temp.uid('0097', 4)$q$));
savepoint s5;
alter table identity.staff_invitations disable trigger staff_invitations_immutable;
select pg_temp.expect('5k with the guard disabled, G10q refuses the changed address itself',
  '22023 STAFF_INVITATION_EMAIL_NOT_ALLOWED',
  pg_temp.try($q$update identity.staff_invitations set invitee_email = 'someone@example.invalid'
                 where id = pg_temp.uid('0097', 4)$q$));
insert into identity.staff_invitations (id, organization_id, facility_id, invited_by_account_id,
  invited_by_membership_id, invitee_name, invitee_email, role_code, attestation_version, attested_at,
  link_token_hmac, email_code_hmac, key_version, last_sent_at, last_send_id, expires_at, idempotency_key,
  request_sha256, correlation_id)
values (pg_temp.uid('0097', 30), pg_temp.uid('0003', 1), pg_temp.uid('0004', 1), pg_temp.uid('0001', 11),
  pg_temp.uid('0006', 11), 'Real Invitee', 'someone@example.invalid', 'receptionist', 'facility-staff-attestation-v1',
  clock_timestamp(), pg_temp.hmac('link-30'), pg_temp.hmac('code-30'), 'v1', clock_timestamp(), pg_temp.uid('0096', 30),
  clock_timestamp() + interval '7 days', 'qaorgs-suite-key-000030', pg_temp.hmac('request-30'), 'qaorgs-suite-move');
select pg_temp.expect('5k1 with the guard disabled, G10q refuses a real facility''s outside invitation moved to QA Hospital',
  '22023 STAFF_INVITATION_EMAIL_NOT_ALLOWED',
  pg_temp.try($q$update identity.staff_invitations set organization_id = pg_temp.qa('organization', 1),
                   facility_id = pg_temp.qa('facility', 1), invited_by_account_id = pg_temp.qa('account', 6),
                   invited_by_membership_id = pg_temp.qa('membership', 61)
                 where id = pg_temp.uid('0097', 30)$q$));
rollback to savepoint s5;
-- Defence in depth: with the invitation rule disabled, an address outside the owner's domain reaches acceptance; its
-- new account is not sealed, so G2q refuses it.
savepoint s5;
alter table identity.staff_invitations disable trigger staff_invitations_sealed_qa;
\if :qo_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.as_qa_admin(1, 'qaorgs-invite-12');
select pg_temp.invite(12, 'outsider@example.invalid') is not null as invited \gset
select pg_temp.as_public('qaorgs-accept-12');
select pg_temp.open_prepare(12) || ' | ' || pg_temp.accept(12) as outsider_answer \gset
reset role;
rollback to savepoint s5;
select pg_temp.expect('5k2 an outside address that slipped past the invitation rule: its new account is not sealed, G2q refuses',
  'open ready new, prepare ready new | refused 42501 SEALED_QA_MEMBERSHIP_REFUSED', :'outsider_answer');
-- The seal's conditions one at a time, by direct inserts at QA Hospital as the applier. Probe k makes its own account
-- (subject staff-invitation:<its id>, active), its staff record with the same email, and a pending QA Hospital
-- invitation for that owner-domain address and the receptionist role with an acceptance for a new account under way
-- (session case new, a live session, no accepted account); it has no membership, patient record or role. Then one
-- condition is broken (or none, the control) and its receptionist membership at QA Hospital is inserted. The answer:
-- joined or the refusal, and whether a member row for the account exists afterwards.
create function pg_temp.seal_probe(k integer, variant text) returns text language plpgsql as $f$
declare
  probe_account constant uuid := pg_temp.uid('0001', 200 + k);
  probe_staff constant uuid := pg_temp.uid('0005', 200 + k);
  address constant text := 'qa5.seal' || k || '@healthidentitydirectory.com';
  membership_role constant text := case variant when 'role_differs' then 'cashier' else 'receptionist' end;
  outcome text;
begin
  insert into auth.accounts (id, subject, email, display_name, status)
  values (probe_account, case variant when 'subject' then 'synthetic:qaorgs:seal-' || k
                                      else 'staff-invitation:' || probe_account end,
          address, 'Seal Probe', case variant when 'locked' then 'locked' else 'active' end);
  insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active)
  values (probe_staff, probe_account, 'Seal Probe',
          case variant when 'staff_email' then 'qa5.other' || k || '@healthidentitydirectory.com' else address end,
          'verified', 'receptionist', true);
  insert into identity.staff_invitations (id, organization_id, facility_id, invited_by_account_id,
    invited_by_membership_id, invitee_name, invitee_email, role_code, attestation_version, attested_at,
    link_token_hmac, email_code_hmac, key_version, last_sent_at, last_send_id, expires_at, idempotency_key,
    request_sha256, correlation_id, session_hmac, session_expires_at, session_account_case, session_account_id,
    session_account_row_version, session_account_token_version)
  values (pg_temp.uid('0097', 200 + k), pg_temp.qa('organization', 1), pg_temp.qa('facility', 1),
    pg_temp.qa('account', 6), pg_temp.qa('membership', 61), 'Seal Probe', address, 'receptionist',
    'facility-staff-attestation-v1', clock_timestamp(), pg_temp.hmac('seal-link-' || k),
    pg_temp.hmac('seal-code-' || k), 'v1', clock_timestamp(), pg_temp.uid('0096', 200 + k),
    clock_timestamp() + interval '7 days', 'qaorgs-seal-key-' || lpad(k::text, 6, '0'),
    pg_temp.hmac('seal-request-' || k), 'qaorgs-seal-' || k, pg_temp.hmac('seal-session-' || k),
    clock_timestamp() + case variant when 'expired_session' then interval '-1 minute' else interval '1 hour' end,
    case variant when 'dormant_case' then 'dormant_staff' else 'new' end,
    case variant when 'dormant_case' then probe_account end, case variant when 'dormant_case' then 1 end,
    case variant when 'dormant_case' then 1 end);
  if variant = 'had_membership' then
    insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
      membership_role, app_role, is_primary, active)
    values (pg_temp.uid('0006', 300 + k), probe_staff, probe_account, pg_temp.uid('0003', 1), pg_temp.uid('0004', 1),
      'receptionist', 'receptionist', true, false);
  elsif variant = 'patient_record' then
    insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, gender, dob, status)
    values (pg_temp.uid('0009', 200 + k), probe_account, 'HID-E2SEAL', 'Seal', 'Probe', 'Seal Probe', 'female',
      '1990-01-01', 'active');
  elsif variant = 'role_row' then
    insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason)
    values (pg_temp.uid('0002', 200 + k), probe_account, 'platform_super_admin', 'platform', 'Qaorgs seal probe role');
  end if;
  begin
    insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
      membership_role, app_role, is_primary, active)
    values (pg_temp.uid('0006', 200 + k),
      case variant when 'other_staff' then pg_temp.uid('0005', 11) else probe_staff end, probe_account,
      pg_temp.qa('organization', 1), pg_temp.qa('facility', 1), membership_role, membership_role, true, true);
    outcome := 'joined';
  exception when others then
    outcome := sqlstate || ' ' || sqlerrm;
  end;
  return outcome || ', sealed ' || exists (select 1 from identity.sealed_qa_members member
                                             where member.member_id = probe_account);
end
$f$;
savepoint s5p;
do $$
declare probe record;
begin
  for probe in
    select listed.k, listed.variant, listed.label from (values
      (1, 'control', 'an account that meets every condition joins QA Hospital and is sealed'),
      (2, 'subject', 'made another way (not an invitation''s subject)'),
      (3, 'locked', 'not active (locked)'),
      (4, 'dormant_case', 'the acceptance under way is for a dormant account'),
      (5, 'expired_session', 'the acceptance session had lapsed'),
      (6, 'had_membership', 'it already has a membership (ended, at a real facility)'),
      (7, 'patient_record', 'it has a patient record'),
      (8, 'role_row', 'it has a role row (platform)'),
      (9, 'staff_email', 'its staff record has another email'),
      (10, 'role_differs', 'the membership''s role is not the invitation''s'),
      (11, 'other_staff', 'the membership names another account''s staff record')) listed(k, variant, label)
    order by listed.k
  loop
    perform pg_temp.expect('5k3 ' || chr(96 + probe.k) || ' the seal: ' || probe.label
        || case when probe.k = 1 then '' else ': refused by G2q, no member row' end,
      case when probe.k = 1 then 'joined, sealed true' else '42501 SEALED_QA_MEMBERSHIP_REFUSED, sealed false' end,
      pg_temp.seal_probe(probe.k, probe.variant));
  end loop;
end $$;
rollback to savepoint s5p;
\if :qo_as_runtime
set local role hid_identity_api_runtime;
\endif

-- 5l. A real login cannot join a QA facility, and stays real.
select pg_temp.as_qa_admin(1, 'qaorgs-invite-5');
select pg_temp.invite(5, 'real.staff@healthidentitydirectory.com') is not null as invited \gset
select pg_temp.invite(6, 'real.dormant@healthidentitydirectory.com') is not null as invited \gset
select pg_temp.as_person('synthetic:qaorgs:person-1', 'qaorgs-signed-in-5');
select pg_temp.expect('5l existing real staff on the owner''s domain accepts signed in: refused by G2q',
  '42501 SEALED_QA_MEMBERSHIP_REFUSED',
  pg_temp.try($q$select identity.accept_staff_invitation_for_account(pg_temp.uid('0097', 5), pg_temp.hmac('link-5'),
                 null)$q$));
select pg_temp.as_public('qaorgs-accept-6');
select pg_temp.expect('5m a dormant real staff account opens and accepts: refused by G2q',
  'open ready dormant_staff, prepare ready dormant_staff | refused 42501 SEALED_QA_MEMBERSHIP_REFUSED',
  pg_temp.open_prepare(6) || ' | ' || pg_temp.accept(6));
reset role;
select pg_temp.expect('5n both real accounts stay real, with no QA membership', 'false false 0',
  identity.sealed_qa_account(pg_temp.uid('0001', 11))::text || ' ' || identity.sealed_qa_account(pg_temp.uid('0001', 12))::text
  || ' ' || (select count(*)::text from identity.staff_facility_memberships membership
              where membership.account_id in (pg_temp.uid('0001', 11), pg_temp.uid('0001', 12))
                and identity.sealed_qa_facility(membership.facility_id)));
\if :qo_as_runtime
set local role hid_identity_api_runtime;
\endif
-- A QA login (ehr@, existing QA staff) invited by the real self-service hospital: refused by G2q.
select pg_temp.as_staff('org-onboarding:' || current_setting('hid.test.r_account'),
  current_setting('hid.test.r_membership')::uuid, current_setting('hid.test.r_facility')::uuid, 'qaorgs-invite-7');
select pg_temp.invite(7, 'ehr@healthidentitydirectory.com') is not null as invited \gset
select pg_temp.as_person('sealed-qa:' || pg_temp.qa('account', 1), 'qaorgs-signed-in-7');
select pg_temp.expect('5o ehr@ (a QA login) accepts a real facility''s invitation: refused by G2q',
  '42501 SEALED_QA_MEMBERSHIP_REFUSED',
  pg_temp.try($q$select identity.accept_staff_invitation_for_account(pg_temp.uid('0097', 7), pg_temp.hmac('link-7'),
                 null)$q$));
-- outreach@ (a dormant QA login) joins QA Laboratory.
select pg_temp.as_qa_admin(2, 'qaorgs-invite-8');
select pg_temp.invite(8, 'outreach@healthidentitydirectory.com') is not null as invited \gset
select pg_temp.as_public('qaorgs-accept-8');
select pg_temp.expect('5p outreach@ (dormant QA) opens and joins QA Laboratory',
  'open ready dormant_staff, prepare ready dormant_staff | accepted dormant_staff receptionist',
  pg_temp.open_prepare(8) || ' | ' || pg_temp.accept(8));
reset role;
select pg_temp.expect('5q outreach@ is still exactly one QA member, now with a membership at QA Laboratory',
  '1 | ' || pg_temp.qa('facility', 2)::text,
  (select count(*)::text from identity.sealed_qa_members member
    where member.member_kind = 'account' and member.member_id = pg_temp.qa('account', 7)) || ' | '
  || (select string_agg(membership.facility_id::text, ',') from identity.staff_facility_memberships membership
       where membership.account_id = pg_temp.qa('account', 7) and membership.active));

-- 5r. A real facility's invitation and acceptance are unchanged: the same answers and rows with G10q dropped.
create function pg_temp.real_run(k integer) returns text language plpgsql as $f$
begin
  perform pg_temp.as_staff('org-onboarding:' || current_setting('hid.test.r_account'),
    current_setting('hid.test.r_membership')::uuid, current_setting('hid.test.r_facility')::uuid, 'qaorgs-real-' || k);
  perform pg_temp.invite(k, 'new.real' || k || '@example.invalid');
  perform pg_temp.as_public('qaorgs-real-accept-' || k);
  return pg_temp.open_prepare(k) || ' | ' || pg_temp.accept(k);
end
$f$;
-- The rows a real acceptance wrote (read as the applier).
create function pg_temp.real_rows(k integer) returns text language sql as $f$
  select concat_ws(' ', identity.sealed_qa_account(account.id), account.status, account.subject like 'staff-invitation:%',
           membership.membership_role, membership.active, membership.is_primary,
           membership.facility_id = current_setting('hid.test.r_facility')::uuid, assignment.role_code,
           invitation.status, invitation.accepted_account_case,
           (select count(*) from identity.staff_licence_attestations attestation where attestation.account_id = account.id),
           (select count(*) from audit.events event_row where event_row.resource_id = invitation.id::text))
    from auth.accounts account
    join identity.staff_facility_memberships membership on membership.account_id = account.id
    join auth.account_roles assignment on assignment.membership_id = membership.id
    join identity.staff_invitations invitation on invitation.accepted_account_id = account.id
   where account.email = 'new.real' || k || '@example.invalid';
$f$;
grant execute on function pg_temp.real_run(integer) to hid_identity_api_runtime;
savepoint s5r;
\if :qo_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.real_run(9) as real_with_answers \gset
reset role;
select :'real_with_answers' || ' | ' || pg_temp.real_rows(9) as real_with \gset
rollback to savepoint s5r;
drop trigger staff_invitations_sealed_qa on identity.staff_invitations;
drop trigger staff_memberships_invited_sealed_qa on identity.staff_facility_memberships;
\if :qo_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.real_run(9) as real_without_answers \gset
reset role;
select :'real_without_answers' || ' | ' || pg_temp.real_rows(9) as real_without \gset
rollback to savepoint s5r;
select pg_temp.expect('5r a real facility invites and accepts a new account exactly as without G10q', :'real_without',
  :'real_with');
select pg_temp.expect('5s and that account is real, active, with its membership and role',
  'open ready new, prepare ready new | accepted new receptionist | f active t receptionist t t t receptionist accepted new 0 3',
  :'real_with');

-- A real facility may invite an owner-domain address: the new account is real, not sealed, and works there.
savepoint s5r;
\if :qo_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.as_staff('org-onboarding:' || current_setting('hid.test.r_account'),
  current_setting('hid.test.r_membership')::uuid, current_setting('hid.test.r_facility')::uuid, 'qaorgs-invite-13');
select pg_temp.invite(13, 'qa5.real.domain@healthidentitydirectory.com') is not null as invited \gset
select pg_temp.as_public('qaorgs-accept-13');
select pg_temp.open_prepare(13) || ' | ' || pg_temp.accept(13) as real_domain_answer \gset
reset role;
select pg_temp.expect('5s2 a real facility invites a new owner-domain address: a real account at the real facility',
  'open ready new, prepare ready new | accepted new receptionist | false | ' || current_setting('hid.test.r_facility'),
  :'real_domain_answer' || ' | '
  || (select identity.sealed_qa_account(account.id)::text || ' | ' || membership.facility_id::text
        from auth.accounts account
        join identity.staff_facility_memberships membership on membership.account_id = account.id
       where account.email = 'qa5.real.domain@healthidentitydirectory.com'));
rollback to savepoint s5r;

-- 5t. The demo facility stays refused.
\if :qo_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.as_staff('sealed-demo:98d00003-0000-4000-8000-000000000001', '98d00005-0000-4000-8000-000000000001',
  '98d00002-0000-4000-8000-000000000001', 'qaorgs-demo');
select pg_temp.expect('5t the demo administrator''s Staff page and facility profile: STAFF_MANAGEMENT_NOT_AVAILABLE',
  '42501 STAFF_MANAGEMENT_NOT_AVAILABLE | 42501 STAFF_MANAGEMENT_NOT_AVAILABLE',
  pg_temp.try('select identity.facility_staff_management_state()') || ' | '
  || pg_temp.try('select identity.read_facility_profile()'));

-- 5u. Queues and counts.
select pg_temp.as_super('qaorgs-queues');
select pg_temp.expect('5u support''s self-service list shows no QA row in any state, and still shows the real hospital',
  'all 0 1 | reviewed 0 1 | unreviewed 0 0',
  (select string_agg(listed.state || ' ' || listed.qa || ' ' || listed.real, ' | ' order by listed.state)
     from (select state,
                  (select count(*) from identity.admin_list_self_service_facilities(state) item
                    where item.facility_id = any (array[pg_temp.qa('facility', 1), pg_temp.qa('facility', 2),
                                                        pg_temp.qa('facility', 3)])) as qa,
                  (select count(*) from identity.admin_list_self_service_facilities(state) item
                    where item.facility_id = current_setting('hid.test.r_facility')::uuid) as real
             from unnest(array['all', 'reviewed', 'unreviewed']) state) listed));
select pg_temp.expect('5v support''s open applications list no QA row', '0',
  (select count(*)::text from identity.admin_list_open_self_service_applications(null) item
    where item.application_id::text like 'c0a00007-%'));
select pg_temp.platform_counts() as counts_before \gset
select pg_temp.as_qa_admin(3, 'qaorgs-invite-10');
select pg_temp.invite(10, 'qa5.pharmacy@healthidentitydirectory.com') is not null as invited \gset
select pg_temp.as_public('qaorgs-accept-10');
select pg_temp.expect('5w a second QA acceptance, at QA Pharmacy',
  'open ready new, prepare ready new | accepted new receptionist', pg_temp.open_prepare(10) || ' | ' || pg_temp.accept(10));
select pg_temp.as_super('qaorgs-counts');
select pg_temp.expect('5x the platform overview (and 0170''s counts, where applied) are the same after a QA acceptance',
  :'counts_before',
  pg_temp.platform_counts());
select (overview.active_memberships)::text as memberships_before from identity.admin_platform_overview() overview \gset
select pg_temp.real_run(11) is not null as real_run \gset
select pg_temp.as_super('qaorgs-counts-2');
select pg_temp.expect('5y a real acceptance moves active memberships by one',
  ((:'memberships_before')::bigint + 1)::text,
  (select overview.active_memberships::text from identity.admin_platform_overview() overview));
reset role;

-- 6. The callers.
select pg_temp.expect('6a the two G10q functions: EXECUTE for their owner only, no runtime, no PUBLIC', '0',
  (select count(*)::text from pg_proc proc cross join pg_roles role_row
    where proc.oid in ('identity.staff_invitations_sealed_qa()'::regprocedure,
                       'identity.staff_memberships_invited_sealed_qa()'::regprocedure)
      and role_row.oid <> proc.proowner and not role_row.rolsuper
      and has_function_privilege(role_row.oid, proc.oid, 'EXECUTE')));
select pg_temp.expect('6a2 the two G10q functions: plpgsql, volatile, SECURITY DEFINER, search_path pg_catalog, pg_temp, owned by the members table''s owner, EXECUTE for it alone',
  (select format('identity.staff_invitations_sealed_qa() plpgsql v true {"search_path=pg_catalog, pg_temp"} %1$s '
                 || '{%1$s=X/%1$s}; identity.staff_memberships_invited_sealed_qa() plpgsql v true '
                 || '{"search_path=pg_catalog, pg_temp"} %1$s {%1$s=X/%1$s}', relation.relowner::regrole::text)
     from pg_class relation where relation.oid = 'identity.sealed_qa_members'::regclass),
  (select string_agg(concat_ws(' ', proc.oid::regprocedure::text, language_row.lanname, proc.provolatile::text,
            proc.prosecdef::text, coalesce(proc.proconfig::text, 'none'), proc.proowner::regrole::text,
            coalesce(proc.proacl::text, 'none')), '; ' order by proc.oid::regprocedure::text)
     from pg_proc proc join pg_language language_row on language_row.oid = proc.prolang
    where proc.oid in ('identity.staff_invitations_sealed_qa()'::regprocedure,
                       'identity.staff_memberships_invited_sealed_qa()'::regprocedure)));
select pg_temp.expect('6b no runtime reads or writes identity.sealed_qa_members', '0',
  (select count(*)::text from pg_roles runtime
    where runtime.rolname ~ '^hid_' and not runtime.rolsuper
      and runtime.oid <> (select relation.relowner from pg_class relation
                           where relation.oid = 'identity.sealed_qa_members'::regclass)
      and (has_table_privilege(runtime.oid, 'identity.sealed_qa_members', 'SELECT')
        or has_table_privilege(runtime.oid, 'identity.sealed_qa_members', 'INSERT'))));
select pg_temp.expect('6c the list''s ACL is the one the runner left', :'list_acl_applied',
  (select coalesce(proc.proacl::text, '') from pg_proc proc
    where proc.oid = 'identity.admin_list_self_service_facilities(text)'::regprocedure));
\if :qo_as_runtime
set local role hid_identity_api_runtime;
\endif
select pg_temp.as_qa_admin(1, 'qaorgs-staff-list');
select pg_temp.expect('6d a staff session asks for support''s list: refused', '42501 ADMIN_PERMISSION_DENIED',
  pg_temp.try($q$select count(*) from identity.admin_list_self_service_facilities('all')$q$));
reset role;

rollback;
\if :qo_dblink_usable
\if :qo_dblink_create
drop extension dblink;
\endif
\endif
