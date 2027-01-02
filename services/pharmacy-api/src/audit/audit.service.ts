import { Injectable } from '@nestjs/common';
import type { PoolClient } from 'pg';
import type { DataAccessContext } from '../common/request-context';

export interface PharmacyAuditResource {
  patientId?: string;
  resourceType: string;
  resourceId: string;
}

@Injectable()
export class AuditService {
  /**
   * A staff row in the command's transaction. `outcome` is `success` unless a
   * refusal that commits is recorded (P4c: a counted identifier mismatch).
   */
  async recordWithClient(client: PoolClient, context: DataAccessContext, action: string,
    resource: PharmacyAuditResource, details: Readonly<Record<string, unknown>> = {},
    outcome: 'success' | 'denied' | 'failure' = 'success'): Promise<void> {
    await client.query(`insert into audit.events (
      correlation_id,actor_type,actor_subject,actor_account_id,actor_membership_id,
      organization_id,facility_id,patient_id,action,resource_type,resource_id,outcome,
      purpose_of_use,details,provenance,source_system
    ) values ($1,'staff',$2,$3,$4,$5,$6,$7,$8,$9,$10,$13,$11,$12::jsonb,'application','pharmacy-api')`,
    [context.correlationId, context.actor.subject, context.actor.accountId, context.membershipId,
      context.actor.facility?.organizationId ?? null, context.facilityId, resource.patientId ?? null, action,
      resource.resourceType, resource.resourceId, context.purposeOfUse, JSON.stringify(details), outcome]);
  }

  /**
   * As recordWithClient, for a refusal whose patientId is only the id that the
   * request named, which may be no patient. audit.events refuses such a row
   * (23503 on events_patient_id_fkey): the savepoint undoes only that insert,
   * and the row is written again with no patientId and the id in
   * details.requestedPatientId, so the request keeps its own 403 and its row
   * (as lab-api's method of this name). Any other failure is thrown.
   */
  async recordRequestedPatientWithClient(client: PoolClient, context: DataAccessContext, action: string,
    resource: PharmacyAuditResource & { patientId: string }, details: Readonly<Record<string, unknown>>,
    outcome: 'denied'): Promise<void> {
    await client.query('savepoint pharmacy_audit_requested_patient');
    try {
      await this.recordWithClient(client, context, action, resource, details, outcome);
    } catch (error) {
      if (!isUnknownPatient(error)) throw error;
      await client.query('rollback to savepoint pharmacy_audit_requested_patient');
      await this.recordWithClient(client, context, action, { ...resource, patientId: undefined },
        { ...details, requestedPatientId: resource.patientId }, outcome);
    }
    await client.query('release savepoint pharmacy_audit_requested_patient');
  }
}

/** audit.events refusing a row's patient_id as no patient (23503 on events_patient_id_fkey). */
function isUnknownPatient(error: unknown): boolean {
  return typeof error === 'object' && error !== null && (error as { code?: unknown }).code === '23503'
    && (error as { constraint?: unknown }).constraint === 'events_patient_id_fkey';
}
