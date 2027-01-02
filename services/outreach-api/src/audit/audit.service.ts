import { Injectable } from '@nestjs/common';
import type { PoolClient } from 'pg';
import type { DataAccessContext } from '../common/request-context';

@Injectable()
export class AuditService {
  async recordWithClient(client: PoolClient, context: DataAccessContext, action: string,
    registrationCaseId: string, patientId?: string, details: Readonly<Record<string, string>> = {}): Promise<void> {
    await client.query(`insert into audit.events (
      correlation_id,actor_type,actor_subject,actor_account_id,actor_membership_id,
      organization_id,facility_id,patient_id,action,resource_type,resource_id,outcome,
      purpose_of_use,details,provenance,source_system
    ) values ($1,'staff',$2,$3,$4,$5,$6,$7,$8,'outreach-registration-case',$9,
      'success','direct-care',$10::jsonb,'application','outreach-api')`,
    [context.correlationId, context.actor.subject, context.actor.accountId, context.membershipId,
      context.actor.facility?.organizationId ?? null, context.facilityId, patientId ?? null,
      action, registrationCaseId, JSON.stringify(details)]);
  }

  /** An export of the registration list: the format, the count and the campaign, never a value. */
  async recordExportWithClient(client: PoolClient, context: DataAccessContext,
    details: { format: string; count: number; campaignId: string | null }): Promise<void> {
    await client.query(`insert into audit.events (
      correlation_id,actor_type,actor_subject,actor_account_id,actor_membership_id,
      organization_id,facility_id,action,resource_type,resource_id,outcome,
      purpose_of_use,details,provenance,source_system
    ) values ($1,'staff',$2,$3,$4,$5,$6,'outreach.registration.exported','outreach-registration-export',$7,
      'success','direct-care',$8::jsonb,'application','outreach-api')`,
    [context.correlationId, context.actor.subject, context.actor.accountId, context.membershipId,
      context.actor.facility?.organizationId ?? null, context.facilityId, details.campaignId,
      JSON.stringify(details)]);
  }

  /**
   * A read of the "Follow-up needed" list: the campaign asked for and nothing the list answered, not even how many.
   * The audit trail is open to people who may not read these results, and a count that rose after a save would tell
   * them what that result was.
   */
  async recordFollowUpsReadWithClient(client: PoolClient, context: DataAccessContext,
    campaignId: string | null): Promise<void> {
    await client.query(`insert into audit.events (
      correlation_id,actor_type,actor_subject,actor_account_id,actor_membership_id,
      organization_id,facility_id,action,resource_type,resource_id,outcome,
      purpose_of_use,details,provenance,source_system
    ) values ($1,'staff',$2,$3,$4,$5,$6,'outreach.sensitive-follow-ups.read','outreach-sensitive-follow-ups',$7,
      'success','direct-care',$8::jsonb,'application','outreach-api')`,
    [context.correlationId, context.actor.subject, context.actor.accountId, context.membershipId,
      context.actor.facility?.organizationId ?? null, context.facilityId, campaignId,
      JSON.stringify({ campaignId })]);
  }
}
