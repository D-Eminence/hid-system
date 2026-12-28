import { startRequestDeadline } from './request-deadline';

export { createPlatformControlsApi, platformControlKeys } from './platform-controls';
export type { PlatformControl, PlatformControlKey } from './platform-controls';
export { startRequestDeadline } from './request-deadline';
export type { HidRequestDeadline, HidRequestFailure } from './request-deadline';

export interface HidHttpRequestOptions {
  baseUrl: string;
  path: string;
  method?: string;
  headers?: HeadersInit;
  body?: unknown;
  signal?: AbortSignal;
  timeoutMs?: number;
  credentials?: RequestCredentials;
}

export interface HidHttpResponse {
  response: Response;
  payload: unknown;
}

export class HidRequestTimeoutError extends Error {
  constructor() {
    super('The HID API request timed out.');
    this.name = 'HidRequestTimeoutError';
  }
}

export class HidInvalidJsonError extends Error {
  constructor() {
    super('The HID API returned invalid JSON.');
    this.name = 'HidInvalidJsonError';
  }
}

export function normalizeApiBaseUrl(value: string | undefined): string {
  return (value ?? '').trim().replace(/\/+$/, '');
}

export function apiUrl(baseUrl: string, path: string): string {
  const normalizedPath = path.startsWith('/') ? path : `/${path}`;
  return `${normalizeApiBaseUrl(baseUrl)}${normalizedPath}`;
}

/**
 * fetch() with a deadline that covers the whole answer, its body included.
 * fetch() resolves when the headers arrive; the timer and the forwarding of
 * the caller's `init.signal` stay armed until the body has been read to its
 * end (or cancelled, or has failed), whoever reads it and however (text(),
 * json(), blob(), arrayBuffer() or the stream). So a server that sends its
 * headers and then stalls is cut off at `timeoutMs` as one that sends
 * nothing is: the read fails with HidRequestTimeoutError, or with the
 * caller's abort reason when the caller aborts first (Rahman's review of
 * #350, 7231133313, item 1). A response without a body (204, 304, HEAD)
 * releases both at once. The response returned carries the same status,
 * status text, headers, url, redirected and type. A body never read keeps
 * the timer until `timeoutMs`, which then cancels the download and stops
 * listening to the caller's signal (a long-lived signal keeps no listener
 * for it); the timer does not keep a Node.js process alive.
 */
export async function fetchWithTimeout(
  input: RequestInfo | URL,
  init: RequestInit = {},
  timeoutMs = 20_000,
): Promise<Response> {
  const controller = new AbortController();
  let timedOut = false;
  const sourceSignal = init.signal;
  const forwardAbort = () => controller.abort(sourceSignal?.reason);
  if (sourceSignal?.aborted) forwardAbort();
  else sourceSignal?.addEventListener('abort', forwardAbort, { once: true });
  const timeout = globalThis.setTimeout(() => {
    if (controller.signal.aborted) return;
    timedOut = true;
    controller.abort();
    // The request is over, read or not: nothing is left to forward the caller's abort to.
    release();
  }, timeoutMs);
  let released = false;
  const release = () => {
    if (released) return;
    released = true;
    globalThis.clearTimeout(timeout);
    sourceSignal?.removeEventListener('abort', forwardAbort);
  };

  let response: Response;
  try {
    response = await fetch(input, {
      ...init,
      signal: controller.signal,
    });
  } catch (error) {
    release();
    if (timedOut) throw new HidRequestTimeoutError();
    throw error;
  }
  const held = holdUntilBodyRead(response, controller.signal, () => timedOut, release);
  if (held === response) release();
  else (timeout as unknown as { unref?: () => void }).unref?.();
  return held;
}

/**
 * The same response, its body passed through as it is read, calling
 * `release` once the body ends, is cancelled or fails. A failure after the
 * deadline is reported as HidRequestTimeoutError. An end met once `signal`
 * has aborted is a failure too, not the end of the body: undici cancels a
 * body it has finished receiving when its request is aborted, dropping the
 * bytes not yet read, so a read begun after the deadline or the caller's
 * abort would otherwise find an empty or cut body and take it as whole
 * (where fetch itself refuses the read). A response without a
 * readable body, one whose body was already read (a test's fetch that
 * answers one Response twice), or one the platform cannot rebuild, is
 * returned as it is, so reading it fails as it always did.
 */
function holdUntilBodyRead(response: Response, signal: AbortSignal, timedOut: () => boolean,
  release: () => void): Response {
  const source = (response as { body?: ReadableStream<Uint8Array> | null }).body;
  if (!source || typeof source.getReader !== 'function' || typeof ReadableStream !== 'function'
      || typeof Response !== 'function' || response.bodyUsed || source.locked) {
    return response;
  }
  let reader: ReadableStreamDefaultReader<Uint8Array> | undefined;
  // highWaterMark 0: nothing is read until the caller reads, so the original body stays untouched until then.
  const passed = new ReadableStream<Uint8Array>({
    async pull(stream) {
      let chunk: ReadableStreamReadResult<Uint8Array>;
      try {
        reader ??= source.getReader();
        chunk = await reader.read();
      } catch (error) {
        release();
        stream.error(timedOut() ? new HidRequestTimeoutError() : error);
        return;
      }
      if (chunk.done) {
        release();
        if (signal.aborted) stream.error(timedOut() ? new HidRequestTimeoutError() : signal.reason);
        else stream.close();
      } else {
        stream.enqueue(chunk.value);
      }
    },
    async cancel(reason) {
      release();
      await (reader ? reader.cancel(reason) : source.cancel(reason));
    },
  }, { highWaterMark: 0 });
  let rebuilt: Response;
  try {
    rebuilt = new Response(passed, { status: response.status, statusText: response.statusText, headers: response.headers });
  } catch {
    return response;
  }
  Object.defineProperties(rebuilt, {
    url: { value: response.url, enumerable: true },
    redirected: { value: response.redirected, enumerable: true },
    type: { value: response.type, enumerable: true },
  });
  return rebuilt;
}

export async function requestJson(options: HidHttpRequestOptions): Promise<HidHttpResponse> {
  const timeoutMs = options.timeoutMs ?? 20_000;
  // The body is read under the same deadline: a read that fails once it has
  // passed is the same HidRequestTimeoutError as a fetch that timed out (in
  // Chromium a stalled body fails as "TypeError: Failed to fetch"), and one
  // stopped by the caller's signal fails with the caller's reason.
  const deadline = startRequestDeadline(timeoutMs, options.signal);
  let response: Response;
  let payload: unknown;
  try {
    response = await fetchWithTimeout(apiUrl(options.baseUrl, options.path), {
      method: options.method ?? 'GET',
      headers: options.headers,
      body: options.body === undefined ? undefined : JSON.stringify(options.body),
      credentials: options.credentials ?? 'include',
      cache: 'no-store',
      signal: options.signal,
    }, timeoutMs);
    payload = await readJson(response);
  } catch (error) {
    if (error instanceof HidInvalidJsonError) throw error;
    throw deadline.toError(error, () => error instanceof HidRequestTimeoutError ? error : new HidRequestTimeoutError());
  } finally {
    deadline.stop();
  }
  return { response, payload };
}

/**
 * The body as JSON. It is read under fetchWithTimeout's deadline and the
 * caller's signal, so a body that stalls fails with HidRequestTimeoutError
 * (or the caller's abort reason) instead of holding the call.
 */
async function readJson(response: Response): Promise<unknown> {
  if (response.status === 204) return undefined;
  const text = await response.text();
  if (!text) return undefined;
  try {
    return JSON.parse(text) as unknown;
  } catch {
    if (!response.ok) return undefined;
    throw new HidInvalidJsonError();
  }
}

export { LAB_RESULT_DISCUSSION_REASON_CODES, LabApiClient, LabApiProblem } from './lab';
export type {
  LabAcceptEhrOrderInput,
  LabClientOptions,
  LabInternalCaller,
  LabRecordResultDiscussionInput,
  LabRequestContext,
  LabResourceReference,
  LabResultDiscussionEvent,
  LabResultDiscussionItem,
  LabResultDiscussionList,
  LabResultDiscussionListQuery,
  LabResultDiscussionReasonCode,
  LabResultDiscussionRecorded,
  LabResultDiscussionWithdrawn,
  LabWithdrawResultDiscussionInput,
  LabWorkItem,
  PatientLabPage,
} from './lab';
export { PharmacyApiClient, PharmacyApiProblem } from './pharmacy';
export type {
  CreatePharmacyDispensingInput,
  ListPharmacyImportedMedicationsOptions,
  PharmacistAcceptance,
  PharmacyChangeAfterDispensing,
  PharmacyChangedAfterDispensing,
  PharmacyDispensing,
  PharmacyDispensingReversal,
  PharmacyImportedMedicationEvidence,
  PharmacyImportedMedicationPage,
  PharmacyImportBatch,
  PharmacyClientOptions,
  PharmacyInternalCaller,
  PharmacyMedicationReference,
  PharmacyRequestContext,
  PharmacyResourceReference,
  PharmacyStep,
  PharmacyWorkItem,
  PharmacyWorkItemMedication,
  PharmacyWorkItemOrderRoute,
  PharmacyWorkItemPatient,
  PharmacyWorkItemRefills,
  PharmacyWorkQueue,
  PharmacyRefillsClosedReason,
  ReversePharmacyDispensingInput,
} from './pharmacy';
export {
  EHR_LAB_REQUEST_GROUP_MAX_TESTS, EHR_LAB_REQUEST_GROUP_TIMEOUT_MS, EHR_ORDER_NOTICES_PAGE_MAX, EhrApiClient,
  EhrApiProblem,
} from './ehr';
export type {
  CreateEhrFacilityItemInput, EhrCatalogDoseForm, EhrCatalogLabCategory, EhrCatalogLabTest, EhrCatalogLabTestQuery,
  EhrCatalogListStatus, EhrCatalogMedicine, EhrCatalogMedicineQuery, EhrCatalogSearchAnswer, EhrCatalogStatus,
  EhrClientOptions, EhrFacilityItem, EhrFacilityItemKind, EhrFacilityItemList, EhrFacilityLabTest, EhrFacilityMedicine,
  EhrInternalCaller, EhrLabHandoff, EhrLabPriority, EhrLabRequest, EhrLabRequestCreated, EhrLabRequestGroupCreated,
  EhrLabRequestGroupInput, EhrLabRequestGroupTestInput, EhrOcrClinicalNoteImport, EhrOcrDocumentSource, EhrOrderNotice,
  EhrOrderNoticeCounts, EhrOrderNoticeKind, EhrOrderNoticeListQuery, EhrOrderNoticePage, EhrOrderNoticeSummary,
  EhrOrderNoticeVersion, EhrOrderStatus, EhrRequestContext, EhrResourceReference, EhrStaffRequestContext,
  UpdateEhrFacilityItemInput,
} from './ehr';
export { OcrApiClient, OcrContractError } from './ocr';
export type {
  OcrCandidateType, OcrClientOptions, OcrCreateJobInput, OcrExtraction, OcrJob,
  OcrPatientConfirmation, OcrPatientConfirmationInput, OcrPublicationInput,
  OcrPublicationResult, OcrRetryInput, OcrTargetDomain, OcrTransport, OcrTransportRequest,
  OcrValidation, OcrValidationInput,
} from './ocr';
export {
  OUTREACH_HEALTH_ID_CREATE_UNVERIFIED_BROWSER_TIMEOUT_MS, OutreachApiClient,
  OutreachApiProblem,
} from './outreach';
export type {
  CreateOutreachRegistrationCase,
  LinkOutreachExistingPatient,
  OutreachClientOptions,
  OutreachHealthIdCreated,
  OutreachHealthIdCreatedUnverified,
  OutreachHealthIdStarted,
  OutreachHealthIdStatus,
  OutreachHealthIdStartInput,
  OutreachRegistrationCase,
  OutreachDipstickGrade,
  OutreachMeterLimit,
  OutreachProblemDetails,
  OutreachRegistrationScreening,
  OutreachRegistrationScreeningResult,
  OutreachRegistrationSensitiveTests,
  OutreachRegistrationSensitiveTestsResult,
  OutreachRequestContext,
  OutreachScreeningCheck,
  OutreachScreeningMedicine,
  OutreachScreeningOffers,
  OutreachSensitiveTest,
  OutreachSensitiveTestCode,
  OutreachSensitiveTestField,
  OutreachSensitiveTestResult,
  SaveOutreachRegistrationScreening,
  SaveOutreachSensitiveTest,
} from './outreach';
export { IdentityApiClient, IdentityApiProblem, OUTREACH_HEALTH_ID_CREATE_UNCLAIMED_TIMEOUT_MS } from './identity';
export type {
  IdentityActorContext,
  IdentityAuthorizationDecision,
  IdentityAuthorizationPrecheck,
  IdentityClientOptions,
  IdentityDelegatedContext,
  IdentityFacilityAssignment,
  IdentityInternalCaller,
  IdentityOutreachHealthIdConfirm,
  IdentityOutreachHealthIdCreateUnclaimed,
  IdentityOutreachHealthIdStart,
  IdentityRegistrationCase,
  PatientSelfAuthorization,
  ResolveNinRegistration,
} from './identity';
