-- 0224 Outreach: who recorded a sensitive test result (0171), by name, which
-- campaigns have nobody left who can see their unfinished follow-ups, and a
-- hospital's own administrator adding a clinician or nurse to one of them.
-- Written on staging-novu-ci-20261005 at 88183f58 (0001-0171 applied), after
-- the "Follow-up needed" list, which has no migration; joined with staging at
-- 7c5c5a9b (0001-0184 applied).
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
-- result with its follow-up unfinished would wait where nobody sees it. Only a
-- campaign's own admins add members (0111), and they may be the ones who left;
-- Health ID support adds nobody to a hospital's campaign (the owner's decision
-- of 28 December 2026). So the hospital's own administrator may (the owner's
-- decision of 2 January 2027): a clinician or a nurse, to any campaign of that
-- hospital.
--
-- WHAT IT ADDS (five functions, nothing else)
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
-- 3. outreach.session_is_hospital_admin(): whether the session's membership
--    administers the session facility and that is a hospital or clinic: it may
--    write campaigns there for direct care (outreach.context_allows, so a
--    membership, staff record and account that are active, no migration hold),
--    holds the role admin or org_admin there itself, and the facility is no
--    outreach group. org_admin_awaiting_review is not enough: nobody has
--    checked that place yet.
-- 4. outreach.campaign_clinicians(campaign, membership): to such an
--    administrator, who is in a campaign of that hospital, by name and campaign
--    role, and with no role the clinicians and nurses there who could be added:
--    active, with the role clinician or nurse, and allowed to read sensitive
--    results there. Each row says whether that person can see the campaign's
--    follow-ups now or once added (sees_follow_ups): a member who has left is
--    still a member, and sees none. Anyone else gets no row. At most 1000 rows,
--    as 0111's campaign_staff; with a membership, that one alone, so the 1000
--    keep nobody from being added by 5.
-- 5. outreach.add_campaign_clinician(campaign, membership, role): adds one of
--    those to the campaign, closed ones too (their follow-ups still wait), as
--    health_worker or enumerator, never as the campaign's admin. The row names
--    the administrator as the one who added. Whoever is added then sees that
--    campaign's people and sensitive results, as every clinician or nurse in it
--    does. That holds for an administrator who is a clinician or nurse there
--    too: they may add themself. One who is neither sees no result by any of it.
-- All five: SECURITY DEFINER, search_path pg_catalog, pg_temp, owned by
-- outreach.campaigns' owner as outreach.campaign_staff is, EXECUTE to
-- hid_outreach_runtime only (here, and the same block appended to
-- runtime-grants.sql).
--
-- HOW 5 ADDS A ROW. The restrictive policy
-- outreach_campaign_members_admin_create (0111, 0115) lets only a campaign's
-- own admin, or its creator, insert a member, and opens inside a "support" run
-- (0115). The function opens that run for the one insert and closes it again,
-- as 0115's identity.admin_appoint_outreach_campaign_admin does; everything it
-- asks is asked before. No policy is added or altered, so no table is locked.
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
-- Everything else 1 and 2 read of the campaigns, their members and the
-- results goes through the policies that ask for the caller's own codes
-- (outreach.campaign.read, outreach.registration.read and
-- outreach.sensitive-test.read). Every role that holds the last holds the
-- other two (checked below, and by the database suite: without them the
-- second function would answer nothing and say nothing).
--
-- No table, column, constraint, index, policy, role, code, grant on a table or
-- other function changes, and no row is read or written by this file but the
-- role rows its precondition reads. BACKWARD COMPATIBLE: nothing before this
-- release calls any of them, and an outreach-api that does goes on without
-- them where they are missing (names null, no campaigns answered, and only a
-- campaign's own admins add members, as before). It asks the same of 3 to 5
-- where it may not call them, so an older grants file applied after this one
-- leaves the staff list as it was.
-- No lock is taken: creating a function waits for no table.
--
-- Undo (not in the ledger; a migration only if the owner signs it): drop the
-- five functions; outreach-api goes on without them. Whoever was added stays
-- in the campaign.
--
-- PRECONDITIONS (catalog and role rows only; 55000 or 42501, nothing
-- applied): 0171 applied; not applied yet; one owner for the outreach tables,
-- the run and the functions; a retention run opens the two restrictive
-- policies above, and a support run the one on adding a member;
-- identity.staff, identity.staff_facility_memberships, auth.accounts and
-- auth.account_roles do not force row-level security (the functions read them
-- as their owner); every role with outreach.sensitive-test.read holds the two
-- codes above; the applier may SET ROLE to the owner, which has CREATE on
-- schema outreach.

-- 0. Preconditions.
do $pre0224$
declare
  outreach_owner oid;
  missing text;
  there integer;
begin
  -- a. Prerequisites.
  if to_regclass('outreach.registration_sensitive_tests') is null
     or to_regprocedure('outreach.session_campaign_pairs()') is null
     or to_regprocedure('outreach.campaign_staff(uuid)') is null
     or to_regprocedure('outreach.context_allows(uuid,text)') is null
     or to_regprocedure('auth.membership_has_permission(text,uuid,uuid,text)') is null
     or to_regprocedure('outreach.begin_privileged_run(text)') is null
     or to_regprocedure('outreach.end_privileged_run()') is null
     or to_regprocedure('outreach.organiser_tenant_state(uuid)') is null then
    raise exception using errcode = '55000', message = '0224: 0171 (outreach sensitive tests) must be applied first';
  end if;
  -- b. Not applied yet.
  there := (select count(*) from unnest(array['outreach.sensitive_test_people(uuid)',
    'outreach.sensitive_follow_ups_unattended()', 'outreach.session_is_hospital_admin()',
    'outreach.campaign_clinicians(uuid,uuid)', 'outreach.add_campaign_clinician(uuid,uuid,text)']) made(signature)
    where to_regprocedure(made.signature) is not null);
  if there = 5 then
    raise exception using errcode = '55000', message = '0224: already applied';
  end if;
  if there > 0 then
    raise exception using errcode = '55000', message = '0224: only some of its five functions exist; nothing applied';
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
  -- And a support run the one policy that keeps adding a member to a campaign's admins.
  if not exists (select 1 from pg_policy policy_row
                  where policy_row.polrelid = 'outreach.campaign_members'::regclass
                    and policy_row.polname = 'outreach_campaign_members_admin_create')
     or exists (select 1 from pg_policy policy_row
                 where policy_row.polrelid = 'outreach.campaign_members'::regclass
                   and policy_row.polcmd in ('a', '*') and not policy_row.polpermissive
                   and pg_get_expr(policy_row.polwithcheck, policy_row.polrelid)
                       not like '%outreach.privileged_run_active(''support''::text)%') then
    raise exception using errcode = '55000',
      message = '0224: the policy that keeps adding a campaign member to its admins is not as 0115 left it';
  end if;
  -- e. The staff names and accounts, read as their owner.
  if exists (select 1 from pg_class relation
              where relation.oid in ('identity.staff'::regclass, 'identity.staff_facility_memberships'::regclass,
                                     'auth.accounts'::regclass, 'auth.account_roles'::regclass)
                and relation.relforcerowsecurity) then
    raise exception using errcode = '55000', message = '0224: identity staff tables, auth.accounts or auth.account_roles force row-level security';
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

-- 3. Whether the session administers the hospital it works at.
create function outreach.session_is_hospital_admin()
returns boolean
language sql stable security definer
set search_path = pg_catalog, pg_temp
as $$
  select outreach.context_allows(platform.current_facility_id(), 'outreach.campaign.write')
     and outreach.organiser_tenant_state(platform.current_facility_id()) is null
     and exists (
       select 1
         from auth.account_roles assignment
         join auth.roles role_row on role_row.code = assignment.role_code and role_row.active
        where assignment.membership_id = platform.current_membership_id()
          and assignment.facility_id = platform.current_facility_id()
          and assignment.account_id = platform.current_account_id()
          and assignment.scope_type = 'facility' and assignment.revoked_at is null
          and assignment.role_code in ('admin', 'org_admin'))
$$;

comment on function outreach.session_is_hospital_admin() is
  '0224: whether the session''s membership administers the hospital or clinic it works at: the role admin or org_admin there (not org_admin_awaiting_review), outreach.campaign.write for direct care, and a facility that is no outreach group.';

-- 4. Who is in a campaign, and the clinicians and nurses who could be added, to the hospital's administrator.
create function outreach.campaign_clinicians(requested_campaign_id uuid, requested_membership_id uuid default null)
returns table (membership_id uuid, display_name text, campaign_role text, sees_follow_ups boolean)
language sql stable security definer
set search_path = pg_catalog, pg_temp
as $$
  -- Somebody listed with no role yet is listed because they may read sensitive results: that is asked below.
  select membership.id, staff.full_name, member.role,
         member.id is null or auth.membership_has_permission(account_row.subject, membership.id, membership.facility_id,
                                                             'outreach.sensitive-test.read')
    from outreach.campaigns campaign
    join identity.staff_facility_memberships membership on membership.facility_id = campaign.facility_id
     and (requested_membership_id is null or membership.id = requested_membership_id)
    join identity.staff staff on staff.id = membership.staff_id and staff.account_id = membership.account_id
    join auth.accounts account_row on account_row.id = membership.account_id
    left join outreach.campaign_members member
      on member.campaign_id = campaign.id and member.facility_id = campaign.facility_id
     and member.membership_id = membership.id
   where campaign.id = requested_campaign_id
     and campaign.facility_id = (select platform.current_facility_id())
     and (select outreach.session_is_hospital_admin())
     and (member.id is not null
          or (exists (select 1 from auth.account_roles assignment
                       where assignment.membership_id = membership.id and assignment.facility_id = membership.facility_id
                         and assignment.account_id = membership.account_id
                         and assignment.scope_type = 'facility' and assignment.revoked_at is null
                         and assignment.role_code in ('clinician', 'nurse'))
              and auth.membership_has_permission(account_row.subject, membership.id, membership.facility_id,
                                                 'outreach.sensitive-test.read')))
   order by member.id is null, lower(staff.full_name), membership.id
   limit 1000
$$;

comment on function outreach.campaign_clinicians(uuid, uuid) is
  '0224: to the administrator of the hospital the session works at (outreach.session_is_hospital_admin), who is in one of its campaigns, by name and campaign role, and with no role the active clinicians and nurses there who may read sensitive results and could be added; with a membership, that one alone. sees_follow_ups: whether that person may read sensitive results there today. Anyone else gets no row. At most 1000 rows. No registration, no count, no test.';

-- 5. That administrator adds one of them.
create function outreach.add_campaign_clinician(requested_campaign_id uuid, requested_membership_id uuid,
  requested_role text)
returns uuid
language plpgsql volatile security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  session_facility uuid := platform.current_facility_id();
  person record;
  added uuid;
begin
  -- Not true is no, and so is not known (a session without a purpose).
  if outreach.session_is_hospital_admin() is not true then
    raise exception using errcode = '42501', message = 'OUTREACH_HOSPITAL_ADMIN_REQUIRED';
  end if;
  if requested_role is null or requested_role not in ('enumerator', 'health_worker') then
    raise exception using errcode = '22023', message = 'OUTREACH_CAMPAIGN_ROLE_NOT_ALLOWED';
  end if;
  if not exists (select 1 from outreach.campaigns campaign
                  where campaign.id = requested_campaign_id and campaign.facility_id = session_facility) then
    raise exception using errcode = 'P0002', message = 'OUTREACH_CAMPAIGN_NOT_FOUND';
  end if;
  select listed.campaign_role into person
    from outreach.campaign_clinicians(requested_campaign_id, requested_membership_id) listed
   where listed.membership_id = requested_membership_id;
  if not found then
    raise exception using errcode = '23514', message = 'OUTREACH_STAFF_NOT_CLINICAL';
  end if;
  if person.campaign_role is not null then
    raise exception using errcode = '23505', message = 'OUTREACH_CAMPAIGN_MEMBER_EXISTS';
  end if;
  -- Asked and answered above: inside the run only this row is written.
  perform outreach.begin_privileged_run('support');
  insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id,
    added_by_membership_id)
  values (requested_campaign_id, session_facility, requested_membership_id, requested_role,
    platform.current_account_id(), platform.current_membership_id())
  returning id into added;
  perform outreach.end_privileged_run();
  return added;
end
$$;

comment on function outreach.add_campaign_clinician(uuid, uuid, text) is
  '0224: the administrator of the hospital the session works at (outreach.session_is_hospital_admin) adds one of its clinicians or nurses (outreach.campaign_clinicians, with no role yet) to one of its campaigns, closed ones too, as health_worker or enumerator, never as its admin. Refuses anything else. Inserts inside a support run (0115), which the policy on adding a member admits. The caller records the event and the audit row.';

-- The outreach tables' owner owns the functions (a no-op when the applier is that owner, as on every database built by
-- one migration login).
do $own0224$
declare
  outreach_owner name := (select pg_get_userbyid(relowner) from pg_class where oid = 'outreach.campaigns'::regclass);
begin
  if outreach_owner <> current_user then
    execute format('alter function outreach.sensitive_test_people(uuid) owner to %I', outreach_owner);
    execute format('alter function outreach.sensitive_follow_ups_unattended() owner to %I', outreach_owner);
    execute format('alter function outreach.session_is_hospital_admin() owner to %I', outreach_owner);
    execute format('alter function outreach.campaign_clinicians(uuid, uuid) owner to %I', outreach_owner);
    execute format('alter function outreach.add_campaign_clinician(uuid, uuid, text) owner to %I', outreach_owner);
  end if;
end
$own0224$;

-- Grants (here and in runtime-grants.sql).
revoke all on function outreach.sensitive_test_people(uuid), outreach.sensitive_follow_ups_unattended(),
  outreach.session_is_hospital_admin(), outreach.campaign_clinicians(uuid, uuid),
  outreach.add_campaign_clinician(uuid, uuid, text) from public;
do $grant0224$
begin
  if exists (select 1 from pg_roles where rolname = 'hid_outreach_runtime') then
    grant execute on function outreach.sensitive_test_people(uuid), outreach.sensitive_follow_ups_unattended(),
      outreach.session_is_hospital_admin(), outreach.campaign_clinicians(uuid, uuid),
      outreach.add_campaign_clinician(uuid, uuid, text)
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
      ('outreach.sensitive_follow_ups_unattended()', 'v', 'plpgsql', 'TABLE(campaign_id uuid, campaign_name text)'),
      ('outreach.session_is_hospital_admin()', 's', 'sql', 'boolean'),
      ('outreach.campaign_clinicians(uuid,uuid)', 's', 'sql', 'TABLE(membership_id uuid, display_name text, campaign_role text, sees_follow_ups boolean)'),
      ('outreach.add_campaign_clinician(uuid,uuid,text)', 'v', 'plpgsql', 'uuid'))
      made(signature, volatility, language_name, result)
   where not exists (
     select 1 from pg_proc proc join pg_language language_row on language_row.oid = proc.prolang
      where proc.oid = to_regprocedure(made.signature)
        and proc.prosecdef and proc.proretset = (made.result like 'TABLE(%') and proc.proowner = outreach_owner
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
                            'outreach.sensitive_follow_ups_unattended()'::regprocedure,
                            'outreach.session_is_hospital_admin()'::regprocedure,
                            'outreach.campaign_clinicians(uuid,uuid)'::regprocedure,
                            'outreach.add_campaign_clinician(uuid,uuid,text)'::regprocedure)
           and acl.grantee <> proc.proowner
           and (acl.grantee = 0 or pg_get_userbyid(acl.grantee) <> 'hid_outreach_runtime' or acl.privilege_type <> 'EXECUTE')
        union all
        select 'missing hid_outreach_runtime EXECUTE on ' || proc.oid::regprocedure
          from pg_roles role_row cross join pg_proc proc
         where role_row.rolname = 'hid_outreach_runtime'
           and proc.oid in ('outreach.sensitive_test_people(uuid)'::regprocedure,
                            'outreach.sensitive_follow_ups_unattended()'::regprocedure,
                            'outreach.session_is_hospital_admin()'::regprocedure,
                            'outreach.campaign_clinicians(uuid,uuid)'::regprocedure,
                            'outreach.add_campaign_clinician(uuid,uuid,text)'::regprocedure)
           and not has_function_privilege(role_row.oid, proc.oid, 'EXECUTE')) granted;
  end if;
  if mismatch is not null then
    raise exception using errcode = '55000', message = format('0224: not as this file makes it: %s', mismatch);
  end if;
end
$post0224$;
