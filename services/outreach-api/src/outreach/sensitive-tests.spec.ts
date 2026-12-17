import 'reflect-metadata';
import { plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import type { DataAccessContext, HidRequest } from '../common/request-context';
import { SaveRegistrationSensitiveTestsDto } from './dto/registration-sensitive-tests.dto';
import { OutreachService } from './outreach.service';
import { assertSensitiveTestComplete, normalizeSensitiveTests, sensitiveTestsRefusal,
  type SensitiveTestFields, type SensitiveTestRow } from './registration-sensitive-tests';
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
    idempotency_key: 'another-key-000000001', request_sha256: 'f'.repeat(64), ...entry };
}

const audit = { recordWithClient: jest.fn() };
function service(query: jest.Mock) {
  const database = { withTransaction: jest.fn(async (_context: unknown, operation: (client: unknown) => unknown,
    _options?: unknown) => operation({ query })) };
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
    [{ result: 'positive' as const }, 'OUTREACH_SENSITIVE_TEST_RESULT_INVALID'],
    [{ test: 'genotype' as const, result: 'reactive' as const, hivPretestCounselled: null }, 'OUTREACH_SENSITIVE_TEST_RESULT_INVALID'],
    [{ test: 'pregnancy' as const, result: 'non_reactive' as const, hivPretestCounselled: null }, 'OUTREACH_SENSITIVE_TEST_RESULT_INVALID'],
    [{ consented: false, consentMethod: null, consentNoticeVersion: null }, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE'],
    [{ consentMethod: null }, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE'],
    [{ consentNoticeVersion: null }, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE'],
    [{ consentMethod: 'guardian' as const }, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE'],
    [{ guardianName: 'Mama Ada' }, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE'],
    [{ hivPretestCounselled: false }, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE'],
    [{ hivPretestCounselled: null }, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE'],
    [{ test: 'hbsag' as const }, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE'],
    [{ result: 'reactive' as const }, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE'],
    [{ result: 'reactive' as const, resultGivenInPerson: true, posttestCounselled: true }, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE'],
    [{ test: 'pregnancy' as const, result: 'positive' as const, hivPretestCounselled: null }, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE'],
    [{ testerName: '' }, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE'],
    [{ result: 'not_done' as const, consented: false }, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE'],
    [{ counsellorName: null }, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE'],
    [{ testerTrained: false }, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE'],
  ])('refuses %j with 422 %s', (overrides, code) => {
    expect(() => assertSensitiveTestComplete(entry(overrides))).toThrow(expect.objectContaining({ status: 422, code }));
  });

  // The clinical lead's blocking condition (17 December 2026): who did the test and the counselling, trained to.
  it.each(['hiv', 'syphilis', 'hbsag', 'anti_hcv'] as const)('refuses a %s result without who tested and counselled, or without the trained tick', (test) => {
    const base = { test, hivPretestCounselled: test === 'hiv' ? true : null } as const;
    for (const [overrides, field] of [
      [{ counsellorName: null }, 'counsellorName'],
      [{ counsellorName: null, testerTrained: false }, 'counsellorName'],
      [{ testerTrained: false }, 'testerTrained'],
    ] as const) {
      for (const result of ['non_reactive', 'reactive', 'invalid'] as const) {
        expect(() => assertSensitiveTestComplete(entry({ ...base, ...overrides, result, resultGivenInPerson: true,
          posttestCounselled: true, referredTo: 'ART clinic' }))).toThrow(expect.objectContaining({ status: 422,
          code: 'OUTREACH_SENSITIVE_TEST_INCOMPLETE', problemOptions: { details: { test, field } } }));
      }
    }
    expect(() => assertSensitiveTestComplete(entry({ ...base, result: 'not_done', consented: false,
      consentMethod: null, consentNoticeVersion: null, hivPretestCounselled: null, counsellorName: null,
      testerTrained: false }))).not.toThrow();
  });

  it('says why in plain words: a trained HTS provider for HIV, trained to test and counsel for the others', () => {
    expect(() => assertSensitiveTestComplete(entry({ testerTrained: false })))
      .toThrow('Tick that the person who did the HIV test and the counselling is a trained HTS provider. Without '
        + 'the tick the result cannot be saved.');
    expect(() => assertSensitiveTestComplete(entry({ test: 'syphilis', hivPretestCounselled: null,
      testerTrained: false }))).toThrow('Tick that the person who did the syphilis test and the counselling is '
      + 'trained to test and counsel for it. Without the tick the result cannot be saved.');
    expect(() => assertSensitiveTestComplete(entry({ test: 'anti_hcv', hivPretestCounselled: null,
      counsellorName: null }))).toThrow('Enter who did the hepatitis C test and the counselling.');
  });

  it.each(['anti_hav_igm', 'pregnancy', 'genotype'] as const)(
    'does not ask who counselled for a %s result', (test) => {
      const result = test === 'pregnancy' ? 'negative' : test === 'genotype' ? 'AA' : 'non_reactive';
      expect(() => assertSensitiveTestComplete(entry({ test, result, hivPretestCounselled: null, counsellorName: null,
        testerTrained: false }))).not.toThrow();
    });

  it('names the test and the missing field in every incomplete refusal', () => {
    for (const [overrides, field] of [
      [{ testerName: '' }, 'testerName'],
      [{ consented: false, consentMethod: null, consentNoticeVersion: null }, 'consented'],
      [{ consentMethod: null }, 'consentMethod'],
      [{ consentNoticeVersion: null }, 'consentNoticeVersion'],
      [{ consentMethod: 'guardian' as const }, 'guardianName'],
      [{ hivPretestCounselled: false }, 'hivPretestCounselled'],
      [{ result: 'reactive' as const }, 'resultGivenInPerson'],
      [{ result: 'reactive' as const, resultGivenInPerson: true }, 'posttestCounselled'],
      [{ result: 'reactive' as const, resultGivenInPerson: true, posttestCounselled: true }, 'referredTo'],
      [{ result: 'positive' as const }, 'result'],
    ] as const) {
      expect(() => assertSensitiveTestComplete(entry(overrides)))
        .toThrow(expect.objectContaining({ problemOptions: { details: { test: 'hiv', field } } }));
    }
  });

  it('trims who tested and counselled, keeps it apart from the tester, and defaults the tick to false', () => {
    expect(normalizeSensitiveTests([{ ...hiv, testerName: 'Nurse Ama' }])[0])
      .toMatchObject({ testerName: 'Nurse Ama', counsellorName: 'Counsellor Bisi', testerTrained: true });
    expect(normalizeSensitiveTests([{ test: 'genotype', result: 'AA', ...consent, testerName: 'Nurse Ama',
      counsellorName: '   ' }])[0]).toMatchObject({ counsellorName: null, testerTrained: false });
  });

  it.each([
    [{ result: 'not_done' as const, consented: false, consentMethod: null, consentNoticeVersion: null,
      hivPretestCounselled: null }],
    [{ consentMethod: 'guardian' as const, guardianName: 'Mama Ada' }],
    [{ result: 'reactive' as const, resultGivenInPerson: true, posttestCounselled: true, referredTo: 'ART clinic' }],
    [{ test: 'genotype' as const, result: 'SS' as const, hivPretestCounselled: null }],
    [{ test: 'pregnancy' as const, result: 'positive' as const, hivPretestCounselled: null, resultGivenInPerson: true,
      posttestCounselled: true, referredTo: 'Antenatal clinic' }],
    [{ test: 'anti_hav_igm' as const, result: 'invalid' as const, hivPretestCounselled: null, repeatedAfterInvalid: true }],
  ])('takes %j', (overrides) => {
    expect(() => assertSensitiveTestComplete(entry(overrides))).not.toThrow();
  });

  it('never names a result in a refusal', () => {
    try { assertSensitiveTestComplete(entry({ result: 'reactive' })); } catch (error) {
      expect(String((error as Error).message)).not.toMatch(/reactive|positive|negative/i);
    }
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
      version: 1, recordedAt: '2026-12-17T09:00:00.000Z',
      recordedByMembershipId: ids.membership, updatedAt: '2026-12-17T09:00:00.000Z' });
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

  it('refuses a pregnancy test for a registration not recorded as female', async () => {
    const pregnancy = { test: 'pregnancy' as const, result: 'negative' as const, ...consent, testerName: 'Nurse Ama' };
    const query = jest.fn().mockResolvedValueOnce({ rows: [{ sex: 'male' }] }).mockResolvedValueOnce({ rows: [] })
      .mockResolvedValueOnce(enabled('pregnancy'));
    await expect(service(query).sensitive.save(ids.case, { tests: [pregnancy] }, undefined, key, context))
      .rejects.toMatchObject({ status: 422, code: 'OUTREACH_PREGNANCY_TEST_NOT_APPLICABLE' });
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
    await expect(sensitive.save(ids.case, { tests: [{ ...hiv, hivPretestCounselled: false }] }, undefined, key, context))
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
        constraint: 'registration_sensitive_tests_follow_up_ck' }, 422, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE'],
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
    for (const [constraint, field] of [['registration_sensitive_tests_counsellor_ck', 'counsellorName'],
      ['registration_sensitive_tests_trained_ck', 'testerTrained'],
      ['registration_sensitive_tests_counsellor_name_check', 'counsellorName']] as const) {
      expect(sensitiveTestsRefusal({ code: '23514', message: 'x', constraint })).toMatchObject({ status: 422,
        code: 'OUTREACH_SENSITIVE_TEST_INCOMPLETE', problemOptions: { details: { field } } });
    }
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
