import { requestJson } from './index';

export interface OutreachRequestContext {
  correlationId: string;
  facilityId: string;
  purposeOfUse: 'direct-care';
  csrfToken?: string;
  authorization?: string;
}

export interface OutreachClientOptions {
  baseUrl: string;
  timeoutMs?: number;
  credentials?: RequestCredentials;
}

/**
 * How long the browser waits for createUnverifiedHealthId: longer than
 * outreach-api's own wait for Identity (OUTREACH_HEALTH_ID_CREATE_UNCLAIMED_TIMEOUT_MS,
 * 20 s) plus its registration read, so the browser never gives up while the
 * server can still answer with the one-time claim code.
 */
export const OUTREACH_HEALTH_ID_CREATE_UNVERIFIED_BROWSER_TIMEOUT_MS = 45_000;

/** How a Health ID created at outreach was created (0120; 'made', for a person under 18, since 0181). */
export type OutreachHealthIdStatus = 'verified' | 'unclaimed' | 'made';

export interface OutreachRegistrationCase {
  id: string;
  facilityId: string;
  campaignId: string | null;
  localCommandId: string;
  temporaryPatientId: string;
  status: 'identity_resolution_pending' | 'identity_resolved';
  fullName: string;
  sex: 'female' | 'male' | 'other' | 'unknown';
  ageYears: number;
  phone: string | null;
  operationalNotes: string | null;
  /** The person's area, town or LGA as given at registration (0118), or null; absent before 0118. */
  area?: string | null;
  /** Whether the registration has a screening (0118); absent before 0118. */
  hasScreening?: boolean;
  resolvedPatientId: string | null;
  resolutionKind: 'linked_existing' | null;
  /** The Health ID created for this person at the outreach (0119), or null; absent before 0119. */
  healthId?: string | null;
  /** Whether that Health ID was created from this registration at the outreach (0119); absent before 0119. */
  healthIdCreatedByOutreach?: boolean;
  /**
   * How that Health ID was created (0120): 'verified' (the person proved an
   * email; 0119), 'unclaimed' (no contact; nobody can sign in until it is
   * claimed), 'made' (no contact and no claim code, for a person under 18;
   * 0181), or null when there is none; absent before 0120.
   */
  healthIdStatus?: OutreachHealthIdStatus | null;
  rowVersion: number;
  createdAt: string;
  updatedAt: string;
}

/** POST .../health-id/start (0119): email only for now; { channel: 'sms' } answers 503 OUTREACH_HEALTH_ID_UNAVAILABLE. */
export type OutreachHealthIdStartInput = { channel: 'email'; email: string } | { channel: 'sms' };

/** 202 from POST .../health-id/start (0119). */
export interface OutreachHealthIdStarted {
  channel: 'email';
  expiresAt: string;
  /** The email masked, e.g. "a***@gmail.com". */
  destinationHint: string;
  resendAfterSeconds: number;
}

/** 201 from POST .../health-id/confirm (0119), also for a replay. */
export interface OutreachHealthIdCreated {
  healthId: string;
  registration: OutreachRegistrationCase;
}

/**
 * 201 from POST .../health-id/create-unverified (0120): a Health ID with no
 * account and its one-time claim code. The claim code is answered only here,
 * once: print it on the person's slip. Never store or log it. For a person
 * under 18 there is no claim code: both are null (0181).
 */
export interface OutreachHealthIdCreatedUnverified {
  healthId: string;
  claimCode: string | null;
  claimExpiresAt: string | null;
  registration: OutreachRegistrationCase;
}

export interface CreateOutreachRegistrationCase {
  localCommandId: string;
  campaignId?: string;
  temporaryPatientId: string;
  fullName: string;
  sex: OutreachRegistrationCase['sex'];
  ageYears: number;
  phone?: string | null;
  operationalNotes?: string | null;
  /** Optional, up to 100 characters (0118). */
  area?: string | null;
}

export interface OutreachScreeningMedicine {
  name: string;
  dose?: string | null;
}

/** A urine dipstick grade (0170): negative, trace, 1+ to 4+ (plus1-plus4), not done. */
export type OutreachDipstickGrade = 'negative' | 'trace' | 'plus1' | 'plus2' | 'plus3' | 'plus4' | 'not_done';
/** The meter showed LO (below) or HI (above) instead of a number (0170). */
export type OutreachMeterLimit = 'below' | 'above';
/** The routine checks 0170 adds (GET screening's offers.fields lists the ones the API saves). */
export type OutreachScreeningCheck = 'respiratoryRate' | 'spo2Percent' | 'haemoglobinGDl' | 'haemoglobinMeterLimit'
  | 'pcvPercent' | 'urineProtein' | 'urineGlucose' | 'cholesterolValue' | 'cholesterolUnit' | 'cholesterolMeterLimit'
  | 'glucoseMeterLimit';

/**
 * A registration's whole screening as saved (0118): every field optional; an
 * omitted 0118 field is saved as null. An omitted 0170 field keeps its stored
 * value and an explicit null clears it; send a 0170 field only when GET
 * screening's offers.fields lists it.
 */
export interface SaveOutreachRegistrationScreening {
  bpSystolic?: number | null;
  bpDiastolic?: number | null;
  pulseBpm?: number | null;
  temperatureC?: number | null;
  weightKg?: number | null;
  heightCm?: number | null;
  glucoseValue?: number | null;
  glucoseUnit?: 'mmol/L' | 'mg/dL' | null;
  glucoseTiming?: 'fasting' | 'random' | null;
  malariaRdt?: 'positive' | 'negative' | 'not_done' | null;
  hearingLeft?: 'pass' | 'refer' | 'not_done' | null;
  hearingRight?: 'pass' | 'refer' | 'not_done' | null;
  mainComplaint?: string | null;
  seenByClinician?: boolean | null;
  clinicianName?: string | null;
  outcome?: string | null;
  medicinesGiven?: readonly OutreachScreeningMedicine[] | null;
  referred?: boolean | null;
  referredTo?: string | null;
  /** 0170: breaths a minute, 4-100. */
  respiratoryRate?: number | null;
  /** 0170: %, 50-100. */
  spo2Percent?: number | null;
  /** 0170: g/dL, 2.0-25.0; never with haemoglobinMeterLimit. */
  haemoglobinGDl?: number | null;
  haemoglobinMeterLimit?: OutreachMeterLimit | null;
  /** 0170: %, 6-75. */
  pcvPercent?: number | null;
  urineProtein?: OutreachDipstickGrade | null;
  urineGlucose?: OutreachDipstickGrade | null;
  /** 0170: with cholesterolUnit, mmol/L 1.0-20.0 or mg/dL 39-770; never with cholesterolMeterLimit. */
  cholesterolValue?: number | null;
  cholesterolUnit?: 'mmol/L' | 'mg/dL' | null;
  cholesterolMeterLimit?: OutreachMeterLimit | null;
  /** 0170: the blood sugar meter's LO/HI; never with glucoseValue; glucoseTiming and glucoseUnit optional. */
  glucoseMeterLimit?: OutreachMeterLimit | null;
}

/** A registration's screening as answered (0118). */
export interface OutreachRegistrationScreening extends Required<Omit<SaveOutreachRegistrationScreening,
  'medicinesGiven'>> {
  caseId: string;
  medicinesGiven: readonly { name: string; dose: string | null }[];
  version: number;
  recordedAt: string;
  recordedByMembershipId: string;
  updatedAt: string;
}

/** What the screening routes offer (0170, 0171); absent from an API before 0170. */
export interface OutreachScreeningOffers {
  fields: readonly OutreachScreeningCheck[];
  /**
   * The sensitive tests on at the facility (all but those the owner switched
   * off there), when the caller may read them; else [].
   */
  sensitiveTests: readonly OutreachSensitiveTestCode[];
}

export interface OutreachRegistrationScreeningResult {
  screening: OutreachRegistrationScreening | null;
  offers?: OutreachScreeningOffers;
}

/** The sensitive tests (0171): on at every outreach group and hospital unless the owner switched one off there. */
export type OutreachSensitiveTestCode = 'hiv' | 'hbsag' | 'anti_hcv' | 'anti_hav_igm' | 'syphilis' | 'pregnancy'
  | 'genotype';
/**
 * Rapid tests: non_reactive, reactive, invalid, not_done; pregnancy: positive,
 * negative, invalid, not_done; genotype: AA, AS, AC, SS, SC, CC, invalid, not_done.
 */
export type OutreachSensitiveTestResult = 'non_reactive' | 'reactive' | 'positive' | 'negative' | 'AA' | 'AS' | 'AC'
  | 'SS' | 'SC' | 'CC' | 'invalid' | 'not_done';

/**
 * One test's result as saved (0171). Only the test and its result are required: nothing a person leaves empty stops
 * a save (the owner's decisions of 17 December 2026), so several people can save the same registration in turn.
 */
export interface SaveOutreachSensitiveTest {
  test: OutreachSensitiveTestCode;
  result: OutreachSensitiveTestResult;
  /**
   * This test's own consent answer, optional (false when left out): the registration's consent covers the sensitive
   * tests (the owner's decision of 17 December 2026).
   */
  consented?: boolean | null;
  /** Who agreed (optional). */
  consentMethod?: 'self' | 'guardian' | null;
  /** The parent's or legal guardian's name (optional). */
  guardianName?: string | null;
  /** The website's sensitive-test notice version (optional). */
  consentNoticeVersion?: string | null;
  /** HIV only (optional). */
  hivPretestCounselled?: boolean | null;
  repeatedAfterInvalid?: boolean | null;
  /** The follow-up of a reactive or positive result (never a genotype): each optional; the website asks for them. */
  resultGivenInPerson?: boolean | null;
  posttestCounselled?: boolean | null;
  referredTo?: string | null;
  /** Who did the test (1-100, optional). */
  testerName?: string | null;
  /**
   * "Tested and counselled by" (1-100; may be the tester): optional for every test. The owner decided on 17
   * December 2026 that trained-tester status is not enforced in the app, because the organisation verifies its
   * testers itself.
   */
  counsellorName?: string | null;
  /** A tick that they are trained to test and counsel for this test: optional, never required; defaults to false. */
  testerTrained?: boolean | null;
}

/** The entry field an OUTREACH_SENSITIVE_TEST_INCOMPLETE refusal names in details.field (0171). */
export type OutreachSensitiveTestField = Exclude<keyof SaveOutreachSensitiveTest, 'test'>;

/** The follow-up of a reactive or positive result, in the order the API answers what is missing. */
export type OutreachFollowUpField = 'resultGivenInPerson' | 'posttestCounselled' | 'referredTo';

/** One test's result as answered (0171). */
export interface OutreachSensitiveTest extends Required<SaveOutreachSensitiveTest> {
  consented: boolean;
  repeatedAfterInvalid: boolean;
  testerTrained: boolean;
  /**
   * Whether this result's follow-up is unfinished; absent from an API before the "Follow-up needed" list. Say so only
   * inside the person's sensitive tests section: beside a name elsewhere it would reveal that a result was reactive.
   * Never sent back (a save that carries it is refused as an unknown field).
   */
  followUpNeeded?: boolean;
  /** Which follow-up fields are not recorded ("no" and "not answered" alike); [] when none is needed. */
  followUpMissing?: readonly OutreachFollowUpField[];
  version: number;
  recordedAt: string;
  recordedByMembershipId: string;
  /**
   * Who first saved this result ("Recorded by <name>, <recordedAt>"), someone who has since left included; not who
   * tested, which testerName and counsellorName say. Null when the name is not found (show the date alone); absent from
   * an API before 0224, like the two fields below. None of them is ever sent back.
   */
  recordedByName?: string | null;
  updatedAt: string;
  updatedByMembershipId?: string;
  /** Who saved the last change ("Last changed by <name>, <updatedAt>"): show it only when version is above 1. */
  updatedByName?: string | null;
}

/** A registration's sensitive results: the set's version and one entry per recorded test (0171). */
export interface OutreachRegistrationSensitiveTests {
  caseId: string;
  version: number;
  tests: readonly OutreachSensitiveTest[];
}

export interface OutreachRegistrationSensitiveTestsResult {
  sensitiveTests: OutreachRegistrationSensitiveTests | null;
  offers: { sensitiveTests: readonly OutreachSensitiveTestCode[] };
}

/** GET .../sensitive-follow-ups: one campaign, a page size of 1-100 (default 50), the previous page's nextCursor. */
export interface OutreachSensitiveFollowUpQuery {
  campaignId?: string;
  limit?: number;
  before?: string;
}

/** A person whose follow-up is unfinished: what is missing, never which test or result, nor how many are open. */
export interface OutreachSensitiveFollowUp {
  caseId: string;
  fullName: string;
  ageYears: number | null;
  phone: string | null;
  campaignId: string | null;
  /** When the earliest of their open results was first recorded (ISO). */
  waitingSince: string;
  missing: readonly OutreachFollowUpField[];
}

export interface OutreachSensitiveFollowUpList {
  /** Longest waiting first. */
  items: readonly OutreachSensitiveFollowUp[];
  /** Everyone waiting that the query admits, not only this page. */
  total: number;
  /** Only when there are more: pass it as `before`. */
  nextCursor?: string;
  /**
   * The facility's campaigns with someone waiting whom nobody still active in them can see (0224): those people are not
   * in `items` nor in `total`. Say which campaigns, and whom to ask to add someone: at a hospital its own admin, never
   * support; in an outreach group, Health ID support. Whatever the query; absent when the API could not check, or is
   * from before it, which is not the same as none.
   */
  unattendedCampaigns?: readonly OutreachUnattendedCampaign[];
}

/** A campaign by its id and name: never how many wait there, who, or for which test. */
export interface OutreachUnattendedCampaign {
  campaignId: string;
  name: string;
}

/** A correction of a registration's age (0180); guardianName as at registration, for somebody who turns out to be under 18. */
export interface CorrectOutreachRegistrationAge {
  ageYears: number;
  /** The age the page showed. 409 OUTREACH_AGE_CHANGED when the saved one is another; details.ageYears is the saved one. */
  expectedAgeYears: number;
  guardianName?: string;
}

export interface LinkOutreachExistingPatient {
  canonicalPatientId: string;
  expectedVersion: number;
  reason: string;
}

/** A problem's details (plain values only). */
export interface OutreachProblemDetails {
  readonly test?: OutreachSensitiveTestCode;
  /** An OUTREACH_CAMPAIGN_ENDED refusal of the health checks names one of theirs, such as `pulseBpm` (§48.9). */
  readonly field?: OutreachSensitiveTestField | Extract<keyof SaveOutreachRegistrationScreening, string>;
  readonly [key: string]: string | number | boolean | null | undefined;
}

export class OutreachApiProblem extends Error {
  readonly code: string | null;
  readonly retryable: boolean;

  constructor(readonly status: number, readonly payload: unknown) {
    const problem = typeof payload === 'object' && payload !== null
      ? payload as { detail?: unknown; code?: unknown }
      : null;
    super(typeof problem?.detail === 'string'
      ? problem.detail : `Outreach API request failed (${status})`);
    this.name = 'OutreachApiProblem';
    this.code = typeof problem?.code === 'string' ? problem.code : null;
    this.retryable = status === 408 || status === 429 || status >= 500;
    const healthId = typeof payload === 'object' && payload !== null
      ? (payload as { healthId?: unknown }).healthId : undefined;
    this.healthId = typeof healthId === 'string' ? healthId : null;
    const details = typeof payload === 'object' && payload !== null
      ? (payload as { details?: unknown }).details : undefined;
    this.details = typeof details === 'object' && details !== null && !Array.isArray(details)
      ? Object.freeze(Object.fromEntries(Object.entries(details).filter(([, value]) =>
        value === null || ['string', 'number', 'boolean'].includes(typeof value)))) as OutreachProblemDetails
      : null;
  }

  /** OUTREACH_HEALTH_ID_ALREADY_CREATED's Health ID (0119), else null. */
  readonly healthId: string | null;
  /**
   * The problem's plain-value details, else null: OUTREACH_SENSITIVE_TEST_OFF names details.test;
   * OUTREACH_SENSITIVE_TEST_INCOMPLETE and _RESULT_INVALID name details.test and details.field (0171), never a result.
   */
  readonly details: OutreachProblemDetails | null;
}

export class OutreachApiClient {
  constructor(private readonly options: OutreachClientOptions) {}

  listRegistrationCases(context: OutreachRequestContext, signal?: AbortSignal) {
    return this.request<readonly OutreachRegistrationCase[]>(
      '/api/v1/outreach/registration-cases', 'GET', undefined, context, undefined, signal);
  }

  getRegistrationCase(id: string, context: OutreachRequestContext, signal?: AbortSignal) {
    return this.request<OutreachRegistrationCase>(
      `/api/v1/outreach/registration-cases/${encodeURIComponent(id)}`,
      'GET', undefined, context, undefined, signal);
  }

  createRegistrationCase(input: CreateOutreachRegistrationCase, context: OutreachRequestContext,
    idempotencyKey: string, signal?: AbortSignal) {
    return this.request<OutreachRegistrationCase>('/api/v1/outreach/registration-cases',
      'POST', input, context, idempotencyKey, signal);
  }

  /** Corrects a registration's age (0180) and answers the registration; the age that is saved already changes nothing. */
  correctRegistrationAge(caseId: string, input: CorrectOutreachRegistrationAge, context: OutreachRequestContext,
    idempotencyKey: string, signal?: AbortSignal) {
    return this.request<OutreachRegistrationCase>(
      `/api/v1/outreach/registration-cases/${encodeURIComponent(caseId)}/age`,
      'PATCH', input, context, idempotencyKey, signal);
  }

  linkExistingPatient(caseId: string, input: LinkOutreachExistingPatient,
    context: OutreachRequestContext, idempotencyKey: string, signal?: AbortSignal) {
    return this.request<OutreachRegistrationCase>(
      `/api/v1/outreach/registration-cases/${encodeURIComponent(caseId)}/link-existing`,
      'POST', input, context, idempotencyKey, signal);
  }

  /**
   * Sends the person a 6-digit code by email to create their Health ID (0119).
   * Problems: OutreachApiProblem with code (e.g. OUTREACH_HEALTH_ID_EMAIL_TAKEN)
   * and, for OUTREACH_HEALTH_ID_ALREADY_CREATED, the Health ID in `healthId`.
   */
  healthIdStart(caseId: string, input: OutreachHealthIdStartInput, context: OutreachRequestContext,
    idempotencyKey: string, signal?: AbortSignal) {
    return this.request<OutreachHealthIdStarted>(
      `/api/v1/outreach/registration-cases/${encodeURIComponent(caseId)}/health-id/start`,
      'POST', input, context, idempotencyKey, signal, undefined, false);
  }

  /** Checks the code the person read out and creates their Health ID (0119). */
  healthIdConfirm(caseId: string, input: { code: string }, context: OutreachRequestContext,
    idempotencyKey: string, signal?: AbortSignal) {
    return this.request<OutreachHealthIdCreated>(
      `/api/v1/outreach/registration-cases/${encodeURIComponent(caseId)}/health-id/confirm`,
      'POST', input, context, idempotencyKey, signal, undefined, false);
  }

  /**
   * No contact at all (0120): creates the person's Health ID with no account
   * and a one-time claim code. Never retried: a second call, even with the
   * same Idempotency-Key, answers 409 OUTREACH_HEALTH_ID_ALREADY_CREATED with
   * `healthId` and never the claim code again.
   */
  createUnverifiedHealthId(caseId: string, context: OutreachRequestContext, idempotencyKey: string,
    signal?: AbortSignal) {
    return this.request<OutreachHealthIdCreatedUnverified>(
      `/api/v1/outreach/registration-cases/${encodeURIComponent(caseId)}/health-id/create-unverified`,
      'POST', {}, context, idempotencyKey, signal, undefined, false,
      Math.max(this.options.timeoutMs ?? 10_000, OUTREACH_HEALTH_ID_CREATE_UNVERIFIED_BROWSER_TIMEOUT_MS));
  }

  /** A registration's screening (0118): { screening: null } when none was recorded. */
  getRegistrationScreening(caseId: string, context: OutreachRequestContext, signal?: AbortSignal) {
    return this.request<OutreachRegistrationScreeningResult>(
      `/api/v1/outreach/registration-cases/${encodeURIComponent(caseId)}/screening`,
      'GET', undefined, context, undefined, signal);
  }

  /**
   * Saves a registration's whole screening (0118). expectedVersion is omitted
   * for the first save and is the current screening's version after it (sent
   * as If-Match).
   */
  saveRegistrationScreening(caseId: string, input: SaveOutreachRegistrationScreening,
    expectedVersion: number | undefined, context: OutreachRequestContext, idempotencyKey: string,
    signal?: AbortSignal) {
    return this.request<{ screening: OutreachRegistrationScreening }>(
      `/api/v1/outreach/registration-cases/${encodeURIComponent(caseId)}/screening`,
      'PUT', input, context, idempotencyKey, signal,
      expectedVersion === undefined ? undefined : `"${expectedVersion}"`);
  }

  /**
   * A registration's sensitive test results (0171): { sensitiveTests: null, offers } when none was recorded.
   * Needs outreach.sensitive-test.read. Keep the answer in memory only (never in IndexedDB, web storage or telemetry).
   */
  getRegistrationSensitiveTests(caseId: string, context: OutreachRequestContext, signal?: AbortSignal) {
    return this.request<OutreachRegistrationSensitiveTestsResult>(
      `/api/v1/outreach/registration-cases/${encodeURIComponent(caseId)}/sensitive-tests`,
      'GET', undefined, context, undefined, signal);
  }

  /**
   * Saves the listed tests' results (0171). expectedVersion is omitted for the
   * first save and is the current set version after it (sent as If-Match). A
   * stored test left out stays as it is.
   */
  saveRegistrationSensitiveTests(caseId: string, tests: readonly SaveOutreachSensitiveTest[],
    expectedVersion: number | undefined, context: OutreachRequestContext, idempotencyKey: string,
    signal?: AbortSignal) {
    return this.request<{ sensitiveTests: OutreachRegistrationSensitiveTests }>(
      `/api/v1/outreach/registration-cases/${encodeURIComponent(caseId)}/sensitive-tests`,
      'PUT', { tests }, context, idempotencyKey, signal,
      expectedVersion === undefined ? undefined : `"${expectedVersion}"`);
  }

  /**
   * The "Follow-up needed" list: whose reactive or positive result has an unfinished follow-up. Needs
   * outreach.sensitive-test.read; an API before it answers 404 (hide the list then). Read it only when it is opened or
   * asked for again, never on a timer or after each save (503 OUTREACH_FOLLOW_UPS_BUSY when too many read it at once).
   * Online only: keep the answer in memory (never in IndexedDB, web storage or telemetry).
   */
  listSensitiveFollowUps(query: OutreachSensitiveFollowUpQuery, context: OutreachRequestContext, signal?: AbortSignal) {
    const search = new URLSearchParams();
    if (query.campaignId !== undefined) search.set('campaignId', query.campaignId);
    if (query.limit !== undefined) search.set('limit', String(query.limit));
    if (query.before !== undefined) search.set('before', query.before);
    const parameters = search.toString();
    return this.request<OutreachSensitiveFollowUpList>(
      `/api/v1/outreach/sensitive-follow-ups${parameters ? `?${parameters}` : ''}`,
      'GET', undefined, context, undefined, signal);
  }

  /** Records that the registration list was exported (format and count only); 204, no body. */
  recordRegistrationExport(input: { format: 'csv' | 'pdf' | 'docx' | 'xlsx'; count: number; campaignId?: string },
    context: OutreachRequestContext, signal?: AbortSignal) {
    return this.request<void>('/api/v1/outreach/registration-cases/exports', 'POST', input, context, undefined, signal);
  }

  private async request<Result>(path: string, method: 'GET' | 'POST' | 'PUT' | 'PATCH', body: unknown,
    context: OutreachRequestContext, idempotencyKey?: string,
    signal?: AbortSignal, ifMatch?: string, retry = true, timeoutMs?: number): Promise<Result> {
    // A Health ID code is never resent by a retry: each start emails a new code.
    const attempts = idempotencyKey && retry ? 2 : 1;
    let lastError: unknown;
    for (let attempt = 1; attempt <= attempts; attempt += 1) {
      try {
        const { response, payload } = await requestJson({
          baseUrl: this.options.baseUrl,
          path,
          method,
          body,
          timeoutMs: timeoutMs ?? this.options.timeoutMs ?? 10_000,
          credentials: this.options.credentials ?? 'include',
          signal,
          headers: {
            accept: 'application/json',
            ...(body === undefined ? {} : { 'content-type': 'application/json' }),
            'x-correlation-id': context.correlationId,
            'x-facility-id': context.facilityId,
            'x-purpose-of-use': context.purposeOfUse,
            ...(context.csrfToken ? { 'x-csrf-token': context.csrfToken } : {}),
            ...(context.authorization ? { authorization: context.authorization } : {}),
            ...(idempotencyKey ? { 'idempotency-key': idempotencyKey } : {}),
            ...(ifMatch ? { 'if-match': ifMatch } : {}),
          },
        });
        if (!response.ok) {
          if (attempt < attempts && [502, 503, 504].includes(response.status)) continue;
          throw new OutreachApiProblem(response.status, payload);
        }
        return payload as Result;
      } catch (error) {
        lastError = error;
        if (signal?.aborted || error instanceof OutreachApiProblem || attempt >= attempts) throw error;
      }
    }
    throw lastError;
  }
}
