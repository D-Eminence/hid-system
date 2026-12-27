import 'reflect-metadata';
import { Logger } from '@nestjs/common';
import { plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import { requestDigest } from '../common/idempotency';
import type { DataAccessContext, HidRequest } from '../common/request-context';
import { SaveRegistrationSensitiveTestsDto } from './dto/registration-sensitive-tests.dto';
import { OutreachService } from './outreach.service';
import { RECORDED_BY_READ_BUDGET_MS } from './recorded-by';
import { assertSensitiveTestComplete, FOLLOW_UP_FIELDS, followUpMissing, normalizeSensitiveTests,
  registrationSensitiveTests, resultsOf, sameSensitiveTest, SENSITIVE_TESTS, sensitiveTestsRefusal,
  type FollowUpField, type SensitiveTestFields, type SensitiveTestRow } from './registration-sensitive-tests';
import { SensitiveTestsController } from './sensitive-tests.controller';
import { SensitiveTestsService } from './sensitive-tests.service';

// 0171's sensitive test results. Synthetic identifiers and values only.
const ids = {
  facility: '123e4567-e89b-42d3-a456-426614174001',
  account: '123e4567-e89b-42d3-a456-426614174002',
  membership: '123e4567-e89b-42d3-a456-426614174003',
  case: '123e4567-e89b-42d3-a456-426614174004',
};
const permissions = ['outreach.sensitive-test.read', 'outreach.sensitive-test.write'];
const context: DataAccessContext = {
  correlationId: 'correlation-12345678', facilityId: ids.facility, membershipId: ids.membership,
  purposeOfUse: 'direct-care', actor: { id: 'staff:test', subject: 'staff:test', accountId: ids.account,
    authenticationMethod: 'local', roles: ['outreach_organiser'], permissions, facilityIds: [ids.facility],
    facilities: [], facility: { id: ids.facility, membershipId: ids.membership, organizationId: ids.facility,
      name: 'Test', roles: ['outreach_organiser'], permissions, isPrimary: true } },
};
const key = 'sensitive-key-000000001';
const consent = { consented: true, consentMethod: 'self' as const, consentNoticeVersion: 'sensitive-notice-2026-12-17' };
// Who tested and counselled, trained (the clinical lead's blocking condition for HIV, syphilis, HBsAg and anti-HCV).
const trained = { counsellorName: ' Counsellor  Bisi  ', testerTrained: true };
const hiv = { test: 'hiv' as const, result: 'non_reactive' as const, ...consent, hivPretestCounselled: true,
  testerName: '  Counsellor  Bisi ', ...trained };
const genotype = { test: 'genotype' as const, result: 'AS' as const, ...consent, testerName: 'Counsellor Bisi',
  ...trained };

function row(entry: Partial<SensitiveTestRow> & Pick<SensitiveTestRow, 'test' | 'result'>): SensitiveTestRow {
  return { registration_case_id: ids.case, consented: true, consent_method: 'self', guardian_name: null,
    consent_notice_version: 'sensitive-notice-2026-12-17', hiv_pretest_counselled: entry.test === 'hiv' ? true : null,
    repeated_after_invalid: false, result_given_in_person: null, posttest_counselled: null, referred_to: null,
    tester_name: 'Counsellor Bisi', counsellor_name: 'Counsellor Bisi', tester_trained: true, version: 1,
    set_version: 1, recorded_at: new Date('2026-12-17T09:00:00.000Z'),
    recorded_by_membership_id: ids.membership, updated_at: new Date('2026-12-17T09:00:00.000Z'),
    updated_by_membership_id: ids.membership,
    idempotency_key: 'another-key-000000001', request_sha256: 'f'.repeat(64), ...entry };
}

const audit = { recordWithClient: jest.fn() };
/**
 * The read's or save's own transaction answers from `query`; the next one, after it has committed, answers the names of
 * who recorded the results (0224) from `people`.
 */
function service(query: jest.Mock, people: jest.Mock = jest.fn(async () => ({ rows: [] }))) {
  let committed = false;
  const database = { withTransaction: jest.fn(async (_context: unknown, operation: (client: unknown) => unknown,
    _options?: unknown) => {
    const answer = await operation({ query: committed ? people : query });
    committed = true;
    return answer;
  }) };
  return { database, sensitive: new SensitiveTestsService(database as never, audit as never) };
}
const female = { rows: [{ sex: 'female' }] };
const enabled = (...tests: string[]) => ({ rows: [{ enabled: tests }] });
const sqlOf = (query: jest.Mock) => query.mock.calls.map((call) => String(call[0]));

describe('Sensitive test entries (0171)', () => {
  const entry = (overrides: Partial<SensitiveTestFields>): SensitiveTestFields =>
    ({ ...normalizeSensitiveTests([hiv])[0] as SensitiveTestFields, ...overrides });

  it('orders the entries, trims the texts and refuses a test listed twice', () => {
    expect(normalizeSensitiveTests([genotype, hiv]).map((item) => [item.test, item.testerName]))
      .toEqual([['hiv', 'Counsellor Bisi'], ['genotype', 'Counsellor Bisi']]);
    expect(() => normalizeSensitiveTests([hiv, hiv]))
      .toThrow(expect.objectContaining({ status: 422, code: 'OUTREACH_SENSITIVE_TESTS_DUPLICATE' }));
  });

  it.each([
    [{ result: 'positive' as const }, 'OUTREACH_SENSITIVE_TEST_RESULT_INVALID', 'result'],
    [{ test: 'genotype' as const, result: 'reactive' as const, hivPretestCounselled: null },
      'OUTREACH_SENSITIVE_TEST_RESULT_INVALID', 'result'],
    [{ test: 'pregnancy' as const, result: 'non_reactive' as const, hivPretestCounselled: null },
      'OUTREACH_SENSITIVE_TEST_RESULT_INVALID', 'result'],
    [{ test: 'hbsag' as const }, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE', 'hivPretestCounselled'],
    [{ test: 'pregnancy' as const, result: 'positive' as const, hivPretestCounselled: false },
      'OUTREACH_SENSITIVE_TEST_INCOMPLETE', 'hivPretestCounselled'],
  ])('refuses %j with 422 %s naming the test and %s', (overrides, code, field) => {
    const test = (overrides as Partial<SensitiveTestFields>).test ?? 'hiv';
    expect(() => assertSensitiveTestComplete(entry(overrides)))
      .toThrow(expect.objectContaining({ status: 422, code, problemOptions: { details: { test, field } } }));
  });

  // The owner's decisions of 17 December 2026: trained-tester status is not enforced in the app (the organisation
  // verifies its testers itself; the clinical lead had asked for it), nothing a person leaves empty stops a save,
  // and the registration's consent covers the sensitive tests (no per-test consent tick is required).
  it.each(['hiv', 'syphilis', 'hbsag', 'anti_hcv'] as const)(
    'takes a %s result without who tested and counselled and with the trained tick false', (test) => {
      const base = { test, hivPretestCounselled: test === 'hiv' ? true : null } as const;
      for (const result of ['non_reactive', 'reactive', 'invalid'] as const) {
        expect(() => assertSensitiveTestComplete(entry({ ...base, result, counsellorName: null, testerTrained: false })))
          .not.toThrow();
      }
    });

  it.each([
    [{ consented: false, consentMethod: null, consentNoticeVersion: null }],
    [{ consented: false }],
    [{ consentMethod: null }],
    [{ consentNoticeVersion: null }],
    [{ consentMethod: 'guardian' as const }],
    [{ guardianName: 'Mama Ada' }],
    [{ consented: false, consentMethod: 'self' as const, guardianName: 'Mama Ada' }],
    [{ hivPretestCounselled: false }],
    [{ hivPretestCounselled: null }],
    [{ result: 'reactive' as const }],
    [{ result: 'reactive' as const, resultGivenInPerson: true, posttestCounselled: true }],
    [{ test: 'pregnancy' as const, result: 'positive' as const, hivPretestCounselled: null }],
    [{ testerName: null }],
    [{ counsellorName: null }],
    [{ testerTrained: false }],
    [{ testerName: null, counsellorName: null, testerTrained: false, consented: false, consentMethod: null,
      consentNoticeVersion: null, hivPretestCounselled: null, result: 'reactive' as const }],
    [{ result: 'not_done' as const, consented: false, consentMethod: null, consentNoticeVersion: null,
      hivPretestCounselled: null }],
    [{ consentMethod: 'guardian' as const, guardianName: 'Mama Ada' }],
    [{ result: 'reactive' as const, resultGivenInPerson: true, posttestCounselled: true, referredTo: 'ART clinic' }],
    [{ test: 'genotype' as const, result: 'SS' as const, hivPretestCounselled: null }],
    [{ test: 'pregnancy' as const, result: 'positive' as const, hivPretestCounselled: null, resultGivenInPerson: true,
      posttestCounselled: true, referredTo: 'Antenatal clinic' }],
    [{ test: 'anti_hav_igm' as const, result: 'invalid' as const, hivPretestCounselled: null, repeatedAfterInvalid: true }],
  ])('takes %j (nothing left empty stops a save)', (overrides) => {
    expect(() => assertSensitiveTestComplete(entry(overrides))).not.toThrow();
  });

  it('saves an entry with only its test and result: the consent tick false, the tester and the tick empty', () => {
    const [only] = normalizeSensitiveTests([{ test: 'syphilis', result: 'reactive' }]);
    expect(only).toMatchObject({ consented: false, consentMethod: null, testerName: null, counsellorName: null,
      testerTrained: false, hivPretestCounselled: null, referredTo: null });
    expect(() => assertSensitiveTestComplete(only as SensitiveTestFields)).not.toThrow();
  });

  it('never names a result in a refusal', () => {
    try { assertSensitiveTestComplete(entry({ test: 'syphilis', result: 'reactive', hivPretestCounselled: true })); }
    catch (error) {
      expect(String((error as Error).message)).not.toMatch(/reactive|positive|negative/i);
    }
  });

  it('trims who tested and counselled, keeps it apart from the tester, and defaults the tick to false', () => {
    expect(normalizeSensitiveTests([{ ...hiv, testerName: 'Nurse Ama' }])[0])
      .toMatchObject({ testerName: 'Nurse Ama', counsellorName: 'Counsellor Bisi', testerTrained: true });
    expect(normalizeSensitiveTests([{ test: 'genotype', result: 'AA', ...consent, testerName: 'Nurse Ama',
      counsellorName: '   ' }])[0]).toMatchObject({ counsellorName: null, testerTrained: false });
  });
});

describe('Follow-up needed (nothing left empty stops a save, so an unfinished follow-up is named instead)', () => {
  const [given, counselled, referred] = FOLLOW_UP_FIELDS;
  const clinic = 'Fictional Clinic';
  // Every stored state of the three fields (yes, no, not answered; a clinic or none) and what is then missing.
  const states: [boolean | null, boolean | null, string | null, FollowUpField[]][] = [
    [true, true, clinic, []], [true, true, null, [referred]],
    [true, false, clinic, [counselled]], [true, false, null, [counselled, referred]],
    [true, null, clinic, [counselled]], [true, null, null, [counselled, referred]],
    [false, true, clinic, [given]], [false, true, null, [given, referred]],
    [false, false, clinic, [given, counselled]], [false, false, null, [given, counselled, referred]],
    [false, null, clinic, [given, counselled]], [false, null, null, [given, counselled, referred]],
    [null, true, clinic, [given]], [null, true, null, [given, referred]],
    [null, false, clinic, [given, counselled]], [null, false, null, [given, counselled, referred]],
    [null, null, clinic, [given, counselled]], [null, null, null, [given, counselled, referred]],
  ];
  const missingOf = (result: SensitiveTestFields['result'], [resultGivenInPerson, posttestCounselled, referredTo]:
    typeof states[number]) => followUpMissing({ result, resultGivenInPerson, posttestCounselled, referredTo });

  it('names the fields a reactive or positive result misses, in order (every combination)', () => {
    expect([given, counselled, referred]).toEqual(['resultGivenInPerson', 'posttestCounselled', 'referredTo']);
    for (const result of ['reactive', 'positive'] as const) {
      for (const state of states) expect([result, state, missingOf(result, state)]).toEqual([result, state, state[3]]);
    }
  });

  it('never asks one of any other result: invalid, not done, non-reactive, negative or a genotype', () => {
    const others = [...new Set(SENSITIVE_TESTS.flatMap((test) => resultsOf(test)))]
      .filter((result) => result !== 'reactive' && result !== 'positive').sort();
    expect(others).toEqual(['AA', 'AC', 'AS', 'CC', 'SC', 'SS', 'invalid', 'negative', 'non_reactive', 'not_done']);
    for (const result of others) for (const state of states) expect(missingOf(result, state)).toEqual([]);
  });

  it('answers it on every entry, derived from the stored row', () => {
    const answered = registrationSensitiveTests(ids.case, [
      row({ test: 'hiv', result: 'reactive', result_given_in_person: true, posttest_counselled: false }),
      row({ test: 'syphilis', result: 'reactive', result_given_in_person: true, posttest_counselled: true,
        referred_to: 'Fictional Clinic' }),
      row({ test: 'pregnancy', result: 'positive' }), row({ test: 'genotype', result: 'SS' })]);
    expect(answered?.tests.map((entry) => [entry.test, entry.followUpNeeded, entry.followUpMissing])).toEqual([
      ['hiv', true, ['posttestCounselled', 'referredTo']], ['syphilis', false, []],
      ['pregnancy', true, ['resultGivenInPerson', 'posttestCounselled', 'referredTo']], ['genotype', false, []]]);
  });

  it('is no part of what a save compares or of its digest', () => {
    const [bare] = normalizeSensitiveTests([{ test: 'syphilis', result: 'reactive' }]) as [SensitiveTestFields];
    expect(bare).not.toHaveProperty('followUpNeeded');
    expect(bare).not.toHaveProperty('followUpMissing');
    expect(sameSensitiveTest(row({ test: 'syphilis', result: 'reactive', consented: false, consent_method: null,
      consent_notice_version: null, tester_name: null, counsellor_name: null, tester_trained: false }), bare)).toBe(true);
    // The digest a build before these fields stores for this save, so a retry across the release still replays.
    expect(requestDigest('registration_sensitive_tests_save', { caseId: ids.case,
      tests: normalizeSensitiveTests([{ test: 'hiv', result: 'reactive' }]) }))
      .toBe('ef541e75daaea698ecf2b46ace7c2304413a219a97e0797c4b8c09fbd66478b4');
  });
});

describe('Sensitive tests service (0171)', () => {
  beforeEach(() => jest.clearAllMocks());

  it('reads null and the tests on at the facility, with one read audit row (ids only)', async () => {
    const query = jest.fn().mockResolvedValueOnce(female).mockResolvedValueOnce({ rows: [] })
      .mockResolvedValueOnce(enabled('genotype', 'hiv'));
    await expect(service(query).sensitive.read(ids.case, context))
      .resolves.toEqual({ sensitiveTests: null, offers: { sensitiveTests: ['hiv', 'genotype'] } });
    expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), context,
      'outreach.registration-sensitive-tests.read', ids.case);
  });

  it('reads the set in test order with the highest set version', async () => {
    const query = jest.fn().mockResolvedValueOnce(female)
      .mockResolvedValueOnce({ rows: [row({ test: 'genotype', result: 'SC', set_version: 3, version: 2 }),
        row({ test: 'hiv', result: 'reactive', result_given_in_person: true, posttest_counselled: true,
          referred_to: 'ART clinic' })] })
      .mockResolvedValueOnce(enabled('hiv', 'genotype'));
    const answer = await service(query).sensitive.read(ids.case, context);
    expect(answer.sensitiveTests).toMatchObject({ caseId: ids.case, version: 3,
      tests: [{ test: 'hiv', result: 'reactive', version: 1, referredTo: 'ART clinic' },
        { test: 'genotype', result: 'SC', version: 2 }] });
    expect(answer.sensitiveTests?.tests[0]).toEqual({ test: 'hiv', result: 'reactive', consented: true,
      consentMethod: 'self', guardianName: null, consentNoticeVersion: 'sensitive-notice-2026-12-17',
      hivPretestCounselled: true, repeatedAfterInvalid: false, resultGivenInPerson: true, posttestCounselled: true,
      referredTo: 'ART clinic', testerName: 'Counsellor Bisi', counsellorName: 'Counsellor Bisi', testerTrained: true,
      followUpNeeded: false, followUpMissing: [], version: 1, recordedAt: '2026-12-17T09:00:00.000Z',
      recordedByMembershipId: ids.membership, recordedByName: null, updatedAt: '2026-12-17T09:00:00.000Z',
      updatedByMembershipId: ids.membership, updatedByName: null });
  });

  it('answers 404 for a registration the session cannot see, without an audit row', async () => {
    await expect(service(jest.fn().mockResolvedValueOnce({ rows: [] })).sensitive.read(ids.case, context))
      .rejects.toMatchObject({ status: 404, code: 'OUTREACH_REGISTRATION_NOT_FOUND' });
    expect(audit.recordWithClient).not.toHaveBeenCalled();
  });

  it('records a first save (201): one row per test at set version 1, the actor, the digest and an audit row', async () => {
    const query = jest.fn().mockResolvedValueOnce(female).mockResolvedValueOnce({ rows: [] })
      .mockResolvedValueOnce(enabled('hiv', 'genotype'))
      .mockResolvedValueOnce({ rows: [row({ test: 'hiv', result: 'non_reactive', idempotency_key: key })] })
      .mockResolvedValueOnce({ rows: [row({ test: 'genotype', result: 'AS', idempotency_key: key })] });
    const { database, sensitive } = service(query);
    await expect(sensitive.save(ids.case, { tests: [genotype, hiv] }, undefined, key, context))
      .resolves.toMatchObject({ status: 201, sensitiveTests: { version: 1, tests: [{ test: 'hiv' }, { test: 'genotype' }] } });
    expect(database.withTransaction.mock.calls[0]?.[2]).toEqual({ isolationLevel: 'SERIALIZABLE' });
    expect(sqlOf(query)[1]).toContain('for update');
    const [sql, values] = query.mock.calls[3];
    expect(sql).toContain('insert into outreach.registration_sensitive_tests');
    expect(values).toEqual([ids.case, ids.facility, 'hiv', 'non_reactive', true, 'self', null,
      'sensitive-notice-2026-12-17', true, false, null, null, null, 'Counsellor Bisi', 'Counsellor Bisi', true, 1,
      ids.account, ids.membership, key, expect.stringMatching(/^[0-9a-f]{64}$/)]);
    expect(query.mock.calls[4][1].slice(2, 4)).toEqual(['genotype', 'AS']);
    expect(audit.recordWithClient).toHaveBeenCalledTimes(1);
    expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), context,
      'outreach.registration-sensitive-tests.recorded', ids.case);
  });

  it('refuses a test the owner switched off at the facility (409) before writing anything', async () => {
    const query = jest.fn().mockResolvedValueOnce(female).mockResolvedValueOnce({ rows: [] })
      .mockResolvedValueOnce(enabled('genotype'));
    await expect(service(query).sensitive.save(ids.case, { tests: [hiv, genotype] }, undefined, key, context))
      .rejects.toMatchObject({ status: 409, code: 'OUTREACH_SENSITIVE_TEST_OFF',
        problemOptions: { details: { test: 'hiv' } } });
    expect(sqlOf(query).some((sql) => sql.includes('insert into'))).toBe(false);
    expect(audit.recordWithClient).not.toHaveBeenCalled();
  });

  it('lets a stored result be withdrawn as not done after its test is switched off', async () => {
    const withdrawn = { test: 'hiv' as const, result: 'not_done' as const, consented: false, testerName: 'Counsellor Bisi' };
    const query = jest.fn().mockResolvedValueOnce(female)
      .mockResolvedValueOnce({ rows: [row({ test: 'hiv', result: 'non_reactive' })] })
      .mockResolvedValueOnce(enabled())
      .mockResolvedValueOnce({ rows: [row({ test: 'hiv', result: 'not_done', consented: false, consent_method: null,
        consent_notice_version: null, version: 2, set_version: 2 })] });
    await expect(service(query).sensitive.save(ids.case, { tests: [withdrawn] }, 1, key, context))
      .resolves.toMatchObject({ status: 200, sensitiveTests: { version: 2, tests: [{ result: 'not_done' }] } });
    const [sql, values] = query.mock.calls[3];
    expect(sql).toContain('version=version+1');
    expect(values.slice(13)).toEqual([null, false, 2, ids.account, ids.membership, key, expect.any(String), 1]);
  });

  it('skips an unchanged stored result of a switched-off test and still saves the others in the body', async () => {
    const stored = [row({ test: 'hiv', result: 'non_reactive' }), row({ test: 'genotype', result: 'AS' })];
    const query = jest.fn().mockResolvedValueOnce(female).mockResolvedValueOnce({ rows: stored })
      .mockResolvedValueOnce(enabled('genotype'))
      .mockResolvedValueOnce({ rows: [row({ test: 'genotype', result: 'SS', version: 2, set_version: 2 })] });
    await expect(service(query).sensitive.save(ids.case, { tests: [hiv, { ...genotype, result: 'SS' }] }, 1, key,
      context)).resolves.toMatchObject({ status: 200, sensitiveTests: { version: 2,
      tests: [{ test: 'hiv', result: 'non_reactive', version: 1 }, { test: 'genotype', result: 'SS', version: 2 }] } });
    expect(query).toHaveBeenCalledTimes(4);
    expect(query.mock.calls[3][1].slice(0, 3)).toEqual([ids.case, 'genotype', 'SS']);
  });

  it('still refuses a changed result of a switched-off test', async () => {
    const query = jest.fn().mockResolvedValueOnce(female)
      .mockResolvedValueOnce({ rows: [row({ test: 'hiv', result: 'non_reactive' })] })
      .mockResolvedValueOnce(enabled('genotype'));
    await expect(service(query).sensitive.save(ids.case, { tests: [{ ...hiv, result: 'reactive',
      resultGivenInPerson: true, posttestCounselled: true, referredTo: 'ART clinic' }] }, 1, key, context))
      .rejects.toMatchObject({ status: 409, code: 'OUTREACH_SENSITIVE_TEST_OFF' });
    expect(sqlOf(query).some((sql) => sql.includes('update outreach'))).toBe(false);
  });

  it('refuses a pregnancy test only for a registration recorded as male', async () => {
    const pregnancy = { test: 'pregnancy' as const, result: 'negative' as const, ...consent, testerName: 'Nurse Ama' };
    const query = jest.fn().mockResolvedValueOnce({ rows: [{ sex: 'male' }] }).mockResolvedValueOnce({ rows: [] })
      .mockResolvedValueOnce(enabled('pregnancy'));
    await expect(service(query).sensitive.save(ids.case, { tests: [pregnancy] }, undefined, key, context))
      .rejects.toMatchObject({ status: 422, code: 'OUTREACH_PREGNANCY_TEST_NOT_APPLICABLE',
        message: 'A pregnancy test is not recorded for a person registered as male.' });
    // A registration's sex defaults to unknown and never changes (0116): unknown and other are allowed.
    for (const sex of ['unknown', 'other', 'female']) {
      const allowed = jest.fn().mockResolvedValueOnce({ rows: [{ sex }] }).mockResolvedValueOnce({ rows: [] })
        .mockResolvedValueOnce(enabled('pregnancy'))
        .mockResolvedValueOnce({ rows: [row({ test: 'pregnancy', result: 'negative', hiv_pretest_counselled: null })] });
      await expect(service(allowed).sensitive.save(ids.case, { tests: [pregnancy] }, undefined, key, context))
        .resolves.toMatchObject({ status: 201 });
    }
  });

  it('saves a result with nothing but its test and result (no tester, no consent tick, no follow-up)', async () => {
    const bare = { test: 'hiv' as const, result: 'reactive' as const };
    const query = jest.fn().mockResolvedValueOnce(female).mockResolvedValueOnce({ rows: [] })
      .mockResolvedValueOnce(enabled('hiv'))
      .mockResolvedValueOnce({ rows: [row({ test: 'hiv', result: 'reactive', consented: false, consent_method: null,
        consent_notice_version: null, hiv_pretest_counselled: null, tester_name: null, counsellor_name: null,
        tester_trained: false })] });
    await expect(service(query).sensitive.save(ids.case, { tests: [bare] }, undefined, key, context))
      .resolves.toMatchObject({ status: 201, sensitiveTests: { tests: [{ test: 'hiv', testerName: null,
        consented: false, followUpNeeded: true,
        followUpMissing: ['resultGivenInPerson', 'posttestCounselled', 'referredTo'] }] } });
    expect(query.mock.calls[3][1].slice(0, 5)).toEqual([ids.case, ids.facility, 'hiv', 'reactive', false]);
  });

  it('leaves an unchanged test alone and writes the changed one at the next set version', async () => {
    const stored = [row({ test: 'hiv', result: 'non_reactive' }), row({ test: 'genotype', result: 'AS', set_version: 2,
      version: 2 })];
    const query = jest.fn().mockResolvedValueOnce(female).mockResolvedValueOnce({ rows: stored })
      .mockResolvedValueOnce(enabled('hiv', 'genotype'))
      .mockResolvedValueOnce({ rows: [row({ test: 'genotype', result: 'SS', version: 3, set_version: 3 })] });
    await expect(service(query).sensitive.save(ids.case, { tests: [hiv, { ...genotype, result: 'SS' }] }, 2, key, context))
      .resolves.toMatchObject({ status: 200, sensitiveTests: { version: 3,
        tests: [{ test: 'hiv', version: 1 }, { test: 'genotype', result: 'SS', version: 3 }] } });
    expect(query).toHaveBeenCalledTimes(4);
    expect(query.mock.calls[3][1].slice(0, 3)).toEqual([ids.case, 'genotype', 'SS']);
  });

  it('replays the same key and body, and refuses the key with another body', async () => {
    const first = jest.fn().mockResolvedValueOnce(female).mockResolvedValueOnce({ rows: [] })
      .mockResolvedValueOnce(enabled('hiv')).mockImplementationOnce(async (_sql: string, values: unknown[]) =>
        ({ rows: [row({ test: 'hiv', result: 'non_reactive', idempotency_key: key, request_sha256: values[20] as string })] }));
    const saved = await service(first).sensitive.save(ids.case, { tests: [hiv] }, undefined, key, context);
    const digest = first.mock.calls[3][1][20] as string;
    const stored = row({ test: 'hiv', result: 'non_reactive', idempotency_key: key, request_sha256: digest });
    const replay = jest.fn().mockResolvedValueOnce(female).mockResolvedValueOnce({ rows: [stored] });
    await expect(service(replay).sensitive.save(ids.case, { tests: [hiv] }, undefined, key, context))
      .resolves.toEqual({ status: 200, sensitiveTests: saved.sensitiveTests });
    expect(replay).toHaveBeenCalledTimes(2);
    const conflict = jest.fn().mockResolvedValueOnce(female).mockResolvedValueOnce({ rows: [stored] });
    await expect(service(conflict).sensitive.save(ids.case, { tests: [{ ...hiv, result: 'reactive',
      resultGivenInPerson: true, posttestCounselled: true, referredTo: 'ART clinic' }] }, 1, key, context))
      .rejects.toMatchObject({ status: 409, code: 'IDEMPOTENCY_CONFLICT' });
  });

  it('refuses a save without If-Match once results exist, a stale version, and If-Match before any', async () => {
    const stored = { rows: [row({ test: 'hiv', result: 'non_reactive', set_version: 2 })] };
    const exists = jest.fn().mockResolvedValueOnce(female).mockResolvedValueOnce(stored);
    await expect(service(exists).sensitive.save(ids.case, { tests: [hiv] }, undefined, key, context))
      .rejects.toMatchObject({ status: 409, code: 'OUTREACH_SENSITIVE_TESTS_EXIST' });
    const stale = jest.fn().mockResolvedValueOnce(female).mockResolvedValueOnce(stored);
    await expect(service(stale).sensitive.save(ids.case, { tests: [hiv] }, 1, key, context))
      .rejects.toMatchObject({ status: 412, code: 'VERSION_CONFLICT' });
    const none = jest.fn().mockResolvedValueOnce(female).mockResolvedValueOnce({ rows: [] });
    await expect(service(none).sensitive.save(ids.case, { tests: [hiv] }, 1, key, context))
      .rejects.toMatchObject({ status: 412, code: 'VERSION_CONFLICT' });
  });

  it('refuses an incomplete entry before the database', async () => {
    const { database, sensitive } = service(jest.fn());
    await expect(sensitive.save(ids.case, { tests: [{ ...genotype, hivPretestCounselled: true }] }, undefined, key,
      context))
      .rejects.toMatchObject({ status: 422, code: 'OUTREACH_SENSITIVE_TEST_INCOMPLETE' });
    expect(database.withTransaction).not.toHaveBeenCalled();
  });

  it('answers the database refusals without a result in them', async () => {
    for (const [error, status, code] of [
      [{ code: '55000', message: 'OUTREACH_REGISTRATION_REDACTED' }, 409, 'OUTREACH_REGISTRATION_REDACTED'],
      [{ code: '23514', message: 'OUTREACH_REGISTRATION_NOT_FOUND' }, 404, 'OUTREACH_REGISTRATION_NOT_FOUND'],
      [{ code: '55000', message: 'OUTREACH_SENSITIVE_TEST_OFF', detail: 'hiv' }, 409, 'OUTREACH_SENSITIVE_TEST_OFF'],
      [{ code: '23514', message: 'OUTREACH_PREGNANCY_TEST_NOT_APPLICABLE' }, 422, 'OUTREACH_PREGNANCY_TEST_NOT_APPLICABLE'],
      [{ code: '23514', message: 'OUTREACH_SENSITIVE_TESTS_VERSION_INVALID' }, 412, 'VERSION_CONFLICT'],
      [{ code: '23514', message: 'new row violates check constraint',
        constraint: 'registration_sensitive_tests_hiv_counselling_ck' }, 422, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE'],
      [{ code: '55000', message: 'OUTREACH_ORGANISER_SUSPENDED' }, 423, 'OUTREACH_ORGANISER_SUSPENDED'],
      [{ code: '23505', message: 'duplicate key value' }, 409, 'OUTREACH_SENSITIVE_TESTS_EXIST'],
    ] as const) {
      const query = jest.fn().mockResolvedValueOnce(female).mockResolvedValueOnce({ rows: [] })
        .mockResolvedValueOnce(enabled('hiv')).mockRejectedValueOnce(Object.assign(new Error(error.message), error));
      const refusal = await service(query).sensitive.save(ids.case, { tests: [hiv] }, undefined, key, context)
        .catch((caught: unknown) => caught);
      expect(refusal).toMatchObject({ status, code });
      expect(String((refusal as Error).message)).not.toMatch(/non_reactive|reactive|positive/i);
    }
    expect(sensitiveTestsRefusal({ code: '23514', message: 'x', constraint: 'registration_screenings_x' })).toBeUndefined();
    for (const [constraint, field] of [['registration_sensitive_tests_counsellor_name_check', 'counsellorName'],
      ['registration_sensitive_tests_tester_name_check', 'testerName'],
      ['registration_sensitive_tests_hiv_counselling_ck', 'hivPretestCounselled']] as const) {
      expect(sensitiveTestsRefusal({ code: '23514', message: 'x', constraint })).toMatchObject({ status: 422,
        code: 'OUTREACH_SENSITIVE_TEST_INCOMPLETE', problemOptions: { details: { field } } });
    }
  });
});

describe('Recorded by (0224)', () => {
  const former = '123e4567-e89b-42d3-a456-426614174009';
  const stored = () => [
    row({ test: 'hiv', result: 'reactive', version: 2, set_version: 2, recorded_by_membership_id: former,
      updated_at: new Date('2026-12-17T10:00:00.000Z') }),
    row({ test: 'genotype', result: 'AS', recorded_by_membership_id: former, updated_by_membership_id: former })];
  const people = (...rows: [string, string][]) => jest.fn(async (sql: string, _values: unknown[]) => ({
    rows: sql.includes('sensitive_test_people')
      ? rows.map(([membership_id, display_name]) => ({ membership_id, display_name })) : [] }));
  const readQuery = () => jest.fn().mockResolvedValueOnce(female).mockResolvedValueOnce({ rows: stored() })
    .mockResolvedValueOnce(enabled('hiv', 'genotype'));
  const firstSaveQuery = () => jest.fn().mockResolvedValueOnce(female).mockResolvedValueOnce({ rows: [] })
    .mockResolvedValueOnce(enabled('hiv')).mockResolvedValueOnce({ rows: [row({ test: 'hiv', result: 'non_reactive' })] });
  const namesOf = (tests: readonly { recordedByName: string | null; updatedByName: string | null }[] | undefined) =>
    tests?.map((entry) => [entry.recordedByName, entry.updatedByName]);
  let warned: jest.SpyInstance;
  beforeEach(() => {
    jest.clearAllMocks();
    warned = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
  });
  afterEach(() => { warned.mockRestore(); jest.useRealTimers(); });

  it('names who first recorded and who last changed each result, someone who has left included', async () => {
    const names = people([former, 'Ebun Former'], [ids.membership, 'Bayo Nurse']);
    const { database, sensitive } = service(readQuery(), names);
    const answer = await sensitive.read(ids.case, context);
    expect(answer.sensitiveTests?.tests.map((entry) => [entry.test, entry.recordedByMembershipId, entry.recordedByName,
      entry.recordedAt, entry.updatedByMembershipId, entry.updatedByName, entry.updatedAt])).toEqual([
      ['hiv', former, 'Ebun Former', '2026-12-17T09:00:00.000Z', ids.membership, 'Bayo Nurse', '2026-12-17T10:00:00.000Z'],
      ['genotype', former, 'Ebun Former', '2026-12-17T09:00:00.000Z', former, 'Ebun Former', '2026-12-17T09:00:00.000Z']]);
    expect(answer.offers).toEqual({ sensitiveTests: ['hiv', 'genotype'] });
    // Its own transaction in the caller's context, bounded, asking about this registration only.
    expect(database.withTransaction.mock.calls.map((call) => call[0])).toEqual([context, context]);
    expect(names.mock.calls).toEqual([[`set local statement_timeout=${RECORDED_BY_READ_BUDGET_MS}`],
      ['select membership_id,display_name from outreach.sensitive_test_people($1)', [ids.case]]]);
    expect(warned).not.toHaveBeenCalled();
  });

  it('leaves a name it cannot find null', async () => {
    const answer = await service(readQuery(), people([ids.membership, 'Bayo Nurse'])).sensitive.read(ids.case, context);
    expect(namesOf(answer.sensitiveTests?.tests)).toEqual([[null, 'Bayo Nurse'], [null, null]]);
  });

  it('asks for no name when there is no result', async () => {
    const { database, sensitive } = service(jest.fn().mockResolvedValueOnce(female).mockResolvedValueOnce({ rows: [] })
      .mockResolvedValueOnce(enabled('hiv')));
    await sensitive.read(ids.case, context);
    expect(database.withTransaction).toHaveBeenCalledTimes(1);
  });

  it('answers a save with the names, read once the save has committed; a replay too', async () => {
    const names = people([ids.membership, 'Bayo Nurse']);
    const query = firstSaveQuery();
    const { database, sensitive } = service(query, names);
    const saved = await sensitive.save(ids.case, { tests: [hiv] }, undefined, key, context);
    expect(saved.status).toBe(201);
    expect(namesOf(saved.sensitiveTests.tests)).toEqual([['Bayo Nurse', 'Bayo Nurse']]);
    expect(sqlOf(query).some((sql) => sql.includes('sensitive_test_people'))).toBe(false);
    // The save alone is serializable: the names add nothing for another save to conflict with.
    expect(database.withTransaction.mock.calls.map((call) => call[2])).toEqual([{ isolationLevel: 'SERIALIZABLE' }, undefined]);
    const replayed = row({ test: 'hiv', result: 'non_reactive', idempotency_key: key,
      request_sha256: query.mock.calls[3][1][20] as string });
    const again = await service(jest.fn().mockResolvedValueOnce(female).mockResolvedValueOnce({ rows: [replayed] }), names)
      .sensitive.save(ids.case, { tests: [hiv] }, undefined, key, context);
    expect(again.status).toBe(200);
    expect(namesOf(again.sensitiveTests.tests)).toEqual([['Bayo Nurse', 'Bayo Nurse']]);
  });

  it('answers a read and a written save without names when they cannot be read, and logs no person and no test', async () => {
    // 42883 is a database without 0224, after a rollback.
    const failure = () => jest.fn().mockResolvedValueOnce({ rows: [] }).mockRejectedValueOnce(Object.assign(
      new Error('function outreach.sensitive_test_people(uuid) does not exist (hiv, reactive, Ebun Former)'), { code: '42883' }));
    const answer = await service(readQuery(), failure()).sensitive.read(ids.case, context);
    expect(namesOf(answer.sensitiveTests?.tests)).toEqual([[null, null], [null, null]]);
    const saved = await service(firstSaveQuery(), failure()).sensitive.save(ids.case, { tests: [hiv] }, undefined, key, context);
    expect(saved).toMatchObject({ status: 201, sensitiveTests: { version: 1, tests: [{ test: 'hiv', result: 'non_reactive' }] } });
    expect(namesOf(saved.sensitiveTests.tests)).toEqual([[null, null]]);
    expect(warned.mock.calls).toEqual(Array(2).fill([{ event: 'outreach.recorded-by.people.unavailable',
      correlationId: context.correlationId, code: '42883', exceptionType: 'Error' }]));
  });

  it('never keeps a written save waiting: past the budget it is answered without names', async () => {
    jest.useFakeTimers({ doNotFake: ['setImmediate', 'nextTick'] });
    const never = jest.fn(() => new Promise(() => undefined));
    const saving = service(firstSaveQuery(), never).sensitive.save(ids.case, { tests: [hiv] }, undefined, key, context);
    await new Promise((resolve) => { setImmediate(resolve); });
    expect(never).toHaveBeenCalledTimes(1);
    jest.advanceTimersByTime(RECORDED_BY_READ_BUDGET_MS);
    await expect(saving).resolves.toMatchObject({ status: 201, sensitiveTests: { tests: [{ recordedByName: null }] } });
    expect(warned.mock.calls[0]?.[0]).toMatchObject({ exceptionType: 'ReadBudgetExceeded' });
  });

  it('asks for no name after a save that was refused', async () => {
    const { database, sensitive } = service(jest.fn().mockResolvedValueOnce(female)
      .mockResolvedValueOnce({ rows: [row({ test: 'hiv', result: 'non_reactive' })] }));
    await expect(sensitive.save(ids.case, { tests: [hiv] }, undefined, key, context))
      .rejects.toMatchObject({ status: 409, code: 'OUTREACH_SENSITIVE_TESTS_EXIST' });
    expect(database.withTransaction).toHaveBeenCalledTimes(1);
  });
});

describe('A screening save never touches the sensitive results', () => {
  it('names no sensitive table in any statement it runs', async () => {
    const query = jest.fn().mockResolvedValueOnce({ rows: [{ id: ids.case }] }).mockResolvedValueOnce({ rows: [] })
      .mockResolvedValueOnce({ rows: [{ registration_case_id: ids.case, version: 1, medicines_given: [],
        recorded_at: new Date(), updated_at: new Date() }] });
    const database = { withTransaction: jest.fn(async (_c: unknown, operation: (client: unknown) => unknown) =>
      operation({ query })) };
    const outreach = new OutreachService(database as never, audit as never, {} as never);
    await outreach.saveScreening(ids.case, { pulseBpm: 72 }, undefined, key, context);
    expect(sqlOf(query).some((sql) => sql.includes('sensitive'))).toBe(false);
  });
});

describe('SaveRegistrationSensitiveTestsDto', () => {
  const check = async (value: Record<string, unknown>) => (await validate(
    plainToInstance(SaveRegistrationSensitiveTestsDto, value), { whitelist: true, forbidNonWhitelisted: true }))
    .map((error) => error.property).sort();

  it('accepts a set of entries', async () => {
    expect(await check({ tests: [hiv, genotype, { test: 'syphilis', result: 'not_done', consented: false,
      testerName: 'Nurse Ama' }] })).toEqual([]);
  });

  it('refuses an empty set, more than seven entries, unknown tests, results and fields', async () => {
    expect(await check({ tests: [] })).toEqual(['tests']);
    expect(await check({ tests: Array.from({ length: 8 }, () => hiv) })).toEqual(['tests']);
    expect(await check({ tests: [{ ...hiv, test: 'aids' }] })).toEqual(['tests']);
    expect(await check({ tests: [{ ...hiv, result: 'maybe' }] })).toEqual(['tests']);
    expect(await check({ tests: [{ ...hiv, diagnosis: 'HIV' }] })).toEqual(['tests']);
    // Derived on read, like version and recordedAt: never taken from a body.
    expect(await check({ tests: [{ ...hiv, followUpNeeded: false }] })).toEqual(['tests']);
    expect(await check({ tests: [{ ...hiv, followUpMissing: [] }] })).toEqual(['tests']);
    for (const field of ['recordedByMembershipId', 'recordedByName', 'updatedByMembershipId', 'updatedByName']) {
      expect([field, await check({ tests: [{ ...hiv, [field]: ids.membership }] })]).toEqual([field, ['tests']]);
    }
    expect(await check({ tests: [{ ...hiv, testerName: 'x'.repeat(101) }] })).toEqual(['tests']);
    expect(await check({ tests: [{ ...hiv, counsellorName: 'x'.repeat(101) }] })).toEqual(['tests']);
    expect(await check({ tests: [{ ...hiv, counsellorName: 7 }] })).toEqual(['tests']);
    expect(await check({ tests: [{ ...hiv, testerTrained: 'yes' }] })).toEqual(['tests']);
    expect(await check({ tests: [{ ...hiv, consentNoticeVersion: 'Notice 1' }] })).toEqual(['tests']);
    expect(await check({ tests: [{ ...hiv, consented: 'yes' }] })).toEqual(['tests']);
    expect(await check({ tests: hiv })).toEqual(['tests']);
  });
});

describe('The sensitive test routes', () => {
  const request = (headers: Record<string, string>) => ({ header: (name: string) => headers[name],
    actor: context.actor, facilityId: ids.facility, correlationId: context.correlationId } as unknown as HidRequest);
  const routed = expect.objectContaining({ facilityId: ids.facility, membershipId: ids.membership });
  const response = () => ({ status: jest.fn(), setHeader: jest.fn() });

  it('reads with the ETag of the set and no-store, and none without results', async () => {
    const offers = { sensitiveTests: ['hiv'] };
    const sensitive = { read: jest.fn().mockResolvedValueOnce({ sensitiveTests: { caseId: ids.case, version: 2, tests: [] },
      offers }).mockResolvedValueOnce({ sensitiveTests: null, offers }) };
    const controller = new SensitiveTestsController(sensitive as never);
    const first = response();
    await expect(controller.read(ids.case, request({}), first as never)).resolves.toMatchObject({ offers });
    expect(first.setHeader).toHaveBeenCalledWith('ETag', '"2"');
    expect(first.setHeader).toHaveBeenCalledWith('Cache-Control', 'no-store');
    const second = response();
    await controller.read(ids.case, request({}), second as never);
    expect(second.setHeader).not.toHaveBeenCalledWith('ETag', expect.anything());
  });

  it('saves with the Idempotency-Key and If-Match, answering the status and ETag', async () => {
    const sensitive = { save: jest.fn(async () => ({ status: 201, sensitiveTests: { version: 1 } })) };
    const controller = new SensitiveTestsController(sensitive as never);
    const answer = response();
    const body = { tests: [hiv] };
    await expect(controller.save(ids.case, body, request({ 'idempotency-key': key }), answer as never))
      .resolves.toEqual({ sensitiveTests: { version: 1 } });
    expect(sensitive.save).toHaveBeenCalledWith(ids.case, body, undefined, key, routed);
    expect(answer.status).toHaveBeenCalledWith(201);
    expect(answer.setHeader).toHaveBeenCalledWith('ETag', '"1"');
    await controller.save(ids.case, body, request({ 'idempotency-key': key, 'if-match': '"1"' }), response() as never);
    expect(sensitive.save).toHaveBeenLastCalledWith(ids.case, body, 1, key, routed);
    await expect(controller.save(ids.case, body, request({}), response() as never))
      .rejects.toMatchObject({ code: 'IDEMPOTENCY_KEY_REQUIRED' });
  });

  it('requires the sensitive-test permissions, never the registration ones', () => {
    const metadata = (name: 'read' | 'save') => Reflect.getMetadataKeys(SensitiveTestsController.prototype[name])
      .map((metadataKey) => Reflect.getMetadata(metadataKey, SensitiveTestsController.prototype[name]))
      .find((value) => Array.isArray(value) && String(value[0]).startsWith('outreach.'));
    expect(metadata('read')).toEqual(['outreach.sensitive-test.read']);
    expect(metadata('save')).toEqual(['outreach.sensitive-test.write']);
  });
});
