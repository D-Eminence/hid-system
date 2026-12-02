import { Injectable } from '@nestjs/common';
import type { PoolClient, QueryResultRow } from 'pg';
import { DomainProblem } from '../../common/problem';
import type { DataAccessContext } from '../../common/request-context';
import { decodeTimelineCursor, requestDigest, timelineCursorSql, timelinePage } from '../shared/clinical-context';
import {
  CreateLabRequestDto,
  OrderStatus,
  SendLabRequestToLabDto,
  TimelineQueryDto,
  UpdateLabRequestDto,
} from '../shared/clinical.dto';
import { ClinicalRepository } from '../shared/clinical.repository';
import { chartRecordIds, chartRecordSql, mergedReadDetails } from '../shared/patient-record-ids';
import {
  beginMergedRecordCorrection, correctionRecordPatient, isChartPatient, mergedCorrectionDetails,
} from '../shared/merged-record-correction';
import { changeReasonRequired, hasTypedReason, neverReachedBefore, resolveChangeReason } from '../shared/change-reason';
import { requireVisitOpenForWork } from '../shared/visit-guard';
import { LabApiService } from '../../integrations/lab-api.service';
import { OrderRouteReader, summariesByRowPatient } from '../order-routes/order-route-reader';
import { routeInForce, withOrderRoute } from '../order-routes/order-route.mapping';

export interface LabRequestRow extends QueryResultRow {
  id: string;
  encounterId: string;
  patientId: string;
  facilityId: string;
  createdBy: string;
  createdByMembershipId: string;
  testCodeSystem: string;
  testCode: string;
  testDisplay: string;
  priority: string;
  status: OrderStatus;
  specimenTypeCode: string | null;
  clinicalInformation: string | null;
  externalOrderReference: string | null;
  rowVersion: string;
  createdAt: Date;
  updatedAt: Date;
}

const COLUMNS = `
  id, encounter_id as "encounterId", patient_id as "patientId", facility_id as "facilityId",
  created_by as "createdBy", created_by_membership_id as "createdByMembershipId",
  test_code_system as "testCodeSystem", test_code as "testCode", test_display as "testDisplay",
  priority, status, specimen_type_code as "specimenTypeCode", clinical_information as "clinicalInformation",
  external_order_reference as "externalOrderReference", row_version as "rowVersion",
  created_at as "createdAt", updated_at as "updatedAt"`;

/**
 * created_at as microsecond UTC text. Lab accepts an order only when its
 * requested time equals the EHR row's created_at exactly, and node-postgres
 * returns created_at as a Date, which keeps only milliseconds.
 */
const EXACT_CREATED_AT = `${timelineCursorSql('created_at')} as "createdAtExact"`;

/** A row as created, replayed, updated or sent, carrying the exact created_at for Lab. */
type CreatedLabRequestRow = LabRequestRow & { createdAtExact: string };

/**
 * What became of asking Lab to accept an active lab request, after the EHR
 * committed it. Lab holds one work item per request, at the version it
 * accepted; `already_accepted` means it holds an earlier version, so this
 * version's change is not in Lab (CLIN-3b: later EHR changes are not
 * propagated to Lab). A version earlier than the one Lab holds is `failed`
 * with Lab's `409 LAB_ORDER_NOT_CURRENT`.
 */
export type LabHandoff =
  | { state: 'accepted' }
  | { state: 'already_accepted'; code: 'LAB_ORDER_ALREADY_ACCEPTED' }
  | { state: 'failed'; status: number; code: string }
  | { state: 'not_sent'; code: 'LAB_PERMISSION_ABSENT' }
  // P4c (SPEC-FINAL §7.5, V8): the request had a route to another facility in
  // force before this update, so it is never handed to this facility's Lab.
  | { state: 'not_sent'; code: 'ORDER_ROUTED' };

type HandoffOutcome = { handoff: LabHandoff; workItem: unknown };

const LAB_CODE = /^[A-Z][A-Z0-9_]{0,63}$/;

/** EHR-C8a: the only changes allowed on a visit entered in error: stopping the request. */
const STOPPING: readonly OrderStatus[] = [OrderStatus.OnHold, OrderStatus.Cancelled, OrderStatus.EnteredInError];

/**
 * Lab's verdicts on the request or on the caller: invalid (400), not allowed
 * (403), or in conflict with what Lab holds (409). Any other answer (401 when
 * Lab cannot verify the EHR's workload identity, another 4xx, 5xx, or Lab
 * unreachable) says nothing about the request, which can be sent again as it is.
 */
const LAB_REFUSALS: ReadonlySet<number> = new Set([400, 403, 409]);

/** Lab's code as the EHR reports it: a well-formed code, or a fixed one. */
const labCode = (problem: DomainProblem) => (LAB_CODE.test(problem.code) ? problem.code : 'LAB_SERVICE_ERROR');

const TRANSITIONS: Readonly<Record<OrderStatus, readonly OrderStatus[]>> = {
  [OrderStatus.Draft]: [OrderStatus.Active, OrderStatus.Cancelled, OrderStatus.EnteredInError],
  [OrderStatus.Active]: [OrderStatus.OnHold, OrderStatus.Completed, OrderStatus.Cancelled, OrderStatus.EnteredInError],
  [OrderStatus.OnHold]: [OrderStatus.Active, OrderStatus.Cancelled, OrderStatus.EnteredInError],
  [OrderStatus.Completed]: [],
  [OrderStatus.Cancelled]: [],
  [OrderStatus.EnteredInError]: [],
};

/**
 * One visit's lab requests, newest first ($1 visit, $2 the chart patient, $3
 * facility, $4/$5 the cursor, $6 limit). ID-8b: the visit may be one of a
 * record linked to the chart by a merge (each row's patientId says whose).
 */
export const LAB_REQUEST_LIST_SQL = `select ${COLUMNS}, ${timelineCursorSql('created_at')} as "cursorAt" from ehr.lab_requests
           where encounter_id = $1 and patient_id = any(${chartRecordIds(2)}) and facility_id = $3
             and ($4::timestamptz is null or (created_at, id) < ($4::timestamptz, $5::uuid))
           order by created_at desc, id desc limit $6`;

/** One lab request as the read route finds it ($1 id, $2 visit, $3 the chart patient, $4 facility): ID-8b, linked too. */
export const LAB_REQUEST_READ_SQL = `select ${COLUMNS} from ehr.lab_requests
       where id = $1 and encounter_id = $2 and patient_id = any(${chartRecordIds(3)}) and facility_id = $4`;

/**
 * ID-8b, Q1: whether an update is the named correction "cancel an open lab
 * request" (to cancelled, nothing else changed): the only update that may
 * reach a lab request of a record linked to the chart by a merge
 * (shared/merged-record-correction.ts).
 */
export function isLabRequestCorrection(input: UpdateLabRequestDto): boolean {
  return input.status === OrderStatus.Cancelled && input.priority === undefined && input.clinicalInformation === undefined;
}

@Injectable()
export class LabRequestsService {
  constructor(
    private readonly repository: ClinicalRepository,
    private readonly labApi: LabApiService,
    private readonly orderRoutes: OrderRouteReader,
  ) {}

  /**
   * One page of the encounter's lab requests. Each item carries its latest
   * route to another facility (`orderRoute`, null when none; left out when it
   * cannot be read) and the page whether orders between facilities are on
   * (`crossFacilityOrders`, a pool read after the clinical transaction).
   * `wrongPatientReports: true` says this backend lets the receiving
   * laboratory or pharmacy end an order it accepted for someone who was not
   * the patient (item 3, 0088): only then does the website ask a clinician to
   * have it ended there before changing the order. An earlier backend sends
   * no such field, and the website keeps its earlier warning (D15).
   * `lateCorrection: true` says it also lets the receiver withdraw, after the
   * order ended, what it sent back for the wrong person (D17, 0090): only then
   * does the website say until when it can, from each route's
   * `correctableUntil`.
   */
  async list(context: DataAccessContext, patientId: string, encounterId: string, query: TimelineQueryDto) {
    const scope = { list: 'ehr.lab-requests', patientId, encounterId };
    const cursor = decodeTimelineCursor(query.cursor, scope);
    const page = await this.repository.run(
      context, patientId, 'read_records',
      { action: 'ehr.lab-request.list', resourceType: 'lab-request', resourceId: encounterId },
      async (client) => {
        // ID-8b: the visit may be one of a record linked to the chart by a merge; its requests are its own.
        const result = await client.query<LabRequestRow & { cursorAt: string }>(
          chartRecordSql(client, LAB_REQUEST_LIST_SQL),
          [encounterId, patientId, context.facilityId, cursor?.sortAt ?? null, cursor?.id ?? null, query.limit + 1],
        );
        const page = timelinePage(result.rows, query.limit, scope);
        // Each request's route is read under the request's own patient (C4 refuses an order of another patient).
        const routes = await summariesByRowPatient(this.orderRoutes, client, context, 'lab_request', patientId, page.items);
        const items = page.items.map((item) => withOrderRoute(item, routes));
        return { value: { ...page, items },
          details: { resultCount: page.items.length, ...mergedReadDetails(page.items, patientId) } };
      },
      (client) => this.repository.encounterExistsForRead(client, encounterId, patientId, context.facilityId),
    );
    return { ...page, crossFacilityOrders: await this.orderRoutes.crossFacilityOrdersEnabled(), wrongPatientReports: true,
      lateCorrection: true };
  }

  get(context: DataAccessContext, patientId: string, encounterId: string, requestId: string) {
    return this.repository.run(
      context, patientId, 'read_records',
      { action: 'ehr.lab-request.read', resourceType: 'lab-request', resourceId: requestId },
      async (client) => {
        const row = this.single(await this.find(client, context, patientId, encounterId, requestId));
        const routes = await summariesByRowPatient(this.orderRoutes, client, context, 'lab_request', patientId, [row]);
        return { value: withOrderRoute(row, routes), details: mergedReadDetails([row], patientId) };
      },
      (client) => this.repository.existsForRead(client, 'lab_requests', requestId, patientId, context.facilityId,
        encounterId),
    );
  }

  async create(context: DataAccessContext, patientId: string, encounterId: string, input: CreateLabRequestDto, key: string) {
    const operation = 'lab-request.create';
    const digest = requestDigest(operation, { patientId, encounterId, input });
    const row = await this.repository.run(
      context, patientId, 'write_records',
      { action: 'ehr.lab-request.create', resourceType: 'lab-request' },
      (client) => this.repository.executeCreate(
        client, context, patientId, key, operation, digest, 'lab-request',
        async () => {
          // EHR-C8a: nothing new on a visit entered in error (409 VISIT_ENTERED_IN_ERROR).
          await requireVisitOpenForWork(client, patientId, context.facilityId, encounterId);
          const result = await client.query<CreatedLabRequestRow>(
            `insert into ehr.lab_requests (
               encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
               test_code_system, test_code, test_display, priority, status,
               specimen_type_code, clinical_information, external_order_reference
             ) values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)
             returning ${COLUMNS}, ${EXACT_CREATED_AT}`,
            [
              encounterId, patientId, context.facilityId, context.actor.accountId, context.membershipId,
              input.testCodeSystem, input.testCode, input.testDisplay, input.priority, input.status,
              input.specimenTypeCode ?? null, input.clinicalInformation ?? null,
              input.externalOrderReference ?? null,
            ],
          );
          const row = this.single(result.rows[0]);
          return { value: row, id: row.id };
        },
        (id) => this.findById(client, context, patientId, id),
      ),
      (client) => this.repository.encounterExists(client, encounterId, patientId, context.facilityId),
    );
    const { createdAtExact: _exact, ...created } = row;
    if (row.status !== OrderStatus.Active) return { ...created, labWorkItem: null, labHandoff: null };
    // The request is committed. A Lab refusal or silence is reported as the
    // handoff's, naming the saved request, so the client neither shows it as in
    // Lab nor creates it again; it can send it with POST .../lab-work-item.
    const { handoff, workItem } = await this.handoff(context, row);
    if (handoff.state === 'failed') throw this.handoffProblem(row.id, handoff);
    return { ...created, labWorkItem: workItem, labHandoff: handoff };
  }

  /**
   * Sends (or sends again) an active lab request to Lab at the version the
   * client read: the counterpart of a prescription's pharmacy-work-item
   * command. The EHR transaction reads the request without a lock and writes
   * only its audit event; Lab is called after it commits. Lab's work item (a
   * replay for a version it already accepted) and Lab's refusal of the request
   * (LAB_REFUSALS) are returned as they are, since the EHR changed nothing. Any
   * other Lab answer is 502 LAB_HANDOFF_UNCONFIRMED: Lab's 401 must never reach
   * the browser, which would take it for its own expired session and sign the
   * clinician out.
   */
  async sendToLab(
    context: DataAccessContext,
    patientId: string,
    encounterId: string,
    requestId: string,
    input: SendLabRequestToLabDto,
  ) {
    const row = await this.repository.run(
      context, patientId, 'write_records',
      { action: 'ehr.lab-request.lab-handoff.eligibility-checked', resourceType: 'lab-request', resourceId: requestId,
        details: { expectedRowVersion: input.expectedRowVersion } },
      async (client) => {
        // EHR-C8a: never sent to the laboratory from a visit entered in error
        // (a read, no lock: this path writes nothing in the EHR).
        await requireVisitOpenForWork(client, patientId, context.facilityId, encounterId, { lock: false });
        const current = this.single(await this.findExact(client, context, patientId, encounterId, requestId));
        if (Number(current.rowVersion) !== input.expectedRowVersion) {
          throw new DomainProblem(412, 'LAB_REQUEST_VERSION_CONFLICT',
            'Lab acceptance must bind to the current exact lab request version');
        }
        if (current.status !== OrderStatus.Active) {
          throw new DomainProblem(409, 'LAB_REQUEST_NOT_ELIGIBLE', 'Only an active lab request can be sent to Lab');
        }
        // P4c (§7.5): a request with a route to another facility in force is
        // not handed to this facility's Lab; Lab's validator refuses it too.
        if (routeInForce(await this.orderRoutes.summary(client, context, 'lab_request', patientId, requestId))) {
          throw new DomainProblem(409, 'LAB_REQUEST_ROUTED',
            'This lab request has been sent to another laboratory; withdraw it there first');
        }
        return { value: current, resourceId: requestId, details: { labRequestVersion: Number(current.rowVersion) } };
      },
      (client) => this.repository.exists(client, 'lab_requests', requestId, patientId, context.facilityId, encounterId),
    );
    try {
      return await this.accept(context, row);
    } catch (error) {
      if (error instanceof DomainProblem && !LAB_REFUSALS.has(error.getStatus())) {
        throw this.handoffProblem(row.id, { state: 'failed', status: error.getStatus(), code: labCode(error) });
      }
      throw error;
    }
  }

  /**
   * Asks Lab to accept the committed active request and reports the outcome.
   * Every Lab answer, and Lab being unreachable, arrives as a DomainProblem
   * (LabApiService); anything else is a defect and is thrown.
   */
  private async handoff(context: DataAccessContext, row: CreatedLabRequestRow): Promise<HandoffOutcome> {
    try {
      return { handoff: { state: 'accepted' }, workItem: await this.accept(context, row) };
    } catch (error) {
      if (!(error instanceof DomainProblem)) throw error;
      const status = error.getStatus();
      const code = labCode(error);
      if (status === 409 && code === 'LAB_ORDER_ALREADY_ACCEPTED') {
        return { handoff: { state: 'already_accepted', code }, workItem: null };
      }
      return { handoff: { state: 'failed', status, code }, workItem: null };
    }
  }

  /**
   * The problem a create (or a send) answers when Lab did not accept the saved
   * request: 409 when Lab refused it, else 502, never Lab's own status.
   */
  private handoffProblem(requestId: string, failure: Extract<LabHandoff, { state: 'failed' }>) {
    return LAB_REFUSALS.has(failure.status)
      ? new DomainProblem(409, 'LAB_HANDOFF_REFUSED',
        `Lab request ${requestId} is saved and active in the EHR, but Lab refused it (${failure.code}); `
        + 'send it to Lab again once that is resolved')
      : new DomainProblem(502, 'LAB_HANDOFF_UNCONFIRMED',
        `Lab request ${requestId} is saved and active in the EHR, but Lab did not confirm it (${failure.code}); `
        + 'send it to Lab again');
  }

  private accept(context: DataAccessContext, row: CreatedLabRequestRow) {
    return this.labApi.acceptEhrOrder(context, {
      sourceEhrOrderId: row.id,
      sourceEhrOrderVersion: Number(row.rowVersion),
      sourceEncounterId: row.encounterId,
      patientId: row.patientId,
      orderingFacilityId: row.facilityId,
      testCodeSystem: row.testCodeSystem,
      testCode: row.testCode,
      testName: row.testDisplay,
      priority: row.priority as 'routine' | 'urgent' | 'asap' | 'stat',
      clinicalIndication: row.clinicalInformation ?? undefined,
      requestedBy: row.createdBy,
      requestedAt: row.createdAtExact,
    }, `ehr-order:${row.id}:${row.rowVersion}`);
  }

  /**
   * Updates the request, then, if it is active, sends that version to Lab:
   * activating a draft or resuming a held request sends it, and an edit of an
   * active request that Lab holds at an earlier version is reported as
   * `already_accepted`. The update is committed whatever Lab answers, so a Lab
   * failure is reported in `labHandoff`, not as an error.
   */
  async update(
    context: DataAccessContext,
    patientId: string,
    encounterId: string,
    requestId: string,
    input: UpdateLabRequestDto,
  ) {
    if (input.priority === undefined && input.status === undefined && input.clinicalInformation === undefined) {
      throw new DomainProblem(400, 'EMPTY_UPDATE', 'At least one clinical field must be supplied');
    }
    // Q105: a draft that was never active may be activated (its first
    // activation, which sends it to Lab) or edited, or both, with no typed
    // reason; the fixed one is recorded. Any other change without a typed
    // reason (hold, resume, complete, cancel, entered in error) answers 400
    // before the request reaches the database; whether the request is a
    // draft that was never active is checked under its row lock, against the
    // version history, failing closed.
    const typed = hasTypedReason(input.changeReason);
    if (!typed && input.status !== undefined && input.status !== OrderStatus.Draft && input.status !== OrderStatus.Active) {
      throw changeReasonRequired();
    }
    // ID-8b, Q1: only "cancel" may reach a linked record's lab request. Any other update looks on the chart
    // patient alone, as before, so a linked record's request answers 404 to it.
    const correction = isLabRequestCorrection(input);
    const { row, routedBefore, orderRoute } = await this.repository.run(
      context, patientId, 'write_records',
      { action: 'ehr.lab-request.update', resourceType: 'lab-request', resourceId: requestId },
      async (client) => {
        // The row's own patient: the chart patient's, or for "cancel" possibly a linked record's. Every
        // statement below names it, as it names the chart patient for the chart's own request.
        const recordPatientId = correction
          ? this.recordPatient(await correctionRecordPatient(client, 'lab_requests', requestId, patientId,
            context.facilityId, encounterId))
          : patientId;
        // "Cancel" of a linked record's request: 0208's gate lets this transaction write that record (nothing
        // for the chart patient's own row). Before the lock, where the row policy for updates applies.
        if (correction) await beginMergedRecordCorrection(client, recordPatientId, patientId);
        // EHR-C8a: on a visit entered in error a lab request can only be put
        // on hold, cancelled or entered in error; anything else (activate,
        // resume, complete, edit) is 409 VISIT_ENTERED_IN_ERROR. The visit is
        // locked before the request, as in every order path.
        if (!STOPPING.includes(input.status as OrderStatus)) {
          await requireVisitOpenForWork(client, recordPatientId, context.facilityId, encounterId);
        }
        const current = await this.lock(client, context, recordPatientId, encounterId, requestId);
        if (input.status && input.status !== current.status && !TRANSITIONS[current.status].includes(input.status)) {
          throw new DomainProblem(409, 'INVALID_LAB_REQUEST_TRANSITION', 'Lab request status transition is not allowed');
        }
        // A linked record's request takes the named change itself, never the same status again.
        if (!isChartPatient(recordPatientId, patientId) && input.status === current.status) {
          throw new DomainProblem(409, 'INVALID_LAB_REQUEST_TRANSITION', 'Lab request status transition is not allowed');
        }
        // Read under the row lock, which C1 takes first, so no route can be
        // sent between this read and the update (SPEC-FINAL §8.9). C4 reads
        // an order under its own patient.
        const before = await this.orderRoutes.summary(client, context, 'lab_request', recordPatientId, requestId);
        const free = !typed && current.status === OrderStatus.Draft
          && await neverReachedBefore(client, 'lab_requests', requestId,
            [OrderStatus.Active, OrderStatus.OnHold, OrderStatus.Completed]);
        const { reason, details: reasonDetails } = resolveChangeReason(input.changeReason,
          free ? (input.status === OrderStatus.Active ? 'first_activation' : 'draft_edit') : undefined);
        await this.repository.setChangeReason(client, reason);
        const result = await client.query<CreatedLabRequestRow>(
          `update ehr.lab_requests set
             priority = coalesce($1, priority), status = coalesce($2, status),
             clinical_information = coalesce($3, clinical_information)
           where id = $4 and encounter_id = $5 and patient_id = $6 and facility_id = $7 and row_version = $8
           returning ${COLUMNS}, ${EXACT_CREATED_AT}`,
          [
            input.priority ?? null, input.status ?? null, input.clinicalInformation ?? null,
            requestId, encounterId, recordPatientId, context.facilityId, input.expectedRowVersion,
          ],
        );
        const row = result.rows[0];
        if (!row) throw new DomainProblem(412, 'VERSION_CONFLICT', 'Lab request changed since it was loaded');
        // The route as the order-change trigger left it (§7.2): withdrawn,
        // cancelled or unchanged.
        const after = before ? await this.orderRoutes.summary(client, context, 'lab_request', recordPatientId, requestId)
          : before;
        return { value: { row, routedBefore: routeInForce(before), orderRoute: after },
          resourceId: requestId,
          details: { rowVersion: row.rowVersion, ...reasonDetails, ...mergedCorrectionDetails(recordPatientId, patientId) } };
      },
      (client) => (correction
        ? this.repository.existsForRead(client, 'lab_requests', requestId, patientId, context.facilityId, encounterId)
        : this.repository.exists(client, 'lab_requests', requestId, patientId, context.facilityId, encounterId)),
    );
    const { createdAtExact: _exact, ...fields } = row;
    const updated = orderRoute === undefined ? fields : { ...fields, orderRoute };
    if (row.status !== OrderStatus.Active) return { ...updated, labWorkItem: null, labHandoff: null };
    if (routedBefore) {
      const routed: LabHandoff = { state: 'not_sent', code: 'ORDER_ROUTED' };
      return { ...updated, labWorkItem: null, labHandoff: routed };
    }
    if (!context.actor.permissions.includes('lab.work-item.accept')) {
      const notSent: LabHandoff = { state: 'not_sent', code: 'LAB_PERMISSION_ABSENT' };
      return { ...updated, labWorkItem: null, labHandoff: notSent };
    }
    const { handoff, workItem } = await this.handoff(context, row);
    return { ...updated, labWorkItem: workItem, labHandoff: handoff };
  }

  /** The read route's lookup (get): ID-8b, a linked record's request too. Never for a write. */
  private async find(client: PoolClient, context: DataAccessContext, patientId: string, encounterId: string, id: string) {
    const result = await client.query<LabRequestRow>(chartRecordSql(client, LAB_REQUEST_READ_SQL),
      [id, encounterId, patientId, context.facilityId]);
    return result.rows[0];
  }

  private async findExact(client: PoolClient, context: DataAccessContext, patientId: string, encounterId: string, id: string) {
    const result = await client.query<CreatedLabRequestRow>(
      `select ${COLUMNS}, ${EXACT_CREATED_AT} from ehr.lab_requests
       where id = $1 and encounter_id = $2 and patient_id = $3 and facility_id = $4`,
      [id, encounterId, patientId, context.facilityId],
    );
    return result.rows[0];
  }

  private async findById(client: PoolClient, context: DataAccessContext, patientId: string, id: string) {
    const result = await client.query<CreatedLabRequestRow>(
      `select ${COLUMNS}, ${EXACT_CREATED_AT} from ehr.lab_requests where id = $1 and patient_id = $2 and facility_id = $3`,
      [id, patientId, context.facilityId],
    );
    return result.rows[0];
  }

  /**
   * The request's row lock: FOR NO KEY UPDATE (P4c, FEAS K1). Lab's work-item
   * insert at another facility takes FOR KEY SHARE on this row through its
   * foreign key; FOR UPDATE would wait for it, and with the route lock taken
   * in the other order the two would deadlock.
   */
  private async lock(client: PoolClient, context: DataAccessContext, patientId: string, encounterId: string, id: string) {
    const result = await client.query<LabRequestRow>(
      `select ${COLUMNS} from ehr.lab_requests
       where id = $1 and encounter_id = $2 and patient_id = $3 and facility_id = $4 for no key update`,
      [id, encounterId, patientId, context.facilityId],
    );
    return this.single(result.rows[0]);
  }

  private single<Row extends LabRequestRow>(row: Row | undefined): Row {
    if (!row) throw new DomainProblem(404, 'LAB_REQUEST_NOT_FOUND', 'Lab request was not found');
    return row;
  }

  /** The patient of the row a named correction found (ID-8b, Q1); 404 as for any lab request not found. */
  private recordPatient(recordPatientId: string | undefined): string {
    if (recordPatientId === undefined) throw new DomainProblem(404, 'LAB_REQUEST_NOT_FOUND', 'Lab request was not found');
    return recordPatientId;
  }
}
