-- 0224 Outreach: who recorded a sensitive test result (0171), by name, and
-- which campaigns have nobody left who can see their unfinished follow-ups.
-- Written on staging-novu-ci-20261005 at 88183f58 (0001-0171 applied), after
-- the "Follow-up needed" list, which has no migration.
-- 0224 is a provisional number, above every number an open pull request had
-- booked when it was written: at integration it is renumbered to follow
-- staging's last file, as 0170 and 0171 were (the release contract needs
-- every prefix up to the last, with no gap). The renumber rewrites the number
-- everywhere it appears here (the file name, this header, the refusal texts,
-- the functions' comments and the dollar-quote tags) and changes the sha256,
-- and with it the ledger (scripts/verify-migration-ledger.mjs),
-- release/config/components.json, the staging ledger test and the
-- declaration; no function body names the number. The declaration in
-- config/production-schema-compatibility.json is signed separately: its
-- reviewed_by stays empty until the owner signs this file under its final
-- number.
--
-- WHY. Two of the clinical lead's outreach extras (hid-system#258). Nothing a
-- person leaves empty stops a save (the owner's decision of 17 December 2026,
-- 0171's header), so "Tested and counselled by" may be empty: the record must
-- still say who saved a result. 0171 keeps the memberships that first
-- recorded and last changed each row, but the Outreach runtime cannot read
-- staff names. And a campaign's registrations are visible to its members
-- only: when nobody still active there may read sensitive results, a reactive
-- result with its follow-up unfinished would wait where nobody sees it.
--
-- WHAT IT ADDS (two functions, nothing else)
-- 1. outreach.sensitive_test_people(registration): the memberships that first
--    recorded or last changed a sensitive result of that registration, each
--    with its staff full name, people who have since left included. For a
--    caller who may read those results: outreach.sensitive-test.read and
--    outreach.registration.read at the session facility for direct care
--    (outreach.context_allows), and a registration there that is in no
--    campaign or in one of the session's (outreach.session_campaign_pairs).
--    Anyone else gets no row. Membership and name only: no test, no result.
-- 2. outreach.sensitive_follow_ups_unattended(): the campaigns at the session
--    facility, closed ones included, that hold at least one unfinished
--    follow-up (outreach-api's "Follow-up needed" rule: a reactive or positive
--    result not given in person, not counselled after, or not referred) and
--    have no member who may read sensitive results there today: the member's
--    own auth.membership_has_permission, so a membership, staff record and
--    account that are active, no migration hold, and a role with
--    outreach.sensitive-test.read. For a caller holding
--    outreach.sensitive-test.read at the session facility; anyone else gets no
--    row. Campaign id and name only (which every such caller can already read
--    in the campaign list): no count, no person, no test.
-- Both: SECURITY DEFINER, search_path pg_catalog, pg_temp, owned by
-- outreach.campaigns' owner as outreach.campaign_staff is, EXECUTE to
-- hid_outreach_runtime only (here, and the same block appended to
-- runtime-grants.sql).
--
-- HOW 2 SEES PAST ROW-LEVEL SECURITY. outreach.registration_cases and
-- outreach.registration_sensitive_tests force it on their owner too, who
-- cannot bypass it in production, and the two policies that hide a campaign's
-- rows from everyone but its members are restrictive (0121's
-- outreach_registration_campaign_read, 0171's
-- registration_sensitive_tests_case_visible): the caller is never a member of
-- an unattended campaign, and no policy added beside a restrictive one lets a
-- row through it. Both already open inside a "retention" run (0115: a row for
-- the current transaction that only the schema owner's functions write). So
-- the function opens that run for one read, which finds the ids of the
-- campaigns with an unfinished follow-up, and closes it before anything else,
-- as 0116's identity.admin_find_outreach_registrations does for support's
-- search; it changes nothing inside it. No policy is added or altered. It is
-- VOLATILE because of that row: a read-only transaction cannot call it
-- (25006).
-- Everything else both functions read of the campaigns, their members and the
-- results goes through the policies that ask for the caller's own codes
-- (outreach.campaign.read, outreach.registration.read and
-- outreach.sensitive-test.read). Every role that holds the last holds the
-- other two (checked below, and by the database suite: without them the
-- second function would answer nothing and say nothing).
--
-- No table, column, constraint, index, policy, role, code, grant on a table or
-- other function changes, and no row is read or written by this file but the
-- role rows its precondition reads. BACKWARD COMPATIBLE: nothing before this
-- release calls either function, and an outreach-api that does goes on
-- without them where they are missing (names null, no campaigns answered).
-- No lock is taken: creating a function waits for no table.
--
-- Undo (not in the ledger; a migration only if the owner signs it): drop the
-- two functions; outreach-api goes on without them.
--
-- PRECONDITIONS (catalog and role rows only; 55000 or 42501, nothing
-- applied): 0171 applied; not applied yet; one owner for the outreach tables,
-- the run and the functions; a retention run opens the two restrictive
-- policies above; identity.staff, identity.staff_facility_memberships and
-- auth.accounts do not force row-level security (the functions read them as
-- their owner); every role with outreach.sensitive-test.read holds the two
-- codes above; the applier may SET ROLE to the owner, which has CREATE on
-- schema outreach.

-- 0. Preconditions.
do $pre0224$
declare
  outreach_owner oid;
  missing text;
begin
  -- a. Prerequisites.
  if to_regclass('outreach.registration_sensitive_tests') is null
     or to_regprocedure('outreach.session_campaign_pairs()') is null
     or to_regprocedure('outreach.campaign_staff(uuid)') is null
     or to_regprocedure('outreach.context_allows(uuid,text)') is null
     or to_regprocedure('auth.membership_has_permission(text,uuid,uuid,text)') is null
     or to_regprocedure('outreach.begin_privileged_run(text)') is null
     or to_regprocedure('outreach.end_privileged_run()') is null then
    raise exception using errcode = '55000', message = '0224: 0171 (outreach sensitive tests) must be applied first';
  end if;
  -- b. Not applied yet.
  if to_regprocedure('outreach.sensitive_test_people(uuid)') is not null
     and to_regprocedure('outreach.sensitive_follow_ups_unattended()') is not null then
    raise exception using errcode = '55000', message = '0224: already applied';
  end if;
  if to_regprocedure('outreach.sensitive_test_people(uuid)') is not null
     or to_regprocedure('outreach.sensitive_follow_ups_unattended()') is not null then
    raise exception using errcode = '55000', message = '0224: only one of its two functions exists; nothing applied';
  end if;
  -- c. One owner for the tables, the run and the functions beside these: only it may open a run.
  outreach_owner := (select relation.relowner from pg_class relation where relation.oid = 'outreach.campaigns'::regclass);
  if exists (select 1 from pg_class relation
              where relation.oid in ('outreach.campaign_members'::regclass, 'outreach.registration_cases'::regclass,
                                     'outreach.registration_sensitive_tests'::regclass, 'outreach.privileged_runs'::regclass)
                and relation.relowner <> outreach_owner)
     or (select proc.proowner from pg_proc proc where proc.oid = 'outreach.campaign_staff(uuid)'::regprocedure) <> outreach_owner then
    raise exception using errcode = '55000', message = '0224: the outreach tables and functions do not have one owner';
  end if;
  if not pg_has_role(current_user, outreach_owner, 'SET')
     or not has_schema_privilege(outreach_owner, 'outreach', 'CREATE') then
    raise exception using errcode = '42501', message = format(
      '0224: the applier (%s) must be able to SET ROLE to outreach.campaigns'' owner (%s), which owns the functions and needs CREATE on schema outreach',
      current_user, pg_get_userbyid(outreach_owner));
  end if;
  -- d. A retention run opens every restrictive policy that hides a registration or a result from a reader.
  if (select count(*) from pg_policy policy_row
       where (policy_row.polrelid, policy_row.polname) in (
               ('outreach.registration_cases'::regclass, 'outreach_registration_campaign_read'),
               ('outreach.registration_sensitive_tests'::regclass, 'registration_sensitive_tests_case_visible'))
         and policy_row.polcmd in ('r', '*') and not policy_row.polpermissive) <> 2
     or exists (select 1 from pg_policy policy_row
                 where policy_row.polrelid in ('outreach.registration_cases'::regclass,
                                               'outreach.registration_sensitive_tests'::regclass)
                   and policy_row.polcmd in ('r', '*') and not policy_row.polpermissive
                   and pg_get_expr(policy_row.polqual, policy_row.polrelid)
                       not like '%outreach.privileged_run_active(''retention''::text)%') then
    raise exception using errcode = '55000',
      message = '0224: the policies that keep a campaign''s registrations and results to its members are not as 0121 and 0171 left them';
  end if;
  -- e. The staff names and accounts, read as their owner.
  if exists (select 1 from pg_class relation
              where relation.oid in ('identity.staff'::regclass, 'identity.staff_facility_memberships'::regclass,
                                     'auth.accounts'::regclass)
                and relation.relforcerowsecurity) then
    raise exception using errcode = '55000', message = '0224: identity staff tables or auth.accounts force row-level security';
  end if;
  -- f. Whoever may read sensitive results may also read the registrations, the campaigns and their members.
  select string_agg(reader.role_code || ' lacks ' || needed.code, ', ' order by reader.role_code, needed.code) into missing
    from auth.role_permissions reader
   cross join (values ('outreach.registration.read'), ('outreach.campaign.read')) needed(code)
   where reader.permission_code = 'outreach.sensitive-test.read'
     and not exists (select 1 from auth.role_permissions held
                      where held.role_code = reader.role_code and held.permission_code = needed.code);
  if missing is not null then
    raise exception using errcode = '55000',
      message = '0224: a role with outreach.sensitive-test.read cannot read what the functions read: ' || missing;
  end if;
end
$pre0224$;

-- 1. Who first recorded and who last changed a registration's sensitive results, by name.
create function outreach.sensitive_test_people(requested_case_id uuid)
returns table (membership_id uuid, display_name text)
language sql stable security definer
set search_path = pg_catalog, pg_temp
as $$
  select membership.id, staff.full_name
    from identity.staff_facility_memberships membership
    join identity.staff staff on staff.id = membership.staff_id
   where membership.id in (
     select person.membership_id
       from outreach.registration_cases registration
       join outreach.registration_sensitive_tests sensitive on sensitive.registration_case_id = registration.id
      cross join lateral (values (sensitive.recorded_by_membership_id), (sensitive.updated_by_membership_id))
                         person(membership_id)
      where registration.id = requested_case_id
        and registration.facility_id = (select platform.current_facility_id())
        and (select outreach.context_allows(platform.current_facility_id(), 'outreach.sensitive-test.read'))
        and (select outreach.context_allows(platform.current_facility_id(), 'outreach.registration.read'))
        and (registration.campaign_id is null
             or (registration.campaign_id, registration.facility_id) in
                (select pair.campaign_id, pair.facility_id from outreach.session_campaign_pairs() pair)))
$$;

comment on function outreach.sensitive_test_people(uuid) is
  '0224: the memberships that first recorded or last changed a sensitive result (0171) of a registration, with their staff full_name, people who have since left included; to a caller holding outreach.sensitive-test.read and outreach.registration.read at the session facility who can see that registration (in no campaign, or in one of the session''s). Anyone else gets no row. No test and no result.';

-- 2. The campaigns whose unfinished follow-ups nobody still active there can see.
create function outreach.sensitive_follow_ups_unattended()
returns table (campaign_id uuid, campaign_name text)
language plpgsql volatile security definer
set search_path = pg_catalog, pg_temp
as $$
#variable_conflict use_column
declare
  session_facility uuid := platform.current_facility_id();
  waiting uuid[];
begin
  if session_facility is null
     or not outreach.context_allows(session_facility, 'outreach.sensitive-test.read') then
    return;
  end if;
  -- The campaigns here with an unfinished follow-up. Read inside a retention run: the caller is no member of an
  -- unattended one, and forced row-level security hides its registrations from this function's owner too. Nothing is
  -- changed inside the run, and only campaign ids leave it.
  perform outreach.begin_privileged_run('retention');
  waiting := array(
    select distinct registration.campaign_id
      from outreach.registration_sensitive_tests sensitive
      join outreach.registration_cases registration on registration.id = sensitive.registration_case_id
     where sensitive.facility_id = session_facility and registration.campaign_id is not null
       and sensitive.result in ('reactive', 'positive')
       and (sensitive.result_given_in_person is not true or sensitive.posttest_counselled is not true
            or sensitive.referred_to is null));
  perform outreach.end_privileged_run();
  -- Of those, the ones with no member who may read sensitive results today. LIMIT, not NOT EXISTS: members are asked
  -- one at a time, campaign by campaign, until the first who may.
  return query
    select campaign.id, campaign.name
      from outreach.campaigns campaign
     where campaign.id = any (waiting)
       and (select true
              from outreach.campaign_members member
              join identity.staff_facility_memberships membership on membership.id = member.membership_id
              join auth.accounts account_row on account_row.id = membership.account_id
             where member.campaign_id = campaign.id
               and auth.membership_has_permission(account_row.subject, membership.id, session_facility,
                                                  'outreach.sensitive-test.read')
             limit 1) is null
     order by lower(campaign.name), campaign.id;
end
$$;

comment on function outreach.sensitive_follow_ups_unattended() is
  '0224: the campaigns at the session facility, closed ones included, that hold at least one unfinished follow-up of a reactive or positive sensitive result (0171) and have no member who may read sensitive results there today (auth.membership_has_permission); to a caller holding outreach.sensitive-test.read there. Anyone else gets no row. Campaign id and name only: no count, no person, no test. Reads inside a retention run (0115), as row-level security hides those campaigns'' registrations from everyone but their members.';

-- The outreach tables' owner owns the functions (a no-op when the applier is that owner, as on every database built by
-- one migration login).
do $own0224$
declare
  outreach_owner name := (select pg_get_userbyid(relowner) from pg_class where oid = 'outreach.campaigns'::regclass);
begin
  if outreach_owner <> current_user then
    execute format('alter function outreach.sensitive_test_people(uuid) owner to %I', outreach_owner);
    execute format('alter function outreach.sensitive_follow_ups_unattended() owner to %I', outreach_owner);
  end if;
end
$own0224$;

-- Grants (here and in runtime-grants.sql).
revoke all on function outreach.sensitive_test_people(uuid), outreach.sensitive_follow_ups_unattended() from public;
do $grant0224$
begin
  if exists (select 1 from pg_roles where rolname = 'hid_outreach_runtime') then
    grant execute on function outreach.sensitive_test_people(uuid), outreach.sensitive_follow_ups_unattended()
      to hid_outreach_runtime;
  end if;
end
$grant0224$;

-- 3. Post-checks.
do $post0224$
declare
  mismatch text;
  outreach_owner oid := (select relation.relowner from pg_class relation where relation.oid = 'outreach.campaigns'::regclass);
begin
  select string_agg(made.signature, ', ') into mismatch
    from (values
      ('outreach.sensitive_test_people(uuid)', 's', 'sql', 'TABLE(membership_id uuid, display_name text)'),
      ('outreach.sensitive_follow_ups_unattended()', 'v', 'plpgsql', 'TABLE(campaign_id uuid, campaign_name text)'))
      made(signature, volatility, language_name, result)
   where not exists (
     select 1 from pg_proc proc join pg_language language_row on language_row.oid = proc.prolang
      where proc.oid = to_regprocedure(made.signature)
        and proc.prosecdef and proc.proretset and proc.proowner = outreach_owner
        and proc.provolatile = made.volatility and language_row.lanname = made.language_name
        and proc.proconfig = '{"search_path=pg_catalog, pg_temp"}'::text[]
        and pg_get_function_result(proc.oid) = made.result);
  if mismatch is null then
    select string_agg(granted.what, '; ') into mismatch
      from (
        select case when acl.grantee = 0 then 'public' else pg_get_userbyid(acl.grantee)::text end
               || ' ' || acl.privilege_type || ' on ' || proc.oid::regprocedure as what
          from pg_proc proc, aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
         where proc.oid in ('outreach.sensitive_test_people(uuid)'::regprocedure,
                            'outreach.sensitive_follow_ups_unattended()'::regprocedure)
           and acl.grantee <> proc.proowner
           and (acl.grantee = 0 or pg_get_userbyid(acl.grantee) <> 'hid_outreach_runtime' or acl.privilege_type <> 'EXECUTE')
        union all
        select 'missing hid_outreach_runtime EXECUTE on ' || proc.oid::regprocedure
          from pg_roles role_row cross join pg_proc proc
         where role_row.rolname = 'hid_outreach_runtime'
           and proc.oid in ('outreach.sensitive_test_people(uuid)'::regprocedure,
                            'outreach.sensitive_follow_ups_unattended()'::regprocedure)
           and not has_function_privilege(role_row.oid, proc.oid, 'EXECUTE')) granted;
  end if;
  if mismatch is not null then
    raise exception using errcode = '55000', message = format('0224: not as this file makes it: %s', mismatch);
  end if;
end
$post0224$;
