import { HttpException, Injectable } from '@nestjs/common';
import type { PoolClient, QueryResultRow } from 'pg';
import { AuditService } from '../../audit/audit.service';
import { DomainProblem } from '../../common/problem';
import { offlineAuditDetails, type DataAccessContext } from '../../common/request-context';
import { DatabaseService, type TransactionOptions } from '../../database/database.service';
import { IdentityApiService } from '../../integrations/identity-api.service';
import { chartReadable, chartWritable } from './chart-readable';
import { chartRecordIds, chartRecordSql } from './patient-record-ids';

export type ClinicalAccess = 'read_records' | 'write_records';

export interface SemanticEvent {
  breakGlassOnly?: boolean;
  action: string;
  resourceType: string;
  resourceId?: string;
  details?: Readonly<Record<string, unknown>>;
}

export interface OperationResult<Value> {
  value: Value;
  resourceId?: string;
  details?: Readonly<Record<string, unknown>>;
}

/** EHR-C5: one part of a write made of several, with the audit row its own route would write. */
export interface AuditedPart {
  event: SemanticEvent;
  resourceId?: string;
  details?: Readonly<Record<string, unknown>>;
}

interface IdempotencyRow extends QueryResultRow {
  request_sha256: string;
  state: 'processing' | 'completed' | 'failed';
  result_resource_id: string | null;
  result_resource_type: string | null;
}

type TransactionState<Value> =
  | { state: 'ok'; result: OperationResult<Value> }
  /** The access Identity found had ended; `refusal` is the operation's own 403, when it threw one. */
  | { state: 'denied'; refusal?: HttpException }
  | { state: 'missing' };

/** Who refused a read or write of a patient: Identity before the transaction, or the row policies' rule inside it. */
type RefusalReason = 'identity_authorization' | 'row_policy';

/** Thrown out of a transaction in which the access was found to have ended; `refusal` is the answer. */
class AccessEnded extends Error {
  constructor(readonly refusal: HttpException) {
    super('The access to the patient ended');
  }
}

@Injectable()
export class ClinicalRepository {
  constructor(
    private readonly database: DatabaseService,
    private readonly audit: AuditService,
    private readonly identity: IdentityApiService,
  ) {}

  /**
   * One read or write of a patient's records: Identity's decision, one
   * transaction, one audit row.
   *
   * The access can end between Identity's yes and the read. The row policies
   * then hide every row and nothing fails, so the read asks their rule once
   * more after its last statement (chartReadable), and before it answers that a
   * record does not exist. Without the access the answer is the 403 that
   * Identity's no gives, never an empty list or a 404, with one `denied` row
   * (reason `row_policy`) and no `success` row. An operation that finds this
   * out itself (403 CONSENT_REQUIRED) keeps its own words and gets the same row.
   *
   * A read is run once more before it is refused so: the patient may have
   * replaced the grant while it ran, and the rule counts a new grant only in a
   * transaction that began after it. So a read must do nothing outside the
   * database and keep nothing of an attempt that was refused.
   */
  async run<Value>(
    context: DataAccessContext,
    patientId: string,
    access: ClinicalAccess,
    event: SemanticEvent,
    operation: (client: PoolClient) => Promise<OperationResult<Value>>,
    scopedLookup?: (client: PoolClient) => Promise<boolean>,
    transaction: TransactionOptions = {},
  ): Promise<Value> {
    try {
      const authorization = await this.identity.authorize(
        patientId,
        access,
        context.purposeOfUse,
        context,
      );
      if (!authorization.allowed || (event.breakGlassOnly && !authorization.breakGlass)) {
        await this.recordRefusal(context, patientId, event, 'identity_authorization');
        throw consentRequired();
      }
      const attempt = () => this.attempt<Value>(context, async (client) => {
        // Resource probes are always constrained by facility and patient before
        // authorization so an identifier from another tenant cannot be resolved.
        const resourceExists = scopedLookup ? await scopedLookup(client) : true;
        if (!resourceExists) {
          if (!await chartReadable(client, patientId, context.facilityId)) return { state: 'denied' };
          await this.record(client, context, patientId, event, 'failure', { reason: 'not_found' });
          return { state: 'missing' };
        }
        const operationResult = await this.refusedOr(client, context, patientId, access, operation(client));
        if (access === 'read_records' && !await chartReadable(client, patientId, context.facilityId)) {
          return { state: 'denied' };
        }
        await this.record(client, context, patientId, {
          ...event,
          resourceId: operationResult.resourceId ?? event.resourceId,
          details: { ...event.details, ...operationResult.details },
        }, 'success');
        return { state: 'ok', result: operationResult };
      }, transaction);

      let result = await attempt();
      if (result.state === 'denied' && access === 'read_records') result = await attempt();
      if (result.state === 'denied') {
        await this.recordRefusal(context, patientId, event, 'row_policy');
        throw result.refusal ?? consentRequired();
      }
      if (result.state === 'missing') {
        throw new DomainProblem(404, 'CLINICAL_RESOURCE_NOT_FOUND', 'Clinical resource was not found');
      }
      return result.result.value;
    } catch (error) {
      throw this.translate(error);
    }
  }

  /**
   * EHR-C5 (one-call consultation): several clinical writes for one patient
   * in ONE transaction, all or nothing, under one consent check. Each part
   * is audited exactly as its own route audits it (`run`): a refusal writes
   * one `denied` row per event asked for, and a success writes one `success`
   * row per part, in the same transaction. A part that fails rolls back every
   * part and every row. `scopedLookup` (ORD-6's group, whose visit must exist)
   * works as `run`'s: when it finds nothing, one `failure` row per event asked
   * for (reason `not_found`) is written and kept, nothing else is, and the
   * answer is 404 CLINICAL_RESOURCE_NOT_FOUND.
   */
  async runParts<Value>(
    context: DataAccessContext,
    patientId: string,
    access: ClinicalAccess,
    events: readonly SemanticEvent[],
    operation: (client: PoolClient) => Promise<{ value: Value; parts: readonly AuditedPart[] }>,
    scopedLookup?: (client: PoolClient) => Promise<boolean>,
  ): Promise<Value> {
    try {
      const authorization = await this.identity.authorize(patientId, access, context.purposeOfUse, context);
      if (!authorization.allowed) {
        for (const event of events) await this.recordRefusal(context, patientId, event, 'identity_authorization');
        throw consentRequired();
      }
      const result = await this.attempt<Value>(context, async (client) => {
        if (scopedLookup && !await scopedLookup(client)) {
          if (!await chartReadable(client, patientId, context.facilityId)) return { state: 'denied' };
          for (const event of events) await this.record(client, context, patientId, event, 'failure', { reason: 'not_found' });
          return { state: 'missing' };
        }
        const done = await this.refusedOr(client, context, patientId, access, operation(client));
        for (const part of done.parts) {
          await this.record(client, context, patientId, {
            ...part.event,
            resourceId: part.resourceId ?? part.event.resourceId,
            details: { ...part.event.details, ...part.details },
          }, 'success');
        }
        return { state: 'ok', result: { value: done.value } };
      });
      if (result.state === 'denied') {
        for (const event of events) await this.recordRefusal(context, patientId, event, 'row_policy');
        throw result.refusal ?? consentRequired();
      }
      if (result.state === 'missing') {
        throw new DomainProblem(404, 'CLINICAL_RESOURCE_NOT_FOUND', 'Clinical resource was not found');
      }
      return result.result.value;
    } catch (error) {
      throw this.translate(error);
    }
  }

  /**
   * An operation's own answer (404 not found, 412 changed meanwhile, 400
   * reason required, ...) may rest on rows that the policies hid from one of
   * its statements: an update locks and changes its row under the policies of
   * a write. So their rule is asked before that answer is given. Without the
   * access it throws, so that nothing the operation did before is kept, and
   * the answer is the 403; an own 403 keeps its words. An operation that makes
   * its answer of a database error can roll back to a savepoint of its own
   * first; without that nothing more can be asked, and its answer stands. One
   * that answers 403 CONSENT_REQUIRED has asked itself.
   */
  private async refusedOr<Done>(client: PoolClient, context: DataAccessContext, patientId: string,
    access: ClinicalAccess, operation: Promise<Done>): Promise<Done> {
    try {
      return await operation;
    } catch (error) {
      const allowed = access === 'read_records' ? chartReadable : chartWritable;
      const asked = error instanceof DomainProblem && error.code === 'CONSENT_REQUIRED';
      if (error instanceof HttpException && error.getStatus() < 500 && !asked
        && !await allowed(client, patientId, context.facilityId).catch(() => true)) {
        throw new AccessEnded(error.getStatus() === 403 ? error : consentRequired());
      }
      throw error;
    }
  }

  /**
   * One transaction of run or runParts. The access ended when refusedOr says so,
   * when an operation answers 403 CONSENT_REQUIRED itself, and when the policies
   * refuse to save a row (42501, answered 403 ACCESS_DENIED): each was rolled back.
   */
  private async attempt<Value>(
    context: DataAccessContext,
    work: (client: PoolClient) => Promise<TransactionState<Value>>,
    transaction: TransactionOptions = {},
  ): Promise<TransactionState<Value>> {
    try {
      return await this.database.withTransaction(context, work, transaction);
    } catch (error) {
      if (error instanceof AccessEnded) return { state: 'denied', refusal: error.refusal };
      const refusal = this.translate(error);
      if (refusal instanceof DomainProblem && ['CONSENT_REQUIRED', 'ACCESS_DENIED'].includes(refusal.code)) {
        return { state: 'denied', refusal };
      }
      throw error;
    }
  }

  async executeCreate<Value>(
    client: PoolClient,
    context: DataAccessContext,
    patientId: string,
    idempotencyKey: string,
    operation: string,
    requestSha256: string,
    resourceType: string,
    create: () => Promise<{ value: Value; id: string; details?: Readonly<Record<string, unknown>> }>,
    load: (id: string) => Promise<Value | undefined>,
  ): Promise<OperationResult<Value>> {
    const inserted = await client.query<{ id: string }>(
      `insert into ehr.idempotency_keys (
         facility_id, patient_id, created_by, created_by_membership_id,
         idempotency_key, operation, request_sha256, locked_until, expires_at
       ) values ($1, $2, $3, $4, $5, $6, $7, clock_timestamp() + interval '30 seconds', clock_timestamp() + interval '24 hours')
       on conflict (facility_id, created_by, operation, idempotency_key) do nothing
       returning id`,
      [
        context.facilityId,
        patientId,
        context.actor.accountId,
        context.membershipId,
        idempotencyKey,
        operation,
        requestSha256,
      ],
    );

    if (inserted.rowCount === 0) {
      const existing = await client.query<IdempotencyRow>(
        `select request_sha256, state, result_resource_id, result_resource_type
         from ehr.idempotency_keys
         where facility_id = $1 and created_by = $2 and operation = $3 and idempotency_key = $4
         for update`,
        [context.facilityId, context.actor.accountId, operation, idempotencyKey],
      );
      const row = existing.rows[0];
      if (!row || row.request_sha256 !== requestSha256) {
        throw new DomainProblem(409, 'IDEMPOTENCY_KEY_REUSED', 'Idempotency-Key was already used with a different request');
      }
      if (row.state !== 'completed' || row.result_resource_type !== resourceType || !row.result_resource_id) {
        throw new DomainProblem(409, 'REQUEST_IN_PROGRESS', 'An operation with this Idempotency-Key is already in progress');
      }
      const value = await load(row.result_resource_id);
      if (!value) throw new DomainProblem(409, 'IDEMPOTENCY_RESULT_UNAVAILABLE', 'The prior operation result is unavailable');
      return { value, resourceId: row.result_resource_id, details: { idempotentReplay: true } };
    }

    const created = await create();
    await this.setChangeReason(client, 'complete idempotent clinical create');
    await client.query(
      `update ehr.idempotency_keys
       set state = 'completed', result_resource_type = $1, result_resource_id = $2,
           response_status = 201, locked_until = clock_timestamp()
       where id = $3`,
      [resourceType, created.id, inserted.rows[0]?.id],
    );
    return { value: created.value, resourceId: created.id, details: { ...created.details, idempotentReplay: false } };
  }

  /**
   * Whether the caller (this facility, account and membership: the key
   * table's row-level security) holds an Idempotency-Key row for this
   * operation and key, in any state. One read in its own read-only
   * transaction, before any consent check or write. ORD-6's group create
   * asks it only while LAB_REQUEST_GROUPS_ENABLED is off: no row, and the
   * call would make a new group, so it is refused with nothing written; a
   * row, and the call goes on as a replay (executeCreate). It sees committed
   * rows only (READ COMMITTED), and a key row is never deleted
   * (idempotency_keys_no_delete, 0004), so a row it finds is still there for
   * executeCreate. A first call with the same key still in flight is not
   * seen, so a resend that overtakes it is refused rather than waiting on it
   * as executeCreate's insert would.
   */
  async idempotencyKeyStored(context: DataAccessContext, idempotencyKey: string, operation: string): Promise<boolean> {
    try {
      return await this.database.withTransaction(context, async (client) => {
        const result = await client.query(
          `select 1 from ehr.idempotency_keys
           where facility_id = $1 and created_by = $2 and operation = $3 and idempotency_key = $4`,
          [context.facilityId, context.actor.accountId, operation, idempotencyKey],
        );
        return (result.rowCount ?? 0) > 0;
      }, { readOnly: true });
    } catch (error) {
      throw this.translate(error);
    }
  }

  async setChangeReason(client: PoolClient, reason: string): Promise<void> {
    await client.query(`select set_config('app.change_reason', $1, true)`, [reason]);
  }

  async exists(
    client: PoolClient,
    table: 'encounters' | 'clinical_notes' | 'vitals' | 'diagnoses' | 'prescriptions' | 'lab_requests',
    id: string,
    patientId: string,
    facilityId: string,
    encounterId?: string,
  ): Promise<boolean> {
    const encounterClause = encounterId ? ' and encounter_id = $4' : '';
    const values = encounterId ? [id, patientId, facilityId, encounterId] : [id, patientId, facilityId];
    const result = await client.query(
      `select 1 from ehr.${table} where id = $1 and patient_id = $2 and facility_id = $3${encounterClause} limit 1`,
      values,
    );
    return (result.rowCount ?? 0) > 0;
  }

  async encounterExists(client: PoolClient, encounterId: string, patientId: string, facilityId: string): Promise<boolean> {
    return this.exists(client, 'encounters', encounterId, patientId, facilityId);
  }

  /**
   * ID-8b: the scoped lookup of a read route, which may also find a row of a
   * record linked to this chart by a merge (identity.patient_record_ids, in
   * shared/patient-record-ids.ts). A write's lookup stays `exists`, on the
   * chart patient alone.
   */
  async existsForRead(
    client: PoolClient,
    table: 'encounters' | 'clinical_notes' | 'vitals' | 'diagnoses' | 'prescriptions' | 'lab_requests',
    id: string,
    patientId: string,
    facilityId: string,
    encounterId?: string,
  ): Promise<boolean> {
    const encounterClause = encounterId ? ' and encounter_id = $4' : '';
    const values = encounterId ? [id, patientId, facilityId, encounterId] : [id, patientId, facilityId];
    const sql = chartRecordSql(client, `select 1 from ehr.${table}
       where id = $1 and patient_id = any(${chartRecordIds(2)}) and facility_id = $3${encounterClause} limit 1`);
    const result = await client.query(sql, values);
    return (result.rowCount ?? 0) > 0;
  }

  /** ID-8b: existsForRead for a visit (the per-visit read routes' lookup). */
  async encounterExistsForRead(client: PoolClient, encounterId: string, patientId: string, facilityId: string): Promise<boolean> {
    return this.existsForRead(client, 'encounters', encounterId, patientId, facilityId);
  }

  /** A refusal's `denied` row, on a connection of its own: nothing else of the request is kept. */
  private async recordRefusal(context: DataAccessContext, patientId: string, event: SemanticEvent,
    reason: RefusalReason): Promise<void> {
    await this.audit.record({
      correlationId: context.correlationId,
      actorType: 'staff',
      actorSubject: context.actor.subject,
      actorAccountId: context.actor.accountId,
      actorMembershipId: context.membershipId,
      organizationId: context.actor.facility?.organizationId,
      facilityId: context.facilityId,
      patientId,
      action: event.action,
      resourceType: event.resourceType,
      resourceId: event.resourceId,
      outcome: 'denied',
      purposeOfUse: context.purposeOfUse,
      details: { ...event.details, reason, ...offlineAuditDetails(context) },
    });
  }

  private async record(
    client: PoolClient,
    context: DataAccessContext,
    patientId: string,
    event: SemanticEvent,
    outcome: 'success' | 'denied' | 'failure',
    additionalDetails: Readonly<Record<string, unknown>> = {},
  ): Promise<void> {
    await this.audit.recordWithClient(client, {
      correlationId: context.correlationId,
      actorType: 'staff',
      actorSubject: context.actor.subject,
      actorAccountId: context.actor.accountId,
      actorMembershipId: context.membershipId,
      organizationId: context.actor.facility?.organizationId,
      facilityId: context.facilityId,
      patientId,
      action: event.action,
      resourceType: event.resourceType,
      resourceId: event.resourceId,
      outcome,
      purposeOfUse: context.purposeOfUse,
      details: { ...event.details, ...additionalDetails, ...offlineAuditDetails(context) },
    });
  }

  private translate(error: unknown): unknown {
    if (error instanceof DomainProblem) return error;
    if (!isDatabaseError(error)) return error;
    switch (error.code) {
      case '42501':
        return new DomainProblem(403, 'ACCESS_DENIED', 'Clinical access was denied');
      case '23505':
        return new DomainProblem(409, 'CLINICAL_CONFLICT', 'A conflicting clinical record already exists');
      case '23503':
        return new DomainProblem(409, 'INVALID_CLINICAL_REFERENCE', 'A referenced clinical resource is unavailable');
      case '23514':
      case '22001':
      case '22007':
      case '22P02':
        return new DomainProblem(400, 'INVALID_CLINICAL_DATA', 'Clinical data failed integrity validation');
      default:
        return error;
    }
  }
}

function consentRequired(): DomainProblem {
  return new DomainProblem(403, 'CONSENT_REQUIRED', 'Active consent and facility membership are required');
}

function isDatabaseError(value: unknown): value is { code: string } {
  return typeof value === 'object' && value !== null && 'code' in value && typeof (value as { code?: unknown }).code === 'string';
}
