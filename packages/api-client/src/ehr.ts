import { requestJson } from './index';

export type EhrInternalCaller = 'ocr-api';

export interface EhrRequestContext {
  correlationId: string;
  facilityId: string;
  purposeOfUse: string;
  authorization?: string;
  cookie?: string;
  csrfToken?: string;
  origin?: string;
}

export interface EhrClientOptions {
  baseUrl: string;
  timeoutMs?: number;
  internalServiceToken?: string;
  serviceAuthorizationProvider?: (caller: EhrInternalCaller) => Promise<string>;
}

export interface EhrOcrDocumentSource {
  id: string;
  patientId: string;
  facilityId: string;
  objectVersionId: string | null;
  sha256Hex: string | null;
  status: string;
  scanStatus: string;
  /** The media type the virus scan detected (owner decision D3); null until a scan detected one. */
  mediaType?: string | null;
}

export interface EhrOcrClinicalNoteImport {
  /** Absent: the patient's "Imported paper records" encounter at the facility (0113). */
  encounterId?: string;
  noteType: string;
  title: string;
  content: string;
  publicationId: string;
  documentId: string;
  ocrJobId: string;
  extractionId: string;
  validationId: string;
  validationVersion: number;
  reviewedBy: string;
  /** The account that confirmed the job's patient (audit only). */
  confirmedBy?: string;
}

export interface EhrResourceReference { id: string; }

export type EhrLabPriority = 'routine' | 'urgent' | 'asap' | 'stat';
export type EhrOrderStatus = 'draft' | 'active' | 'on_hold' | 'completed' | 'cancelled' | 'entered_in_error';

/**
 * What became of sending an active lab request to this facility's Lab after
 * the EHR saved it (ehr-api's labHandoff). ORD-6: a group's send cut off by
 * its 25 s deadline is `failed` 503 LAB_SERVICE_UNAVAILABLE, one not tried
 * before it `failed` 503 LAB_HANDOFF_NOT_TRIED; "Send to lab" sends either.
 */
export type EhrLabHandoff =
  | { state: 'accepted' }
  | { state: 'already_accepted'; code: 'LAB_ORDER_ALREADY_ACCEPTED' }
  | { state: 'failed'; status: number; code: string }
  | { state: 'not_sent'; code: 'LAB_PERMISSION_ABSENT' | 'ORDER_ROUTED' };

/** Where a lab request is in this facility's own laboratory (ORD-3). */
export interface EhrLabOwnProgress {
  status: 'not_received' | 'received' | 'sample_collected' | 'some_results_ready' | 'results_ready' | 'result_withdrawn' | 'unknown';
  receivedAt: string | null;
  collectedAt: string | null;
  lastResultAt: string | null;
  /** One of the request's results is being corrected; absent when it is not known. */
  correctionPending?: boolean;
  /** A test that the laboratory started for the request has no released result yet; absent when it is not known. */
  resultPending?: boolean;
  /** true when any result of the request was withdrawn, whatever `status` says; absent otherwise, and from an older service. */
  withdrawn?: true;
}

/** A lab request as ehr-api answers it: the list, the read, a create and an update. */
export interface EhrLabRequest {
  id: string;
  encounterId: string;
  patientId: string;
  facilityId: string;
  createdBy: string;
  createdByMembershipId: string;
  /** Both null for a test ordered by its name only (0166). */
  testCodeSystem: string | null;
  testCode: string | null;
  testDisplay: string;
  priority: EhrLabPriority;
  status: EhrOrderStatus;
  specimenTypeCode: string | null;
  clinicalInformation: string | null;
  externalOrderReference: string | null;
  /**
   * ORD-6 (0169): the group the request was ordered in (one POST of several
   * tests), or null for a request ordered on its own. ehr-api makes it and
   * never takes one from a client; it never changes. Answered whatever
   * LAB_REQUEST_GROUPS_ENABLED says.
   */
  requestGroupId: string | null;
  rowVersion: string;
  createdAt: string;
  updatedAt: string;
  /** The list's and the read's (not a create's or an update's). */
  ownProgress?: EhrLabOwnProgress;
}

/** A lab request as a create answers it, with what became of sending it to Lab (both null when not active). */
export interface EhrLabRequestCreated extends EhrLabRequest {
  labWorkItem: unknown;
  labHandoff: EhrLabHandoff | null;
}

/**
 * One test of an ORD-6 group: the single create's test fields and limits
 * (R-2). The code pair may be left out (both) only while ehr-api's
 * LAB_REQUEST_NAME_ONLY_ENABLED is on (0166). No requestGroupId: ehr-api
 * refuses one (400 VALIDATION_FAILED).
 */
export interface EhrLabRequestGroupTestInput {
  testCodeSystem?: string;
  testCode?: string;
  testDisplay: string;
  specimenTypeCode?: string;
  /** The group's priority when left out. */
  priority?: EhrLabPriority;
}

/** ORD-6: several tests in one lab request (POST .../lab-request-groups). */
export interface EhrLabRequestGroupInput {
  status: 'draft' | 'active';
  priority?: EhrLabPriority;
  clinicalInformation?: string;
  /**
   * 1 to 20. None repeats another: the same test (by code system and code,
   * or by name) on the same specimenTypeCode, or with either specimen
   * missing or blank, which matches any specimen of the same test. The
   * codes and the specimen are compared without case, the name without
   * case or extra spaces. One culture on blood and on urine goes in one
   * Save; a second set on the same specimen goes as its own request, with
   * its site in that request's clinicalInformation.
   */
  tests: EhrLabRequestGroupTestInput[];
}

/** ORD-6: the group create's answer: each test's own request and outcome, in the order sent. */
export interface EhrLabRequestGroupCreated {
  requestGroupId: string;
  labRequests: EhrLabRequestCreated[];
}

/**
 * ORD-7 (database 0149, 0152 and 0165): a staff member's call to the
 * catalogue. The lists hold no patient, so there is no purpose of use; the
 * browser sends its session (cookie, CSRF token) or a bearer token.
 */
export interface EhrStaffRequestContext {
  correlationId: string;
  facilityId: string;
  authorization?: string;
  cookie?: string;
  csrfToken?: string;
  origin?: string;
}

/** Section 46's dose forms. */
export type EhrCatalogDoseForm = 'tablet' | 'capsule' | 'liquid' | 'injection' | 'cream' | 'inhaler' | 'drops' | 'other';

/** The lab-test categories: the contract's nine and blood-bank, immunology and histopathology. */
export type EhrCatalogLabCategory = 'haematology' | 'chemistry' | 'microbiology' | 'serology' | 'parasitology'
  | 'urine-and-stool' | 'hormones' | 'molecular' | 'blood-bank' | 'immunology' | 'histopathology' | 'other';

/**
 * One list in the status. A list is available when its national version, or
 * (0165) this facility's own items, offer at least one item; the version,
 * sign-off day and seed file are the national list's, null when only the
 * facility's items are offered.
 */
export interface EhrCatalogListStatus {
  available: boolean;
  version: string | null;
  approvedAt: string | null;
  fileSha256: string | null;
}

/** GET ehr/catalog/status. 404 CATALOG_NOT_AVAILABLE before ORD-7's database (keep the built-in lists). */
export interface EhrCatalogStatus {
  medicines: EhrCatalogListStatus;
  labTests: EhrCatalogListStatus;
  diagnoses: { available: boolean; release: string | null; fileSha256: string | null };
  labTestNameOnly: boolean;
  /**
   * ORD-6 (0169): several tests may be saved in one lab request
   * (LAB_REQUEST_GROUPS_ENABLED). The website offers the multi-test form
   * only when it is true, and otherwise saves one test per request. It
   * cannot learn this from the group route: through the public gateway its
   * 503 LAB_REQUEST_GROUPS_UNAVAILABLE is the gateway's 503
   * UPSTREAM_UNAVAILABLE. An ehr-api before ORD-6 sends no such field: read
   * it as false.
   */
  labRequestGroups: boolean;
  diagnosisNameOnly: boolean;
  classDuplicateCheck: boolean;
  /** Show on the About or Help page. */
  attribution: string[];
}

/**
 * A medicine from the search: national (HID-MED, scope national) or this
 * facility's own (HID-FACILITY with the item's id as the code, scope and
 * source facility: show "Added by this facility"). Send display as
 * medicationDisplay, codeSystem and code as medicationCodeSystem and
 * medicationCode, and one of routes as routeCode.
 */
export interface EhrCatalogMedicine {
  codeSystem: 'HID-MED' | 'HID-FACILITY';
  code: string;
  display: string;
  genericName: string;
  strength: string | null;
  doseForm: EhrCatalogDoseForm | null;
  doseFormText: string | null;
  routes: string[];
  atcCode: string | null;
  /** A hint only; never fill it into the dose fields. */
  commonAdultDose: string | null;
  matchedName: string | null;
  scope: 'national' | 'facility';
  source: string;
}

/** A lab test from the search: national (LOINC or HID-LAB) or this facility's own (HID-FACILITY, scope facility). */
export interface EhrCatalogLabTest {
  codeSystem: 'LOINC' | 'HID-LAB' | 'HID-FACILITY';
  code: string;
  display: string;
  otherNames: string[];
  specimen: string | null;
  category: EhrCatalogLabCategory | null;
  matchedName: string | null;
  scope: 'national' | 'facility';
}

export interface EhrCatalogSearchAnswer<Item> {
  /** The national list's version; null when no national item matched. */
  listVersion: string | null;
  more: boolean;
  items: Item[];
}

export interface EhrCatalogMedicineQuery {
  /** 2-100 characters; never a Health ID or NIN (400 CATALOG_SEARCH_TEXT_NOT_ALLOWED). */
  q: string;
  /** 1-25, default 10. */
  limit?: number;
  doseForm?: EhrCatalogDoseForm;
  route?: string;
}

export interface EhrCatalogLabTestQuery {
  q: string;
  limit?: number;
}

export type EhrFacilityItemKind = 'medicine' | 'lab_test';

interface EhrFacilityItemFields {
  /** The item's id; also its code under HID-FACILITY. Never changed or reused. */
  itemId: string;
  codeSystem: 'HID-FACILITY';
  code: string;
  display: string;
  matchedName: null;
  scope: 'facility';
  /** false once withdrawn: not offered in the searches until brought back. */
  active: boolean;
  /** Send it back as expectedRowVersion to withdraw the item or bring it back. */
  rowVersion: number;
  addedAt: string;
  changedAt: string | null;
}

/** ORD-7 (0165): one of this facility's own medicines, in the medicine search's shape. */
export interface EhrFacilityMedicine extends EhrFacilityItemFields {
  kind: 'medicine';
  genericName: string;
  strength: string | null;
  doseForm: EhrCatalogDoseForm | null;
  doseFormText: null;
  routes: string[];
  atcCode: null;
  commonAdultDose: null;
  source: 'facility';
}

/** ORD-7 (0165): one of this facility's own lab tests, in the lab-test search's shape. */
export interface EhrFacilityLabTest extends EhrFacilityItemFields {
  kind: 'lab_test';
  otherNames: string[];
  specimen: string | null;
  category: EhrCatalogLabCategory | null;
}

export type EhrFacilityItem = EhrFacilityMedicine | EhrFacilityLabTest;

/** GET ehr/catalog/facility-items: active and withdrawn, at most 1,000 (`more` when there are more). */
export interface EhrFacilityItemList {
  items: EhrFacilityItem[];
  more: boolean;
}

/**
 * POST ehr/catalog/facility-items (ehr.catalog.facility-item.write; an
 * Idempotency-Key is required). display 1-500; a medicine needs genericName
 * (1-200) and may have strength (up to 80), doseForm and routes (at most 5
 * plain words); a lab test may have specimen (up to 100) and category. Any
 * other field, or a field of the other kind, is 400 VALIDATION_FAILED.
 * Refusals: 409 FACILITY_ITEM_EXISTS (an active item of that name), 409
 * FACILITY_ITEM_LIMIT (500 active items of the kind), 409
 * IDEMPOTENCY_KEY_REUSED (the key with another body). A replay with the same
 * key and body gives the same answer: the item as it was added (active, row
 * version 1), even if it has changed since.
 */
export type CreateEhrFacilityItemInput =
  | { kind: 'medicine'; display: string; genericName: string; strength?: string; doseForm?: EhrCatalogDoseForm;
    routes?: string[] }
  | { kind: 'lab_test'; display: string; specimen?: string; category?: EhrCatalogLabCategory };

/**
 * PATCH ehr/catalog/facility-items/:itemId: withdraw (active false) or bring
 * back (active true) at the row version the screen loaded. Refusals: 412
 * VERSION_CONFLICT (reload), 404 CATALOG_ITEM_NOT_FOUND, and on bringing it
 * back 409 FACILITY_ITEM_EXISTS or FACILITY_ITEM_LIMIT.
 */
export interface UpdateEhrFacilityItemInput {
  expectedRowVersion: number;
  active: boolean;
}

/** ORD-11: the six kinds ehr-api sends today. A notice's `kind` is kept as a string, so a later kind still lists. */
export type EhrOrderNoticeKind = 'lab_result_critical' | 'lab_result_corrected' | 'lab_result_ready'
  | 'lab_result_withdrawn' | 'prescription_dispensed' | 'dispensing_reversed';

export interface EhrOrderNoticeCounts {
  unread: number;
  /** Critical notices not yet Seen, read or not. */
  criticalNotSeen: number;
}

/** GET /api/v1/ehr/me/order-notices/summary: the totals and the same per kind. Names no patient. */
export interface EhrOrderNoticeSummary extends EhrOrderNoticeCounts {
  byKind: Record<string, EhrOrderNoticeCounts>;
}

/**
 * One notice to the ordering doctor (ORD-11). While `accessEnded` is true
 * there is no patient, visit or display: show the message and "Ask for
 * access", never a name. `order.routeId` is set for an order sent to another
 * facility, whose result is opened through the route.
 */
export interface EhrOrderNotice {
  noticeId: string;
  kind: EhrOrderNoticeKind | (string & {});
  /** Send it back with mark read: a notice that changed since stays unread. */
  version: number;
  createdAt: string;
  lastEventAt: string;
  count: number;
  readAt: string | null;
  needsSeen: boolean;
  seenAt: string | null;
  order: { type: string; id: string; routeId: string | null; encounterId: string | null; display: string | null };
  patient: { patientId: string; fullName: string; sex: string | null; dateOfBirth: string | null;
    healthIdLast4: string | null } | null;
  /**
   * ID-8b (Q9): the order is of a record merged into the kept record `patient` names. Show "From a merged record"
   * beside the order. An answer without it (an ehr-api before ID-8b) reads false.
   */
  fromMergedRecord: boolean;
  accessEnded: boolean;
  message: string;
}

export interface EhrOrderNoticePage {
  items: EhrOrderNotice[];
  /**
   * Where the next page starts, sent back as `cursor` with the same state;
   * null on the last page. Opaque: do not read or build it.
   */
  nextCursor: string | null;
}

export interface EhrOrderNoticeListQuery {
  state: 'unread' | 'all';
  /** The page before's `nextCursor`, as sent. */
  cursor?: string;
  /** 1-50; ehr-api's default is 20. */
  limit?: number;
}

/** A notice to mark read, at the version the screen showed. */
export interface EhrOrderNoticeVersion {
  noticeId: string;
  version: number;
}

/** ORD-6: at most this many tests in one group (ehr-api's LAB_REQUEST_GROUP_MAX_TESTS). */
export const EHR_LAB_REQUEST_GROUP_MAX_TESTS = 20;

/**
 * ORD-6: how long one attempt of the group create may take. ehr-api ends its
 * sends to Lab 25 s after the request reached it, inside nginx's 30 s, so an
 * attempt is given 30 s rather than the client's 10 s. It is per attempt:
 * createLabRequestGroup tries twice (once more after a 502, 503 or 504 or no
 * answer, with the same Idempotency-Key, which is safe), so the call may
 * take about 60 s in all (Rahman's review of #350).
 */
export const EHR_LAB_REQUEST_GROUP_TIMEOUT_MS = 30_000;

export class EhrApiProblem extends Error {
  constructor(readonly status: number, readonly payload: unknown) {
    super(typeof payload === 'object' && payload !== null && 'detail' in payload
      ? String((payload as { detail: unknown }).detail)
      : `EHR API request failed (${status})`);
    this.name = 'EhrApiProblem';
  }
}

export class EhrApiClient {
  constructor(private readonly options: EhrClientOptions) {}

  async getOcrDocumentSource(
    documentId: string,
    context: EhrRequestContext,
    signal?: AbortSignal,
  ): Promise<EhrOcrDocumentSource> {
    const result = await this.request(
      `/api/v1/ehr/internal/ocr/documents/${encodeURIComponent(documentId)}/source`,
      'GET', undefined, context, undefined, signal,
    );
    if (!isRecord(result) || typeof result.id !== 'string'
        || typeof result.patientId !== 'string' || typeof result.facilityId !== 'string'
        || typeof result.status !== 'string' || typeof result.scanStatus !== 'string') {
      throw new EhrApiProblem(502, result);
    }
    return result as unknown as EhrOcrDocumentSource;
  }

  /**
   * ORD-6 (0169): several tests in one lab request, one POST
   * (`ehr.lab-request.write`). A staff call: the user's credentials, no
   * internal caller. One Idempotency-Key covers the group; the same key and
   * body answers the saved group again and sends its active tests again,
   * whatever the setting says. While ehr-api's LAB_REQUEST_GROUPS_ENABLED is
   * off a new group is 503 LAB_REQUEST_GROUPS_UNAVAILABLE: add each test on
   * its own. Read EhrCatalogStatus.labRequestGroups before offering a group:
   * only a direct call to ehr-api sees that code; through the public gateway
   * it is nginx's 503 UPSTREAM_UNAVAILABLE, as every ehr-api 502, 503 and
   * 504 is. Each answer is checked: one requestGroupId, on every request, 1
   * to 20 requests.
   */
  async createLabRequestGroup(
    patientId: string,
    encounterId: string,
    input: EhrLabRequestGroupInput,
    context: EhrRequestContext,
    idempotencyKey: string,
    signal?: AbortSignal,
  ): Promise<EhrLabRequestGroupCreated> {
    const result = await this.request(
      `/api/v1/ehr/patients/${encodeURIComponent(patientId)}/encounters/${encodeURIComponent(encounterId)}`
        + '/lab-request-groups',
      'POST', input, context, idempotencyKey, signal, null, EHR_LAB_REQUEST_GROUP_TIMEOUT_MS,
    );
    if (!isLabRequestGroup(result)) throw new EhrApiProblem(502, { code: 'INVALID_LAB_REQUEST_GROUP_RESPONSE' });
    return result;
  }

  async createOcrClinicalNote(
    patientId: string,
    input: EhrOcrClinicalNoteImport,
    context: EhrRequestContext,
    idempotencyKey: string,
    signal?: AbortSignal,
  ): Promise<EhrResourceReference> {
    const result = await this.request(
      `/api/v1/ehr/internal/ocr/patients/${encodeURIComponent(patientId)}/clinical-notes`,
      'POST', input, context, idempotencyKey, signal,
    );
    if (!isRecord(result) || typeof result.id !== 'string') throw new EhrApiProblem(502, result);
    return { id: result.id };
  }

  /** ORD-7: what the catalogue offers at this facility. */
  async getCatalogStatus(context: EhrStaffRequestContext, signal?: AbortSignal): Promise<EhrCatalogStatus> {
    return parseCatalogStatus(await this.staffRequest('/api/v1/ehr/catalog/status', 'GET', undefined, context, undefined,
      signal));
  }

  /** ORD-7: the national medicines and (0165) this facility's own, in one list. */
  async searchCatalogMedicines(query: EhrCatalogMedicineQuery, context: EhrStaffRequestContext, signal?: AbortSignal):
  Promise<EhrCatalogSearchAnswer<EhrCatalogMedicine>> {
    const result = await this.staffRequest(`/api/v1/ehr/catalog/medicines?${searchParameters(query)}`, 'GET', undefined,
      context, undefined, signal);
    return parseSearchAnswer(result, parseCatalogMedicine);
  }

  /** ORD-7: the national lab tests and (0165) this facility's own, in one list. */
  async searchCatalogLabTests(query: EhrCatalogLabTestQuery, context: EhrStaffRequestContext, signal?: AbortSignal):
  Promise<EhrCatalogSearchAnswer<EhrCatalogLabTest>> {
    const result = await this.staffRequest(`/api/v1/ehr/catalog/lab-tests?${searchParameters(query)}`, 'GET', undefined,
      context, undefined, signal);
    return parseSearchAnswer(result, parseCatalogLabTest);
  }

  /** ORD-7 (0165): this facility's own items, of a kind or of both. */
  async listFacilityItems(context: EhrStaffRequestContext, kind?: EhrFacilityItemKind, signal?: AbortSignal):
  Promise<EhrFacilityItemList> {
    const path = `/api/v1/ehr/catalog/facility-items${kind ? `?kind=${encodeURIComponent(kind)}` : ''}`;
    const value = record(await this.staffRequest(path, 'GET', undefined, context, undefined, signal));
    if (!Array.isArray(value.items) || typeof value.more !== 'boolean') throw new EhrApiProblem(502, value);
    return { items: value.items.map(parseFacilityItem), more: value.more };
  }

  /** ORD-7 (0165): adds one of this facility's own items (see CreateEhrFacilityItemInput). */
  async createFacilityItem(input: CreateEhrFacilityItemInput, context: EhrStaffRequestContext, idempotencyKey: string,
    signal?: AbortSignal): Promise<EhrFacilityItem> {
    return parseFacilityItem(await this.staffRequest('/api/v1/ehr/catalog/facility-items', 'POST', input, context,
      idempotencyKey, signal));
  }

  /** ORD-7 (0165): withdraws an item or brings it back (see UpdateEhrFacilityItemInput). Never retried. */
  async updateFacilityItem(itemId: string, input: UpdateEhrFacilityItemInput, context: EhrStaffRequestContext,
    signal?: AbortSignal): Promise<EhrFacilityItem> {
    return parseFacilityItem(await this.staffRequest(`/api/v1/ehr/catalog/facility-items/${encodeURIComponent(itemId)}`,
      'PATCH', input, context, undefined, signal));
  }

  /** ORD-11: the bell's counts. A staff call, sent with the user's own credentials. */
  async orderNoticeSummary(context: EhrRequestContext, signal?: AbortSignal): Promise<EhrOrderNoticeSummary> {
    return parseOrderNoticeSummary(await this.request('/api/v1/ehr/me/order-notices/summary', 'GET', undefined, context,
      undefined, signal, null));
  }

  /** ORD-11: a page of notices, critical ones not Seen first, then newest. */
  async listOrderNotices(query: EhrOrderNoticeListQuery, context: EhrRequestContext,
    signal?: AbortSignal): Promise<EhrOrderNoticePage> {
    const search = new URLSearchParams({ state: query.state });
    if (query.cursor !== undefined) search.set('cursor', query.cursor);
    if (query.limit !== undefined) search.set('limit', String(query.limit));
    const value = noticeRecord(await this.request(`/api/v1/ehr/me/order-notices?${search.toString()}`, 'GET',
      undefined, context, undefined, signal, null));
    if (!Array.isArray(value.items) || value.items.length > EHR_ORDER_NOTICES_PAGE_MAX) throw new EhrApiProblem(502, value);
    const items = value.items.map(parseOrderNotice);
    if (value.nextCursor !== null && (typeof value.nextCursor !== 'string' || !CURSOR.test(value.nextCursor))) {
      throw new EhrApiProblem(502, value);
    }
    return { items, nextCursor: value.nextCursor };
  }

  /**
   * ORD-11: marks read the notices still at the version sent (1-100). One
   * that changed since stays unread and is not counted in `updated`.
   */
  async markOrderNoticesRead(notices: readonly EhrOrderNoticeVersion[], context: EhrRequestContext,
    signal?: AbortSignal): Promise<{ updated: number }> {
    const value = noticeRecord(await this.request('/api/v1/ehr/me/order-notices/read', 'POST',
      { notices: notices.map((notice) => ({ noticeId: notice.noticeId, version: notice.version })) }, context,
      undefined, signal, null));
    if (!wholeNumber(value.updated) || value.updated > notices.length) throw new EhrApiProblem(502, value);
    return { updated: value.updated };
  }

  /** ORD-11: marks a notice Seen (final). 403 CONSENT_REQUIRED while the patient's records cannot be read here. */
  async markOrderNoticeSeen(noticeId: string, context: EhrRequestContext, signal?: AbortSignal): Promise<EhrOrderNotice> {
    const notice = parseOrderNotice(await this.request(
      `/api/v1/ehr/me/order-notices/${encodeURIComponent(noticeId)}/seen`, 'POST', {}, context, undefined, signal, null));
    // ehr-api takes the id in either case and answers it in lower case.
    if (notice.noticeId.toLowerCase() !== noticeId.toLowerCase() || notice.seenAt === null) {
      throw new EhrApiProblem(502, notice);
    }
    return notice;
  }

  /**
   * A staff call: the session's credentials, no internal-caller headers and
   * no purpose of use. A POST with an Idempotency-Key is tried once more on
   * 502, 503 or 504; nothing else is retried.
   */
  private async staffRequest(
    path: string,
    method: 'GET' | 'POST' | 'PATCH',
    body: unknown,
    context: EhrStaffRequestContext,
    idempotencyKey?: string,
    signal?: AbortSignal,
  ): Promise<unknown> {
    const attempts = idempotencyKey ? 2 : 1;
    let lastError: unknown;
    for (let attempt = 1; attempt <= attempts; attempt += 1) {
      try {
        const { response, payload } = await requestJson({
          baseUrl: this.options.baseUrl, path, method, body, signal,
          timeoutMs: this.options.timeoutMs ?? 10_000, credentials: 'include',
          headers: {
            'content-type': 'application/json',
            'x-correlation-id': context.correlationId,
            'x-facility-id': context.facilityId,
            ...(context.authorization ? { authorization: context.authorization } : {}),
            ...(context.cookie ? { cookie: context.cookie } : {}),
            ...(context.csrfToken ? { 'x-csrf-token': context.csrfToken } : {}),
            ...(context.origin ? { origin: context.origin } : {}),
            ...(idempotencyKey ? { 'idempotency-key': idempotencyKey } : {}),
          },
        });
        if (!response.ok) {
          if (attempt < attempts && [502, 503, 504].includes(response.status)) continue;
          throw new EhrApiProblem(response.status, payload);
        }
        return unwrap(payload);
      } catch (error) {
        lastError = error;
        if (signal?.aborted || error instanceof EhrApiProblem || attempt >= attempts) throw error;
      }
    }
    throw lastError;
  }

  /**
   * `caller` is the internal caller the call is made as (OCR's calls), or
   * null for a staff call made with the user's credentials only (ORD-6's
   * group create), which sends no internal caller and no service credential.
   */
  private async request(
    path: string,
    method: 'GET' | 'POST',
    body: unknown,
    context: EhrRequestContext,
    idempotencyKey?: string,
    signal?: AbortSignal,
    caller: EhrInternalCaller | null = 'ocr-api',
    timeoutMs = this.options.timeoutMs ?? 10_000,
  ): Promise<unknown> {
    const attempts = idempotencyKey ? 2 : 1;
    let lastError: unknown;
    for (let attempt = 1; attempt <= attempts; attempt += 1) {
      try {
        const serviceAuthorization = caller && this.options.serviceAuthorizationProvider
          ? await this.options.serviceAuthorizationProvider(caller) : undefined;
        const { response, payload } = await requestJson({
          baseUrl: this.options.baseUrl, path, method, body, signal,
          timeoutMs, credentials: caller ? 'omit' : 'include',
          headers: {
            'content-type': 'application/json',
            'x-correlation-id': context.correlationId,
            'x-facility-id': context.facilityId,
            'x-purpose-of-use': context.purposeOfUse,
            ...(caller ? { 'x-hid-internal-caller': caller } : {}),
            ...(context.authorization ? { authorization: context.authorization } : {}),
            ...(context.cookie ? { cookie: context.cookie } : {}),
            ...(context.csrfToken ? { 'x-csrf-token': context.csrfToken } : {}),
            ...(context.origin ? { origin: context.origin } : {}),
            ...(idempotencyKey ? { 'idempotency-key': idempotencyKey } : {}),
            ...(caller ? (serviceAuthorization
              ? { 'x-hid-service-authorization': serviceAuthorization }
              : { 'x-hid-service-token': this.options.internalServiceToken ?? '' }) : {}),
          },
        });
        if (!response.ok) {
          if (attempt < attempts && [502, 503, 504].includes(response.status)) continue;
          throw new EhrApiProblem(response.status, payload);
        }
        return unwrap(payload);
      } catch (error) {
        lastError = error;
        if (signal?.aborted || error instanceof EhrApiProblem || attempt >= attempts) throw error;
      }
    }
    throw lastError;
  }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function unwrap(value: unknown): unknown {
  return isRecord(value) && 'data' in value ? value.data : value;
}

// ORD-6's group check uses ORD-11's UUID pattern below (the two branches defined the same one).
const HANDOFF_STATES = new Set(['accepted', 'already_accepted', 'failed', 'not_sent']);

/** An ORD-6 group answer: one group id, carried by each of its 1 to 20 requests, each with its handoff. */
function isLabRequestGroup(value: unknown): value is EhrLabRequestGroupCreated {
  if (!isRecord(value) || typeof value.requestGroupId !== 'string' || !UUID.test(value.requestGroupId)) return false;
  const { requestGroupId, labRequests } = value;
  return Array.isArray(labRequests) && labRequests.length >= 1 && labRequests.length <= EHR_LAB_REQUEST_GROUP_MAX_TESTS
    && labRequests.every((request) => isRecord(request) && typeof request.id === 'string' && UUID.test(request.id)
      && request.requestGroupId === requestGroupId && typeof request.testDisplay === 'string'
      && (request.labHandoff === null || (isRecord(request.labHandoff) && typeof request.labHandoff.state === 'string'
        && HANDOFF_STATES.has(request.labHandoff.state))));
}

const DOSE_FORMS: readonly EhrCatalogDoseForm[] = ['tablet', 'capsule', 'liquid', 'injection', 'cream', 'inhaler', 'drops',
  'other'];
const LAB_CATEGORIES: readonly EhrCatalogLabCategory[] = ['haematology', 'chemistry', 'microbiology', 'serology',
  'parasitology', 'urine-and-stool', 'hormones', 'molecular', 'blood-bank', 'immunology', 'histopathology', 'other'];

function record(value: unknown): Record<string, unknown> {
  if (!isRecord(value)) throw new EhrApiProblem(502, value);
  return value;
}

function text(value: Record<string, unknown>, key: string): string {
  const field = value[key];
  if (typeof field !== 'string') throw new EhrApiProblem(502, value);
  return field;
}

function nullableText(value: Record<string, unknown>, key: string): string | null {
  const field = value[key];
  if (field === null || field === undefined) return null;
  if (typeof field !== 'string') throw new EhrApiProblem(502, value);
  return field;
}

function texts(value: Record<string, unknown>, key: string): string[] {
  const field = value[key];
  if (field === undefined || field === null) return [];
  if (!Array.isArray(field) || field.some((each) => typeof each !== 'string')) throw new EhrApiProblem(502, value);
  return field as string[];
}

function oneOf<Value extends string>(value: Record<string, unknown>, key: string, allowed: readonly Value[]): Value | null {
  const field = value[key];
  if (field === null || field === undefined) return null;
  if (typeof field !== 'string' || !(allowed as readonly string[]).includes(field)) throw new EhrApiProblem(502, value);
  return field as Value;
}

function searchParameters(query: EhrCatalogMedicineQuery | EhrCatalogLabTestQuery): string {
  const parameters = new URLSearchParams({ q: query.q });
  if (query.limit !== undefined) parameters.set('limit', String(query.limit));
  if ('doseForm' in query && query.doseForm !== undefined) parameters.set('doseForm', query.doseForm);
  if ('route' in query && query.route !== undefined) parameters.set('route', query.route);
  return parameters.toString();
}

function parseListStatus(payload: unknown): EhrCatalogListStatus {
  const value = record(payload);
  if (typeof value.available !== 'boolean') throw new EhrApiProblem(502, value);
  return { available: value.available, version: nullableText(value, 'version'), approvedAt: nullableText(value, 'approvedAt'),
    fileSha256: nullableText(value, 'fileSha256') };
}

function parseCatalogStatus(payload: unknown): EhrCatalogStatus {
  const value = record(payload);
  const diagnoses = record(value.diagnoses);
  if (typeof diagnoses.available !== 'boolean') throw new EhrApiProblem(502, value);
  return {
    medicines: parseListStatus(value.medicines),
    labTests: parseListStatus(value.labTests),
    diagnoses: { available: diagnoses.available, release: nullableText(diagnoses, 'release'),
      fileSha256: nullableText(diagnoses, 'fileSha256') },
    labTestNameOnly: value.labTestNameOnly === true,
    labRequestGroups: value.labRequestGroups === true,
    diagnosisNameOnly: value.diagnosisNameOnly === true,
    classDuplicateCheck: value.classDuplicateCheck === true,
    attribution: texts(value, 'attribution'),
  };
}

function parseSearchAnswer<Item>(payload: unknown, parse: (item: unknown) => Item): EhrCatalogSearchAnswer<Item> {
  const value = record(payload);
  if (!Array.isArray(value.items) || typeof value.more !== 'boolean') throw new EhrApiProblem(502, value);
  return { listVersion: nullableText(value, 'listVersion'), more: value.more, items: value.items.map(parse) };
}

function scope(value: Record<string, unknown>): 'national' | 'facility' {
  if (value.scope !== 'national' && value.scope !== 'facility') throw new EhrApiProblem(502, value);
  return value.scope;
}

function parseCatalogMedicine(payload: unknown): EhrCatalogMedicine {
  const value = record(payload);
  const codeSystem = oneOf(value, 'codeSystem', ['HID-MED', 'HID-FACILITY'] as const);
  if (!codeSystem) throw new EhrApiProblem(502, value);
  return {
    codeSystem, code: text(value, 'code'), display: text(value, 'display'), genericName: text(value, 'genericName'),
    strength: nullableText(value, 'strength'), doseForm: oneOf(value, 'doseForm', DOSE_FORMS),
    doseFormText: nullableText(value, 'doseFormText'), routes: texts(value, 'routes'), atcCode: nullableText(value, 'atcCode'),
    commonAdultDose: nullableText(value, 'commonAdultDose'), matchedName: nullableText(value, 'matchedName'),
    scope: scope(value), source: text(value, 'source'),
  };
}

function parseCatalogLabTest(payload: unknown): EhrCatalogLabTest {
  const value = record(payload);
  const codeSystem = oneOf(value, 'codeSystem', ['LOINC', 'HID-LAB', 'HID-FACILITY'] as const);
  if (!codeSystem) throw new EhrApiProblem(502, value);
  return {
    codeSystem, code: text(value, 'code'), display: text(value, 'display'), otherNames: texts(value, 'otherNames'),
    specimen: nullableText(value, 'specimen'), category: oneOf(value, 'category', LAB_CATEGORIES),
    matchedName: nullableText(value, 'matchedName'), scope: scope(value),
  };
}

/** One of this facility's own items: HID-FACILITY, its id as the code, a whole row version, both times as text. */
function parseFacilityItem(payload: unknown): EhrFacilityItem {
  const value = record(payload);
  const itemId = text(value, 'itemId');
  if (value.codeSystem !== 'HID-FACILITY' || value.code !== itemId || typeof value.active !== 'boolean'
    || typeof value.rowVersion !== 'number' || !Number.isInteger(value.rowVersion) || value.rowVersion < 1) {
    throw new EhrApiProblem(502, value);
  }
  const fields = {
    itemId, codeSystem: 'HID-FACILITY' as const, code: itemId, display: text(value, 'display'), matchedName: null,
    scope: 'facility' as const, active: value.active, rowVersion: value.rowVersion, addedAt: text(value, 'addedAt'),
    changedAt: nullableText(value, 'changedAt'),
  };
  if (value.kind === 'medicine') {
    return { ...fields, kind: 'medicine', genericName: text(value, 'genericName'), strength: nullableText(value, 'strength'),
      doseForm: oneOf(value, 'doseForm', DOSE_FORMS), doseFormText: null, routes: texts(value, 'routes'), atcCode: null,
      commonAdultDose: null, source: 'facility' };
  }
  if (value.kind === 'lab_test') {
    return { ...fields, kind: 'lab_test', otherNames: texts(value, 'otherNames'), specimen: nullableText(value, 'specimen'),
      category: oneOf(value, 'category', LAB_CATEGORIES) };
  }
  throw new EhrApiProblem(502, value);
}

/** ORD-11: at most this many notices on a page. */
export const EHR_ORDER_NOTICES_PAGE_MAX = 50;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
/** An opaque page cursor, as ehr-api's query takes it. */
const CURSOR = /^[A-Za-z0-9_-]{16,512}$/;

// ORD-11's notice parsers keep their own strict helpers: a record is unwrapped first, a text must not be empty, and a
// missing nullable field is refused (the catalogue's helpers above take a missing one as null).
function noticeRecord(value: unknown): Record<string, unknown> {
  const unwrapped = unwrap(value);
  if (!isRecord(unwrapped)) throw new EhrApiProblem(502, value);
  return unwrapped;
}

function wholeNumber(value: unknown): value is number {
  return typeof value === 'number' && Number.isSafeInteger(value) && value >= 0;
}

function noticeText(value: Record<string, unknown>, key: string): string {
  const found = value[key];
  if (typeof found !== 'string' || !found) throw new EhrApiProblem(502, { detail: `EHR field ${key} is malformed.` });
  return found;
}

function noticeNullableText(value: Record<string, unknown>, key: string): string | null {
  const found = value[key];
  if (found === null) return null;
  if (typeof found !== 'string') throw new EhrApiProblem(502, { detail: `EHR field ${key} is malformed.` });
  return found;
}

function counts(value: unknown): EhrOrderNoticeCounts {
  if (!isRecord(value) || !wholeNumber(value.unread) || !wholeNumber(value.criticalNotSeen)) {
    throw new EhrApiProblem(502, { detail: 'EHR order notice counts are malformed.' });
  }
  return { unread: value.unread, criticalNotSeen: value.criticalNotSeen };
}

function parseOrderNoticeSummary(payload: unknown): EhrOrderNoticeSummary {
  const value = noticeRecord(payload);
  const totals = counts(value);
  if (!isRecord(value.byKind)) throw new EhrApiProblem(502, value);
  const byKind: Record<string, EhrOrderNoticeCounts> = {};
  for (const [kind, kindCounts] of Object.entries(value.byKind)) byKind[kind] = counts(kindCounts);
  return { ...totals, byKind };
}

/**
 * One notice. Strict for a type, refused with 502 like any broken answer;
 * a kind or order type this client does not know is kept as sent. Keys the
 * contract does not define are dropped. A notice whose access has ended
 * must carry no patient, visit or display (never passed on to a screen).
 */
function parseOrderNotice(payload: unknown): EhrOrderNotice {
  const value = noticeRecord(payload);
  const order = noticeRecord(value.order);
  const version = value.version;
  const count = value.count;
  if (!wholeNumber(version) || version < 1 || !wholeNumber(count) || count < 1
    || typeof value.needsSeen !== 'boolean' || typeof value.accessEnded !== 'boolean') {
    throw new EhrApiProblem(502, { detail: 'EHR order notice is malformed.' });
  }
  const noticeId = noticeText(value, 'noticeId');
  if (!UUID.test(noticeId)) throw new EhrApiProblem(502, { detail: 'EHR field noticeId is malformed.' });
  let patient: EhrOrderNotice['patient'] = null;
  if (value.patient !== null) {
    const card = noticeRecord(value.patient);
    patient = { patientId: noticeText(card, 'patientId'), fullName: noticeText(card, 'fullName'),
      sex: noticeNullableText(card, 'sex'), dateOfBirth: noticeNullableText(card, 'dateOfBirth'),
      healthIdLast4: noticeNullableText(card, 'healthIdLast4') };
  }
  const display = noticeNullableText(order, 'display');
  const encounterId = noticeNullableText(order, 'encounterId');
  if (value.accessEnded && (patient !== null || display !== null || encounterId !== null)) {
    throw new EhrApiProblem(502, { detail: 'EHR order notice shows a patient whose access has ended.' });
  }
  return {
    noticeId, kind: noticeText(value, 'kind'), version, createdAt: noticeText(value, 'createdAt'),
    lastEventAt: noticeText(value, 'lastEventAt'), count, readAt: noticeNullableText(value, 'readAt'),
    needsSeen: value.needsSeen, seenAt: noticeNullableText(value, 'seenAt'),
    order: { type: noticeText(order, 'type'), id: noticeText(order, 'id'),
      routeId: noticeNullableText(order, 'routeId'), encounterId, display },
    patient, fromMergedRecord: value.fromMergedRecord === true && !value.accessEnded, accessEnded: value.accessEnded,
    message: noticeText(value, 'message'),
  };
}
