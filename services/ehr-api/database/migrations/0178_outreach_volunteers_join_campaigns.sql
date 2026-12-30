-- 0178: a volunteer who accepts an outreach group's invitation can register
-- people straight away. Written on 61e6c82b (0001-0177 applied); its
-- prerequisites are objects of 0001-0123. The owner signs in
-- config/production-schema-compatibility.json (reviewed_by).
--
-- Owner's decision: remove the organiser's step. Until now accepting an
-- invitation (0115) made only the membership and the role, and registering a
-- person needs a row in outreach.campaign_members (0045, 0110), which only an
-- admin of the campaign could add (0111). So an organiser had to add each
-- volunteer to each campaign first.
--
-- WHAT IT DOES, for outreach groups only (a facility with a row in
-- identity.outreach_organisations). A hospital's own outreach team is
-- untouched: its admins still add people themselves.
-- A. On accepting. identity.attach_outreach_volunteer (0115), which both accept
--    commands call, adds the new membership as an 'enumerator' to every
--    campaign of the group that is not closed and has not ended. Planned
--    campaigns count.
-- B. On a new campaign. When its creator is seeded as its first admin, every
--    active volunteer of the group joins as an 'enumerator', at commit
--    (deferred trigger outreach_campaign_volunteers_join). The creator stays
--    its admin and the first admin rule (0111) is unchanged. It runs in the
--    creator's own session under the policies a manual add passes. Only a
--    campaign made in the same transaction counts: a creator who becomes its
--    admin again later (0179) brings nobody in.
-- C. Once, for volunteers who accepted before this file: they join the
--    campaigns of A. THIS STEP CHANGES LIVE DATA. It is the last block but one,
--    adds only what is missing, and reports how many places it added.
-- All three use one owner-only function, outreach.join_volunteers.
--
-- WHO JOINS. A membership that is active and not held, of an active staff
-- record and an active account, holding outreach_volunteer (not revoked) at an
-- active group. Nobody at a suspended group. Someone already in the campaign
-- keeps their row and role. A campaign that already ended is skipped by B too.
-- The demo has no outreach group. A sealed QA group (0123) is an outreach group
-- of QA accounts only, so its volunteers join its own campaigns like any other.
--
-- THE RECORD, as for a manual add: a 'campaign_member_added' row in
-- outreach.campaign_events and an 'outreach.campaign.member-added' row in
-- audit.events for each place. Both also say {"automatic": true, "reason":
-- "invitation_accepted" | "campaign_created" | "already_accepted"}. Who added:
-- the volunteer themself for A and C (0115's rule for an appointed admin: the
-- row must name a member of the group), the campaign's creator for B. C's audit
-- rows are the system's (correlation 0178-outreach-volunteers-join-campaigns,
-- source hid-0178) and name nobody as having acted.
--
-- NEVER IN THE WAY. If joining the campaigns fails, the acceptance (or the new
-- campaign) still stands, nobody is added, and one audit row with outcome
-- 'failure' gives the SQLSTATE; the organiser can then add the person by hand.
-- Three exceptions stop the command, and nothing of it is saved:
-- - 40001 or a deadlock while a campaign is created: outreach-api runs it again;
-- - 40001 on an acceptance: identity-api does not run that again, but an
--   acceptance runs in READ COMMITTED, where nothing on its way raises one;
-- - a statement timeout on an acceptance. The invitation's link still works.
--
-- AT THE SAME MOMENT. An acceptance changes the group's row (updated_at only;
-- row_version, which support's commands compare, is not touched) before it
-- writes the membership, and a new campaign locks that row FOR SHARE. So one
-- waits for the other and then sees it. A new campaign whose SERIALIZABLE
-- picture is older than the acceptance gets 40001 and is run again.
-- The campaigns are locked FOR SHARE as they are chosen, as a registration does
-- (0110): one being closed (organiser or support) finishes first, and once it is
-- closed nobody joins it.
--
-- HOW LONG. A new campaign takes about 6 ms for each volunteer (0.7 seconds for
-- 100, 4.5 for 800, 15 for 2,500, on a busy four-core machine), nearly all of it
-- the campaign tables' own policies asking the creator's permission for each row.
-- It happens at commit, where a statement_timeout of 15 seconds did not stop it,
-- and outreach-api stops waiting after 20. So a group of about 3,000 volunteers
-- or more could see an error for a campaign that was created. A group can invite
-- 30 people a day (0115), so none is near that.
--
-- POLICIES. No policy is changed or dropped. A and C have no campaign session,
-- so they run inside 0115's support run (outreach.privileged_runs), which only
-- owner-only functions can open and whose policies already admit campaign
-- members. One policy is added, for the event row that 0115 left out:
-- outreach_campaign_events_volunteer_join_create, inside a support run, for an
-- automatic 'campaign_member_added' of the person themself. No runtime role gets
-- a new privilege: the two new functions are the owner's alone, so
-- runtime-grants.sql is not touched.
--
-- WHAT A VOLUNTEER SEES AND CAN CHANGE MORE, in every campaign of their group
-- that was open when they accepted or was created later, also for the people
-- registered before they joined:
-- - see: the people registered in it, their health checks and sensitive results,
--   and the names of the campaign's members (0045, 0111, 0118, 0171);
-- - change, while the campaign is running: register people, record and correct
--   health checks and sensitive results, and create Health IDs (0119, 0120). A
--   correction overwrites the result that was there; 0171 keeps no history of it.
-- It is the right a volunteer had after an organiser's "add". Until now somebody
-- chose the person for the campaign; now accepting the invitation is enough.
-- That results stay as they are once a campaign has ended is a rule for
-- outreach-api, not for this file.
--
-- LOCKS, held to commit: EXCLUSIVE on identity.outreach_invitations (no
-- acceptance is half way) and on outreach.campaigns (no campaign is half closed;
-- registrations wait), SHARE ROW EXCLUSIVE on outreach.campaign_members and
-- ACCESS EXCLUSIVE on outreach.campaign_events. NOWAIT, 50 attempts 100 ms
-- apart (about 5 seconds), else 55P03; when this transaction already holds an
-- earlier migration's strong locks (the runner's dry run), one attempt. Both are
-- the runner's retryable busy refusals.
--
-- PRECONDITIONS (55000 or 42501, nothing applied): 0001-0123 applied; not
-- applied yet; attach_outreach_volunteer as 0115 wrote it (md5
-- b223fad0507deafcd74a9c9c64bf058d); 0115's four support policies on the
-- campaigns and their members; one owner of the outreach, identity, auth and audit tables,
-- whom the applier may SET ROLE to.
--
-- OLD SERVICES ON THIS SCHEMA: today's identity-api and outreach-api work
-- unchanged and get the new behaviour at once. No service changes.
--
-- RENUMBERING: the bodies of attach_outreach_volunteer and of the trigger's
-- function name no migration number, so a new number leaves their md5 as it is (a
-- later migration checks the first one's).
--
-- UNDO: drop the trigger, the two functions and the policy, and put back 0115's
-- body of attach_outreach_volunteer. The places already added stay; their event
-- rows name them.

do $$
declare
  attempt integer := 0;
  table_owner oid;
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
  -- a. Not applied yet (checked first: once applied, the body below differs).
  if to_regprocedure('outreach.join_volunteers(uuid,uuid,uuid,text)') is not null then
    raise exception using errcode = '55000', message = '0178: already applied';
  end if;
  -- b. Prerequisites.
  if to_regclass('identity.outreach_organisations') is null or to_regclass('identity.sealed_qa_members') is null
     or to_regprocedure('outreach.begin_privileged_run(text)') is null
     or to_regprocedure('outreach.end_privileged_run()') is null
     or to_regprocedure('outreach.privileged_run_active(text)') is null
     or to_regprocedure('outreach.organiser_tenant_state(uuid)') is null
     or to_regprocedure('identity.attach_outreach_volunteer(identity.outreach_invitations,uuid,uuid,text)') is null then
    raise exception using errcode = '55000', message = '0178: 0001-0123 must be applied first';
  end if;
  if (select md5(proc.prosrc) from pg_proc proc
       where proc.oid = 'identity.attach_outreach_volunteer(identity.outreach_invitations,uuid,uuid,text)'::regprocedure)
     <> 'b223fad0507deafcd74a9c9c64bf058d' then
    raise exception using errcode = '55000',
      message = '0178: identity.attach_outreach_volunteer is not as 0115 left it; nothing applied';
  end if;
  if (select count(*) from pg_policy policy_row
       where policy_row.polrelid = 'outreach.campaign_members'::regclass and policy_row.polpermissive
         and policy_row.polname in ('outreach_campaign_members_support_read', 'outreach_campaign_members_support_create'))
     + (select count(*) from pg_policy policy_row
         where policy_row.polrelid = 'outreach.campaigns'::regclass and policy_row.polpermissive
           and policy_row.polname in ('outreach_campaigns_support_read', 'outreach_campaigns_support_update')) <> 4 then
    raise exception using errcode = '55000', message = '0178: 0115''s support policies are missing';
  end if;
  -- c. One owner of everything the new functions read and write.
  table_owner := (select relation.relowner from pg_class relation where relation.oid = 'outreach.campaigns'::regclass);
  if exists (select 1 from pg_class relation
              where relation.oid in ('outreach.campaign_members'::regclass, 'outreach.campaign_events'::regclass,
                      'outreach.privileged_runs'::regclass, 'identity.outreach_organisations'::regclass,
                      'identity.outreach_invitations'::regclass, 'identity.staff_facility_memberships'::regclass,
                      'identity.staff'::regclass, 'auth.accounts'::regclass, 'auth.account_roles'::regclass,
                      'audit.events'::regclass)
                and relation.relowner <> table_owner)
     or not pg_has_role(current_user, table_owner, 'SET') then
    raise exception using errcode = '42501', message = format(
      '0178: the outreach, identity, auth and audit tables must have one owner (%s), whom the applier (%s) can SET ROLE to',
      pg_get_userbyid(table_owner), current_user);
  end if;
  -- d. Locks (see LOCKS).
  loop
    attempt := attempt + 1;
    begin
      lock table identity.outreach_invitations in exclusive mode nowait;
      lock table outreach.campaigns in exclusive mode nowait;
      lock table outreach.campaign_members in share row exclusive mode nowait;
      lock table outreach.campaign_events in access exclusive mode nowait;
      exit;
    exception when lock_not_available then
      if holding then
        raise exception using errcode = '55P03',
          message = '0178: identity.outreach_invitations, outreach.campaigns, outreach.campaign_members or '
            || 'outreach.campaign_events is busy, and this transaction already holds an earlier migration''s locks, so it does not wait; '
            || 'nothing applied; run the release again at a quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0178: identity.outreach_invitations, outreach.campaigns, outreach.campaign_members or '
            || 'outreach.campaign_events stayed busy for 5 seconds; nothing applied; run the release again at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
end
$$;

-- The event row of an automatic join, inside a support run (see POLICIES).
create policy outreach_campaign_events_volunteer_join_create on outreach.campaign_events for insert
  with check (outreach.privileged_run_active('support')
    and event_type = 'campaign_member_added'
    and details @> '{"automatic": true}'::jsonb
    and details ->> 'membershipId' = actor_membership_id::text);

-- Adds a group's volunteers to its campaigns that are not closed and have not
-- ended: one campaign or, with null, all of them; one membership or, with null,
-- every volunteer. Answers how many places it added; 0 for a facility that is
-- not an active outreach group. joined_because is the reason written down:
-- 'invitation_accepted', 'campaign_created' or 'already_accepted'. Owner only.
create function outreach.join_volunteers(target_facility_id uuid, target_campaign_id uuid, target_membership_id uuid,
  joined_because text) returns integer
language plpgsql volatile set search_path = pg_catalog, outreach, identity, auth, audit, platform, pg_temp
as $$
declare
  -- A new campaign is filled by its creator's own session, under the policies a manual add passes.
  by_creator constant boolean := joined_because = 'campaign_created';
  backfill constant boolean := joined_because = 'already_accepted';
  audit_actor constant text := case
    when backfill or platform.current_actor_subject() is not distinct from 'system:auth' then 'system' else 'staff' end;
  audit_correlation constant text := case
    when backfill then '0178-outreach-volunteers-join-campaigns' else platform.current_correlation_id() end;
  audit_source constant text := case
    when backfill then 'hid-0178' when by_creator then 'outreach-api' else 'identity-api' end;
  places integer;
  failure text;
begin
  if joined_because is null or joined_because not in ('invitation_accepted', 'campaign_created', 'already_accepted') then
    raise exception using errcode = '22023', message = 'OUTREACH_VOLUNTEER_JOIN_INVALID';
  end if;
  if outreach.organiser_tenant_state(target_facility_id) is distinct from 'active' then
    return 0;
  end if;
  begin
    if not by_creator then
      perform outreach.begin_privileged_run('support');
    end if;
    with open_campaigns as (
      -- FOR SHARE: one being closed finishes first, and its status is read again.
      select campaign.id, campaign.facility_id, campaign.starts_at
        from outreach.campaigns campaign
       where campaign.facility_id = target_facility_id
         and (target_campaign_id is null or campaign.id = target_campaign_id)
         and campaign.status <> 'closed'
         and (campaign.ends_at is null or campaign.ends_at > clock_timestamp())
       order by campaign.id
         for share
    ), joined as (
      insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id,
        added_by_membership_id)
      select campaign.id, campaign.facility_id, membership.id, 'enumerator',
             case when by_creator then platform.current_account_id() else membership.account_id end,
             case when by_creator then platform.current_membership_id() else membership.id end
        from open_campaigns campaign
        join identity.staff_facility_memberships membership on membership.facility_id = campaign.facility_id
        join identity.staff staff on staff.id = membership.staff_id and staff.account_id = membership.account_id
        join auth.accounts account on account.id = membership.account_id
       where (target_membership_id is null or membership.id = target_membership_id)
         and membership.active and membership.migration_hold_reason is null
         and staff.active and account.status = 'active'
         and exists (select 1 from auth.account_roles assignment
                      where assignment.membership_id = membership.id and assignment.scope_type = 'facility'
                        and assignment.role_code = 'outreach_volunteer' and assignment.revoked_at is null)
         and not exists (select 1 from outreach.campaign_members existing
                          where existing.campaign_id = campaign.id and existing.membership_id = membership.id)
       order by campaign.starts_at, campaign.id, membership.created_at, membership.id
      on conflict (campaign_id, membership_id) do nothing
      returning campaign_id, facility_id, membership_id, role, added_by_account_id, added_by_membership_id
    ), told as (
      insert into outreach.campaign_events (campaign_id, facility_id, event_type, actor_account_id,
        actor_membership_id, details, correlation_id)
      select joined.campaign_id, joined.facility_id, 'campaign_member_added', joined.added_by_account_id,
             joined.added_by_membership_id,
             jsonb_build_object('membershipId', joined.membership_id, 'role', joined.role, 'automatic', true,
               'reason', joined_because),
             audit_correlation
        from joined
    ), audited as (
      -- As outreach-api's audit row for a manual add, whose resource type is this one.
      insert into audit.events (correlation_id, actor_type, actor_subject, actor_account_id, actor_membership_id,
        organization_id, facility_id, action, outcome, resource_type, resource_id, purpose_of_use, provenance,
        source_system, details)
      select audit_correlation, audit_actor,
             case when audit_actor = 'staff' then platform.current_actor_subject() end,
             case when not backfill then joined.added_by_account_id end,
             case when not backfill then joined.added_by_membership_id end,
             (select facility.organization_id from identity.facilities facility where facility.id = joined.facility_id),
             joined.facility_id, 'outreach.campaign.member-added', 'success', 'outreach-registration-case',
             joined.campaign_id::text, coalesce(platform.current_purpose_of_use(), 'healthcare-operations'),
             case when backfill then 'migration' else 'application' end, audit_source,
             jsonb_build_object('membershipId', joined.membership_id, 'role', joined.role, 'automatic', true,
               'reason', joined_because)
        from joined
    )
    select count(*)::integer into places from joined;
    if not by_creator then
      perform outreach.end_privileged_run();
    end if;
    return places;
  exception when others then
    failure := sqlstate;
    if backfill or failure = '40001' or (by_creator and failure = '40P01') then
      raise;
    end if;
  end;
  -- See NEVER IN THE WAY: what this block did is undone, and that is written down.
  raise warning 'outreach.join_volunteers: nobody was added (%, SQLSTATE %)', joined_because, failure;
  insert into audit.events (correlation_id, actor_type, organization_id, facility_id, action, outcome, resource_type,
    resource_id, purpose_of_use, provenance, source_system, details)
  values (audit_correlation, 'system',
    (select facility.organization_id from identity.facilities facility where facility.id = target_facility_id),
    target_facility_id, 'outreach.campaign.member-added', 'failure', 'outreach-registration-case',
    target_campaign_id::text, coalesce(platform.current_purpose_of_use(), 'healthcare-operations'), 'application',
    audit_source,
    jsonb_strip_nulls(jsonb_build_object('membershipId', target_membership_id, 'automatic', true,
      'reason', joined_because, 'sqlState', failure)));
  return 0;
end
$$;
comment on function outreach.join_volunteers(uuid,uuid,uuid,text) is
  '0178: adds an active outreach group''s volunteers (all, or one membership) as enumerators to its campaigns (all, or one) that are not closed and have not ended, each with the event and audit row of a manual add, marked automatic. Answers the places added. Owner only: called on accepting an invitation, on a new campaign and once by 0178.';

-- A. On accepting: 0115's body, with the group's row changed first and the
-- campaigns joined last.
create or replace function identity.attach_outreach_volunteer(invitation identity.outreach_invitations, target_account uuid,
  target_staff uuid, actor_type text) returns uuid
language plpgsql volatile set search_path = pg_catalog, identity, auth, audit, platform, pg_temp
as $$
declare
  attached uuid := gen_random_uuid();
begin
  -- Changed, not only locked, and before the membership: a campaign created at the same moment waits here, or is
  -- run again (AT THE SAME MOMENT, in the migration that made outreach.join_volunteers). row_version is support's,
  -- so it stays.
  update identity.outreach_organisations organisation set updated_at = clock_timestamp()
   where organisation.facility_id = invitation.facility_id;
  insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
    membership_role, app_role, is_primary, active, source_system)
  values (attached, target_staff, target_account, invitation.organization_id, invitation.facility_id,
    'outreach_volunteer', 'outreach_volunteer',
    not exists (select 1 from identity.staff_facility_memberships membership
                 where membership.account_id = target_account and membership.active), true, 'hid');
  insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, granted_by, grant_reason)
  values (gen_random_uuid(), target_account, 'outreach_volunteer', 'facility', attached, invitation.facility_id,
    invitation.invited_by_account_id, 'Accepted an invitation to help an outreach group');
  update identity.outreach_invitations row
     set status = 'accepted', accepted_at = clock_timestamp(), accepted_account_id = target_account,
         accepted_membership_id = attached, updated_at = clock_timestamp(), row_version = row.row_version + 1
   where row.id = invitation.id;
  insert into audit.events (correlation_id, actor_type, actor_subject, actor_account_id, actor_membership_id,
    organization_id, facility_id, action, outcome, resource_type, resource_id, purpose_of_use, provenance,
    source_system, details)
  values (platform.current_correlation_id(), actor_type,
    case when actor_type = 'staff' then platform.current_actor_subject() end, target_account, attached,
    invitation.organization_id, invitation.facility_id, 'identity.outreach-invitation.accept', 'success',
    'outreach-invitation', invitation.id::text, 'healthcare-operations', 'application', 'identity-api',
    jsonb_build_object('roleCode', 'outreach_volunteer'));
  -- They can register people straight away.
  perform outreach.join_volunteers(invitation.facility_id, null, attached, 'invitation_accepted');
  return attached;
end
$$;

-- B. On a new campaign: when its creator is its admin, at commit.
create function outreach.join_volunteers_to_new_campaign()
returns trigger language plpgsql security definer
set search_path = pg_catalog, outreach, identity, platform, pg_temp
as $$
begin
  -- The creator adding themself in their own session, at an outreach group, to a campaign made in this same
  -- transaction (created_at is the clock's time at the insert); never support's appointment of an admin, nor a
  -- creator who becomes an admin again later.
  if new.membership_id is distinct from platform.current_membership_id()
     or new.added_by_membership_id is distinct from new.membership_id
     or outreach.organiser_tenant_state(new.facility_id) is null
     or not exists (select 1 from outreach.campaigns campaign
                     where campaign.id = new.campaign_id and campaign.facility_id = new.facility_id
                       and campaign.created_by_membership_id = new.membership_id
                       and campaign.created_at >= transaction_timestamp()) then
    return null;
  end if;
  -- An acceptance in flight finishes first (AT THE SAME MOMENT, in the migration that made this function).
  perform 1 from identity.outreach_organisations organisation
    where organisation.facility_id = new.facility_id for share;
  perform outreach.join_volunteers(new.facility_id, new.campaign_id, null, 'campaign_created');
  return null;
end
$$;
comment on function outreach.join_volunteers_to_new_campaign() is
  '0178: when a new campaign''s creator is seeded as its first admin at an outreach group, the group''s active volunteers join it as enumerators, at commit. Nothing for a campaign made earlier, nor at any other facility.';

-- Both belong to the tables' owner, and to nobody else (a no-op when the
-- applier is that owner, as on every database built by one migration login).
do $$
declare
  owner_name name := pg_get_userbyid((select relowner from pg_class where oid = 'outreach.campaigns'::regclass));
begin
  if owner_name <> current_user then
    execute format('alter function outreach.join_volunteers(uuid,uuid,uuid,text) owner to %I', owner_name);
    execute format('alter function outreach.join_volunteers_to_new_campaign() owner to %I', owner_name);
  end if;
end
$$;
revoke all on function outreach.join_volunteers(uuid,uuid,uuid,text), outreach.join_volunteers_to_new_campaign()
  from public;

create constraint trigger outreach_campaign_volunteers_join
  after insert on outreach.campaign_members
  deferrable initially deferred
  for each row when (new.role = 'admin')
  execute function outreach.join_volunteers_to_new_campaign();

-- C. ONCE, LIVE DATA: volunteers who accepted before this file join their
-- groups' campaigns that are not closed and have not ended. It adds only what is
-- missing, so a second pass, made here as the check, adds nothing.
do $$
declare
  organisation record;
  places integer := 0;
  again integer := 0;
  written record;
begin
  for organisation in select row.facility_id from identity.outreach_organisations row
                       where row.status = 'active' order by row.created_at, row.facility_id loop
    places := places + outreach.join_volunteers(organisation.facility_id, null, null, 'already_accepted');
    again := again + outreach.join_volunteers(organisation.facility_id, null, null, 'already_accepted');
  end loop;
  select count(*) as places, count(distinct event.details ->> 'membershipId') as volunteers,
         count(distinct event.resource_id) as campaigns, count(distinct event.facility_id) as groups
    into written from audit.events event
   where event.correlation_id = '0178-outreach-volunteers-join-campaigns' and event.source_system = 'hid-0178';
  if again <> 0 or written.places <> places then
    raise exception using errcode = '55000', message = format(
      '0178: step C added %s places, a second pass %s and the audit trail has %s; nothing applied',
      places, again, written.places);
  end if;
  raise notice '0178: step C added % campaign places, for % volunteers in % campaigns of % outreach groups.',
    places, written.volunteers, written.campaigns, written.groups;
end
$$;

-- Post-checks.
do $$
declare
  mismatch text;
  table_owner oid := (select relation.relowner from pg_class relation where relation.oid = 'outreach.campaigns'::regclass);
begin
  if (select count(*) from pg_proc proc
       where proc.proowner = table_owner
         and ((proc.oid = 'outreach.join_volunteers(uuid,uuid,uuid,text)'::regprocedure and not proc.prosecdef
               and proc.proconfig = '{"search_path=pg_catalog, outreach, identity, auth, audit, platform, pg_temp"}'::text[])
           or (proc.oid = 'outreach.join_volunteers_to_new_campaign()'::regprocedure and proc.prosecdef
               and proc.prosrc like '%campaign.created_at >= transaction_timestamp()%'
               and proc.proconfig = '{"search_path=pg_catalog, outreach, identity, platform, pg_temp"}'::text[])
           or (proc.oid = 'identity.attach_outreach_volunteer(identity.outreach_invitations,uuid,uuid,text)'::regprocedure
               and not proc.prosecdef and proc.prosrc like '%outreach.join_volunteers(%'
               and proc.proconfig = '{"search_path=pg_catalog, identity, auth, audit, platform, pg_temp"}'::text[]))) <> 3 then
    mismatch := 'the functions'' owner or attributes';
  elsif exists (select 1 from pg_proc proc, aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                 where proc.oid in ('outreach.join_volunteers(uuid,uuid,uuid,text)'::regprocedure,
                         'outreach.join_volunteers_to_new_campaign()'::regprocedure,
                         'identity.attach_outreach_volunteer(identity.outreach_invitations,uuid,uuid,text)'::regprocedure)
                   and acl.grantee <> proc.proowner) then
    mismatch := 'a function is executable by someone other than its owner';
  elsif not exists (select 1 from pg_trigger trigger_row
                     where trigger_row.tgrelid = 'outreach.campaign_members'::regclass
                       and trigger_row.tgname = 'outreach_campaign_volunteers_join'
                       and trigger_row.tgfoid = 'outreach.join_volunteers_to_new_campaign()'::regprocedure
                       and trigger_row.tgenabled = 'O' and trigger_row.tgdeferrable and trigger_row.tginitdeferred) then
    mismatch := 'the campaign trigger';
  elsif not exists (select 1 from pg_policy policy_row
                     where policy_row.polrelid = 'outreach.campaign_events'::regclass and policy_row.polcmd = 'a'
                       and policy_row.polname = 'outreach_campaign_events_volunteer_join_create'
                       and pg_get_expr(policy_row.polwithcheck, policy_row.polrelid) like '%privileged_run_active(''support''%') then
    mismatch := 'the event policy';
  elsif exists (select 1 from outreach.privileged_runs) then
    mismatch := 'a support run left open';
  end if;
  if mismatch is not null then
    raise exception using errcode = '55000', message = format('0178: not as this file makes it: %s', mismatch);
  end if;
end
$$;
