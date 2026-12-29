import { requestJson } from './index';

export type LabInternalCaller = 'ehr-api' | 'ocr-api';

export interface LabRequestContext {
  correlationId: string;
  facilityId: string;
  purposeOfUse: string;
  authorization?: string;
  cookie?: string;
  csrfToken?: string;
  origin?: string;
}

export interface LabClientOptions {
  baseUrl: string;
  timeoutMs?: number;
  internalServiceToken?: string;
  serviceAuthorizationProvider?: (caller: LabInternalCaller) => Promise<string>;
}

export interface LabResourceReference {
  id: string;
}

/**
 * The EHR lab request ehr-api asks Lab to accept (POST
 * /api/v1/lab/work-items/accept-ehr-order), at the exact version the EHR
 * committed. The test's code pair is both or neither: both null for a test
 * ordered by its name only (0166, ehr-api's LAB_REQUEST_NAME_ONLY_ENABLED).
 * A Lab image before 0166 refuses a null pair (400 VALIDATION_FAILED), so
 * once a name-only request has been sent, lab-api stays at or above 0166's.
 */
export interface LabAcceptEhrOrderInput {
  sourceEhrOrderId: string;
  sourceEhrOrderVersion: number;
  sourceEncounterId: string;
  patientId: string;
  orderingFacilityId: string;
  testCodeSystem: string | null;
  testCode: string | null;
  testName: string;
  priority: 'routine' | 'urgent' | 'asap' | 'stat';
  clinicalIndication?: string;
  requestedBy: string;
  /** The EHR row's created_at to the microsecond (UTC text). */
  requestedAt: string;
}

/**
 * A work item as lab-api answers it: GET /api/v1/lab/work-items (its
 * `items`), GET /api/v1/lab/work-items/:id and the EHR order acceptance. A
 * work item from another facility's order route (P4c) carries its route card
 * and never this facility's order id or group (PRIV P4.3).
 */
export interface LabWorkItem {
  id: string;
  patientId: string;
  facilityId: string;
  /** Absent on a work item from another facility's order route. */
  sourceEhrOrderId?: string;
  sourceEhrOrderVersion: number;
  status: 'accepted';
  priority: 'routine' | 'urgent' | 'asap' | 'stat';
  acceptedAt: string;
  version: number;
  /**
   * ORD-6 (0169): the EHR order's group, which Lab's validator copied from
   * the EHR row (lab-api sends none and takes none), so the board can show a
   * group's tests together. On this facility's own work items only: null for
   * a request ordered on its own; absent on a routed one.
   */
  requestGroupId?: string | null;
  /** The list's and the read's (not the acceptance answer's). */
  testName?: string;
  clinicalIndication?: string | null;
  accessionId?: string | null;
  accessionNumber?: string | null;
  specimenStatuses?: string[];
  openWork?: boolean;
  /** lab-api's own shapes (order-route-cards.ts): the route card, and the patient when one may be shown. */
  orderRoute?: unknown;
  patient?: unknown;
}

export interface PatientLabPage {
  records: Array<{id:string;version:string;title:string;recordedAt:string;effectiveAt:string|null;fields:Record<string,unknown>}>;
  nextCursor: string | null;
}

/**
 * "Discussed with the patient" (migration 0180; owner Q24 b; not live until
 * 0180 is signed and applied). Browser routes through the gateway, staff only,
 * at a facility, under direct care, never an internal caller:
 * - GET /api/v1/lab/patients/:patientId/result-discussions?cursor=&limit=
 *   (lab.result.released.read and a direct-care read grant): one
 *   LabResultDiscussionList page (LabResultDiscussionListQuery);
 * - POST /api/v1/lab/patients/:patientId/results/:resultId/discussion
 *   (lab.result.discuss, a direct-care write grant, Idempotency-Key), a
 *   LabRecordResultDiscussionInput: 201 LabResultDiscussionRecorded;
 * - POST .../results/:resultId/discussion/withdrawal (the same), a
 *   LabWithdrawResultDiscussionInput: 200 LabResultDiscussionWithdrawn.
 * The reason codes are 0180's result_discussion_events_reason_ck.
 */
export const LAB_RESULT_DISCUSSION_REASON_CODES = ['marked_in_error', 'not_yet_discussed', 'wrong_patient', 'other'] as const;
export type LabResultDiscussionReasonCode = (typeof LAB_RESULT_DISCUSSION_REASON_CODES)[number];

export interface LabRecordResultDiscussionInput {
  resultVersion: number;
}

/**
 * The reason, 8-500 characters (code points: a character outside the Basic
 * Multilingual Plane counts once) once the spaces at either end are taken off,
 * is stored only in Lab's event table; it is never answered or audited.
 */
export interface LabWithdrawResultDiscussionInput {
  resultVersion: number;
  reasonCode: LabResultDiscussionReasonCode;
  reason: string;
}

/**
 * The latest event on a result version, as 0180's actor CHECK allows it. A
 * clinician's (actorKind 'staff') names the member who wrote it. One written by
 * Health ID itself (actorKind 'system') names no member, is always a
 * withdrawal with reason code 'other', and carries its own words in bySystem:
 * the undo of a record merge ("Withdrawn by Health ID: the two joined patient
 * records were separated again") or 0180's owner-signed undo ("Withdrawn by
 * the owner-signed undo of 0180"). A screen branches on actorKind and says
 * "Mark withdrawn on (date) by Health ID, not by a clinician. Mark it again only
 * if it was discussed with the patient."; it may show bySystem beside it, as
 * given. A clinician's reason text is never returned.
 */
export type LabResultDiscussionEvent =
  | { state: 'discussed' | 'withdrawn'; eventNo: number; at: string; actorKind: 'staff'; byMembershipId: string;
    bySystem: null; reasonCode: LabResultDiscussionReasonCode | null }
  | { state: 'withdrawn'; eventNo: number; at: string; actorKind: 'system'; byMembershipId: null; bySystem: string;
    reasonCode: 'other' };

/**
 * One result the clinician may mark, at its last released version: a sensitive one, a critical one, or a corrected one an
 * earlier released version of which was held back for either reason. `gate.sensitive` is true for a
 * sensitive test by name or code, for a test with no code (0166's name-only path; #426), and for a result whose value's
 * text, unit, reference range or specimen names a sensitive test (#426; the clinical owner's call of 8 Dec 2026, (a)). For a
 * result another facility reported back through an order route the specimen is not told, so one held by its specimen alone
 * is not in the list. The text itself is never answered.
 * `gate.earlierVersion` is true when an earlier released version was held back: the patient's chat does not have this
 * version until it is marked too, though it may itself be neither sensitive nor critical. The screen then says "An
 * earlier version of this result was held back. Mark this one only after you have discussed the correction."
 * The list also holds this facility's results on a record merged into the patient's (0175, `fromMergedRecord`): they are
 * marked and withdrawn by the same patient id as the others.
 */
export interface LabResultDiscussionItem {
  resultId: string;
  resultVersion: number;
  /** A test ordered by its name only (0166) has both codes null. */
  test: { codeSystem: string | null; code: string | null; name: string | null };
  releasedAt: string;
  gate: { sensitive: boolean; critical: boolean; earlierVersion: boolean };
  /**
   * D-F: a result from an unfinished visit may be marked, but it stays out of the patient chat. null: not known here,
   * this facility's own result of a test another facility ordered from it (that facility holds the visit). Never shown
   * as an unfinished visit. false there too once that order's route has ended as wrong patient or entered in error: the
   * patient's chat never uses such a result.
   */
  finishedVisit: boolean | null;
  discussion: LabResultDiscussionEvent | null;
  /** The result is on a record merged into this patient's (0175), not on the patient's own; that record's id is not given. */
  fromMergedRecord: boolean;
  /**
   * Its visit is finished, a mark on this version is active, and it is on the patient's own record: the patient's chat
   * and portal read no result of a merged record, marked or not, so it is false for one also when the list was asked
   * for by the merged record's own id. While the laboratory has a correction waiting for release, the patient's chat
   * shows "The lab is correcting this result." in place of the value, and this can still be true. null, only while a
   * mark on this version is active and finishedVisit is null: the patient's chat may use the result, which cannot be
   * checked here. Never shown as "the patient's chat doesn't use this result".
   */
  visibleToPatient: boolean | null;
}

/**
 * GET .../result-discussions query, as GET lab/imports pages: `cursor` is the
 * previous page's `nextCursor` (omit it for the first page); `limit` is the
 * most results a page returns, 1-100 (50 when omitted).
 */
export interface LabResultDiscussionListQuery {
  cursor?: string;
  limit?: number;
}

/**
 * One page, newest released first. A page reads at most 200 of the patient's
 * results at this facility and returns the gated ones among them (`gate`), so
 * it may hold fewer than its limit, or none, while `nextCursor` is set: follow
 * `nextCursor` until it is null. `nextCursor` is opaque (the
 * release the page's last row showed); the next page goes on from where this
 * one ended even if that result is corrected or entered in error meanwhile, so
 * no row is repeated or skipped. A correction released while a clinician
 * pages is at the top of the next first page. A cursor that is not this
 * patient's at this facility gives an empty last page.
 */
export interface LabResultDiscussionList {
  results: LabResultDiscussionItem[];
  nextCursor: string | null;
}

export interface LabResultDiscussionRecorded {
  resultId: string;
  resultVersion: number;
  state: 'discussed';
  eventNo: number;
  discussedAt: string;
  fromMergedRecord: boolean;
  /**
   * As LabResultDiscussionItem's: false for a merged record's result, and for one from an unfinished visit or a route
   * that ended as wrong patient or entered in error; null where the visit is not known here (another facility ordered
   * the test), when the patient's chat may use the result.
   */
  visibleToPatient: boolean | null;
  replayed: boolean;
}

export interface LabResultDiscussionWithdrawn {
  resultId: string;
  resultVersion: number;
  state: 'withdrawn';
  eventNo: number;
  withdrawnAt: string;
  fromMergedRecord: boolean;
  /**
   * About resultVersion only, never about the result: a newer released version that is marked itself stays in the
   * patient's chat until its own mark is withdrawn, and a result that was never held back stays there whatever its marks
   * say. So a screen loads the list again after every withdrawal and shows what the list says.
   */
  visibleToPatient: false;
  replayed: boolean;
}

/** One imported (OCR or external) Lab report with its transcribed observations, as GET /api/v1/lab/imports returns it. */
export interface LabImportedEvidence {
  id: string; patientId: string; facilityId: string; sourceType: 'IMPORTED_EXTERNAL'; status: string;
  externalLabName: string | null; externalReference: string | null;
  collectedAt: string | null; reportedAt: string | null; receivedAt: string;
  sourceDocumentId: string; ocrJobId: string | null; extractionId: string | null;
  validationId: string | null; validationVersion: number | null; publicationId: string | null;
  version: number; createdAt: string;
  observations: Array<{ id: string; ordinal: number; testCode: string | null; testName: string; value: string | null;
    valueText: string | null; unit: string | null; referenceRange: string | null; abnormalFlag: string;
    reportedAt: string | null; status: string; createdAt: string }>;
}

export interface LabImportedEvidencePage {
  records: LabImportedEvidence[];
  nextCursor: string | null;
}

/** GET /api/v1/lab/imports page size bounds (lab-api ListLabImportsQueryDto). */
export const LAB_IMPORT_PAGE_MAX = 50;

export class LabApiProblem extends Error {
  constructor(readonly status: number, readonly payload: unknown) {
    super(typeof payload === 'object' && payload !== null && 'detail' in payload
      ? String((payload as { detail: unknown }).detail) : `Lab API request failed (${status})`);
    this.name = 'LabApiProblem';
  }
}

export class LabApiClient {
  constructor(private readonly options: LabClientOptions) {}

  async patientReleasedResults(context: LabRequestContext, cursor?: string, signal?: AbortSignal): Promise<PatientLabPage> {
    return this.releasedPage('/api/v1/lab/internal/me/released-results',context,cursor,signal);
  }

  async staffReleasedResults(patientId:string,context:LabRequestContext,cursor?:string,signal?:AbortSignal):Promise<PatientLabPage> {
    return this.releasedPage('/api/v1/lab/internal/patients/'+encodeURIComponent(patientId)+'/released-results',context,cursor,signal);
  }

  private async releasedPage(path:string,context:LabRequestContext,cursor?:string,signal?:AbortSignal):Promise<PatientLabPage> {
    const value=await this.request(path+(cursor?'?cursor='+encodeURIComponent(cursor):''),'GET',undefined,context,undefined,'ehr-api',signal);
    const page=value as PatientLabPage;
    if (!page || !Array.isArray(page.records) || page.records.length>200
      || (page.nextCursor!==null && (typeof page.nextCursor!=='string' || !/^[a-f0-9-]{36}$/i.test(page.nextCursor)))
      || page.records.some(r=> !r || !/^[a-f0-9-]{36}$/i.test(r.id) || typeof r.version!=='string'
        || typeof r.title!=='string' || typeof r.recordedAt!=='string' || !Number.isFinite(Date.parse(r.recordedAt))
        || (r.effectiveAt!==null && (typeof r.effectiveAt!=='string' || !Number.isFinite(Date.parse(r.effectiveAt))))
        || !r.fields || typeof r.fields!=='object' || Array.isArray(r.fields))) throw new LabApiProblem(502,{code:'INVALID_PATIENT_RESULT_RESPONSE'});
    return page;
  }

  /**
   * `input` should be a LabAcceptEhrOrderInput. It is typed `unknown`, as before 0166, so a contract test may send
   * any body; the type checks nothing here. Callers type their own argument (ehr-api's LabApiService does).
   */
  acceptEhrOrder(
    input: unknown,
    context: LabRequestContext,
    idempotencyKey: string,
    signal?: AbortSignal,
  ): Promise<unknown> {
    return this.command('/api/v1/lab/work-items/accept-ehr-order', input, context,
      idempotencyKey, 'ehr-api', signal);
  }

  async createOcrImport(
    input: unknown,
    context: LabRequestContext,
    idempotencyKey: string,
    signal?: AbortSignal,
  ): Promise<LabResourceReference> {
    const result = await this.command('/api/v1/lab/imports/from-ocr', input, context,
      idempotencyKey, 'ocr-api', signal);
    if (typeof result !== 'object' || result === null
        || typeof (result as { id?: unknown }).id !== 'string') {
      throw new LabApiProblem(502, result);
    }
    return result as LabResourceReference;
  }

  /**
   * One patient's imported Lab evidence, newest received first. A staff read
   * (lab.import.read and the patient's read_records decision), sent with the
   * user's credentials and no internal caller.
   */
  async patientImports(patientId: string, context: LabRequestContext,
    page: { cursor?: string; limit?: number } = {}, signal?: AbortSignal): Promise<LabImportedEvidencePage> {
    const query = new URLSearchParams({ patientId });
    if (page.cursor) query.set('cursor', page.cursor);
    if (page.limit !== undefined) query.set('limit', String(page.limit));
    const value = await this.request('/api/v1/lab/imports?' + query.toString(), 'GET', undefined, context,
      undefined, undefined, signal) as LabImportedEvidencePage;
    if (!value || !Array.isArray(value.records) || value.records.length > LAB_IMPORT_PAGE_MAX
      || (value.nextCursor !== null && (typeof value.nextCursor !== 'string' || !/^[a-f0-9-]{36}$/i.test(value.nextCursor)))
      || value.records.some((record) => !record || typeof record.id !== 'string' || record.patientId !== patientId
        || !Array.isArray(record.observations))) {
      throw new LabApiProblem(502, { code: 'INVALID_LAB_IMPORT_RESPONSE' });
    }
    return value;
  }

  get(path: string, context: LabRequestContext, signal?: AbortSignal): Promise<unknown> {
    return this.request(path, 'GET', undefined, context, undefined, undefined, signal);
  }

  private command(
    path: string,
    body: unknown,
    context: LabRequestContext,
    idempotencyKey: string,
    caller: LabInternalCaller,
    signal?: AbortSignal,
  ): Promise<unknown> {
    return this.request(path, 'POST', body, context, idempotencyKey, caller, signal);
  }

  private async request(
    path: string,
    method: 'GET' | 'POST',
    body: unknown,
    context: LabRequestContext,
    idempotencyKey?: string,
    caller?: LabInternalCaller,
    signal?: AbortSignal,
  ): Promise<unknown> {
    const attempts = idempotencyKey ? 2 : 1;
    let lastError: unknown;
    for (let attempt = 1; attempt <= attempts; attempt += 1) {
      try {
        const serviceAuthorization = caller && this.options.serviceAuthorizationProvider
          ? await this.options.serviceAuthorizationProvider(caller)
          : undefined;
        const { response, payload } = await requestJson({
          baseUrl: this.options.baseUrl,
          path,
          method,
          body,
          timeoutMs: this.options.timeoutMs ?? 10_000,
          credentials: 'omit',
          signal,
          headers: {
            'content-type': 'application/json',
            'x-correlation-id': context.correlationId,
            'x-facility-id': context.facilityId,
            'x-purpose-of-use': context.purposeOfUse,
            ...(context.authorization ? { authorization: context.authorization } : {}),
            ...(context.cookie ? { cookie: context.cookie } : {}),
            ...(context.csrfToken ? { 'x-csrf-token': context.csrfToken } : {}),
            ...(context.origin ? { origin: context.origin } : {}),
            ...(idempotencyKey ? { 'idempotency-key': idempotencyKey } : {}),
            ...(caller ? {
              'x-hid-internal-caller': caller,
              ...(serviceAuthorization
                ? { 'x-hid-service-authorization': serviceAuthorization }
                : { 'x-hid-service-token': this.options.internalServiceToken ?? '' }),
            } : {}),
          },
        });
        if (!response.ok) {
          if (attempt < attempts && [502, 503, 504].includes(response.status)) continue;
          throw new LabApiProblem(response.status, payload);
        }
        return payload;
      } catch (error) {
        lastError = error;
        if (signal?.aborted || error instanceof LabApiProblem || attempt >= attempts) throw error;
      }
    }
    throw lastError;
  }
}
