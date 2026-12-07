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
  }, timeoutMs);

  try {
    return await fetch(input, {
      ...init,
      signal: controller.signal,
    });
  } catch (error) {
    if (timedOut) throw new HidRequestTimeoutError();
    throw error;
  } finally {
    globalThis.clearTimeout(timeout);
    sourceSignal?.removeEventListener('abort', forwardAbort);
  }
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

export { LabApiClient, LabApiProblem } from './lab';
export type {
  LabAcceptEhrOrderInput,
  LabClientOptions,
  LabInternalCaller,
  LabRequestContext,
  LabResourceReference,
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
export { EHR_ORDER_NOTICES_PAGE_MAX, EhrApiClient, EhrApiProblem } from './ehr';
export type {
  CreateEhrFacilityItemInput, EhrCatalogDoseForm, EhrCatalogLabCategory, EhrCatalogLabTest, EhrCatalogLabTestQuery,
  EhrCatalogListStatus, EhrCatalogMedicine, EhrCatalogMedicineQuery, EhrCatalogSearchAnswer, EhrCatalogStatus,
  EhrClientOptions, EhrFacilityItem, EhrFacilityItemKind, EhrFacilityItemList, EhrFacilityLabTest, EhrFacilityMedicine,
  EhrInternalCaller, EhrOcrClinicalNoteImport, EhrOcrDocumentSource, EhrOrderNotice, EhrOrderNoticeCounts,
  EhrOrderNoticeKind, EhrOrderNoticeListQuery, EhrOrderNoticePage, EhrOrderNoticeSummary, EhrOrderNoticeVersion,
  EhrRequestContext, EhrResourceReference, EhrStaffRequestContext, UpdateEhrFacilityItemInput,
} from './ehr';
export { OcrApiClient, OcrContractError } from './ocr';
export type {
  OcrCandidateType, OcrClientOptions, OcrCreateJobInput, OcrExtraction, OcrJob,
  OcrPatientConfirmation, OcrPatientConfirmationInput, OcrPublicationInput,
  OcrPublicationResult, OcrRetryInput, OcrTargetDomain, OcrTransport, OcrTransportRequest,
  OcrValidation, OcrValidationInput,
} from './ocr';
export { OUTREACH_HEALTH_ID_CREATE_UNVERIFIED_BROWSER_TIMEOUT_MS, OutreachApiClient, OutreachApiProblem } from './outreach';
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
  OutreachRegistrationScreening,
  OutreachRegistrationScreeningResult,
  OutreachRequestContext,
  OutreachScreeningMedicine,
  SaveOutreachRegistrationScreening,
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
