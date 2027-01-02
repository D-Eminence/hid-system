import { Injectable, ServiceUnavailableException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import type { QueryResultRow } from 'pg';
import { storable, storableJson } from '../common/broken-requests';
import { DomainProblem } from '../common/problem';
import type { DataAccessContext } from '../common/request-context';
import { DatabaseService } from '../database/database.service';
import type { ListAuditEventsDto } from './dto/list-audit-events.dto';

export type AuditOutcome = 'success' | 'denied' | 'failure';

export interface AuditEventInput {
  correlationId: string;
  actorType?: 'staff' | 'patient' | 'system' | 'workload' | 'legacy';
  actorSubject?: string;
  actorAccountId?: string;
  actorMembershipId?: string;
  organizationId?: string;
  facilityId?: string;
  patientId?: string;
  action: string;
  resourceType?: string;
  resourceId?: string;
  outcome: AuditOutcome;
  purposeOfUse?: string;
  sourceIp?: string;
  userAgent?: string;
  details?: Readonly<Record<string, unknown>>;
  provenance?: 'application' | 'legacy_identity' | 'migration' | 'system';
  sourceSystem?: string;
}

export interface AuditEventRow extends QueryResultRow {
  sequenceId: string;
  eventId: string;
  occurredAt: Date;
  correlationId: string;
  actorType: 'staff' | 'patient' | 'system' | 'workload' | 'legacy';
  actorSubject: string | null;
  patientId: string | null;
  action: string;
  outcome: AuditOutcome;
  resourceType: string | null;
  resourceId: string | null;
  purposeOfUse: string | null;
  reason: string | null;
  sourceSystem: string | null;
  details: Readonly<Record<string, unknown>>;
}

@Injectable()
export class AuditService {
  constructor(private readonly database: DatabaseService) {}

  async record(event: AuditEventInput): Promise<void> {
    this.assertActorFacility(event);
    try {
      await this.insert(event);
    } catch {
      throw new ServiceUnavailableException('Audit persistence is unavailable; request was denied');
    }
  }

  /**
   * As record, for a row whose patientId is the id a request named, which may
   * be no patient (the backend review of #404, S2; for every lab-api route,
   * #258 7432011384): the audit interceptor writes each row that names the
   * path's patient through it, and IdentityService each of its rows.
   * When audit.events refuses that id (23503 on events_patient_id_fkey: no
   * such patient), the row is written again with no patientId and the id in
   * details.requestedPatientId, so the request's own answer (a 403, a 404, a
   * 400) is not turned into a 503 and its row is kept. Any other failure is
   * refused as record refuses it.
   */
  async recordRequestedPatient(event: AuditEventInput): Promise<void> {
    this.assertActorFacility(event);
    try {
      await this.insert(event);
      return;
    } catch (error) {
      if (!event.patientId || !isUnknownPatient(error)) {
        throw new ServiceUnavailableException('Audit persistence is unavailable; request was denied');
      }
    }
    await this.record(withoutRequestedPatient(event));
  }

  /**
   * As recordRequestedPatient, in the caller's transaction (#258, the review
   * of 7432011384's fix, F4): a row naming a patient id the request gave, such
   * as ORD-3's denied progress reads, runs in a savepoint, so audit.events
   * refusing that id as no patient rolls back only that insert, and the row
   * is written again with no patientId and the id in
   * details.requestedPatientId. Any other failure is thrown as
   * recordWithClient throws it, and the transaction fails as before.
   */
  async recordRequestedPatientWithClient(client: PoolClient, event: AuditEventInput): Promise<void> {
    if (!event.patientId) return this.recordWithClient(client, event);
    this.assertActorFacility(event);
    await client.query('savepoint lab_audit_requested_patient');
    try {
      await this.recordWithClient(client, event);
    } catch (error) {
      if (!isUnknownPatient(error)) throw error;
      await client.query('rollback to savepoint lab_audit_requested_patient');
      await client.query('release savepoint lab_audit_requested_patient');
      await this.recordWithClient(client, withoutRequestedPatient(event));
      return;
    }
    await client.query('release savepoint lab_audit_requested_patient');
  }

  private async insert(event: AuditEventInput): Promise<void> {
    await this.database.query(
      `insert into audit.events (
         correlation_id, actor_type, actor_subject, actor_account_id,
         actor_membership_id, organization_id, facility_id, patient_id, action,
         resource_type, resource_id, outcome, purpose_of_use, source_ip,
         user_agent, details, provenance, source_system
       ) values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16::jsonb, $17, $18)`,
      this.values(event),
    );
  }

  async recordWithClient(client: PoolClient, event: AuditEventInput): Promise<void> {
    this.assertActorFacility(event);
    await client.query(
      `insert into audit.events (
         correlation_id, actor_type, actor_subject, actor_account_id,
         actor_membership_id, organization_id, facility_id, patient_id, action,
         resource_type, resource_id, outcome, purpose_of_use, source_ip,
         user_agent, details, provenance, source_system
       ) values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16::jsonb, $17, $18)`,
      this.values(event),
    );
  }

  async listFacilityEvents(context: DataAccessContext, query: ListAuditEventsDto) {
    try {
      return await this.database.withTransaction(context, async (client) => {
        const result = await client.query<AuditEventRow>(
          `select
             sequence_id::text as "sequenceId",
             event_id as "eventId",
             occurred_at as "occurredAt",
             correlation_id as "correlationId",
             actor_type as "actorType",
             actor_subject as "actorSubject",
             patient_id as "patientId",
             action,
             outcome,
             resource_type as "resourceType",
             resource_id as "resourceId",
             purpose_of_use as "purposeOfUse",
             reason,
             source_system as "sourceSystem",
             details
           from audit.list_facility_events($1, $2::bigint)`,
          [query.limit, query.beforeSequenceId ?? null],
        );
        await this.recordWithClient(client, {
          correlationId: context.correlationId,
          actorType: 'staff',
          actorSubject: context.actor.subject,
          actorAccountId: context.actor.accountId,
          actorMembershipId: context.membershipId,
          organizationId: context.actor.facility?.organizationId,
          facilityId: context.facilityId,
          action: 'audit.events.list',
          resourceType: 'audit-event-collection',
          outcome: 'success',
          purposeOfUse: context.purposeOfUse,
          details: { returnedCount: result.rows.length, beforeSequenceId: query.beforeSequenceId ?? null },
        });
        const tail = result.rows.at(-1);
        return {
          items: result.rows,
          nextBeforeSequenceId: result.rows.length === query.limit && tail ? tail.sequenceId : null,
        };
      }, { readOnly: false });
    } catch (error) {
      if (isDatabaseError(error) && error.code === '42501') {
        throw new DomainProblem(403, 'AUDIT_ACCESS_DENIED', 'Audit access is not authorized');
      }
      throw error;
    }
  }

  /**
   * A guard refusal's row (GuardRefusalAuditService; #258, 7426112096): as
   * record, but a failure is thrown as it is, not as a 503, because the
   * refusal is answered as it was whether or not its row is written.
   */
  async recordRefusal(event: AuditEventInput): Promise<void> {
    this.assertActorFacility(event);
    await this.insert(event);
  }

  /** Whatever the request held, its row is saved: a purpose or a reason can hold a character that the database refuses. */
  private values(event: AuditEventInput): unknown[] {
    return [
      event.correlationId,
      event.actorType ?? (event.actorSubject && event.facilityId ? 'staff' : 'system'),
      event.actorSubject ?? null,
      event.actorAccountId ?? null,
      event.actorMembershipId ?? null,
      event.organizationId ?? null,
      event.facilityId ?? null,
      event.patientId ?? null,
      event.action,
      event.resourceType ?? null,
      event.resourceId ?? null,
      event.outcome,
      event.purposeOfUse ?? null,
      event.sourceIp ?? null,
      event.userAgent?.slice(0, 512) ?? null,
      storableJson(event.details ?? {}),
      event.provenance ?? 'application',
      event.sourceSystem ?? 'ehr-api',
    ].map(storable);
  }

  private assertActorFacility(event: AuditEventInput): void {
    const actorType = event.actorType ?? (event.actorSubject ? 'staff' : 'system');
    const facilityOptionalAuthEvent = actorType === 'staff'
      && event.action.startsWith('auth.')
      && (event.resourceType === 'authentication' || event.resourceType === 'session');
    if (actorType === 'staff' && !event.facilityId && !facilityOptionalAuthEvent) {
      throw new ServiceUnavailableException('Staff audit events require a resolved facility context');
    }
    if (actorType === 'system' && event.actorSubject) {
      throw new ServiceUnavailableException('A staff subject cannot be recorded as a system actor');
    }
  }
}

/** audit.events refusing a row's patient_id as no patient (23503 on events_patient_id_fkey). */
function isUnknownPatient(error: unknown): boolean {
  return isDatabaseError(error) && error.code === '23503'
    && (error as { constraint?: unknown }).constraint === 'events_patient_id_fkey';
}

/** The row again with no patientId, the id the request named in details.requestedPatientId. */
function withoutRequestedPatient(event: AuditEventInput): AuditEventInput {
  return { ...event, patientId: undefined, details: { ...(event.details ?? {}), requestedPatientId: event.patientId } };
}

function isDatabaseError(value: unknown): value is { code: string } {
  return typeof value === 'object'
    && value !== null
    && 'code' in value
    && typeof (value as { code?: unknown }).code === 'string';
}
