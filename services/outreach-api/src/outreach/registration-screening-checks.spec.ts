import { plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import { requestDigest } from '../common/idempotency';
import type { DataAccessContext } from '../common/request-context';
import { SaveRegistrationScreeningDto } from './dto/registration-screening.dto';
import { OutreachService } from './outreach.service';
import { assertScreeningPlausible, givenChecks, mergeScreening, normalizeScreening, screeningDigestPayload,
  screeningRefusal, type ScreeningRow } from './registration-screening';

// 0170's routine checks. Synthetic identifiers and values only.
const ids = {
  facility: '123e4567-e89b-42d3-a456-426614174001',
  account: '123e4567-e89b-42d3-a456-426614174002',
  membership: '123e4567-e89b-42d3-a456-426614174003',
  case: '123e4567-e89b-42d3-a456-426614174004',
};
function contextWith(permissions: string[]): DataAccessContext {
  return { correlationId: 'correlation-12345678', facilityId: ids.facility, membershipId: ids.membership,
    purposeOfUse: 'direct-care', actor: { id: 'staff:test', subject: 'staff:test', accountId: ids.account,
      authenticationMethod: 'local', roles: ['nurse'], permissions, facilityIds: [ids.facility], facilities: [],
      facility: { id: ids.facility, membershipId: ids.membership, organizationId: ids.facility, name: 'Test',
        roles: ['nurse'], permissions, isPrimary: true } } };
}
const context = contextWith(['outreach.registration.read', 'outreach.registration.write']);
const key = 'screening-key-00000002';
const oldBody = { bpSystolic: 128, bpDiastolic: 84, pulseBpm: 72, temperatureC: 36.8, weightKg: 70.5,
  glucoseValue: 5.6, glucoseUnit: 'mmol/L' as const, glucoseTiming: 'fasting' as const, malariaRdt: 'negative' as const,
  mainComplaint: '  Headache  for two days ', medicinesGiven: [{ name: 'Paracetamol', dose: '500 mg twice daily' }],
  referred: true, referredTo: 'General hospital' };
/** oldBody's digest as outreach-api computed it before 0170 (recorded from f38f5dbc). */
const DIGEST_BEFORE_0170 = 'f7d49e1c4ebdbea50ceebf57a7d3d5b648e1d37203c3c3a727eb3a298e6c9811';

function storedRow(overrides: Partial<ScreeningRow> = {}): ScreeningRow {
  return { registration_case_id: ids.case, bp_systolic: null, bp_diastolic: null, pulse_bpm: 70, temperature_c: null,
    weight_kg: null, height_cm: null, glucose_value: null, glucose_unit: null, glucose_timing: null, malaria_rdt: null,
    hearing_left: null, hearing_right: null, main_complaint: null, seen_by_clinician: null, clinician_name: null,
    outcome: null, medicines_given: [], referred: null, referred_to: null, respiratory_rate: 18, spo2_percent: 97,
    haemoglobin_g_dl: '12.4', haemoglobin_meter_limit: null, pcv_percent: 37, urine_protein: 'trace',
    urine_glucose: 'negative', cholesterol_value: null, cholesterol_unit: null, cholesterol_meter_limit: 'above',
    glucose_meter_limit: null, version: 2, recorded_at: new Date('2026-12-17T09:00:00.000Z'),
    recorded_by_membership_id: ids.membership, updated_at: new Date('2026-12-17T09:00:00.000Z'),
    idempotency_key: 'another-key-000000001', request_sha256: 'f'.repeat(64), ...overrides };
}

const audit = { recordWithClient: jest.fn() };
function service(query: jest.Mock) {
  const database = { withTransaction: jest.fn(async (_context: unknown, operation: (client: unknown) => unknown) =>
    operation({ query })) };
  return { database, outreach: new OutreachService(database as never, audit as never, {} as never) };
}
const caseVisible = { rows: [{ id: ids.case }] };
/** The update's 0170 values ($21-$31), in SCREENING_COLUMNS order. */
const checksOf = (values: unknown[]) => values.slice(20, 31);

describe('Outreach screening: 0170 routine checks', () => {
  beforeEach(() => jest.clearAllMocks());

  it('keeps the digest of a body without the new keys as it was before 0170', () => {
    const fields = normalizeScreening(oldBody);
    expect(requestDigest('registration_screening_save', screeningDigestPayload(ids.case, fields, givenChecks(oldBody))))
      .toBe(DIGEST_BEFORE_0170);
    const withNull = { ...oldBody, respiratoryRate: null };
    expect(requestDigest('registration_screening_save', screeningDigestPayload(ids.case, normalizeScreening(withNull),
      givenChecks(withNull)))).not.toBe(DIGEST_BEFORE_0170);
  });

  it('keeps every stored 0170 check when an older page saves without them', async () => {
    const query = jest.fn().mockResolvedValueOnce(caseVisible).mockResolvedValueOnce({ rows: [storedRow()] })
      .mockResolvedValueOnce({ rows: [storedRow({ version: 3, pulse_bpm: 72 })] });
    await expect(service(query).outreach.saveScreening(ids.case, { pulseBpm: 72 }, 2, key, context))
      .resolves.toMatchObject({ status: 200, screening: { respiratoryRate: 18, spo2Percent: 97, haemoglobinGDl: 12.4,
        cholesterolMeterLimit: 'above' } });
    const [sql, values] = query.mock.calls[2];
    expect(sql).toContain('respiratory_rate=$21');
    expect(checksOf(values)).toEqual([18, 97, 12.4, null, 37, 'trace', 'negative', null, null, 'above', null]);
  });

  it('clears a check given as null and takes a group from the save when it gives any of its keys', async () => {
    const query = jest.fn().mockResolvedValueOnce(caseVisible).mockResolvedValueOnce({ rows: [storedRow()] })
      .mockResolvedValueOnce({ rows: [storedRow({ version: 3 })] });
    await service(query).outreach.saveScreening(ids.case,
      { respiratoryRate: null, haemoglobinMeterLimit: 'below', cholesterolValue: 5.2, cholesterolUnit: 'mmol/L' },
      2, key, context);
    // Breathing rate cleared; haemoglobin's group taken from the save (its value null); cholesterol's limit cleared.
    expect(checksOf(query.mock.calls[2][1])).toEqual([null, 97, null, 'below', 37, 'trace', 'negative', 5.2, 'mmol/L',
      null, null]);
  });

  it('keeps a stored blood sugar meter limit while an older page re-saves with no value', () => {
    const stored = storedRow({ glucose_meter_limit: 'below', glucose_timing: 'fasting' });
    const resaved = { glucoseTiming: 'fasting' as const };
    expect(() => assertScreeningPlausible(normalizeScreening(resaved), { storedGlucoseLimitPossible: true }))
      .not.toThrow();
    expect(mergeScreening(normalizeScreening(resaved), givenChecks(resaved), stored).glucoseMeterLimit).toBe('below');
    const value = { glucoseValue: 6.1, glucoseUnit: 'mmol/L' as const, glucoseTiming: 'random' as const };
    expect(mergeScreening(normalizeScreening(value), givenChecks(value), stored).glucoseMeterLimit).toBeNull();
    // A limit saved without its timing (the owner's decision of 17 December 2026) stays too.
    expect(mergeScreening(normalizeScreening({}), givenChecks({}), stored).glucoseMeterLimit).toBe('below');
    // With nothing stored, a timing alone is still incomplete.
    expect(() => assertScreeningPlausible(mergeScreening(normalizeScreening(resaved), givenChecks(resaved), undefined)))
      .toThrow(expect.objectContaining({ code: 'OUTREACH_SCREENING_INCOMPLETE' }));
  });

  it('saves a first screening with every 0170 check', async () => {
    const body = { respiratoryRate: 22, spo2Percent: 93, pcvPercent: 30, urineProtein: 'plus2' as const,
      urineGlucose: 'trace' as const, cholesterolMeterLimit: 'below' as const, glucoseMeterLimit: 'above' as const,
      glucoseTiming: 'random' as const, haemoglobinGDl: 9.5 };
    const query = jest.fn().mockResolvedValueOnce(caseVisible).mockResolvedValueOnce({ rows: [] })
      .mockResolvedValueOnce({ rows: [storedRow({ version: 1 })] });
    await expect(service(query).outreach.saveScreening(ids.case, body, undefined, key, context))
      .resolves.toMatchObject({ status: 201 });
    const values = query.mock.calls[2][1] as unknown[];
    expect(values.slice(21, 32)).toEqual([22, 93, 9.5, null, 30, 'plus2', 'trace', null, null, 'below', 'above']);
  });

  it.each([
    [{ respiratoryRate: 3 }, 'OUTREACH_SCREENING_OUT_OF_RANGE', 'Check the breathing rate: it must be 4–100 breaths a minute.'],
    [{ respiratoryRate: 101 }, 'OUTREACH_SCREENING_OUT_OF_RANGE', 'Check the breathing rate: it must be 4–100 breaths a minute.'],
    [{ spo2Percent: 49 }, 'OUTREACH_SCREENING_OUT_OF_RANGE', 'Check the oxygen level: it must be 50–100 %.'],
    [{ haemoglobinGDl: 25.1 }, 'OUTREACH_SCREENING_OUT_OF_RANGE', 'Check the haemoglobin: it must be 2.0–25.0 g/dL.'],
    [{ pcvPercent: 5 }, 'OUTREACH_SCREENING_OUT_OF_RANGE', 'Check the PCV: it must be 6–75 %.'],
    [{ cholesterolValue: 0.9, cholesterolUnit: 'mmol/L' as const }, 'OUTREACH_SCREENING_OUT_OF_RANGE',
      'Check the cholesterol: in mmol/L it must be 1.0–20.0.'],
    [{ cholesterolValue: 771, cholesterolUnit: 'mg/dL' as const }, 'OUTREACH_SCREENING_OUT_OF_RANGE',
      'Check the cholesterol: in mg/dL it must be 39–770.'],
    [{ cholesterolValue: 5 }, 'OUTREACH_SCREENING_INCOMPLETE',
      'Enter the cholesterol value with its unit (mmol/L or mg/dL), or leave both empty.'],
    [{ cholesterolValue: 5, cholesterolUnit: 'mmol/L' as const, cholesterolMeterLimit: 'above' as const },
      'OUTREACH_SCREENING_INCOMPLETE', 'Enter the cholesterol value or choose "below" or "above the meter\'s range", not both.'],
    [{ haemoglobinGDl: 12, haemoglobinMeterLimit: 'below' as const }, 'OUTREACH_SCREENING_INCOMPLETE',
      'Enter the haemoglobin value or choose "below" or "above the meter\'s range", not both.'],
    [{ glucoseTiming: 'fasting' as const, glucoseMeterLimit: null }, 'OUTREACH_SCREENING_INCOMPLETE',
      'Enter the blood sugar value, or leave whether it was fasting or random empty.'],
    [{ glucoseMeterLimit: 'below' as const, glucoseValue: 2, glucoseUnit: 'mmol/L' as const, glucoseTiming: 'random' as const },
      'OUTREACH_SCREENING_INCOMPLETE', 'Enter the blood sugar value or choose "below" or "above the meter\'s range", not both.'],
  ])('refuses %j with 422 %s before the database', async (input, code, detail) => {
    const { database, outreach } = service(jest.fn());
    await expect(outreach.saveScreening(ids.case, input, undefined, key, context))
      .rejects.toMatchObject({ status: 422, code, message: detail });
    expect(database.withTransaction).not.toHaveBeenCalled();
  });

  it('accepts the entry ranges\' edges, a meter limit with an optional unit and timing, and a value without timing', () => {
    for (const fields of [{ respiratoryRate: 4, spo2Percent: 50, haemoglobinGDl: 2, pcvPercent: 6 },
      { respiratoryRate: 100, spo2Percent: 100, haemoglobinGDl: 25, pcvPercent: 75 },
      { cholesterolValue: 39, cholesterolUnit: 'mg/dL' as const }, { cholesterolValue: 20, cholesterolUnit: 'mmol/L' as const },
      { cholesterolMeterLimit: 'above' as const, cholesterolUnit: 'mg/dL' as const },
      { glucoseMeterLimit: 'below' as const, glucoseTiming: 'fasting' as const, glucoseUnit: 'mg/dL' as const },
      { glucoseMeterLimit: 'above' as const }, { glucoseValue: 7.2, glucoseUnit: 'mmol/L' as const }]) {
      expect(() => assertScreeningPlausible(normalizeScreening(fields))).not.toThrow();
    }
  });

  it('answers the new checks\' database refusals as 422', () => {
    expect(screeningRefusal({ code: '23514', message: 'x', constraint: 'registration_screenings_cholesterol_ck' }))
      .toMatchObject({ status: 422, code: 'OUTREACH_SCREENING_OUT_OF_RANGE' });
    expect(screeningRefusal({ code: '23514', message: 'x', constraint: 'registration_screenings_respiratory_rate_check' }))
      .toMatchObject({ status: 422, code: 'OUTREACH_SCREENING_OUT_OF_RANGE' });
  });

  it('offers the sensitive tests on at the facility to a caller who may read them', async () => {
    const reader = contextWith(['outreach.registration.read', 'outreach.sensitive-test.read']);
    const query = jest.fn().mockResolvedValueOnce(caseVisible).mockResolvedValueOnce({ rows: [] })
      .mockResolvedValueOnce({ rows: [{ enabled: ['genotype', 'hiv', 'unknown'] }] });
    await expect(service(query).outreach.getScreening(ids.case, reader))
      .resolves.toMatchObject({ screening: null, offers: { sensitiveTests: ['hiv', 'genotype'] } });
    expect(query.mock.calls[2]).toEqual(['select outreach.sensitive_tests_enabled($1) as enabled', [ids.facility]]);
  });
});

describe('SaveRegistrationScreeningDto: 0170 checks', () => {
  const check = async (value: Record<string, unknown>) => (await validate(
    plainToInstance(SaveRegistrationScreeningDto, value), { whitelist: true, forbidNonWhitelisted: true }))
    .map((error) => error.property).sort();

  it('accepts each check, and null', async () => {
    expect(await check({ respiratoryRate: 18, spo2Percent: 97, haemoglobinGDl: 12.4, haemoglobinMeterLimit: null,
      pcvPercent: 37, urineProtein: 'plus4', urineGlucose: 'not_done', cholesterolValue: 5.2, cholesterolUnit: 'mmol/L',
      cholesterolMeterLimit: null, glucoseMeterLimit: 'below' })).toEqual([]);
    expect(await check({ respiratoryRate: null, spo2Percent: null })).toEqual([]);
  });

  it('refuses wrong shapes and unknown values', async () => {
    expect(await check({ respiratoryRate: 18.5, spo2Percent: '97', haemoglobinGDl: 12.45, haemoglobinMeterLimit: 'LO',
      pcvPercent: 37.5, urineProtein: '+', urineGlucose: 'positive', cholesterolValue: 5.25, cholesterolUnit: 'g/L',
      cholesterolMeterLimit: 'HI', glucoseMeterLimit: 'low' })).toEqual(['cholesterolMeterLimit', 'cholesterolUnit',
      'cholesterolValue', 'glucoseMeterLimit', 'haemoglobinGDl', 'haemoglobinMeterLimit', 'pcvPercent',
      'respiratoryRate', 'spo2Percent', 'urineGlucose', 'urineProtein']);
  });
});
