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
  /** true on a listed work item that is closed because its result was withdrawn; absent on every other. */
  withdrawn?: true;
  /** lab-api's own shapes (order-route-cards.ts): the route card, and the patient when one may be shown. */
  orderRoute?: unknown;
  patient?: unknown;
}

/** Why the laboratory withdrew a result: the only reasons POST /api/v1/lab/results/:id/withdraw takes. */
export type LabWithdrawalReason = 'other_person' | 'sample_mix_up' | 'sample_unusable' | 'result_not_reliable'
  | 'wrong_test_or_double';

/** The body of POST /api/v1/lab/results/:id/withdraw (lab.result.entered-in-error, Idempotency-Key required). */
export interface LabWithdrawResultInput {
  expectedResultVersion: number;
  reason: LabWithdrawalReason;
}

/**
 * `withdrawal` on a result any version of which was withdrawn; absent
 * otherwise. `reason` is null when it is not one of the codes. `byYou` is for
 * laboratory staff only (not on the released view). `releasedAt` (the first
 * release of any version) and `wasCritical` (a released version was flagged
 * critical) are on the released view only, which has no revisions of it.
 */
export interface LabResultWithdrawal {
  at: string;
  reason: LabWithdrawalReason | null;
  byYou?: boolean;
  releasedAt?: string;
  wasCritical?: boolean;
}

export interface PatientLabPage {
  /**
   * `sourceEhrOrderId` and `sourceEncounterId`: with `markCorrections` only, the EHR lab request and visit that the
   * result answers; null when the caller may not read the order or another facility sent it, missing from an older
   * lab-api. The EHR checks them against its own rows before it passes them on.
   */
  records: Array<{id:string;version:string;title:string;recordedAt:string;effectiveAt:string|null;fields:Record<string,unknown>;
    sourceEhrOrderId?:string|null;sourceEncounterId?:string|null}>;
  nextCursor: string | null;
  /**
   * The staff read with `markCorrections` only: 'marked' says that this is lab-api's one page of the newest released
   * results, by the time of their last release, and apart from them the results being corrected, as marked rows
   * (`fields.correctionPending` true, no value), a few of each and without a cursor. `moreReleased` and
   * `moreBeingCorrected` say whether there are more of each kind. All three are missing from a lab-api that does not
   * know the option: its page is in the order of the ids, and a result being corrected is missing from it without a
   * word.
   */
  corrections?: 'marked';
  moreReleased?: boolean;
  moreBeingCorrected?: boolean;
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

  /**
   * `markCorrections` asks for the newest released results and, apart from them, the results being corrected, as marked
   * rows without a value (`corrections: 'marked'` on the page says that lab-api answered them). Only for a caller that
   * keeps the two apart, and not together with a cursor, which lab-api then refuses; without it the request is the one
   * an older lab-api knows.
   */
  async staffReleasedResults(patientId:string,context:LabRequestContext,cursor?:string,signal?:AbortSignal,
    options:{markCorrections?:boolean}={}):Promise<PatientLabPage> {
    return this.releasedPage('/api/v1/lab/internal/patients/'+encodeURIComponent(patientId)+'/released-results',context,cursor,
      signal,options.markCorrections===true?['corrections=marked']:[]);
  }

  private async releasedPage(path:string,context:LabRequestContext,cursor?:string,signal?:AbortSignal,
    options:readonly string[]=[]):Promise<PatientLabPage> {
    const query=[...(cursor?['cursor='+encodeURIComponent(cursor)]:[]),...options].join('&');
    const value=await this.request(path+(query?'?'+query:''),'GET',undefined,context,undefined,'ehr-api',signal);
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
