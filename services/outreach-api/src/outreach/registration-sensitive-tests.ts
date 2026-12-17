import type { PoolClient } from 'pg';
import { DomainProblem } from '../common/problem';
import type { DataAccessContext } from '../common/request-context';
import type { SaveSensitiveTestDto } from './dto/registration-sensitive-tests.dto';

/**
 * Outreach sensitive test results (0223): one row per (registration, test) in
 * outreach.registration_sensitive_tests, read and written only with
 * outreach.sensitive-test.read / .write. Every test is on at every outreach
 * group and hospital (owner decision of 17 December 2026, DPO signed) unless
 * the owner switched it off there (outreach.sensitive_test_settings, the
 * owner's emergency OFF list; no row means every test on). Never exported,
 * never in a note, a slip, the AI chat
 * or an error report: nothing here logs or echoes a result.
 */
export const SENSITIVE_TESTS = Object.freeze(['hiv', 'hbsag', 'anti_hcv', 'anti_hav_igm', 'syphilis', 'pregnancy',
  'genotype'] as const);
export type SensitiveTestCode = typeof SENSITIVE_TESTS[number];

/** The rapid tests' results (HIV, HBsAg, anti-HCV, hepatitis A IgM, syphilis). */
export const RAPID_TEST_RESULTS = ['non_reactive', 'reactive', 'invalid', 'not_done'] as const;
export const PREGNANCY_TEST_RESULTS = ['positive', 'negative', 'invalid', 'not_done'] as const;
export const GENOTYPE_RESULTS = ['AA', 'AS', 'AC', 'SS', 'SC', 'CC', 'invalid', 'not_done'] as const;
export const SENSITIVE_TEST_RESULTS = Object.freeze([...new Set([...RAPID_TEST_RESULTS, ...PREGNANCY_TEST_RESULTS,
  ...GENOTYPE_RESULTS])]);
export type SensitiveTestResult = typeof SENSITIVE_TEST_RESULTS[number];
export const CONSENT_METHODS = ['self', 'guardian'] as const;

/** Each test's results (0223's registration_sensitive_tests_result_ck). */
export function resultsOf(test: SensitiveTestCode): readonly SensitiveTestResult[] {
  if (test === 'pregnancy') return PREGNANCY_TEST_RESULTS;
  if (test === 'genotype') return GENOTYPE_RESULTS;
  return RAPID_TEST_RESULTS;
}

/** Plain names for refusals (never a result). */
const TEST_NAMES: Readonly<Record<SensitiveTestCode, string>> = Object.freeze({
  hiv: 'HIV test', hbsag: 'hepatitis B test', anti_hcv: 'hepatitis C test', anti_hav_igm: 'hepatitis A test',
  syphilis: 'syphilis test', pregnancy: 'pregnancy test', genotype: 'genotype',
});

/** One test's entry as saved: every field present, texts trimmed. */
export interface SensitiveTestFields {
  test: SensitiveTestCode;
  result: SensitiveTestResult;
  consented: boolean;
  consentMethod: typeof CONSENT_METHODS[number] | null;
  guardianName: string | null;
  consentNoticeVersion: string | null;
  hivPretestCounselled: boolean | null;
  repeatedAfterInvalid: boolean;
  resultGivenInPerson: boolean | null;
  posttestCounselled: boolean | null;
  referredTo: string | null;
  testerName: string;
}

/** One test's result as the API answers it. */
export interface SensitiveTestEntry extends SensitiveTestFields {
  version: number;
  recordedAt: string;
  recordedByMembershipId: string;
  updatedAt: string;
}

/** A registration's sensitive results: the set's version (the highest row's set_version) and one entry per test. */
export interface RegistrationSensitiveTests {
  caseId: string;
  version: number;
  tests: SensitiveTestEntry[];
}

export interface SensitiveTestRow {
  registration_case_id: string;
  test: SensitiveTestCode;
  result: SensitiveTestResult;
  consented: boolean;
  consent_method: SensitiveTestFields['consentMethod'];
  guardian_name: string | null;
  consent_notice_version: string | null;
  hiv_pretest_counselled: boolean | null;
  repeated_after_invalid: boolean;
  result_given_in_person: boolean | null;
  posttest_counselled: boolean | null;
  referred_to: string | null;
  tester_name: string;
  version: string | number;
  set_version: string | number;
  recorded_at: Date | string;
  recorded_by_membership_id: string;
  updated_at: Date | string;
  idempotency_key: string;
  request_sha256: string;
}

const text = (value: string | null | undefined): string | null => {
  const trimmed = typeof value === 'string' ? value.trim().replace(/\s+/g, ' ') : '';
  return trimmed === '' ? null : trimmed;
};

function incomplete(detail: string): DomainProblem {
  return new DomainProblem(422, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE', detail);
}

/** The entries of a save in a fixed order (SENSITIVE_TESTS), texts trimmed, absent fields null. */
export function normalizeSensitiveTests(tests: readonly SaveSensitiveTestDto[]): SensitiveTestFields[] {
  const seen = new Set<string>();
  for (const entry of tests) {
    if (seen.has(entry.test)) {
      throw new DomainProblem(422, 'OUTREACH_SENSITIVE_TESTS_DUPLICATE',
        `The ${TEST_NAMES[entry.test]} is listed twice; send each test once.`);
    }
    seen.add(entry.test);
  }
  return [...tests].sort((left, right) => SENSITIVE_TESTS.indexOf(left.test) - SENSITIVE_TESTS.indexOf(right.test))
    .map((entry) => ({
      test: entry.test,
      result: entry.result,
      consented: entry.consented,
      consentMethod: entry.consentMethod ?? null,
      guardianName: text(entry.guardianName),
      consentNoticeVersion: text(entry.consentNoticeVersion),
      hivPretestCounselled: entry.hivPretestCounselled ?? null,
      repeatedAfterInvalid: entry.repeatedAfterInvalid ?? false,
      resultGivenInPerson: entry.resultGivenInPerson ?? null,
      posttestCounselled: entry.posttestCounselled ?? null,
      referredTo: text(entry.referredTo),
      testerName: text(entry.testerName) ?? '',
    }));
}

/**
 * 0223's rules for one entry, in plain words before anything is written
 * (the database checks the same): 422 OUTREACH_SENSITIVE_TEST_RESULT_INVALID
 * for a result the test does not have; 422 OUTREACH_SENSITIVE_TEST_INCOMPLETE
 * for a missing consent tick, consent method or notice, guardian's name, HIV
 * pre-test counselling, tester, or a reactive or positive result's follow-up
 * (given in person, post-test counselling, referred to). Under the age of
 * consent the website asks for the guardian's consent; the API does not hold
 * that age (it is still to be confirmed by the clinical lead).
 */
export function assertSensitiveTestComplete(entry: SensitiveTestFields): void {
  const name = TEST_NAMES[entry.test];
  if (!resultsOf(entry.test).includes(entry.result)) {
    throw new DomainProblem(422, 'OUTREACH_SENSITIVE_TEST_RESULT_INVALID', `Choose one of the ${name}'s results.`);
  }
  if (entry.testerName === '') throw incomplete(`Enter the name of the person who did the ${name}.`);
  if (entry.result !== 'not_done' && !entry.consented) {
    throw incomplete(`Tick that the person agreed to the ${name} before recording its result.`);
  }
  if (entry.consented && (entry.consentMethod === null || entry.consentNoticeVersion === null)) {
    throw incomplete(`Say who agreed to the ${name} (the person or a parent or guardian).`);
  }
  if (!entry.consented && (entry.consentMethod !== null || entry.consentNoticeVersion !== null
    || entry.guardianName !== null)) {
    throw incomplete(`Tick that the person agreed to the ${name}, or leave who agreed empty.`);
  }
  if ((entry.consentMethod === 'guardian') !== (entry.guardianName !== null)) {
    throw incomplete(entry.consentMethod === 'guardian'
      ? `Enter the name of the parent or guardian who agreed to the ${name}.`
      : `Enter a guardian's name only when a parent or guardian agreed to the ${name}.`);
  }
  if (entry.test === 'hiv') {
    if (entry.result !== 'not_done' && entry.hivPretestCounselled !== true) {
      throw incomplete('Tick that pre-test counselling was given before recording the HIV test result.');
    }
  } else if (entry.hivPretestCounselled !== null) {
    throw incomplete('Pre-test counselling is recorded with the HIV test only.');
  }
  if ((entry.result === 'reactive' || entry.result === 'positive')
    && (entry.resultGivenInPerson !== true || entry.posttestCounselled !== true || entry.referredTo === null)) {
    throw incomplete(`For this ${name} result, tick that it was given in person and that post-test counselling `
      + 'was given, and say where the person was referred.');
  }
}

export function sensitiveTestEntry(row: SensitiveTestRow): SensitiveTestEntry {
  return {
    test: row.test,
    result: row.result,
    consented: row.consented,
    consentMethod: row.consent_method,
    guardianName: row.guardian_name,
    consentNoticeVersion: row.consent_notice_version,
    hivPretestCounselled: row.hiv_pretest_counselled,
    repeatedAfterInvalid: row.repeated_after_invalid,
    resultGivenInPerson: row.result_given_in_person,
    posttestCounselled: row.posttest_counselled,
    referredTo: row.referred_to,
    testerName: row.tester_name,
    version: Number(row.version),
    recordedAt: new Date(row.recorded_at).toISOString(),
    recordedByMembershipId: row.recorded_by_membership_id,
    updatedAt: new Date(row.updated_at).toISOString(),
  };
}

/** The set of a registration's rows, in SENSITIVE_TESTS order; null when there is none. */
export function registrationSensitiveTests(caseId: string, rows: readonly SensitiveTestRow[]):
RegistrationSensitiveTests | null {
  if (rows.length === 0) return null;
  const ordered = [...rows].sort((left, right) => SENSITIVE_TESTS.indexOf(left.test) - SENSITIVE_TESTS.indexOf(right.test));
  return { caseId, version: Math.max(...rows.map((row) => Number(row.set_version))),
    tests: ordered.map(sensitiveTestEntry) };
}

/** Whether a stored row already holds exactly this entry (an unchanged entry is not rewritten). */
export function sameSensitiveTest(row: SensitiveTestRow, entry: SensitiveTestFields): boolean {
  const stored = sensitiveTestEntry(row);
  return (Object.keys(entry) as (keyof SensitiveTestFields)[]).every((key) => stored[key] === entry[key]);
}

/**
 * The sensitive tests on at the session facility (0223's
 * outreach.sensitive_tests_enabled), for a caller holding
 * outreach.sensitive-test.read; [] for anyone else, without asking the
 * database. A database before 0223 has no such function and no such code, so
 * nobody holds it there.
 */
export async function sensitiveTestsOffered(client: PoolClient, context: DataAccessContext):
Promise<SensitiveTestCode[]> {
  if (!context.actor.permissions.includes('outreach.sensitive-test.read')) return [];
  return sensitiveTestsEnabled(client, context.facilityId);
}

/** The tests on at a facility (all but those the owner switched off there), in SENSITIVE_TESTS order. */
export async function sensitiveTestsEnabled(client: PoolClient, facilityId: string): Promise<SensitiveTestCode[]> {
  const result = await client.query<{ enabled: string[] | null }>(
    'select outreach.sensitive_tests_enabled($1) as enabled', [facilityId]);
  const enabled = new Set(result.rows[0]?.enabled ?? []);
  return SENSITIVE_TESTS.filter((test) => enabled.has(test));
}

/** 409 OUTREACH_SENSITIVE_TEST_OFF: the owner switched the test off at this facility (details.test names it). */
export function sensitiveTestOff(test: SensitiveTestCode | undefined): DomainProblem {
  return new DomainProblem(409, 'OUTREACH_SENSITIVE_TEST_OFF',
    `The ${test ? TEST_NAMES[test] : 'test'} has been switched off for this outreach group or hospital, so its `
    + 'result cannot be recorded here. Record it on paper for now.', undefined,
    test ? { details: { test } } : {});
}

/** 422 OUTREACH_PREGNANCY_TEST_NOT_APPLICABLE: the registration is not recorded as female. */
export function pregnancyTestNotApplicable(): DomainProblem {
  return new DomainProblem(422, 'OUTREACH_PREGNANCY_TEST_NOT_APPLICABLE',
    'A pregnancy test is recorded only for a person registered as female.');
}

/**
 * 0223's refusals as problems (never with a result in them): a redacted
 * registration 409, a case the trigger cannot find 404, a test switched off
 * 409 OUTREACH_SENSITIVE_TEST_OFF, a pregnancy test for someone not recorded as
 * female 422, a version the trigger refuses 412 VERSION_CONFLICT, and any
 * registration_sensitive_tests_* check 422 OUTREACH_SENSITIVE_TEST_INCOMPLETE.
 * Undefined for any other error.
 */
export function sensitiveTestsRefusal(error: unknown): DomainProblem | undefined {
  if (typeof error !== 'object' || error === null) return undefined;
  const { code, message, constraint, detail } = error as { code?: unknown; message?: unknown; constraint?: unknown;
    detail?: unknown };
  if (message === 'OUTREACH_REGISTRATION_REDACTED') {
    return new DomainProblem(409, 'OUTREACH_REGISTRATION_REDACTED',
      'This registration has been removed, so its test results cannot be saved.');
  }
  if (code === '23514' && message === 'OUTREACH_REGISTRATION_NOT_FOUND') {
    return new DomainProblem(404, 'OUTREACH_REGISTRATION_NOT_FOUND', 'The Outreach registration case was not found');
  }
  if (code === '55000' && message === 'OUTREACH_SENSITIVE_TEST_OFF') {
    return sensitiveTestOff((SENSITIVE_TESTS as readonly unknown[]).includes(detail)
      ? detail as SensitiveTestCode : undefined);
  }
  if (code === '23514' && message === 'OUTREACH_PREGNANCY_TEST_NOT_APPLICABLE') return pregnancyTestNotApplicable();
  if (code === '23514' && message === 'OUTREACH_SENSITIVE_TESTS_VERSION_INVALID') {
    return new DomainProblem(412, 'VERSION_CONFLICT', 'The test results changed; reload before saving');
  }
  if (code === '23514' && typeof constraint === 'string' && constraint.startsWith('registration_sensitive_tests_')) {
    return incomplete('Check the test results: one of them is missing its consent, counselling, tester or referral.');
  }
  return undefined;
}
