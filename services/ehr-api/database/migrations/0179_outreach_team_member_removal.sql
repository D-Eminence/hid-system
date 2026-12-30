-- 0179: an organiser can end a volunteer's access to their outreach group.
-- Written on 0178 (volunteers join their group's campaigns by themselves). The
-- owner signs in config/production-schema-compatibility.json (reviewed_by).
--
-- Owner's decision: volunteers join every campaign of their group, and an
-- organiser must be able to take that access away later, when a person leaves
-- the group. Until now nothing could: 0086's
-- identity.end_facility_staff_membership needs a hospital administrator.
--
-- WHAT IT ADDS
-- A. identity.end_outreach_team_membership(membership, reason), for the
--    organiser in session at their own active group. Inviting asks for no
--    password, and neither does this: a person removed by mistake is invited
--    again. In one transaction it
--    - ends the membership (active = false) and revokes its roles;
--    - makes the organiser an admin of each campaign, closed ones too, whose
--      only working admin was this person. People in a closed campaign can
--      still be waiting for counselling or a referral, and only its members see
--      that list;
--    - turns the person's own campaign admin places into enumerator places, so
--      that they do not come back as an admin if they are invited again (see
--      THEIR PLACES);
--    - cancels an invitation to the group still waiting for the same email;
--    - writes one audit row: who, whom, why, the roles ended and the campaigns
--      handed over.
--    Asked again for someone whose access has ended, it answers the same time
--    and changes nothing.
-- B. Coming back. A person who was removed can be invited again. Their ended
--    membership is made active again with a new role row, in place of a second
--    membership: staff_memberships_scoped_uq (0002) allows one per person,
--    facility and role, ended ones included, so 0178's insert would be refused
--    (23505). What they recorded stays theirs, under the same membership. This
--    replaces the body of identity.attach_outreach_volunteer, which both
--    accept commands call. Both find the login the person already has: with it,
--    the password command answers 'sign_in_required' as before (a link never
--    sets a password on an existing login), and the signed-in one brings them
--    back.
--
-- WHAT STAYS. The person's login, and what they do anywhere else. Every person
-- they registered, every check and result, under the same membership. Their
-- places in the campaigns, as enumerators. Sessions are not revoked; the
-- person's next request finds no access here.
--
-- THEIR PLACES ARE KEPT, NOT DELETED, also in closed campaigns. A record holds
-- only the membership of who made it, not a name. A campaign's own page gets its
-- names from outreach.campaign_staff (0111), which names the campaign's members,
-- and beyond them only people whose membership is active: with the place deleted,
-- somebody who left is on no list there any more, for a volunteer or an admin,
-- and what they recorded in that campaign has no name beside it.
-- (identity.list_outreach_team and Identity's list of the facility's staff names
-- do name past members, but a volunteer does not get the first and the Outreach
-- pages do not use the second.) Deleting was meant to prevent two things, and
-- both are prevented:
-- - nobody comes back as an admin: no admin place is left;
-- - no campaign seems to have an admin who is gone: it gets the organiser.
-- A place opens nothing by itself: every outreach policy asks
-- identity.has_active_membership first, through outreach.context_allows. The
-- price: somebody who comes back is again in the campaigns they were in before,
-- closed ones included, and sees those as they did then.
--
-- WHO CANNOT BE REMOVED: an organiser, the caller included.
--
-- AT THE SAME MOMENT. The group's row in identity.outreach_organisations is
-- locked before anything else and changed when access really ends (updated_at
-- only; row_version is support's), which is 0178's order for an acceptance. So
-- - an acceptance, another removal and support's suspension wait for this one,
--   or this one for them;
-- - a campaign being created, which reads the volunteers while it holds that
--   row FOR SHARE, either commits first, or meets the changed row, gets 40001
--   and is run again by outreach-api, without the person.
-- Then the membership, then the person's campaigns FOR SHARE in the order of
-- their ids, so support's appointment of an admin and a campaign being closed
-- finish first. A registration also holds its campaign FOR SHARE and does not
-- wait. The membership is locked as 0086 locks it, so a save already under way
-- is not held up: it commits, or it is run again and then refused.
--
-- PRECONDITIONS (55000 or 42501, nothing applied): 0178 applied; not applied
-- yet; attach_outreach_volunteer as 0178 wrote it (md5
-- 2ec1c1aea85c86c3d56e29e90248ebde) and join_volunteers_to_new_campaign too (md5
-- 629ef96aca6eec3d03d340d017ae92ac), which this file does not change but relies
-- on: the organiser who takes a campaign over may be the one who once made it,
-- and nobody else is to be put into it then; one owner of the outreach,
-- identity, auth and audit tables, whom the applier may SET ROLE to.
--
-- LOCKS: none on any table, and no row is read or written by this file.
--
-- OLD SERVICES ON THIS SCHEMA work unchanged. The new route of identity-api
-- needs this file and its line in runtime-grants.sql first.
--
-- RENUMBERING: no function's body names a migration number, so a new number
-- leaves them as they are.
--
-- UNDO: drop identity.end_outreach_team_membership and put back 0178's body of
-- attach_outreach_volunteer. A person already removed stays removed, and with
-- 0178's body cannot be brought back by an invitation.

do $$
declare
  table_owner oid;
begin
  -- a. Not applied yet.
  if to_regprocedure('identity.end_outreach_team_membership(uuid,text)') is not null then
    raise exception using errcode = '55000', message = '0179: already applied';
  end if;
  -- b. Prerequisites.
  if to_regprocedure('outreach.join_volunteers(uuid,uuid,uuid,text)') is null
     or to_regprocedure('identity.outreach_organiser_actor()') is null
     or not exists (select 1 from pg_policy policy_row
                     where policy_row.polrelid = 'outreach.campaign_events'::regclass and policy_row.polcmd = 'a'
                       and policy_row.polname = 'outreach_campaign_events_volunteer_join_create')
     or (select count(*) from pg_policy policy_row
          where policy_row.polpermissive
            and (policy_row.polrelid, policy_row.polname) in (
              ('outreach.campaigns'::regclass, 'outreach_campaigns_support_read'),
              ('outreach.campaigns'::regclass, 'outreach_campaigns_support_update'),
              ('outreach.campaign_members'::regclass, 'outreach_campaign_members_support_read'),
              ('outreach.campaign_members'::regclass, 'outreach_campaign_members_support_create'),
              ('outreach.campaign_members'::regclass, 'outreach_campaign_members_support_delete'))) <> 5 then
    raise exception using errcode = '55000', message = '0179: 0001-0178 must be applied first';
  end if;
  if (select md5(proc.prosrc) from pg_proc proc
       where proc.oid = 'identity.attach_outreach_volunteer(identity.outreach_invitations,uuid,uuid,text)'::regprocedure)
     <> '2ec1c1aea85c86c3d56e29e90248ebde' then
    raise exception using errcode = '55000',
      message = '0179: identity.attach_outreach_volunteer is not as 0178 left it; nothing applied';
  end if;
  if (select md5(proc.prosrc) from pg_proc proc
       where proc.oid = 'outreach.join_volunteers_to_new_campaign()'::regprocedure)
     <> '629ef96aca6eec3d03d340d017ae92ac' then
    raise exception using errcode = '55000',
      message = '0179: outreach.join_volunteers_to_new_campaign is not as 0178 left it; nothing applied';
  end if;
  -- c. One owner of everything the functions read and write.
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
      '0179: the outreach, identity, auth and audit tables must have one owner (%s), whom the applier (%s) can SET ROLE to',
      pg_get_userbyid(table_owner), current_user);
  end if;
end
$$;

-- A. An organiser ends a volunteer's access. Context as 0115's invitation
-- commands (identity.outreach_organiser_actor). Refusals: 42501
-- OUTREACH_ORGANISER_PERMISSION_DENIED; 22023 OUTREACH_TEAM_REASON_INVALID (a
-- reason is optional, at most 300 characters); P0002
-- OUTREACH_TEAM_MEMBER_NOT_FOUND (no such membership at this group); P0001
-- OUTREACH_TEAM_MEMBER_ORGANISER. campaigns_handed_over counts what this call
-- handed over: 0 when the access had already ended.
create function identity.end_outreach_team_membership(requested_membership_id uuid, requested_reason text)
returns table (membership_id uuid, ended_at timestamptz, campaigns_handed_over integer)
language plpgsql volatile security definer
set search_path = pg_catalog, identity, auth, outreach, audit, platform, pg_temp
as $$
#variable_conflict use_column
declare
  actor record;
  given_reason constant text := nullif(btrim(requested_reason), '');
  member identity.staff_facility_memberships%rowtype;
  observed timestamptz;
  ended_roles text[];
  orphaned uuid[];
  admin_places uuid[];
  cancelled uuid[];
begin
  select * into actor from identity.outreach_organiser_actor();
  if length(given_reason) > 300 then
    raise exception using errcode = '22023', message = 'OUTREACH_TEAM_REASON_INVALID';
  end if;
  -- The group first (AT THE SAME MOMENT, in the migration that made this function); a suspension that finished
  -- meanwhile stops here.
  perform 1 from identity.outreach_organisations organisation
    where organisation.facility_id = actor.actor_facility and organisation.status = 'active'
    for no key update;
  if not found then
    raise exception using errcode = '42501', message = 'OUTREACH_ORGANISER_PERMISSION_DENIED';
  end if;
  select membership.* into member from identity.staff_facility_memberships membership
   where membership.id = requested_membership_id and membership.facility_id = actor.actor_facility
   for no key update;
  if member.id is null then
    raise exception using errcode = 'P0002', message = 'OUTREACH_TEAM_MEMBER_NOT_FOUND';
  end if;
  if member.account_id = actor.actor_account or member.membership_role = 'outreach_organiser'
     or exists (select 1 from auth.account_roles assignment
                 where assignment.membership_id = member.id and assignment.role_code = 'outreach_organiser'
                   and assignment.revoked_at is null) then
    raise exception using errcode = 'P0001', message = 'OUTREACH_TEAM_MEMBER_ORGANISER';
  end if;
  if not member.active then
    return query select member.id, member.updated_at, 0;
    return;
  end if;

  observed := clock_timestamp();
  update identity.outreach_organisations organisation set updated_at = observed
   where organisation.facility_id = actor.actor_facility;
  update identity.staff_facility_memberships membership
     set active = false, updated_at = observed, row_version = membership.row_version + 1
   where membership.id = member.id;
  with ended as (
    update auth.account_roles assignment
       set revoked_at = observed, revoked_by = actor.actor_account,
           revocation_reason = 'Access to the outreach group ended by its organiser',
           row_version = assignment.row_version + 1
     where assignment.membership_id = member.id and assignment.revoked_at is null
    returning assignment.role_code
  )
  select coalesce(array_agg(ended.role_code order by ended.role_code), '{}') into ended_roles from ended;
  -- One can be waiting only if it was made while the person was accepting another. Never waits for a link in use.
  with waiting as (
    select invitation.id from identity.outreach_invitations invitation
      join auth.accounts account on account.id = member.account_id and lower(account.email) = invitation.invitee_email
     where invitation.facility_id = actor.actor_facility and invitation.status = 'pending'
     for update of invitation skip locked
  ), revoked as (
    update identity.outreach_invitations invitation
       set status = 'revoked', revoked_at = observed, revoked_by_account_id = actor.actor_account,
           updated_at = observed, row_version = invitation.row_version + 1
      from waiting where invitation.id = waiting.id
    returning invitation.id
  )
  select coalesce(array_agg(revoked.id order by revoked.id), '{}') into cancelled from revoked;

  -- The campaign tables force row-level security, on their owner too: only a support run (0115) sees them here.
  perform outreach.begin_privileged_run('support');
  perform 1 from outreach.campaigns campaign
    where campaign.facility_id = actor.actor_facility
      and exists (select 1 from outreach.campaign_members place
                   where place.campaign_id = campaign.id and place.membership_id = member.id)
    order by campaign.id
    for share of campaign;
  -- Closed campaigns too: their follow-up list still needs somebody. A working admin is one support could have
  -- appointed (0115): an active membership with an outreach role.
  select coalesce(array_agg(campaign.id order by campaign.id), '{}') into orphaned
    from outreach.campaigns campaign
    join outreach.campaign_members place on place.campaign_id = campaign.id and place.membership_id = member.id
   where campaign.facility_id = actor.actor_facility and place.role = 'admin'
     and not exists (
       select 1 from outreach.campaign_members other
         join identity.staff_facility_memberships membership on membership.id = other.membership_id
         join identity.staff staff on staff.id = membership.staff_id and staff.account_id = membership.account_id
         join auth.accounts account on account.id = membership.account_id
        where other.campaign_id = campaign.id and other.role = 'admin' and other.membership_id <> member.id
          and membership.active and membership.migration_hold_reason is null
          and staff.active and account.status = 'active'
          and exists (select 1 from auth.account_roles assignment
                       where assignment.membership_id = membership.id and assignment.scope_type = 'facility'
                         and assignment.role_code in ('outreach_organiser', 'outreach_volunteer')
                         and assignment.revoked_at is null));
  -- A place cannot be updated (0038), so a new role is a new row. The organiser may already have a lower one.
  delete from outreach.campaign_members place
   where place.campaign_id = any(orphaned) and place.membership_id = actor.actor_membership;
  insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id,
    added_by_membership_id)
  select campaign_id, actor.actor_facility, actor.actor_membership, 'admin', actor.actor_account, actor.actor_membership
    from unnest(orphaned) campaign_id;
  insert into outreach.campaign_events (campaign_id, facility_id, event_type, actor_account_id, actor_membership_id,
    details, correlation_id)
  select campaign_id, actor.actor_facility, 'campaign_member_added', actor.actor_account, actor.actor_membership,
         jsonb_build_object('membershipId', actor.actor_membership, 'role', 'admin', 'automatic', true,
           'reason', 'only_admin_removed'),
         platform.current_correlation_id()
    from unnest(orphaned) campaign_id;
  -- The person's own admin places, closed campaigns included, keep their date and who gave them.
  with ended as (
    delete from outreach.campaign_members place
     where place.membership_id = member.id and place.facility_id = actor.actor_facility and place.role = 'admin'
    returning place.*
  ), kept as (
    insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id,
      added_by_membership_id, created_at)
    select ended.campaign_id, ended.facility_id, ended.membership_id, 'enumerator', ended.added_by_account_id,
           ended.added_by_membership_id, ended.created_at
      from ended
    returning campaign_id
  )
  select coalesce(array_agg(kept.campaign_id order by kept.campaign_id), '{}') into admin_places from kept;
  perform outreach.end_privileged_run();

  insert into audit.events (correlation_id, actor_type, actor_subject, actor_account_id, actor_membership_id,
    organization_id, facility_id, action, outcome, resource_type, resource_id, purpose_of_use, reason, provenance,
    source_system, details)
  select platform.current_correlation_id(), 'staff', platform.current_actor_subject(), actor.actor_account,
         actor.actor_membership, actor.actor_organization, actor.actor_facility, written.action, 'success',
         written.resource_type, written.resource_id, 'healthcare-operations', written.reason, 'application',
         'identity-api', written.details
    from (
      select 'identity.outreach-team.end', 'staff-membership', member.id::text, given_reason,
             jsonb_build_object('membershipId', member.id, 'roleCodes', to_jsonb(ended_roles),
               'campaignsHandedOver', to_jsonb(orphaned), 'campaignAdminPlacesEnded', to_jsonb(admin_places),
               'invitationsCancelled', to_jsonb(cancelled))
      union all
      -- As the audit row of a manual add, whose resource type is this one.
      select 'outreach.campaign.member-added', 'outreach-registration-case', campaign_id::text, null,
             jsonb_build_object('membershipId', actor.actor_membership, 'role', 'admin', 'automatic', true,
               'reason', 'only_admin_removed')
        from unnest(orphaned) campaign_id
    ) written(action, resource_type, resource_id, reason, details);
  return query select member.id, observed, cardinality(orphaned);
end
$$;
comment on function identity.end_outreach_team_membership(uuid,text) is
  '0179: the organiser in session ends a volunteer''s membership of their outreach group and its roles; the organiser becomes an admin of each campaign, closed ones too, left without one. The person''s login and everything they recorded stay. Asked again, the same time and nothing changed. Never an organiser.';

-- B. Accepting: 0178's body, except that a person whose membership ended gets
-- that one back.
create or replace function identity.attach_outreach_volunteer(invitation identity.outreach_invitations, target_account uuid,
  target_staff uuid, actor_type text) returns uuid
language plpgsql volatile set search_path = pg_catalog, identity, auth, audit, platform, pg_temp
as $$
declare
  attached uuid;
  came_back boolean;
begin
  -- Changed, not only locked, and before the membership: a campaign created at the same moment waits here, or is
  -- run again (AT THE SAME MOMENT, in the migration that made outreach.join_volunteers). row_version is support's,
  -- so it stays.
  update identity.outreach_organisations organisation set updated_at = clock_timestamp()
   where organisation.facility_id = invitation.facility_id;
  -- There is one membership per person, group and role (staff_memberships_scoped_uq), ended ones included.
  update identity.staff_facility_memberships membership
     set active = true, updated_at = clock_timestamp(), row_version = membership.row_version + 1,
         is_primary = not exists (select 1 from identity.staff_facility_memberships other
                                   where other.account_id = target_account and other.active)
   where membership.staff_id = target_staff and membership.account_id = target_account
     and membership.organization_id = invitation.organization_id and membership.facility_id = invitation.facility_id
     and membership.membership_role = 'outreach_volunteer' and not membership.active
     and membership.migration_hold_reason is null
  returning membership.id into attached;
  came_back := found;
  if not came_back then
    attached := gen_random_uuid();
    insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
      membership_role, app_role, is_primary, active, source_system)
    values (attached, target_staff, target_account, invitation.organization_id, invitation.facility_id,
      'outreach_volunteer', 'outreach_volunteer',
      not exists (select 1 from identity.staff_facility_memberships membership
                   where membership.account_id = target_account and membership.active), true, 'hid');
  end if;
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
    jsonb_build_object('roleCode', 'outreach_volunteer')
      || case when came_back then '{"returned": true}'::jsonb else '{}'::jsonb end);
  -- They can register people straight away.
  perform outreach.join_volunteers(invitation.facility_id, null, attached, 'invitation_accepted');
  return attached;
end
$$;

-- The command belongs to the tables' owner (a no-op when the applier is that
-- owner, as on every database built by one migration login).
do $$
declare
  owner_name name := pg_get_userbyid((select relowner from pg_class where oid = 'outreach.campaigns'::regclass));
begin
  if owner_name <> current_user then
    execute format('alter function identity.end_outreach_team_membership(uuid,text) owner to %I', owner_name);
  end if;
end
$$;

-- Grants (here and in runtime-grants.sql).
revoke all on function identity.end_outreach_team_membership(uuid,text) from public;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'hid_identity_runtime') then
    grant execute on function identity.end_outreach_team_membership(uuid,text) to hid_identity_runtime;
  end if;
end
$$;

-- Post-checks.
do $$
declare
  mismatch text;
  command constant regprocedure := 'identity.end_outreach_team_membership(uuid,text)'::regprocedure;
  attach constant regprocedure :=
    'identity.attach_outreach_volunteer(identity.outreach_invitations,uuid,uuid,text)'::regprocedure;
  table_owner oid := (select relation.relowner from pg_class relation where relation.oid = 'outreach.campaigns'::regclass);
begin
  if (select count(*) from pg_proc proc
       where proc.proowner = table_owner
         and ((proc.oid = command and proc.prosecdef and proc.provolatile = 'v'
               and proc.proconfig = '{"search_path=pg_catalog, identity, auth, outreach, audit, platform, pg_temp"}'::text[])
           or (proc.oid = attach and not proc.prosecdef and proc.prosrc like '%came_back%'
               and proc.proconfig = '{"search_path=pg_catalog, identity, auth, audit, platform, pg_temp"}'::text[]))) <> 2 then
    mismatch := 'the functions'' owner or attributes';
  elsif exists (select 1 from pg_proc proc, aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                 where proc.oid in (command, attach) and acl.grantee <> proc.proowner
                   and (proc.oid <> command or acl.grantee = 0
                     or pg_get_userbyid(acl.grantee) <> 'hid_identity_runtime')) then
    mismatch := 'a function is executable by someone who should not run it';
  elsif exists (select 1 from pg_roles where rolname = 'hid_identity_runtime')
        and not has_function_privilege('hid_identity_runtime', command, 'EXECUTE') then
    mismatch := 'the Identity runtime cannot run the command';
  end if;
  if mismatch is not null then
    raise exception using errcode = '55000', message = format('0179: not as this file makes it: %s', mismatch);
  end if;
end
$$;
