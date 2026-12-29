import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { isValidAcknowledgementReason } from './allergies.dto';
import type { DataAccessContext } from '../../common/request-context';
import { OrderStatus } from '../shared/clinical.dto';
import { PrescriptionsService } from '../prescriptions/prescriptions.service';
import { AllergiesService } from './allergies.service';
import { matchAllergies } from './allergy-match';
import { emergencyAllergies, patientReportedAllergies, PATIENT_OWN_ALLERGIES_SQL, warningToken } from './allergy-reader';
import { requireAllergyReadAccess } from './prescription-allergy-gate';

const patientId = '123e4567-e89b-42d3-a456-426614174001';
const facilityId = '123e4567-e89b-42d3-a456-426614174002';
const otherFacilityId = '123e4567-e89b-42d3-a456-426614174099';
const accountId = '123e4567-e89b-42d3-a456-426614174003';
const membershipId = '123e4567-e89b-42d3-a456-426614174004';
const allergyId = '123e4567-e89b-42d3-a456-426614174010';
const encounterId = '123e4567-e89b-42d3-a456-426614174006';
const laterAllergyId = '123e4567-e89b-42d3-a456-426614174011';
const penicillin = { id: allergyId, substance: 'Penicillin', reaction: null, severity: 'severe' };
/** The token of the warning a prescriber sees for Amoxicillin with these recorded allergies and patient text. */
const tokenFor = (recorded: { id: string; substance: string }[], reported?: string, display = 'Amoxicillin 500 mg') =>
  warningToken(matchAllergies({ display },
    [...recorded.map((row) => ({ source: 'recorded' as const, ...row })),
      ...(reported ? [{ source: 'patient_reported' as const, substance: reported }] : [])]), { display });

const context = { correlationId: 'correlation-123456', facilityId, membershipId, purposeOfUse: 'direct-care',
  authorization: 'Bearer user', actor: { id: accountId, subject: 'staff:test', accountId, authenticationMethod: 'local',
    roles: ['doctor'], permissions: [], facilityIds: [facilityId], facilities: [],
    facility: { id: facilityId, membershipId, organizationId: facilityId, name: 'Test', roles: ['doctor'],
      permissions: [], isPrimary: true } } } as unknown as DataAccessContext;

const allergyRow = (overrides: Record<string, unknown> = {}) => ({
  id: allergyId, patientId, facilityId, createdBy: accountId, createdByMembershipId: membershipId,
  substance: 'Penicillin', reaction: 'Hives', severity: 'severe', status: 'active', enteredInErrorBy: null,
  enteredInErrorAt: null, enteredInErrorReason: null, rowVersion: '1', createdAt: new Date(), updatedAt: new Date(),
  ...overrides,
});

/**
 * A client that answers each query by the first matching pattern; the
 * allergy check's read-access question (ehr.context_allows) is answered
 * allowed unless a pattern answers it first.
 */
function fakeClient(answers: [RegExp, unknown[]][]) {
  const calls: { sql: string; values: unknown[] }[] = [];
  const query = jest.fn(async (sql: string, values: unknown[] = []) => {
    calls.push({ sql, values });
    // ID-8b, Q1: a named correction first finds its row's patient through the chart's record ids; here,
    // always the chart patient's own row.
    const answer = [...answers, [/ehr\.context_allows\(/, [{ allowed: true }]] as [RegExp, unknown[]],
      // The patient's own allergies: always one row, here of a patient who reported nothing.
      [/patient_reported_health_profiles/, [{ allergies: null, updated_at: null, old_health_id: null, readable: true }]] as
        [RegExp, unknown[]],
      [/^select patient_id::text as "patientId" from ehr\./, [{ patientId }]] as [RegExp, unknown[]]]
      .find(([pattern]) => pattern.test(sql));
    return { rows: answer ? answer[1] : [], rowCount: answer ? answer[1].length : 0 };
  });
  return { client: { query }, calls };
}

function repositoryWith(client: unknown) {
  return {
    run: jest.fn(async (_c, _p, _a, _e, operation, lookup) => {
      if (lookup && !(await lookup(client))) throw Object.assign(new Error('missing'), { status: 404 });
      return (await operation(client)).value;
    }),
    executeCreate: jest.fn(async (_client, _c, _p, _k, _o, _d, _r, create) => {
      const created = await create();
      return { value: created.value, resourceId: created.id, details: { ...created.details, idempotentReplay: false } };
    }),
    setChangeReason: jest.fn(async () => undefined),
    encounterExists: jest.fn(async () => true),
  };
}

describe('AllergiesService (0117)', () => {
  it('lists recorded and patient-reported allergies apart, and says which were recorded here', async () => {
    const { client } = fakeClient([
      [/from ehr\.recorded_allergies/, [allergyRow(), allergyRow({ id: 'x', facilityId: otherFacilityId })]],
      [/patient_reported_health_profiles/, [{ allergies: 'Peanuts', updated_at: new Date('2026-11-01T00:00:00Z'), old_health_id: false, readable: true }]],
    ]);
    const repository = repositoryWith(client);
    const result = await new AllergiesService(repository as never).list(context, patientId, false);
    expect(result.recorded.map((row) => row.recordedHere)).toEqual([true, false]);
    expect(result.patientReported.allergies).toBe('Peanuts');
    const event = repository.run.mock.calls[0]?.[3];
    expect(event).toEqual({ action: 'ehr.allergy.list', resourceType: 'allergy', resourceId: patientId });
  });

  it('records an allergy at the current facility as the acting account', async () => {
    const { client, calls } = fakeClient([[/insert into ehr\.recorded_allergies/, [allergyRow()]]]);
    const service = new AllergiesService(repositoryWith(client) as never);
    const row = await service.create(context, patientId, { substance: 'Penicillin', reaction: 'Hives', severity: 'severe' }, 'key-12345678');
    expect(row.recordedHere).toBe(true);
    // The patient's allergy lock first (the check at prescribing takes the same one), then the insert.
    expect(calls[0]?.sql).toContain('pg_advisory_xact_lock');
    expect(calls[0]?.values).toEqual([patientId]);
    expect(calls[1]?.values).toEqual([patientId, facilityId, accountId, membershipId, 'Penicillin', 'Hives', 'severe']);
  });

  it('refuses "NKDA" and other "no known allergies" as a substance, writing nothing', async () => {
    for (const substance of ['NKDA', 'No known allergies', 'none']) {
      const { client, calls } = fakeClient([[/insert into ehr\.recorded_allergies/, [allergyRow()]]]);
      const repository = repositoryWith(client);
      expect(() => new AllergiesService(repository as never).create(context, patientId, { substance, severity: 'unknown' },
        'key-12345678')).toThrow(expect.objectContaining({ status: 400, code: 'ALLERGY_NOT_A_SUBSTANCE' }));
      expect(repository.run).not.toHaveBeenCalled();
      expect(calls).toEqual([]);
    }
  });

  it('lists active allergies most serious first: severe, then not known, moderate, mild', async () => {
    const { client, calls } = fakeClient([[/from ehr\.recorded_allergies/, []]]);
    await new AllergiesService(repositoryWith(client) as never).list(context, patientId, false);
    expect(calls[0]?.sql.replace(/\s+/g, ' ')).toContain(
      "order by (status = 'active') desc, array_position(array['severe', 'unknown', 'moderate', 'mild'], severity), created_at desc, id desc");
  });

  it('refuses to mark an allergy recorded at another facility, before any locking read', async () => {
    // Under forced RLS a FOR UPDATE read of another facility's row returns nothing (the update
    // policy applies), so the facility check must come from the plain read.
    const { client, calls } = fakeClient([
      [/for update/, []],
      [/from ehr\.recorded_allergies/, [allergyRow({ facilityId: otherFacilityId })]],
    ]);
    const service = new AllergiesService(repositoryWith(client) as never);
    await expect(service.markEnteredInError(context, patientId, allergyId, { expectedRowVersion: 1, reason: 'Wrong patient' }))
      .rejects.toMatchObject({ status: 409, code: 'ALLERGY_RECORDED_ELSEWHERE' });
    expect(calls.some((call) => /for update/.test(call.sql))).toBe(false);
  });

  it('refuses a stale version and an allergy already marked', async () => {
    const stale = fakeClient([[/from ehr\.recorded_allergies/, [allergyRow({ rowVersion: '2' })]]]);
    await expect(new AllergiesService(repositoryWith(stale.client) as never)
      .markEnteredInError(context, patientId, allergyId, { expectedRowVersion: 1, reason: 'Wrong patient' }))
      .rejects.toMatchObject({ status: 412 });
    const marked = fakeClient([[/from ehr\.recorded_allergies/, [allergyRow({ status: 'entered_in_error' })]]]);
    await expect(new AllergiesService(repositoryWith(marked.client) as never)
      .markEnteredInError(context, patientId, allergyId, { expectedRowVersion: 1, reason: 'Wrong patient' }))
      .rejects.toMatchObject({ status: 409, code: 'ALLERGY_ALREADY_ENTERED_IN_ERROR' });
  });

  it('marks an allergy entered in error with the reason as the change reason', async () => {
    const { client, calls } = fakeClient([
      [/^\s*update ehr\.recorded_allergies/, [allergyRow({ status: 'entered_in_error', rowVersion: '2' })]],
      [/from ehr\.recorded_allergies/, [allergyRow()]],
    ]);
    const repository = repositoryWith(client);
    const row = await new AllergiesService(repository as never)
      .markEnteredInError(context, patientId, allergyId, { expectedRowVersion: 1, reason: 'Recorded on the wrong patient' });
    expect(row.status).toBe('entered_in_error');
    expect(repository.setChangeReason).toHaveBeenCalledWith(client, 'Recorded on the wrong patient');
    const update = calls.find((call) => /^\s*update/.test(call.sql));
    expect(update?.values).toEqual([accountId, 'Recorded on the wrong patient', allergyId, patientId, facilityId, 1]);
  });

  it('checks a medicine against recorded and patient-reported allergies, counting matches only in the audit', async () => {
    const { client } = fakeClient([
      [/from ehr\.recorded_allergies/, [{ id: allergyId, substance: 'Penicillin', reaction: 'Hives', severity: 'severe' }]],
      [/patient_reported_health_profiles/, [{ allergies: 'sulfa drugs', updated_at: null, old_health_id: false, readable: true }]],
    ]);
    const repository = repositoryWith(client);
    let details: unknown;
    repository.run.mockImplementation(async (_c, _p, _a, _e, operation) => {
      const result = await operation(client);
      details = result.details;
      return result.value;
    });
    const result = await new AllergiesService(repository as never)
      .check(context, patientId, { medicationDisplay: 'Amoxicillin 500 mg' });
    expect(result.acknowledgementRequired).toBe(true);
    expect(result.matches).toHaveLength(1);
    expect(result.warningToken).toBe(tokenFor([{ id: allergyId, substance: 'Penicillin' }]));
    expect(result.warningToken).toMatch(/^[a-f0-9]{64}$/);
    expect(details).toEqual({ matchCount: 1 });
  });

  it('does not warn for an allergy marked entered in error', async () => {
    const { client } = fakeClient([
      [/from ehr\.recorded_allergies[\s\S]*status = 'active'/, []],
      [/from ehr\.recorded_allergies/, [{ id: allergyId, substance: 'Penicillin', reaction: null, severity: 'severe' }]],
    ]);
    const result = await new AllergiesService(repositoryWith(client) as never)
      .check(context, patientId, { medicationDisplay: 'Amoxicillin 500 mg' });
    expect(result.matches).toEqual([]);
  });

  it('says where and when each allergy was recorded', async () => {
    const { client } = fakeClient([
      [/from ehr\.recorded_allergies/, [
        { ...penicillin, facility_id: otherFacilityId, created_at: new Date('2026-03-03T10:00:00Z') }]],
    ]);
    const result = await new AllergiesService(repositoryWith(client) as never)
      .check(context, patientId, { medicationDisplay: 'Amoxicillin 500 mg' });
    expect(result.matches[0]).toMatchObject({ recordedHere: false });
    expect(result.matches[0]?.message).toContain('Recorded by a clinician at another facility on 3 Mar 2026.');
  });
});

describe('PrescriptionsService allergy check at create (0117)', () => {
  const input = { medicationDisplay: 'Amoxicillin 500 mg', frequency: 'Three times daily', instructions: 'After food',
    status: OrderStatus.Active };
  const prescriptionRow = { id: '123e4567-e89b-42d3-a456-426614174020', encounterId, patientId, facilityId };
  const noRoutes = { summaries: async () => new Map(), summary: async () => null, crossFacilityOrdersEnabled: async () => false };

  function setup(recorded: unknown[], reported: string | null, extra: [RegExp, unknown[]][] = []) {
    const fake = fakeClient([
      ...extra,
      [/insert into ehr\.prescriptions/, [prescriptionRow]],
      [/insert into ehr\.prescription_allergy_acknowledgements/, [{}]],
      [/from ehr\.recorded_allergies/, recorded],
      [/patient_reported_health_profiles/, [{ allergies: reported, updated_at: null, old_health_id: false, readable: true }]],
    ]);
    const repository = repositoryWith(fake.client);
    const service = new PrescriptionsService(repository as never, {} as never, noRoutes as never);
    return { service, calls: fake.calls, repository };
  }

  it('refuses a matching prescription without an acknowledgement and writes nothing', async () => {
    const { service, calls } = setup([{ id: allergyId, substance: 'Penicillin', reaction: null, severity: 'severe' }], null);
    await expect(service.create(context, patientId, encounterId, input, 'key-12345678'))
      .rejects.toMatchObject({ status: 409, code: 'ALLERGY_ACKNOWLEDGEMENT_REQUIRED',
        errors: [{ field: 'allergyAcknowledgement', messages: [expect.stringContaining('penicillins')] },
          { field: 'allergyAcknowledgement.warningToken', messages: [tokenFor([{ id: allergyId, substance: 'Penicillin' }])] },
          { field: 'allergyAcknowledgement.rejected', code: 'ALLERGY_ACKNOWLEDGEMENT_MISSING', messages: [expect.any(String)] }] });
    expect(calls.some((call) => /insert into ehr\.prescriptions/.test(call.sql))).toBe(false);
  });

  it.each([
    [{ warningToken: 'CURRENT' }, ['ALLERGY_ACKNOWLEDGEMENT_REASON_MISSING']],
    [{ reason: '   ', warningToken: 'CURRENT' }, ['ALLERGY_ACKNOWLEDGEMENT_REASON_MISSING']],
    [{ reason: 'ok', warningToken: 'CURRENT' }, ['ALLERGY_ACKNOWLEDGEMENT_REASON_INVALID']],
    [{ reason: '1234567890', warningToken: 'CURRENT' }, ['ALLERGY_ACKNOWLEDGEMENT_REASON_INVALID']],
    [{ reason: 'x'.repeat(501), warningToken: 'CURRENT' }, ['ALLERGY_ACKNOWLEDGEMENT_REASON_INVALID']],
    [{ reason: 'Tolerated\u0007 before', warningToken: 'CURRENT' }, ['ALLERGY_ACKNOWLEDGEMENT_REASON_INVALID']],
    [{ reason: 'Nil \u{1F600}\u{1F600}\u{1F600}', warningToken: 'CURRENT' }, ['ALLERGY_ACKNOWLEDGEMENT_REASON_INVALID']],
    [{ reason: 'Tolerated amoxicillin in 2024' }, ['ALLERGY_WARNING_TOKEN_INVALID']],
    [{ reason: 'Tolerated amoxicillin in 2024', warningToken: 'A'.repeat(64) }, ['ALLERGY_WARNING_TOKEN_INVALID']],
    [{ reason: 'Tolerated amoxicillin in 2024', warningToken: 'b'.repeat(64) }, ['ALLERGY_WARNING_TOKEN_STALE']],
    [{ reason: 'ok', warningToken: 'b'.repeat(64) }, ['ALLERGY_ACKNOWLEDGEMENT_REASON_INVALID', 'ALLERGY_WARNING_TOKEN_STALE']],
    [{}, ['ALLERGY_ACKNOWLEDGEMENT_REASON_MISSING', 'ALLERGY_WARNING_TOKEN_INVALID']],
  ])('names what failed in the acknowledgement %j: %j, and writes nothing', async (sent, codes) => {
    const { service, calls } = setup([penicillin], null);
    const current = tokenFor([{ id: allergyId, substance: 'Penicillin' }]);
    const acknowledgement = { ...sent, ...('warningToken' in sent && sent.warningToken === 'CURRENT' ? { warningToken: current } : {}) };
    const refusal = await service.create(context, patientId, encounterId, { ...input, allergyAcknowledgement: acknowledgement },
      'key-12345678').catch((error: unknown) => error) as { status: number; code: string; errors: { field: string; code?: string }[] };
    expect(refusal).toMatchObject({ status: 409, code: 'ALLERGY_ACKNOWLEDGEMENT_REQUIRED' });
    expect(refusal.errors.filter((entry) => entry.field === 'allergyAcknowledgement.rejected').map((entry) => entry.code))
      .toEqual(codes);
    // The current warning and its token are still answered, once.
    expect(refusal.errors.filter((entry) => entry.field === 'allergyAcknowledgement.warningToken')).toEqual(
      [{ field: 'allergyAcknowledgement.warningToken', messages: [current] }]);
    expect(calls.some((call) => /insert into/.test(call.sql))).toBe(false);
  });

  it('refuses a reason given for another warning (a new allergy recorded meanwhile) and writes nothing', async () => {
    // The prescriber saw only the patient's text "penicillin"; a nurse then recorded "Amoxicillin", severe.
    const shown = tokenFor([], 'penicillin');
    const { service, calls } = setup([{ id: laterAllergyId, substance: 'Amoxicillin', reaction: 'Anaphylaxis', severity: 'severe' }],
      'penicillin');
    await expect(service.create(context, patientId, encounterId,
      { ...input, allergyAcknowledgement: { reason: 'Took amoxicillin in 2024 with no reaction', warningToken: shown } },
      'key-12345678'))
      .rejects.toMatchObject({ status: 409, code: 'ALLERGY_ACKNOWLEDGEMENT_REQUIRED', errors: expect.arrayContaining([
        { field: 'allergyAcknowledgement', messages: [expect.stringContaining('Amoxicillin allergy: SEVERE (Anaphylaxis).')] },
        { field: 'allergyAcknowledgement.warningToken',
          messages: [tokenFor([{ id: laterAllergyId, substance: 'Amoxicillin' }], 'penicillin')] },
        { field: 'allergyAcknowledgement.rejected', code: 'ALLERGY_WARNING_TOKEN_STALE', messages: [expect.any(String)] }]) });
    expect(calls.some((call) => /insert into/.test(call.sql))).toBe(false);
  });

  it('refuses a token from a check of another medicine (Amoxicillin) for Meropenem', async () => {
    const { service, calls } = setup([penicillin], null);
    await expect(service.create(context, patientId, encounterId, { ...input, medicationDisplay: 'Meropenem 1 g',
      allergyAcknowledgement: { reason: 'Tolerated amoxicillin last year; monitoring',
        warningToken: tokenFor([{ id: allergyId, substance: 'Penicillin' }]) } }, 'key-12345678'))
      .rejects.toMatchObject({ status: 409, code: 'ALLERGY_ACKNOWLEDGEMENT_REQUIRED', errors: expect.arrayContaining([
        { field: 'allergyAcknowledgement.warningToken',
          messages: [tokenFor([{ id: allergyId, substance: 'Penicillin' }], undefined, 'Meropenem 1 g')] }]) });
    expect(calls.some((call) => /insert into/.test(call.sql))).toBe(false);
  });

  it('binds the token to the medicine and to how each allergy matched', () => {
    const medicine = { display: 'Amoxicillin 500 mg' };
    const [match] = matchAllergies(medicine, [{ source: 'recorded', id: allergyId, substance: 'Penicillin' }]);
    expect(warningToken([match!], medicine)).not.toBe(warningToken([match!], { display: 'Meropenem 1 g' }));
    expect(warningToken([match!], medicine)).not.toBe(warningToken([{ ...match!, matchKind: 'cross_reactivity' }], medicine));
    expect(warningToken([match!], medicine)).toBe(warningToken([match!], { display: '  AMOXICILLIN 500 MG ' }));
  });

  it('takes the patient\'s allergy lock before it reads the allergies, in the prescription\'s transaction', async () => {
    const { service, calls } = setup([], null);
    await service.create(context, patientId, encounterId, input, 'key-12345678');
    const lockAt = calls.findIndex((call) => /pg_advisory_xact_lock/.test(call.sql));
    const readAt = calls.findIndex((call) => /from ehr\.recorded_allergies/.test(call.sql));
    expect(lockAt).toBeGreaterThanOrEqual(0);
    expect(lockAt).toBeLessThan(readAt);
    expect(calls[lockAt]?.values).toEqual([patientId]);
  });

  it('creates the prescription and records the acknowledgement with the matched allergies', async () => {
    const { service, calls } = setup([{ id: allergyId, substance: 'Penicillin', reaction: null, severity: 'severe' }],
      'penicillin');
    await service.create(context, patientId, encounterId,
      { ...input, allergyAcknowledgement: { reason: 'Tolerated amoxicillin last year; monitoring',
        warningToken: tokenFor([{ id: allergyId, substance: 'Penicillin' }], 'penicillin') } }, 'key-12345678');
    const acknowledgement = calls.find((call) => /prescription_allergy_acknowledgements/.test(call.sql));
    expect(acknowledgement?.values).toEqual([prescriptionRow.id, patientId, facilityId, accountId, membershipId,
      'Tolerated amoxicillin last year; monitoring', [allergyId], true, 'create', ['penicillin']]);
  });

  it('covers every term with the reason, in more rows where one row can\'t name them all (50)', async () => {
    const terms = Array.from({ length: 60 }, (_, index) => `amoxicillin note ${index + 1}`);
    const { service, calls, repository } = setup([], terms.join('; '));
    const { warningToken: shown, matches } = await new AllergiesService(repository as never)
      .check(context, patientId, { medicationDisplay: input.medicationDisplay });
    expect(matches).toHaveLength(60);
    await service.create(context, patientId, encounterId,
      { ...input, allergyAcknowledgement: { reason: 'Tolerated amoxicillin last year; monitoring', warningToken: shown } }, 'key-12345678');
    const rows = calls.filter((call) => /insert into ehr\.prescription_allergy_acknowledgements/.test(call.sql));
    expect(rows.map((row) => row.values?.[9])).toEqual([terms.slice(0, 50), terms.slice(50)]);
    expect(rows.map((row) => row.values?.slice(5, 8))).toEqual([['Tolerated amoxicillin last year; monitoring', [], true],
      ['Tolerated amoxicillin last year; monitoring', [], true]]);
  });

  it('marks a create that went ahead after a warning in the audit, with counts and flags only', async () => {
    const { service, repository } = setup([{ id: allergyId, substance: 'Penicillin', reaction: null, severity: 'severe' }],
      'penicillin');
    await service.create(context, patientId, encounterId,
      { ...input, allergyAcknowledgement: { reason: 'Tolerated amoxicillin last year; monitoring',
        warningToken: tokenFor([{ id: allergyId, substance: 'Penicillin' }], 'penicillin') } }, 'key-12345678');
    const result = await repository.executeCreate.mock.results[0]?.value;
    expect(result.details).toEqual({ allergyOverride: true, matchedRecordedCount: 1, patientReportedMatched: true,
      idempotentReplay: false });
    expect(JSON.stringify(result.details)).not.toMatch(/penicillin|amoxicillin|monitoring/i);
  });

  it('creates a prescription with no match without any acknowledgement row', async () => {
    const { service, calls } = setup([{ id: allergyId, substance: 'Peanuts', reaction: null, severity: 'mild' }], 'None');
    await service.create(context, patientId, encounterId,
      { ...input, allergyAcknowledgement: { reason: 'Not needed but sent', warningToken: 'a'.repeat(64) } }, 'key-12345678');
    expect(calls.some((call) => /prescription_allergy_acknowledgements/.test(call.sql))).toBe(false);
    expect(calls.some((call) => /insert into ehr\.prescriptions/.test(call.sql))).toBe(true);
  });

  it('adds no override details to the audit of a create with no match', async () => {
    const { service, repository } = setup([], null);
    await service.create(context, patientId, encounterId, input, 'key-12345678');
    const result = await repository.executeCreate.mock.results[0]?.value;
    expect(result.details).toEqual({ idempotentReplay: false });
  });
});

describe('PrescriptionsService allergy check on Activate and Resume (0117)', () => {
  const prescriptionId = '123e4567-e89b-42d3-a456-426614174020';
  const current = (status: OrderStatus) => ({ id: prescriptionId, encounterId, patientId, facilityId, status, rowVersion: '1',
    medicationDisplay: 'Amoxicillin 500 mg', medicationCode: null });
  const noRoutes = { summaries: async () => new Map(), summary: async () => null, crossFacilityOrdersEnabled: async () => false };

  function setup(status: OrderStatus, recorded: unknown[], stored: unknown[] = []) {
    const fake = fakeClient([
      [/for update/, [current(status)]],
      [/^\s*update ehr\.prescriptions/, [{ ...current(OrderStatus.Active), rowVersion: '2' }]],
      [/insert into ehr\.prescription_allergy_acknowledgements/, [{}]],
      [/from ehr\.prescription_allergy_acknowledgements/, stored],
      [/from ehr\.recorded_allergies/, recorded],
    ]);
    const repository = repositoryWith(fake.client);
    repository.run.mockImplementation(async (_c, _p, _a, _e, operation) => operation(fake.client));
    const service = new PrescriptionsService(repository as never, {} as never, noRoutes as never);
    return { service, calls: fake.calls };
  }
  const activate = { expectedRowVersion: 1, changeReason: 'Ready to give', status: OrderStatus.Active };
  /** As setup, with no recorded allergy and the patient's own text. */
  function setupReported(status: OrderStatus, reported: string, stored: unknown[]) {
    const fake = fakeClient([
      [/for update/, [current(status)]],
      [/^\s*update ehr\.prescriptions/, [{ ...current(OrderStatus.Active), rowVersion: '2' }]],
      [/insert into ehr\.prescription_allergy_acknowledgements/, [{}]],
      [/from ehr\.prescription_allergy_acknowledgements/, stored],
      [/from ehr\.recorded_allergies/, []],
      [/patient_reported_health_profiles/, [{ allergies: reported, updated_at: null, old_health_id: false, readable: true }]],
    ]);
    const repository = repositoryWith(fake.client);
    repository.run.mockImplementation(async (_c, _p, _a, _e, operation) => operation(fake.client));
    const service = new PrescriptionsService(repository as never, {} as never, noRoutes as never);
    return { service, calls: fake.calls };
  }

  it('refuses Activate of a draft when an allergy was recorded after it was saved', async () => {
    // 09:00 draft of Amoxicillin, no allergies; 09:10 the nurse records Penicillin; 09:15 Activate.
    const { service, calls } = setup(OrderStatus.Draft, [penicillin]);
    await expect(service.update(context, patientId, encounterId, prescriptionId, activate))
      .rejects.toMatchObject({ status: 409, code: 'ALLERGY_ACKNOWLEDGEMENT_REQUIRED' });
    expect(calls.some((call) => /^\s*update ehr\.prescriptions/.test(call.sql))).toBe(false);
  });

  it('refuses Resume of a prescription on hold in the same way', async () => {
    const { service } = setup(OrderStatus.OnHold, [penicillin]);
    await expect(service.update(context, patientId, encounterId, prescriptionId, activate))
      .rejects.toMatchObject({ status: 409, code: 'ALLERGY_ACKNOWLEDGEMENT_REQUIRED' });
  });

  it('activates with the reason for the warning shown and stores it for the activate stage', async () => {
    const { service, calls } = setup(OrderStatus.Draft, [penicillin]);
    const result = await service.update(context, patientId, encounterId, prescriptionId, { ...activate,
      allergyAcknowledgement: { reason: 'Reviewed with the patient; observe 30 minutes',
        warningToken: tokenFor([{ id: allergyId, substance: 'Penicillin' }]) } }) as unknown as { details: unknown };
    const acknowledgement = calls.find((call) => /insert into ehr\.prescription_allergy_acknowledgements/.test(call.sql));
    expect(acknowledgement?.values).toEqual([prescriptionId, patientId, facilityId, accountId, membershipId,
      'Reviewed with the patient; observe 30 minutes', [allergyId], false, 'activate', []]);
    expect(result.details).toEqual({ rowVersion: '2', allergyOverride: true, matchedRecordedCount: 1,
      patientReportedMatched: false });
  });

  it('stores a Resume reason for the resume stage', async () => {
    const { service, calls } = setup(OrderStatus.OnHold, [penicillin]);
    await service.update(context, patientId, encounterId, prescriptionId, { ...activate,
      allergyAcknowledgement: { reason: 'Reviewed with the patient; observe 30 minutes',
        warningToken: tokenFor([{ id: allergyId, substance: 'Penicillin' }]) } });
    const acknowledgement = calls.find((call) => /insert into ehr\.prescription_allergy_acknowledgements/.test(call.sql));
    expect(acknowledgement?.values.at(-2)).toBe('resume');
  });

  it('needs no new reason when a stored one already covers every match', async () => {
    const { service, calls } = setup(OrderStatus.Draft, [penicillin],
      [{ matchedRecordedAllergyIds: [allergyId], patientReportedTerms: [] }]);
    await service.update(context, patientId, encounterId, prescriptionId, activate);
    expect(calls.some((call) => /insert into ehr\.prescription_allergy_acknowledgements/.test(call.sql))).toBe(false);
    expect(calls.some((call) => /^\s*update ehr\.prescriptions/.test(call.sql))).toBe(true);
  });

  it('asks again when an allergy recorded since is not covered by the stored reason', async () => {
    const { service } = setup(OrderStatus.Draft,
      [penicillin, { id: laterAllergyId, substance: 'Amoxicillin', reaction: 'Anaphylaxis', severity: 'severe' }],
      [{ matchedRecordedAllergyIds: [allergyId], patientReportedTerms: [] }]);
    await expect(service.update(context, patientId, encounterId, prescriptionId, activate))
      .rejects.toMatchObject({ status: 409, code: 'ALLERGY_ACKNOWLEDGEMENT_REQUIRED' });
  });

  it('asks again when the patient adds a term after the stored reason (only "penicillin" was acknowledged)', async () => {
    const { service, calls } = setupReported(OrderStatus.Draft, 'penicillin, amoxicillin - anaphylaxis',
      [{ matchedRecordedAllergyIds: [], patientReportedTerms: ['penicillin'] }]);
    await expect(service.update(context, patientId, encounterId, prescriptionId, activate))
      .rejects.toMatchObject({ status: 409, code: 'ALLERGY_ACKNOWLEDGEMENT_REQUIRED',
        errors: expect.arrayContaining([{ field: 'allergyAcknowledgement',
          messages: [expect.stringContaining('Patient-reported allergy: “amoxicillin - anaphylaxis”.')] }]) });
    expect(calls.some((call) => /^\s*update ehr\.prescriptions/.test(call.sql))).toBe(false);
  });

  it('needs no new reason when every patient-reported term was acknowledged, and stores the terms', async () => {
    const covered = setupReported(OrderStatus.Draft, 'Penicillin; amoxicillin - anaphylaxis',
      [{ matchedRecordedAllergyIds: [], patientReportedTerms: ['penicillin', 'amoxicillin anaphylaxis'] }]);
    await covered.service.update(context, patientId, encounterId, prescriptionId, activate);
    expect(covered.calls.some((call) => /^\s*update ehr\.prescriptions/.test(call.sql))).toBe(true);
    const fresh = setupReported(OrderStatus.Draft, 'Penicillin; amoxicillin - anaphylaxis', []);
    const token = warningToken(matchAllergies({ display: 'Amoxicillin 500 mg' },
      [{ source: 'patient_reported', substance: 'Penicillin; amoxicillin - anaphylaxis' }]), { display: 'Amoxicillin 500 mg' });
    await fresh.service.update(context, patientId, encounterId, prescriptionId, { ...activate,
      allergyAcknowledgement: { reason: 'Reviewed with the patient; observe 30 minutes', warningToken: token } });
    const acknowledgement = fresh.calls.find((call) => /insert into ehr\.prescription_allergy_acknowledgements/.test(call.sql));
    expect(acknowledgement?.values.slice(6)).toEqual([[], true, 'activate', ['penicillin', 'amoxicillin anaphylaxis']]);
  });

  it('does not check other changes (Hold, instructions)', async () => {
    const { service, calls } = setup(OrderStatus.Active, [penicillin]);
    await service.update(context, patientId, encounterId, prescriptionId, { expectedRowVersion: 1, changeReason: 'Waiting for results', status: OrderStatus.OnHold });
    expect(calls.some((call) => /recorded_allergies/.test(call.sql))).toBe(false);
  });
});

describe('the allergy check without read access to the patient\'s records (0117, fails closed)', () => {
  // A facility that may write but not read the patient's records: its write_records grant covers
  // reading, but a deny directive of the patient's names read_records alone. The allergy reads run
  // under RLS (read_records) and would see no allergy, so the check refuses before reading or writing.
  const prescriptionId = '123e4567-e89b-42d3-a456-426614174020';
  const noRoutes = { summaries: async () => new Map(), summary: async () => null, crossFacilityOrdersEnabled: async () => false };
  const readDenied: [RegExp, unknown[]] = [/ehr\.context_allows\(/, [{ allowed: false }]];
  const amoxicillin = { medicationDisplay: 'Amoxicillin 500 mg', frequency: 'Three times daily', instructions: 'After food',
    status: OrderStatus.Active };
  const acknowledgement = { reason: 'Tolerated amoxicillin last year; monitoring',
    warningToken: tokenFor([{ id: allergyId, substance: 'Penicillin' }]) };
  const current = (status: OrderStatus) => ({ id: prescriptionId, encounterId, patientId, facilityId, status, rowVersion: '1',
    medicationDisplay: 'Amoxicillin 500 mg', medicationCode: null });
  // What RLS answers that facility: no allergy, no patient text, no stored reason.
  const hidden: [RegExp, unknown[]][] = [[/recorded_allergies|patient_reported_health_profiles|prescription_allergy_acknowledgements/, []]];
  const readsOrWrites = (calls: { sql: string }[]) => calls.filter((call) =>
    /recorded_allergies|patient_reported_health_profiles|prescription_allergy_acknowledgements|insert into|^\s*update /
      .test(call.sql));

  it('asks the database in the caller\'s transaction, for this patient at this facility, and goes on only on true', async () => {
    for (const rows of [[{ allowed: false }], [{ allowed: null }], []]) {
      const { client, calls } = fakeClient([[/ehr\.context_allows\(/, rows]]);
      await expect(requireAllergyReadAccess(client as never, context, patientId))
        .rejects.toMatchObject({ status: 403, code: 'CONSENT_REQUIRED' });
      expect(calls).toEqual([{ sql: `select ehr.context_allows($1::uuid, $2::uuid, 'read_records') as allowed`,
        values: [patientId, facilityId] }]);
    }
    const { client } = fakeClient([[/ehr\.context_allows\(/, [{ allowed: true }]]]);
    await expect(requireAllergyReadAccess(client as never, context, patientId)).resolves.toBeUndefined();
  });

  it('refuses a create with 403 CONSENT_REQUIRED and writes nothing, even with an acknowledgement', async () => {
    const { client, calls } = fakeClient([readDenied, ...hidden,
      [/insert into ehr\.prescriptions/, [{ id: prescriptionId, encounterId, patientId, facilityId }]]]);
    const repository = repositoryWith(client);
    const service = new PrescriptionsService(repository as never, {} as never, noRoutes as never);
    await expect(service.create(context, patientId, encounterId, { ...amoxicillin, allergyAcknowledgement: acknowledgement },
      'key-12345678')).rejects.toMatchObject({ status: 403, code: 'CONSENT_REQUIRED' });
    expect(readsOrWrites(calls)).toEqual([]);
    expect(repository.setChangeReason).not.toHaveBeenCalled();
  });

  it.each([OrderStatus.Draft, OrderStatus.OnHold])(
    'refuses Activate or Resume of a prescription %s with 403 CONSENT_REQUIRED and changes nothing', async (status) => {
      const { client, calls } = fakeClient([readDenied, ...hidden, [/for update/, [current(status)]],
        [/^\s*update ehr\.prescriptions/, [{ ...current(OrderStatus.Active), rowVersion: '2' }]]]);
      const repository = repositoryWith(client);
      repository.run.mockImplementation(async (_c, _p, _a, _e, operation) => operation(client));
      const service = new PrescriptionsService(repository as never, {} as never, noRoutes as never);
      await expect(service.update(context, patientId, encounterId, prescriptionId, { expectedRowVersion: 1,
        changeReason: 'Ready to give', status: OrderStatus.Active, allergyAcknowledgement: acknowledgement }))
        .rejects.toMatchObject({ status: 403, code: 'CONSENT_REQUIRED' });
      expect(readsOrWrites(calls)).toEqual([]);
      expect(repository.setChangeReason).not.toHaveBeenCalled();
    });

  it('with read access, asks after the patient\'s allergy lock and right before the allergy reads, and goes on as before',
    async () => {
      const { client, calls } = fakeClient([[/insert into ehr\.prescriptions/, [{ id: prescriptionId, encounterId, patientId,
        facilityId }]], [/insert into ehr\.prescription_allergy_acknowledgements/, [{}]],
      [/from ehr\.recorded_allergies/, [penicillin]]]);
      const service = new PrescriptionsService(repositoryWith(client) as never, {} as never, noRoutes as never);
      await expect(service.create(context, patientId, encounterId, { ...amoxicillin, allergyAcknowledgement: acknowledgement },
        'key-12345678')).resolves.toMatchObject({ id: prescriptionId });
      const at = (pattern: RegExp) => calls.findIndex((call) => pattern.test(call.sql));
      // EHR-C8a: the visit is locked first (FOR SHARE), in every order path, then the allergy lock.
      expect(at(/^select status from ehr\.encounters[\s\S]*for share$/)).toBe(0);
      expect(at(/pg_advisory_xact_lock/)).toBe(1);
      expect(at(/ehr\.context_allows\(/)).toBe(2);
      expect(at(/from ehr\.recorded_allergies/)).toBe(3);
      expect(at(/insert into ehr\.prescription_allergy_acknowledgements/)).toBeGreaterThan(at(/insert into ehr\.prescriptions/));
    });
});

describe('an allergy marked entered in error, across facilities and beside an active one (0117)', () => {
  // "does not warn for an allergy marked entered in error" above shows the check's read leaves out an
  // allergy marked here. These add: an allergy recorded at another facility keeps warning here until
  // that facility marks it; an active allergy beside one marked still warns, alone; and the database
  // suite (recorded-allergies-entered-in-error.integration.sql) runs the exact read the check sends.
  const otherAllergyId = '123e4567-e89b-42d3-a456-426614174011';
  const otherMembershipId = '123e4567-e89b-42d3-a456-426614174098';
  const otherContext = { ...context, facilityId: otherFacilityId, membershipId: otherMembershipId } as DataAccessContext;
  const amoxicillin = { medicationDisplay: 'Amoxicillin 500 mg', frequency: 'Three times daily', instructions: 'After food',
    status: OrderStatus.Active };
  const prescriptionRow = { id: '123e4567-e89b-42d3-a456-426614174020', encounterId, patientId, facilityId };
  const noRoutes = { summaries: async () => new Map(), summary: async () => null, crossFacilityOrdersEnabled: async () => false };

  /**
   * A client that holds the patient's recorded allergies and answers the services' reads and
   * their one update the way the database would. A read keeps only active allergies when its SQL
   * says status = 'active', and every allergy otherwise, so if the allergy check stopped filtering
   * on status these tests would see the allergy marked entered in error come back and fail.
   */
  function recordedAllergiesClient(rows: ReturnType<typeof allergyRow>[]) {
    const calls: { sql: string; values: unknown[] }[] = [];
    const query = jest.fn(async (sql: string, values: unknown[] = []) => {
      calls.push({ sql, values });
      if (/^\s*update ehr\.recorded_allergies/.test(sql)) {
        const [by, reason, id, patient, facility, version] = values;
        const row = rows.find((candidate) => candidate.id === id && candidate.patientId === patient
          && candidate.facilityId === facility && Number(candidate.rowVersion) === version
          && candidate.status === 'active');
        if (!row) return { rows: [], rowCount: 0 };
        Object.assign(row, { status: 'entered_in_error', enteredInErrorBy: by, enteredInErrorReason: reason,
          enteredInErrorAt: new Date(), rowVersion: String(Number(row.rowVersion) + 1) });
        return { rows: [{ ...row }], rowCount: 1 };
      }
      if (/from ehr\.recorded_allergies/.test(sql)) {
        // By id: on the row's own patient (the lock) or, ID-8b, through the chart's record ids (here the chart alone).
        const byId = /where id = \$1 and patient_id = (\$2|any\(\(select identity\.patient_record_ids\(\$2::uuid\)\)::uuid\[\]\))/
          .test(sql);
        const activeOnly = /status = 'active'/.test(sql);
        const found = rows.filter((row) => (byId ? row.id === values[0] && row.patientId === values[1]
          : row.patientId === values[0]) && (!activeOnly || row.status === 'active'));
        // Both spellings: the services' reads alias the columns, the check's read does not.
        return { rows: found.map((row) => ({ ...row, facility_id: row.facilityId, created_at: row.createdAt })),
          rowCount: found.length };
      }
      if (/insert into ehr\.prescriptions/.test(sql)) return { rows: [prescriptionRow], rowCount: 1 };
      if (/ehr\.context_allows\(/.test(sql)) return { rows: [{ allowed: true }], rowCount: 1 };
      if (/patient_reported_health_profiles/.test(sql)) {
        return { rows: [{ allergies: null, updated_at: null, old_health_id: null, readable: true }], rowCount: 1 };
      }
      return { rows: [], rowCount: 0 };
    });
    return { client: { query }, calls };
  }

  function services(rows: ReturnType<typeof allergyRow>[]) {
    const fake = recordedAllergiesClient(rows);
    const repository = repositoryWith(fake.client);
    return {
      allergies: new AllergiesService(repository as never),
      prescriptions: new PrescriptionsService(repository as never, {} as never, noRoutes as never),
      calls: fake.calls,
    };
  }
  const markedInError = { expectedRowVersion: 1, reason: 'Recorded on the wrong patient' };

  it('keeps warning here for an allergy recorded at another facility until that facility marks it entered in error', async () => {
    const { allergies, prescriptions, calls } = services([allergyRow({ id: otherAllergyId, facilityId: otherFacilityId,
      createdByMembershipId: otherMembershipId, substance: 'Penicillin', reaction: 'Anaphylaxis', severity: 'severe' })]);
    const shown = tokenFor([{ id: otherAllergyId, substance: 'Penicillin' }]);
    const before = await allergies.check(context, patientId, { medicationDisplay: 'Amoxicillin 500 mg' });
    expect(before).toMatchObject({ acknowledgementRequired: true, warningToken: shown,
      matches: [{ allergyId: otherAllergyId, substance: 'Penicillin', recordedHere: false }] });
    await expect(prescriptions.create(context, patientId, encounterId, amoxicillin, 'key-12345678'))
      .rejects.toMatchObject({ status: 409, code: 'ALLERGY_ACKNOWLEDGEMENT_REQUIRED',
        errors: expect.arrayContaining([{ field: 'allergyAcknowledgement.warningToken', messages: [shown] }]) });

    // This facility cannot mark it, so it keeps warning here.
    await expect(allergies.markEnteredInError(context, patientId, otherAllergyId, markedInError))
      .rejects.toMatchObject({ status: 409, code: 'ALLERGY_RECORDED_ELSEWHERE' });
    expect((await allergies.check(context, patientId, { medicationDisplay: 'Amoxicillin 500 mg' })).warningToken).toBe(shown);

    // Once the recording facility marks it, it stops warning here: no reason is asked for, none is stored.
    await allergies.markEnteredInError(otherContext, patientId, otherAllergyId, markedInError);
    await expect(allergies.check(context, patientId, { medicationDisplay: 'Amoxicillin 500 mg' }))
      .resolves.toEqual({ matches: [], acknowledgementRequired: false, warningToken: tokenFor([]) });
    await expect(prescriptions.create(context, patientId, encounterId, amoxicillin, 'key-12345679'))
      .resolves.toMatchObject({ id: prescriptionRow.id });
    expect(calls.some((call) => /prescription_allergy_acknowledgements/.test(call.sql))).toBe(false);
  });

  it('warns for an active allergy beside one entered in error, and the reason covers only the active one', async () => {
    const { allergies, prescriptions, calls } = services([
      allergyRow({ substance: 'Penicillin', reaction: 'Anaphylaxis', severity: 'severe', status: 'entered_in_error',
        enteredInErrorBy: accountId, enteredInErrorAt: new Date(), enteredInErrorReason: 'Recorded on the wrong patient',
        rowVersion: '2' }),
      allergyRow({ id: otherAllergyId, substance: 'Amoxicillin', reaction: 'Hives', severity: 'moderate' }),
    ]);
    const result = await allergies.check(context, patientId, { medicationDisplay: 'Amoxicillin 500 mg' });
    expect(result.matches.flatMap((match) => match.allergyIds ?? [match.allergyId])).toEqual([otherAllergyId]);
    expect(result.warningToken).toBe(tokenFor([{ id: otherAllergyId, substance: 'Amoxicillin' }]));
    await prescriptions.create(context, patientId, encounterId, { ...amoxicillin, allergyAcknowledgement: {
      reason: 'Hives only, years ago; antihistamine on the ward', warningToken: result.warningToken } }, 'key-12345678');
    const acknowledgement = calls.find((call) => /insert into ehr\.prescription_allergy_acknowledgements/.test(call.sql));
    expect(acknowledgement?.values[6]).toEqual([otherAllergyId]);
  });

  it('runs, in the database suite, the read the check sends, word for word', async () => {
    const { allergies, calls } = services([]);
    await allergies.check(context, patientId, { medicationDisplay: 'Amoxicillin 500 mg' });
    const sent = calls.find((call) => /from ehr\.recorded_allergies/.test(call.sql));
    expect(sent?.values).toEqual([patientId]);
    const words = (text: string) => text.replace(/\s+/g, ' ').trim();
    // The database suite shows, under row-level security at the recording facility and at another one,
    // that this read stops returning an allergy once it is marked entered in error; it must keep testing
    // the read the code sends.
    const suite = readFileSync(
      join(__dirname, '../../../test/database/recorded-allergies-entered-in-error.integration.sql'), 'utf8');
    const suiteRead = /create function pg_temp\.allergies_for_check\(uuid\)[\s\S]*?as \$\$([\s\S]*?)\$\$/
      .exec(suite)?.[1];
    // ID-8b: the read also reaches a record linked by a merge (identity.patient_record_ids, which the merge-link
    // suite tests). Word for word apart from that one filter, whichever of the two forms the suite holds.
    const unlinked = (text: string) => words(text).replace(
      'patient_id = any((select identity.patient_record_ids($1::uuid))::uuid[])', 'patient_id = $1');
    expect(sent?.sql).toContain('patient_id = any((select identity.patient_record_ids($1::uuid))::uuid[])');
    expect(unlinked(suiteRead ?? 'pg_temp.allergies_for_check is missing'))
      .toBe(unlinked(sent?.sql ?? 'no allergy read was sent'));
  });
});

describe('the patient\'s own allergies until their first save: what their old Health ID kept (0062)', () => {
  const kept = new Date('2025-03-02T10:00:00Z');
  const own = (allergies: string | null, oldHealthId: boolean): [RegExp, unknown[]] =>
    [/imported_patient_health_profiles/, [{ allergies, updated_at: kept, old_health_id: oldHealthId, readable: true }]];
  const old = (allergies: string | null) => own(allergies, true);
  const services = (...answers: [RegExp, unknown[]][]) => {
    const fake = fakeClient(answers);
    return { ...fake, allergies: new AllergiesService(repositoryWith(fake.client) as never) };
  };

  it('answers them word for word in the list and the emergency read, also where the check knows no such medicine', async () => {
    const words = 'Groundnuts (lips swell)\nAgbo from the market';
    const { client, allergies } = services(old(words));
    const listed = await allergies.list(context, patientId, false);
    expect(listed).toEqual({ recorded: [], patientReported: { allergies: words, updatedAt: kept, fromOldHealthId: true } });
    const emergency = await emergencyAllergies(client as never, patientId, facilityId);
    expect(emergency.patientReported)
      .toEqual({ source: 'patient_reported', allergies: words, updatedAt: kept, fromOldHealthId: true });
    const check = await allergies.check(context, patientId, { medicationDisplay: 'Amoxicillin 500 mg' });
    expect(check.matches).toEqual([]);
  });

  it('answers a text longer than a patient can type here whole, and checks all of it', async () => {
    const words = `${'Itching after a long walk in the sun. '.repeat(40)}Also Septrin`;
    const { allergies } = services(old(words));
    expect(words.length).toBeGreaterThan(1000);
    expect((await allergies.list(context, patientId, false)).patientReported.allergies).toBe(words);
    const check = await allergies.check(context, patientId, { medicationDisplay: 'Co-trimoxazole 480 mg' });
    expect(check.acknowledgementRequired).toBe(true);
  });

  it('warns at prescribing as for the patient\'s own text, and says that it comes from the old Health ID', async () => {
    const check = async (answer: [RegExp, unknown[]]) => (await services(answer).allergies
      .check(context, patientId, { medicationDisplay: 'Co-trimoxazole 480 mg' }));
    const fromOld = await check(old('Septrin; groundnuts'));
    expect(fromOld.acknowledgementRequired).toBe(true);
    expect(fromOld.matches).toEqual([expect.objectContaining({ source: 'patient_reported', substance: 'Septrin',
      message: expect.stringMatching(/Kept from the patient's old Health ID, not checked by a clinician\.$/) })]);
    const saved = await check(own('Septrin; groundnuts', false));
    expect(saved.matches).toEqual([expect.objectContaining({ source: 'patient_reported', substance: 'Septrin',
      message: expect.stringMatching(/Entered by the patient in their Health ID portal, not checked by a clinician\.$/) })]);
  });

  it('keeps a reason given for the old text while the patient saves the same allergy, and asks again when it changed', async () => {
    // The doctor is shown the warning on the old text; the patient saves for the first time; the doctor sends the reason.
    const { warningToken: shown } = await services(old('Septrin')).allergies
      .check(context, patientId, { medicationDisplay: 'Co-trimoxazole 480 mg' });
    const create = (saved: string | null) => {
      const { client } = fakeClient([own(saved, false),
        [/insert into ehr\.prescriptions/, [{ id: '123e4567-e89b-42d3-a456-426614174020', encounterId, patientId, facilityId }]]]);
      const service = new PrescriptionsService(repositoryWith(client) as never, {} as never,
        { summaries: async () => new Map(), summary: async () => null, crossFacilityOrdersEnabled: async () => false } as never);
      return service.create(context, patientId, encounterId, { medicationDisplay: 'Co-trimoxazole 480 mg',
        frequency: 'Twice daily', instructions: 'After food', status: OrderStatus.Active,
        allergyAcknowledgement: { reason: 'Tolerated it last year; observe', warningToken: shown } }, 'key-12345678');
    };
    await expect(create('septrin')).resolves.toBeDefined();
    await expect(create('Septrin made my face swell')).rejects.toMatchObject({ status: 409, code: 'ALLERGY_ACKNOWLEDGEMENT_REQUIRED' });
    await expect(create(null)).resolves.toBeDefined();
  });

  it.each([null, '', '  \n ', '-', '?', 'None', 'none.', 'NIL', 'NKDA', 'N/A', 'No known allergy', 'Nothing',
    'No  known allergies', 'Allergies: none', 'No known food or drug allergies'])(
    'reads an old %j as nothing reported, never as "no known allergies"', async (text) => {
      const { client, allergies } = services(old(text));
      expect((await allergies.list(context, patientId, false)).patientReported)
        .toEqual({ allergies: null, updatedAt: null, fromOldHealthId: false });
      expect((await emergencyAllergies(client as never, patientId, facilityId)).patientReported)
        .toEqual({ source: 'patient_reported', allergies: null, updatedAt: null, fromOldHealthId: false });
    });

  it.each(['None at first, now penicillin', 'Food allergies - NKDA', 'Food allergy na', 'Unknown', '[ ] No known allergies'])(
    'keeps an old %j whole: it names an allergy, or may', async (text) => {
      const { client } = services(old(text));
      expect((await patientReportedAllergies(client as never, patientId)).text).toBe(text);
    });

  it('quotes the entry of an old list that matched, and never shows the entries on their own', async () => {
    const list = ['Dust makes me sneeze', 'Penicillin: rash, vomiting', 'cat hair'];
    const { client, allergies } = services([/imported_patient_health_profiles/, [{ allergies: list.join(', '), updated_at: kept,
      old_health_id: true, old_entries: list, readable: true }]]);
    const check = await allergies.check(context, patientId, { medicationDisplay: 'Amoxicillin 500 mg' });
    expect(JSON.stringify(check)).toContain('The whole line: “Penicillin: rash, vomiting”.');
    expect(JSON.stringify(check)).not.toContain('cat hair');
    const shown = { allergies: list.join(', '), updatedAt: kept, fromOldHealthId: true };
    expect((await allergies.list(context, patientId, false)).patientReported).toEqual(shown);
    expect((await emergencyAllergies(client as never, patientId, facilityId)).patientReported).toEqual({ source: 'patient_reported', ...shown });
  });

  it('leaves the patient\'s own saved "None" as they wrote it', async () => {
    const { client } = services(own('None', false));
    expect(await patientReportedAllergies(client as never, patientId))
      .toEqual({ text: 'None', updatedAt: kept, fromOldHealthId: false });
  });

  it('fails the list, the emergency read and the check when the texts can\'t be read, never answering "nothing reported"', async () => {
    const { client } = fakeClient([]);
    const query = client.query;
    const failing = { query: jest.fn(async (sql: string, values?: unknown[]) => {
      if (sql === PATIENT_OWN_ALLERGIES_SQL) throw new Error('permission denied for table imported_patient_health_profiles');
      return query(sql, values);
    }) };
    const allergies = new AllergiesService(repositoryWith(failing) as never);
    await expect(allergies.list(context, patientId, false)).rejects.toThrow('permission denied');
    await expect(allergies.check(context, patientId, { medicationDisplay: 'Amoxicillin' })).rejects.toThrow('permission denied');
    await expect(emergencyAllergies(failing as never, patientId, facilityId)).rejects.toThrow('permission denied');
  });

  it.each([[[{ allergies: null, updated_at: null, old_health_id: null, readable: false }]],
    [[{ allergies: null, updated_at: null, old_health_id: null, readable: null }]], [[]]])(
    'refuses with 403 when row-level security hides the records (access ended meanwhile): %j', async (rows) => {
      const { client, allergies } = services([/imported_patient_health_profiles/, rows]);
      const refused = { status: 403, code: 'CONSENT_REQUIRED' };
      await expect(allergies.list(context, patientId, false)).rejects.toMatchObject(refused);
      await expect(allergies.check(context, patientId, { medicationDisplay: 'Amoxicillin' })).rejects.toMatchObject(refused);
      await expect(emergencyAllergies(client as never, patientId, facilityId)).rejects.toMatchObject(refused);
    });

  it('reads both texts in one statement, for the chart patient alone (one snapshot: a first save can\'t fall between)', async () => {
    const { client, calls } = services(old('Septrin'));
    await patientReportedAllergies(client as never, patientId);
    expect(calls).toEqual([{ sql: PATIENT_OWN_ALLERGIES_SQL, values: [patientId] }]);
  });

  it('runs, in the database suite, the read the services send, word for word', () => {
    const words = (text: string) => text.replace(/\s+/g, ' ').trim();
    const suite = readFileSync(join(__dirname, '../../../test/database/recorded-allergies.integration.sql'), 'utf8');
    const suiteRead = /create function pg_temp\.patient_own_allergies\(uuid\)[\s\S]*?as \$\$([\s\S]*?)\$\$/.exec(suite)?.[1];
    expect(words(suiteRead ?? 'pg_temp.patient_own_allergies is missing')).toBe(words(PATIENT_OWN_ALLERGIES_SQL));
  });
});

describe('the prescription reads answer its stored allergy acknowledgements (0117)', () => {
  const prescriptionId = '123e4567-e89b-42d3-a456-426614174020';
  const otherPrescriptionId = '123e4567-e89b-42d3-a456-426614174021';
  const createdAt = new Date('2026-11-10T09:00:00Z');
  const stored = { id: '123e4567-e89b-42d3-a456-426614174030', prescriptionId, stage: 'create',
    reason: 'Tolerated amoxicillin in 2024; observe 30 minutes', createdBy: accountId, createdByMembershipId: membershipId,
    createdAt, matchedRecordedAllergyIds: [allergyId], patientReportedMatched: true, patientReportedTerms: ['penicillin'] };
  const noRoutes = { summaries: async () => new Map(), summary: async () => null, crossFacilityOrdersEnabled: async () => false };
  const row = (id: string) => ({ id, encounterId, patientId, facilityId, status: 'draft', cursorAt: '2026-11-10T09:00:00.000000Z' });

  function setup(rows: unknown[], acknowledgements: unknown[]) {
    const fake = fakeClient([
      [/from ehr\.prescription_allergy_acknowledgements/, acknowledgements],
      [/from ehr\.prescriptions/, rows],
    ]);
    let details: unknown;
    const repository = repositoryWith(fake.client);
    repository.run.mockImplementation(async (_c, _p, _a, _e, operation) => {
      const result = await operation(fake.client);
      details = result.details;
      return result.value;
    });
    const service = new PrescriptionsService(repository as never, {} as never, noRoutes as never);
    return { service, calls: fake.calls, details: () => details };
  }

  it('answers the stage, reason, who, when and what each covered on GET, and audits only the count', async () => {
    const { service, calls, details } = setup([row(prescriptionId)], [stored]);
    const result = await service.get(context, patientId, encounterId, prescriptionId) as unknown as Record<string, unknown>;
    const { prescriptionId: _omitted, ...answered } = stored;
    expect(result.allergyAcknowledgements).toEqual([answered]);
    expect(details()).toEqual({ allergyAcknowledgementCount: 1 });
    expect(JSON.stringify(details())).not.toContain('Tolerated');
    const read = calls.find((call) => /from ehr\.prescription_allergy_acknowledgements/.test(call.sql));
    // Bound to the prescription, the patient and this facility (RLS checks the facility's read access too).
    expect(read?.values).toEqual([[prescriptionId], patientId, facilityId]);
    expect(read?.sql).toMatch(/order by created_at, id/);
  });

  it('answers an empty list for a prescription without an acknowledgement', async () => {
    const { service, details } = setup([row(prescriptionId)], []);
    const result = await service.get(context, patientId, encounterId, prescriptionId) as unknown as Record<string, unknown>;
    expect(result.allergyAcknowledgements).toEqual([]);
    expect(details()).toEqual({ allergyAcknowledgementCount: 0 });
  });

  it('answers each listed prescription with its own acknowledgements, and audits the total count', async () => {
    const { service, details } = setup([row(prescriptionId), row(otherPrescriptionId)],
      [stored, { ...stored, id: '123e4567-e89b-42d3-a456-426614174031', stage: 'activate' }]);
    const page = await service.list(context, patientId, encounterId, { limit: 20 } as never);
    const items = page.items as unknown as { id: string; allergyAcknowledgements: { stage: string }[] }[];
    expect(items.find((item) => item.id === prescriptionId)?.allergyAcknowledgements.map((item) => item.stage))
      .toEqual(['create', 'activate']);
    expect(items.find((item) => item.id === otherPrescriptionId)?.allergyAcknowledgements).toEqual([]);
    expect(details()).toEqual({ resultCount: 2, allergyAcknowledgementCount: 2 });
  });
});

describe('isValidAcknowledgementReason', () => {
  it('counts characters as the database does, so emoji count once', () => {
    expect(isValidAcknowledgementReason('Nil \u{1F600}\u{1F600}\u{1F600}')).toBe(false);
    expect(isValidAcknowledgementReason('Ok because ' + '\u{1F600}'.repeat(250))).toBe(true);
    expect(isValidAcknowledgementReason('Ok because ' + '\u{1F600}'.repeat(490))).toBe(false);
  });
});
