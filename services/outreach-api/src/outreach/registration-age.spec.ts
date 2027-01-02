import { plainToInstance } from 'class-transformer';
import { validateSync } from 'class-validator';
import { requestDigest } from '../common/idempotency';
import type { DataAccessContext } from '../common/request-context';
import { CorrectRegistrationAgeDto } from './dto/correct-registration-age.dto';
import { ENDED_CAMPAIGN_RULES } from './ended-campaign';
import { OutreachController } from './outreach.controller';
import { OutreachService } from './outreach.service';

const ids = { facility: '123e4567-e89b-42d3-a456-426614174001', account: '123e4567-e89b-42d3-a456-426614174002',
  membership: '123e4567-e89b-42d3-a456-426614174003', case: '123e4567-e89b-42d3-a456-426614174004',
  campaign: '123e4567-e89b-42d3-a456-426614174008' };
const key = 'age-correction-key-1';
const person = (permissions: string[]): DataAccessContext => ({ correlationId: 'correlation-12345678', facilityId: ids.facility,
  membershipId: ids.membership, purposeOfUse: 'direct-care', actor: { id: 'staff:test', subject: 'staff:test',
    accountId: ids.account, authenticationMethod: 'local', roles: ['outreach_volunteer'], permissions,
    facilityIds: [ids.facility], facilities: [], facility: { id: ids.facility, membershipId: ids.membership,
      organizationId: ids.facility, name: 'Test', roles: ['outreach_volunteer'], permissions, isPrimary: true } } });
const volunteer = person(['outreach.registration.read', 'outreach.registration.write']);
const organiser = person([...volunteer.actor.permissions, 'outreach.campaign.write']);
const row = { id: ids.case, facility_id: ids.facility, campaign_id: ids.campaign, local_command_id: ids.case,
  temporary_patient_id: `tmp_${ids.case}`, status: 'identity_resolution_pending' as const, full_name: 'Ada Person',
  sex: 'female' as const, age_years: 20, phone: null, operational_notes: null, resolved_patient_id: null, resolution_kind: null,
  row_version: '1', created_at: new Date(), updated_at: new Date() };
const digest = (input: { ageYears: number; expectedAgeYears: number; guardianName?: string }) =>
  requestDigest('outreach.registration-case.correct-age', { caseId: ids.case, guardianName: null, ...input });

describe('Correcting the age of a registration', () => {
  const audit = { recordWithClient: jest.fn() };
  beforeEach(() => jest.clearAllMocks());

  /** The service on a fake client that answers by what a statement reads; the insert changes the age, as 0180's trigger does. */
  function service(state: { row?: object | null; earlier?: { request_sha256: string }; campaign?: { status: string; past_end: boolean } | null;
    refusal?: object }) {
    let saved = state.row === null ? undefined : { ...row, ...state.row };
    const query = jest.fn(async (sql: string, values: unknown[] = []) => {
      if (sql.startsWith('insert into outreach.registration_age_corrections')) {
        if (state.refusal) throw state.refusal;
        if (saved) saved = { ...saved, age_years: Number(values[3]), row_version: '2' };
        return { rows: [] };
      }
      if (sql.includes('registration_age_corrections')) return { rows: state.earlier ? [state.earlier] : [] };
      if (sql.includes('outreach.campaigns')) {
        return { rows: state.campaign === null ? [] : [state.campaign ?? { status: 'active', past_end: false }] };
      }
      if (sql.includes('outreach.registration_cases')) return { rows: saved ? [saved] : [] };
      return { rows: [] };
    });
    const database = { withTransaction: jest.fn(async (_context: unknown, operation: (client: unknown) => unknown) => operation({ query })) };
    return { outreach: new OutreachService(database as never, audit as never, {} as never), query, database,
      inserts: () => query.mock.calls.filter(([sql]) => sql.startsWith('insert')) };
  }
  const nothingWritten = (inserts: () => unknown[]) => {
    expect(inserts()).toHaveLength(0);
    expect(audit.recordWithClient).not.toHaveBeenCalled();
  };

  it('locks the registration, inserts the correction, audits ids only and answers the registration as create does', async () => {
    const { outreach, query, database, inserts } = service({});
    await expect(outreach.correctAge(ids.case, { ageYears: 63, expectedAgeYears: 20 }, key, volunteer)).resolves.toMatchObject({
      id: ids.case, ageYears: 63, rowVersion: 2, fullName: 'Ada Person', healthId: null, hasScreening: false });
    expect(query.mock.calls[0]?.[0]).toMatch(/from outreach.registration_cases where id=\$1 for no key update$/);
    // READ COMMITTED (the default): what is read after the lock is what was committed before it.
    expect(database.withTransaction.mock.calls[0]).toHaveLength(2);
    expect(inserts().map(([, values]) => values)).toEqual([[ids.case, ids.facility, 20, 63, null, ids.account, ids.membership, key,
      digest({ ageYears: 63, expectedAgeYears: 20 })]]);
    expect(audit.recordWithClient.mock.calls).toEqual([[expect.anything(), volunteer, 'outreach.registration-case.age-corrected', ids.case, undefined]]);
    // The age changes through the correction only.
    expect(query.mock.calls.some(([sql]) => sql.startsWith('update'))).toBe(false);
  });

  it('answers the same age, and the same request again, with nothing written', async () => {
    const same = service({ row: { age_years: 63 }, campaign: { status: 'closed', past_end: false } });
    await expect(same.outreach.correctAge(ids.case, { ageYears: 63, expectedAgeYears: 20 }, key, volunteer)).resolves.toMatchObject({ ageYears: 63 });
    nothingWritten(same.inserts);
    // Corrected again since: the repeated request answers the registration as it is now.
    const again = service({ row: { age_years: 64 }, earlier: { request_sha256: digest({ ageYears: 63, expectedAgeYears: 20 }) } });
    await expect(again.outreach.correctAge(ids.case, { ageYears: 63, expectedAgeYears: 20 }, key, volunteer)).resolves.toMatchObject({ ageYears: 64 });
    nothingWritten(again.inserts);
  });

  it.each([
    ['the key of another request', { earlier: { request_sha256: 'a'.repeat(64) } }, 409, 'IDEMPOTENCY_CONFLICT'],
    ['an age changed meanwhile', { row: { age_years: 36 } }, 409, 'OUTREACH_AGE_CHANGED'],
    ['a registration the session cannot see', { row: null }, 404, 'OUTREACH_REGISTRATION_NOT_FOUND'],
    ['a removed registration', { row: { full_name: '[redacted]' } }, 409, 'OUTREACH_REGISTRATION_REDACTED'],
    ['a campaign it cannot lock', { campaign: null }, 403, 'OUTREACH_CAMPAIGN_ACCESS_DENIED'],
    ['a closed campaign', { campaign: { status: 'closed', past_end: false } }, 409, 'OUTREACH_CAMPAIGN_ENDED'],
    ['a campaign past its end', { campaign: { status: 'active', past_end: true } }, 409, 'OUTREACH_CAMPAIGN_ENDED'],
  ])('refuses %s, with nothing written', async (_what, state, status, code) => {
    const { outreach, inserts } = service(state);
    await expect(outreach.correctAge(ids.case, { ageYears: 63, expectedAgeYears: 20 }, key, volunteer)).rejects.toMatchObject({ status, code });
    nothingWritten(inserts);
  });

  it('names the saved age when it was changed meanwhile, and the field after the end', async () => {
    const input = { ageYears: 63, expectedAgeYears: 20 };
    await expect(service({ row: { age_years: 36 } }).outreach.correctAge(ids.case, input, key, volunteer))
      .rejects.toMatchObject({ problemOptions: { details: { ageYears: 36 } } });
    await expect(service({ campaign: { status: 'closed', past_end: false } }).outreach.correctAge(ids.case, input, key, volunteer))
      .rejects.toMatchObject({ message: 'This campaign is closed, so the saved age was not changed.', problemOptions: { details: { field: 'ageYears' } } });
  });

  it('after the end lets a holder of outreach.campaign.write correct, as for a saved result', async () => {
    expect(ENDED_CAMPAIGN_RULES.campaignWritersCorrect).toBe(true);
    const { outreach, inserts } = service({ campaign: { status: 'closed', past_end: false } });
    await expect(outreach.correctAge(ids.case, { ageYears: 63, expectedAgeYears: 20 }, key, organiser)).resolves.toMatchObject({ ageYears: 63 });
    expect(inserts()).toHaveLength(1);
  });

  it.each([
    [{ code: '23514', message: 'OUTREACH_GUARDIAN_REQUIRED' }, 422, 'OUTREACH_GUARDIAN_REQUIRED'],
    [{ code: '23514', message: 'x', constraint: 'registration_age_corrections_guardian_name_check' }, 422, 'OUTREACH_GUARDIAN_REQUIRED'],
    [{ code: '55000', message: 'OUTREACH_AGE_HEALTH_ID_EXISTS' }, 409, 'OUTREACH_AGE_HEALTH_ID_EXISTS'],
    [{ code: '55000', message: 'OUTREACH_REGISTRATION_REDACTED' }, 409, 'OUTREACH_REGISTRATION_REDACTED'],
    [{ code: '55000', message: 'OUTREACH_ORGANISER_SUSPENDED' }, 423, 'OUTREACH_ORGANISER_SUSPENDED'],
    [{ code: '42501', message: 'Exact Outreach campaign membership is required' }, 403, 'OUTREACH_CAMPAIGN_ACCESS_DENIED'],
    [{ code: '23505', message: 'duplicate key' }, 409, 'IDEMPOTENCY_CONFLICT'],
  ])('answers the database\'s %j', async (refusal, status, code) => {
    await expect(service({ refusal }).outreach.correctAge(ids.case, { ageYears: 6, expectedAgeYears: 20 }, key, volunteer))
      .rejects.toMatchObject({ status, code });
    expect(audit.recordWithClient).not.toHaveBeenCalled();
  });

  it('passes any other error on unchanged', async () => {
    const refusal = new Error('connection lost');
    await expect(service({ refusal }).outreach.correctAge(ids.case, { ageYears: 6, expectedAgeYears: 20 }, key, volunteer)).rejects.toBe(refusal);
  });

  it('needs an Idempotency-Key and outreach.registration.write', () => {
    const controller = new OutreachController({} as never);
    const request = { header: () => undefined } as never;
    expect(() => controller.correctAge(ids.case, { ageYears: 6, expectedAgeYears: 20 }, request)).toThrow('Idempotency-Key');
    const metadata = Reflect.getMetadataKeys(controller.correctAge).map((name) => Reflect.getMetadata(name, controller.correctAge));
    expect(metadata).toContainEqual(['outreach.registration.write']);
    expect(metadata).toContain(':caseId/age');
  });
});

describe('CorrectRegistrationAgeDto', () => {
  const problems = (body: object) => validateSync(plainToInstance(CorrectRegistrationAgeDto, body),
    { whitelist: true, forbidNonWhitelisted: true }).map((error) => error.property);

  it('takes whole ages from 0 to 130, both of them, and an optional name', () => {
    expect(problems({ ageYears: 0, expectedAgeYears: 130 })).toEqual([]);
    expect(problems({ ageYears: 6, expectedAgeYears: 63, guardianName: '  Bisi   Example ' })).toEqual([]);
    expect(plainToInstance(CorrectRegistrationAgeDto, { guardianName: '  Bisi   Example ' }).guardianName).toBe('Bisi Example');
    // Left empty is not given: whether a name is needed is then the database's answer.
    expect(problems({ ageYears: 6, expectedAgeYears: 63, guardianName: '  ' })).toEqual([]);
  });

  it.each([[{ ageYears: 131, expectedAgeYears: 20 }, 'ageYears'], [{ ageYears: -1, expectedAgeYears: 20 }, 'ageYears'],
    [{ ageYears: 6.5, expectedAgeYears: 20 }, 'ageYears'], [{ ageYears: '63', expectedAgeYears: 20 }, 'ageYears'],
    [{ ageYears: 63 }, 'expectedAgeYears'], [{ expectedAgeYears: 20 }, 'ageYears'],
    [{ ageYears: 6, expectedAgeYears: 20, guardianName: 'B' }, 'guardianName'],
    [{ ageYears: 6, expectedAgeYears: 20, reason: 'typed wrong' }, 'reason']])('refuses %j', (body, property) => {
    expect(problems(body)).toEqual([property]);
  });
});
