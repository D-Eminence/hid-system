-- The eight readers 0171 replaces (its B8), as release K leaves them and as
-- 0165-0170 keep them: pg_get_functiondef of each on a release J build
-- without 0171's B8. own-password-and-name-migration.integration.sql puts
-- them back with this file (CREATE OR REPLACE keeps each one's owner, grants
-- and comment) to run 0171 again on the state before it; 0171 then applies
-- only if each body's md5 is the one it pins. Not a migration.
CREATE OR REPLACE FUNCTION ehr.find_correctable_order_routes(requested_kind text, requested_reference text)
 RETURNS TABLE(route_id uuid, reference text, kind text, row_version bigint, effective_state text, ordering_facility_name text, accepted_at timestamp with time zone, completed_at timestamp with time zone, ended_at timestamp with time zone, ended_kind text, returned boolean, correction_state text, correctable_until timestamp with time zone, reported_at timestamp with time zone, report_late boolean, what_name text, accepted_by_name text, accepted_with text, returned_items jsonb)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'ehr', 'identity', 'auth', 'lab', 'pharmacy', 'platform', 'pg_temp'
AS $function$
declare
  actor record;
  wanted text := upper(btrim(requested_reference));
begin
  select * into actor from ehr.order_route_receiver(requested_kind);
  if not coalesce(wanted ~ '^[0-9A-F]{8}$', false) then
    raise exception using errcode = '22023', message = 'ORDER_ROUTE_INVALID';
  end if;
  perform platform.require_control_enabled('cross_facility_route_access_enabled');
  return query
    select route.id, route.reference::text, route.kind, route.row_version, ehr.order_route_effective_state(route),
      (select facility.name from identity.facilities facility where facility.id = route.ordering_facility_id),
      route.accepted_at, route.completed_at, route.ended_at, route.ended_kind, route.completed_at is not null,
      state_row.correction, ehr.order_route_correctable_until(route), report.reported_at, report.late,
      case when state_row.correction in ('open', 'correctable') then
        case route.kind when 'lab_request' then route.test_display else route.medication_display end end,
      case when state_row.correction in ('open', 'correctable') then
        (select coalesce(account.display_name, staff.full_name)
           from identity.staff_facility_memberships membership
           join auth.accounts account on account.id = membership.account_id
           left join identity.staff staff on staff.id = membership.staff_id
          where membership.id = route.accepted_by_membership_id) end,
      case when state_row.correction in ('open', 'correctable') then
        (select case when attempt.identifier_kind = 'health_id' then 'health_id'
                     when attempt.identifies_route then 'date_of_birth_with_reference'
                     else 'date_of_birth' end
           from ehr.order_route_accept_attempts attempt
          where attempt.route_id = route.id and attempt.outcome = 'match'
          order by attempt.attempted_at desc, attempt.id desc
          limit 1) end,
      case when state_row.correction not in ('open', 'correctable') then null
           when route.kind = 'lab_request' then
             (select coalesce(jsonb_agg(jsonb_build_object('at', released.occurred_at,
                        'withdrawn', exists (select 1 from lab.order_route_result_reports marked
                                              where marked.result_id = released.result_id
                                                and marked.result_version = released.result_version
                                                and marked.kind = 'entered_in_error'))
                        order by released.recorded_at, released.id), '[]'::jsonb)
                from (select candidate.* from lab.order_route_result_reports candidate
                       where candidate.route_id = route.id and candidate.kind = 'released'
                       order by candidate.recorded_at, candidate.id limit 20) released)
           else
             (select coalesce(jsonb_agg(jsonb_build_object('at', dispensed.occurred_at,
                        'withdrawn', exists (select 1 from pharmacy.order_route_dispensing_reports reversed
                                              where reversed.dispensing_id = dispensed.dispensing_id
                                                and reversed.kind = 'reversed'))
                        order by dispensed.recorded_at, dispensed.id), '[]'::jsonb)
                from (select candidate.* from pharmacy.order_route_dispensing_reports candidate
                       where candidate.route_id = route.id and candidate.kind = 'dispensed'
                       order by candidate.recorded_at, candidate.id limit 20) dispensed)
      end
      from ehr.order_routes route
      cross join lateral (select ehr.order_route_correction_state(route) as correction offset 0) state_row
      left join ehr.order_route_wrong_patient_reports report on report.route_id = route.id
     where route.reference = wanted::char(8)
       and route.receiving_facility_id = actor.actor_facility_id
       and route.kind = requested_kind
       and route.accepted_at is not null
     order by route.accepted_at desc, route.id
     limit 5;
end;
$function$
;
CREATE OR REPLACE FUNCTION identity.admin_list_wrong_patient_reports(requested_status text, requested_facility_id uuid)
 RETURNS TABLE(report_id uuid, row_version bigint, route_id uuid, reference text, kind text, receiving_facility_id uuid, receiving_facility_name text, ordering_facility_id uuid, ordering_facility_name text, reported_at timestamp with time zone, reported_by_account_id uuid, reported_by_name text, accepted_by_account_id uuid, accepted_by_name text, same_member boolean, accepted_with text, accepted_at timestamp with time zone, reason_code text, note text, note_removed boolean, state_before text, results_voided integer, result_reports_marked integer, dispensing_reversed boolean, specimens_collected integer, recorded_by jsonb, reporter_recorded_work boolean, flags text[], facility_reports_last_30_days integer, member_reports_last_30_days integer, reviewed_at timestamp with time zone, reviewed_by_account_id uuid, reviewed_by_name text, review_actions text[], review_note text, late boolean, ended_kind_before text, discovered_by text, discovered_on date, reporter_late_reports_last_30_days integer, ordering_sender_active boolean, required_actions text[])
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'identity', 'ehr', 'auth', 'platform', 'pg_temp'
AS $function$
begin
  perform identity.order_route_platform_actor(array['platform.facility.read']);
  if not coalesce(requested_status in ('unreviewed', 'recent'), false) then
    raise exception using errcode = '22023', message = 'WRONG_PATIENT_REPORTS_QUERY_INVALID';
  end if;
  if requested_facility_id is not null
     and not exists (select 1 from identity.facilities facility where facility.id = requested_facility_id) then
    raise exception using errcode = 'P0002', message = 'ADMIN_FACILITY_NOT_FOUND';
  end if;
  return query
    with listed as (
      select report.*,
        array_remove(array[
          case when report.state_before = 'completed' then 'something_came_back' end,
          case when report.reporter_recorded_work then 'reporter_recorded_work' end,
          case when report.reason_code = 'suspected_misuse' then 'suspected_misuse' end,
          case when report.reason_code = 'other' and report.results_voided = 0
                 and report.result_reports_marked = 0 and not report.dispensing_reversed
                 and report.specimens_collected = 0 then 'other_reason_nothing_recorded' end,
          case when report.late then 'late_correction' end,
          case when report.late and report.discovered_by in ('patient', 'other')
                 and report.state_before = 'completed' then 'patient_prompted' end,
          case when exists (
                 select 1 from ehr.order_routes reported_route
                   join ehr.order_routes other_route on other_route.patient_id = reported_route.patient_id
                   join ehr.order_route_wrong_patient_reports other on other.route_id = other_route.id
                  where reported_route.id = report.route_id and other.id <> report.id
                    and other.reported_at < report.reported_at
                    and other.reported_at >= report.reported_at - interval '2160 hours')
               then 'patient_reported_before' end], null) as report_flags,
        array_remove(array[
          case when report.late and (report.state_before = 'completed' or report.reason_code = 'suspected_misuse')
               then 'referred_to_dpo' end,
          case when report.late and report.state_before = 'completed'
                 and report.ended_kind_before is distinct from 'ordering_released'
               then 'ordering_facility_told' end], null) as report_required_actions
        from ehr.order_route_wrong_patient_reports report
       where (requested_facility_id is null or report.receiving_facility_id = requested_facility_id)
         and ((requested_status = 'unreviewed' and report.reviewed_at is null)
           or (requested_status = 'recent' and report.reported_at > clock_timestamp() - interval '2160 hours'))
    )
    select listed.id, listed.row_version, listed.route_id, route.reference::text, listed.kind,
      listed.receiving_facility_id,
      (select facility.name from identity.facilities facility where facility.id = listed.receiving_facility_id),
      listed.ordering_facility_id,
      (select facility.name from identity.facilities facility where facility.id = listed.ordering_facility_id),
      listed.reported_at, listed.reported_by_account_id,
      (select coalesce(account.display_name, staff.full_name)
         from identity.staff_facility_memberships membership
         join auth.accounts account on account.id = membership.account_id
         left join identity.staff staff on staff.id = membership.staff_id
        where membership.id = listed.reported_by_membership_id),
      listed.accepted_by_account_id,
      (select coalesce(account.display_name, staff.full_name)
         from identity.staff_facility_memberships membership
         join auth.accounts account on account.id = membership.account_id
         left join identity.staff staff on staff.id = membership.staff_id
        where membership.id = listed.accepted_by_membership_id),
      listed.reported_by_membership_id = listed.accepted_by_membership_id,
      listed.accepted_with, listed.accepted_at, listed.reason_code, listed.note, listed.note_removed,
      listed.state_before, listed.results_voided, listed.result_reports_marked, listed.dispensing_reversed,
      listed.specimens_collected,
      coalesce((select jsonb_agg(jsonb_build_object('accountId', worker.account_id, 'name', worker.name)
                   order by worker.name, worker.account_id)
                  from (select membership.account_id, coalesce(account.display_name, staff.full_name) as name
                          from identity.staff_facility_memberships membership
                          join auth.accounts account on account.id = membership.account_id
                          left join identity.staff staff on staff.id = membership.staff_id
                         where membership.id = any(listed.recorded_by_membership_ids)) worker), '[]'::jsonb),
      listed.reporter_recorded_work, listed.report_flags,
      (select count(*)::integer from ehr.order_route_wrong_patient_reports other
        where other.receiving_facility_id = listed.receiving_facility_id
          and other.reported_at > clock_timestamp() - interval '720 hours'),
      (select count(*)::integer from ehr.order_route_wrong_patient_reports other
        where other.accepted_by_membership_id = listed.accepted_by_membership_id
          and other.reported_at > clock_timestamp() - interval '720 hours'),
      listed.reviewed_at, listed.reviewed_by_account_id,
      (select coalesce(account.display_name,
                (select staff.full_name from identity.staff staff where staff.account_id = account.id
                  order by staff.id limit 1))
         from auth.accounts account where account.id = listed.reviewed_by_account_id),
      listed.review_actions, listed.review_note,
      listed.late, listed.ended_kind_before, listed.discovered_by, listed.discovered_on,
      (select count(*)::integer from ehr.order_route_wrong_patient_reports other
        where other.late and other.reported_by_membership_id = listed.reported_by_membership_id
          and other.reported_at > clock_timestamp() - interval '720 hours'),
      coalesce(identity.has_active_membership(
        (select account.subject from auth.accounts account where account.id = route.sent_by_account_id),
        route.sent_by_membership_id, route.ordering_facility_id), false),
      listed.report_required_actions
      from listed
      join ehr.order_routes route on route.id = listed.route_id
     order by
       case when requested_status = 'unreviewed' then cardinality(listed.report_flags) > 0 end desc nulls last,
       case when requested_status = 'unreviewed' then listed.reported_at end asc,
       case when requested_status = 'recent' then listed.reported_at end desc,
       listed.id
     limit 200;
end;
$function$
;
CREATE OR REPLACE FUNCTION identity.list_facility_staff()
 RETURNS TABLE(membership_id uuid, row_version bigint, account_id uuid, display_name text, email text, roles text[], is_administrator boolean, is_self boolean, joined_at timestamp with time zone, licence_body text, licence_number_hint text, vouched_by_name text, vouched_at timestamp with time zone, verification_method text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'identity', 'auth', 'platform', 'pg_temp'
AS $function$
declare
  actor record;
begin
  select * into actor from identity.staff_management_actor(false);
  return query
    select membership.id, membership.row_version, membership.account_id,
      coalesce(account.display_name, staff.full_name), coalesce(account.email, staff.email),
      coalesce((select array_agg(assignment.role_code order by assignment.role_code)
                  from auth.account_roles assignment
                 where assignment.membership_id = membership.id and assignment.scope_type = 'facility'
                   and assignment.revoked_at is null), array[]::text[]),
      exists (select 1 from auth.account_roles assignment
               where assignment.membership_id = membership.id and assignment.revoked_at is null
                 and assignment.role_code in ('org_admin', 'org_admin_awaiting_review')),
      membership.account_id = actor.account_id,
      membership.created_at,
      current_licence.licence_body, identity.licence_number_hint(current_licence.licence_number),
      coalesce(attester.display_name, attester.email), current_licence.attested_at,
      current_licence.verification_method
    from identity.staff_facility_memberships membership
    join identity.staff staff on staff.id = membership.staff_id
    join auth.accounts account on account.id = membership.account_id
    left join lateral (
      select attestation.licence_body, attestation.licence_number, attestation.attested_at,
        attestation.verification_method, attestation.attested_by_account_id
        from identity.staff_licence_attestations attestation
        join auth.account_roles grant_row on grant_row.id = attestation.role_grant_id
       where attestation.membership_id = membership.id and grant_row.revoked_at is null
       order by attestation.recorded_at desc, attestation.id desc
       limit 1
    ) current_licence on true
    left join auth.accounts attester on attester.id = current_licence.attested_by_account_id
    where membership.facility_id = actor.facility_id
      and membership.active
    order by membership.created_at, membership.id;
end;
$function$
;
CREATE OR REPLACE FUNCTION identity.admin_list_facility_staff(target_facility_id uuid)
 RETURNS TABLE(kind text, membership_id uuid, invitation_id uuid, reference text, account_id uuid, name text, email text, roles text[], status text, licence_body text, licence_number text, licence_key text, same_licence_elsewhere integer, name_mismatch boolean, attested_by_account_id uuid, attested_by_name text, verification_method text, attested_at timestamp with time zone, created_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'identity', 'auth', 'platform', 'pg_temp'
AS $function$
declare
  actor_account uuid := platform.current_account_id();
begin
  if actor_account is null
     or platform.current_correlation_id() is null
     or platform.current_purpose_of_use() is distinct from 'healthcare-operations'
     or not auth.account_has_platform_permission(actor_account, 'platform.admin.access')
     or not auth.account_has_platform_permission(actor_account, 'platform.principal.read') then
    raise exception using errcode = '42501', message = 'ADMIN_PERMISSION_DENIED';
  end if;
  return query
    select listed.kind, listed.membership_id, listed.invitation_id, listed.reference, listed.account_id,
      listed.name, listed.email, listed.roles, listed.status, listed.licence_body, listed.licence_number,
      listed.licence_key,
      (select count(distinct other.account_id)::integer from identity.staff_licence_attestations other
        where other.licence_key = listed.licence_key
          and other.account_id is distinct from listed.account_id),
      listed.name_mismatch, listed.attested_by_account_id, listed.attested_by_name,
      listed.verification_method, listed.attested_at, listed.created_at
    from (
      select 'member'::text as kind, membership.id as membership_id, null::uuid as invitation_id,
        null::text as reference, membership.account_id,
        coalesce(account.display_name, staff.full_name) as name, coalesce(account.email, staff.email) as email,
        coalesce((select array_agg(assignment.role_code order by assignment.role_code)
                    from auth.account_roles assignment
                   where assignment.membership_id = membership.id and assignment.revoked_at is null),
          array[]::text[]) as roles,
        case when membership.active then 'active' else 'ended' end as status,
        latest.licence_body, latest.licence_number, latest.licence_key,
        (latest.attested_person_name is not null
          and lower(latest.attested_person_name) <> lower(coalesce(account.display_name, staff.full_name)))
          as name_mismatch,
        latest.attested_by_account_id, coalesce(attester.display_name, attester.email) as attested_by_name,
        latest.verification_method, latest.attested_at, membership.created_at
      from identity.staff_facility_memberships membership
      join identity.staff staff on staff.id = membership.staff_id
      join auth.accounts account on account.id = membership.account_id
      left join lateral (
        select attestation.* from identity.staff_licence_attestations attestation
         where attestation.membership_id = membership.id
         order by attestation.recorded_at desc, attestation.id desc
         limit 1
      ) latest on true
      left join auth.accounts attester on attester.id = latest.attested_by_account_id
      where membership.facility_id = target_facility_id
      union all
      select 'invitation'::text, null::uuid, invitation.id, invitation.reference::text,
        invitation.accepted_account_id, invitation.invitee_name, invitation.invitee_email,
        array[invitation.role_code],
        case when invitation.status = 'pending' and invitation.expires_at <= clock_timestamp() then 'expired'
          else invitation.status end,
        invitation.licence_body, invitation.licence_number,
        case when invitation.licence_body is null then null
          else identity.staff_licence_key(invitation.licence_body, invitation.licence_number) end,
        false, invitation.invited_by_account_id, coalesce(inviter.display_name, inviter.email),
        case when invitation.licence_body is null then null else 'facility_attestation' end,
        invitation.attested_at, invitation.created_at
      from identity.staff_invitations invitation
      left join auth.accounts inviter on inviter.id = invitation.invited_by_account_id
      where invitation.facility_id = target_facility_id
    ) listed
    order by listed.created_at desc, listed.kind, coalesce(listed.membership_id, listed.invitation_id)
    limit 500;
end;
$function$
;
CREATE OR REPLACE FUNCTION identity.staff_role_licences(target_facility_id uuid)
 RETURNS TABLE(membership_id uuid, role_code text, licence_body text, licence_number_hint text, vouched_by_name text, vouched_at timestamp with time zone, verification_method text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
  select grant_row.membership_id, grant_row.role_code,
    coalesce(latest.licence_body, identity.staff_role_licence_body(grant_row.role_code)),
    case when latest.licence_number is null then null else identity.licence_number_hint(latest.licence_number) end,
    coalesce(attester.display_name, attester.email), latest.attested_at, latest.verification_method
    from auth.account_roles grant_row
    join identity.staff_facility_memberships membership
      on membership.id = grant_row.membership_id and membership.facility_id = target_facility_id
     and membership.active
    left join lateral (
      select attestation.licence_body, attestation.licence_number, attestation.attested_at,
        attestation.verification_method, attestation.attested_by_account_id
        from identity.staff_licence_attestations attestation
       where attestation.role_grant_id = grant_row.id
       order by attestation.recorded_at desc, attestation.id desc
       limit 1
    ) latest on true
    left join auth.accounts attester on attester.id = latest.attested_by_account_id
   where grant_row.scope_type = 'facility' and grant_row.revoked_at is null
     and grant_row.facility_id = target_facility_id
     and identity.staff_role_licence_body(grant_row.role_code) is not null
   order by grant_row.membership_id, grant_row.role_code
$function$
;
CREATE OR REPLACE FUNCTION identity.list_facility_staff_invitations()
 RETURNS TABLE(invitation_id uuid, row_version bigint, reference text, invitee_name text, invitee_email text, role_code text, licence_body text, licence_number_hint text, status text, invited_by_name text, created_at timestamp with time zone, last_sent_at timestamp with time zone, expires_at timestamp with time zone, send_count integer, delivery_outcome text, resend_available_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'identity', 'auth', 'platform', 'pg_temp'
AS $function$
declare
  actor record;
  observed timestamptz := clock_timestamp();
begin
  select * into actor from identity.staff_management_actor(false);
  return query
    select invitation.id, invitation.row_version, invitation.reference::text, invitation.invitee_name,
      invitation.invitee_email, invitation.role_code, invitation.licence_body,
      identity.licence_number_hint(invitation.licence_number),
      case when invitation.status = 'pending' and invitation.expires_at <= observed then 'expired'
        else invitation.status end,
      coalesce(inviter.display_name, inviter.email), invitation.created_at, invitation.last_sent_at,
      invitation.expires_at, invitation.send_count,
      case when invitation.delivery_outcome = 'pending'
             and invitation.last_sent_at < observed - interval '5 minutes' then 'unknown'
        else invitation.delivery_outcome end,
      invitation.last_sent_at + interval '60 seconds'
    from identity.staff_invitations invitation
    left join auth.accounts inviter on inviter.id = invitation.invited_by_account_id
    where invitation.facility_id = actor.facility_id
      and (invitation.status = 'pending' or invitation.updated_at > observed - interval '30 days')
    order by invitation.created_at desc, invitation.id desc;
end;
$function$
;
CREATE OR REPLACE FUNCTION identity.open_staff_invitation(requested_invitation_id uuid, requested_link_token_hmac character, requested_email text, requested_email_code_hmac character, requested_session_hmac character)
 RETURNS TABLE(result text, invitation_id uuid, facility_name text, role_code text, inviter_name text, invitee_name text, invitee_email text, expires_at timestamp with time zone, account_case text, link_required boolean, session_expires_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'identity', 'auth', 'audit', 'platform', 'pg_temp'
AS $function$
declare
  link_mode boolean := requested_invitation_id is not null or requested_link_token_hmac is not null;
  typed_mode boolean := requested_email is not null or requested_email_code_hmac is not null;
  matched record;
  current_row identity.staff_invitations%rowtype;
  validity text;
  case_row record;
  name_of_facility text;
  name_of_inviter text;
  opened_until timestamptz;
begin
  if platform.current_actor_subject() is distinct from 'system:auth'
     or platform.current_correlation_id() is null then
    raise exception using errcode = '42501', message = 'Staff invitation context is required';
  end if;
  perform platform.require_control_enabled('staff_invitations_enabled');
  if link_mode = typed_mode
     or (link_mode and (requested_invitation_id is null or requested_link_token_hmac is null
       or requested_link_token_hmac !~ '^[0-9a-f]{64}$'))
     or (typed_mode and (requested_email is null or length(btrim(requested_email)) not between 3 and 254
       or requested_email_code_hmac is null or requested_email_code_hmac !~ '^[0-9a-f]{64}$'))
     or requested_session_hmac is null or requested_session_hmac !~ '^[0-9a-f]{64}$' then
    raise exception using errcode = '22023', message = 'STAFF_INVITATION_INVALID';
  end if;

  select * into matched from identity.match_staff_invitation(
    case when link_mode then requested_invitation_id end, requested_link_token_hmac,
    requested_email, requested_email_code_hmac);
  if matched.matched_invitation_id is not null then
    select invitation.* into current_row from identity.staff_invitations invitation
     where invitation.id = matched.matched_invitation_id;
    select facility.name into name_of_facility from identity.facilities facility
     where facility.id = current_row.facility_id;
  end if;
  if matched.outcome <> 'matched' then
    return query select matched.outcome, current_row.id, name_of_facility, null::text, null::text, null::text,
      null::text, null::timestamptz, null::text, null::boolean, null::timestamptz;
    return;
  end if;

  validity := identity.staff_invitation_still_valid(current_row);
  if validity is not null then
    if validity = 'expired' then
      perform identity.end_staff_invitation_session(current_row.id, true);
    end if;
    return query select validity, current_row.id, name_of_facility, current_row.role_code, null::text,
      null::text, null::text, current_row.expires_at, null::text, null::boolean, null::timestamptz;
    return;
  end if;

  perform identity.lock_staff_invitation_acceptance(current_row);
  select * into case_row from identity.staff_invitation_account_case(current_row.invitee_email, current_row.facility_id);
  if case_row.account_case = 'new' or (case_row.account_case = 'dormant_staff' and link_mode) then
    opened_until := clock_timestamp() + interval '1 hour';
    update identity.staff_invitations invitation
       set session_hmac = requested_session_hmac, session_expires_at = opened_until,
           session_account_case = case_row.account_case,
           session_account_id = case when case_row.account_case = 'new' then null else case_row.account_id end,
           session_account_row_version = case when case_row.account_case = 'new' then null
             else case_row.account_row_version end,
           session_account_token_version = case when case_row.account_case = 'new' then null
             else case_row.account_token_version end,
           accept_attempts = 0, updated_at = clock_timestamp()
     where invitation.id = current_row.id;
  end if;
  select account.display_name into name_of_inviter from auth.accounts account
   where account.id = current_row.invited_by_account_id;
  insert into audit.events (
    correlation_id, actor_type, organization_id, facility_id, action, outcome, resource_type, resource_id,
    purpose_of_use, provenance, source_system, details
  ) values (
    platform.current_correlation_id(), 'system', current_row.organization_id, current_row.facility_id,
    'identity.staff-invitation.open', 'success', 'staff-invitation', current_row.id::text,
    'healthcare-operations', 'application', 'identity-api',
    jsonb_build_object('invitationId', current_row.id)
  );
  return query select 'ready'::text, current_row.id, name_of_facility, current_row.role_code, name_of_inviter,
    current_row.invitee_name, current_row.invitee_email, current_row.expires_at, case_row.account_case,
    (case_row.account_case = 'dormant_staff' and not link_mode), opened_until;
end;
$function$
;
CREATE OR REPLACE FUNCTION identity.signed_in_staff_invitation(actor_account_id uuid, actor_email text, requested_invitation_id uuid, requested_link_token_hmac character, requested_email_code_hmac character, accept boolean)
 RETURNS TABLE(result text, invitation_id uuid, membership_id uuid, facility_id uuid, facility_name text, role_code text, inviter_name text, expires_at timestamp with time zone)
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'identity', 'auth', 'audit', 'platform', 'pg_temp'
AS $function$
declare
  link_mode boolean := requested_invitation_id is not null or requested_link_token_hmac is not null;
  typed_mode boolean := requested_email_code_hmac is not null;
  matched record;
  current_row identity.staff_invitations%rowtype;
  validity text;
  case_row record;
  name_of_facility text;
  name_of_inviter text;
  attached uuid;
  observed timestamptz;
begin
  if link_mode = typed_mode
     or (link_mode and (requested_invitation_id is null or requested_link_token_hmac is null
       or requested_link_token_hmac !~ '^[0-9a-f]{64}$'))
     or (typed_mode and requested_email_code_hmac !~ '^[0-9a-f]{64}$') then
    raise exception using errcode = '22023', message = 'STAFF_INVITATION_INVALID';
  end if;
  select * into matched from identity.match_staff_invitation(
    case when link_mode then requested_invitation_id end, requested_link_token_hmac,
    actor_email, requested_email_code_hmac);
  if matched.matched_invitation_id is not null then
    select invitation.* into current_row from identity.staff_invitations invitation
     where invitation.id = matched.matched_invitation_id;
    select facility.name into name_of_facility from identity.facilities facility
     where facility.id = current_row.facility_id;
  end if;
  if matched.outcome <> 'matched' then
    return query select matched.outcome, current_row.id, null::uuid, current_row.facility_id, name_of_facility,
      null::text, null::text, null::timestamptz;
    return;
  end if;
  if current_row.invitee_email is distinct from actor_email then
    return query select 'email_mismatch'::text, current_row.id, null::uuid, null::uuid, null::text,
      null::text, null::text, null::timestamptz;
    return;
  end if;
  validity := identity.staff_invitation_still_valid(current_row);
  if validity is not null then
    if validity = 'expired' then
      perform identity.end_staff_invitation_session(current_row.id, true);
    end if;
    return query select validity, current_row.id, null::uuid, current_row.facility_id, name_of_facility,
      current_row.role_code, null::text, current_row.expires_at;
    return;
  end if;
  perform identity.lock_staff_invitation_acceptance(current_row);
  select * into case_row from identity.staff_invitation_account_case(current_row.invitee_email,
    current_row.facility_id);
  if case_row.account_case = 'already_member' then
    return query select 'already_member'::text, current_row.id, null::uuid, current_row.facility_id,
      name_of_facility, current_row.role_code, null::text, current_row.expires_at;
    return;
  end if;
  if case_row.account_case is distinct from 'existing_staff' or case_row.account_id is distinct from actor_account_id then
    return query select 'unavailable'::text, current_row.id, null::uuid, current_row.facility_id,
      name_of_facility, current_row.role_code, null::text, current_row.expires_at;
    return;
  end if;
  select account.display_name into name_of_inviter from auth.accounts account
   where account.id = current_row.invited_by_account_id;
  if not accept then
    return query select 'ready'::text, current_row.id, null::uuid, current_row.facility_id, name_of_facility,
      current_row.role_code, name_of_inviter, current_row.expires_at;
    return;
  end if;

  observed := clock_timestamp();
  attached := identity.attach_invited_member(current_row, actor_account_id, case_row.staff_id,
    not exists (select 1 from identity.staff_facility_memberships membership
                 where membership.account_id = actor_account_id and membership.active));
  update identity.staff_invitations invitation
     set status = 'accepted', accepted_at = observed, accepted_account_id = actor_account_id,
         accepted_membership_id = attached, accepted_account_case = 'existing_staff',
         session_hmac = null, session_expires_at = null, session_account_case = null,
         session_account_id = null, session_account_row_version = null, session_account_token_version = null,
         updated_at = observed, row_version = invitation.row_version + 1
   where invitation.id = current_row.id;
  insert into audit.events (
    correlation_id, actor_type, actor_subject, actor_account_id, actor_membership_id,
    organization_id, facility_id, action, outcome, resource_type, resource_id,
    purpose_of_use, provenance, source_system, details
  ) values (
    platform.current_correlation_id(), 'staff', platform.current_actor_subject(), actor_account_id, attached,
    current_row.organization_id, current_row.facility_id,
    'identity.staff-invitation.accept', 'success', 'staff-invitation', current_row.id::text,
    'healthcare-operations', 'application', 'identity-api',
    jsonb_build_object('invitationId', current_row.id, 'roleCode', current_row.role_code,
      'licenceBody', current_row.licence_body)
  );
  return query select 'ready'::text, current_row.id, attached, current_row.facility_id, name_of_facility,
    current_row.role_code, name_of_inviter, current_row.expires_at;
end;
$function$
;
