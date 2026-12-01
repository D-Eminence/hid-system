import type { PoolClient } from 'pg';
import type { DataAccessContext } from '../../common/request-context';
import { AllergiesService } from '../allergies/allergies.service';
import { DiagnosesService } from '../diagnoses/diagnoses.service';
import { EncountersService } from '../encounters/encounters.service';
import { LabRequestsService } from '../lab-requests/lab-requests.service';
import { PrescriptionsService } from '../prescriptions/prescriptions.service';
import { DiagnosisVerificationStatus, EncounterStatus, OrderStatus } from './clinical.dto';
import { ClinicalRepository } from './clinical.repository';
import { VISIT_FINISH_REASON } from './change-reason';
import { correctionRecordSql, isChartPatient, mergedCorrectionDetails } from './merged-record-correction';

/*
 * ID-8b, Q1: the chart of the record kept (T) corrects a linked source's (S)
 * existing rows by the five named state changes only. Fictional identifiers.
 * Each case runs the real ClinicalRepository (Identity, the scoped lookup and
 * the audit row) over a client that answers like the database with a live
 * link: the chart's record ids are {T, S}; a lookup on the chart patient alone
 * finds no row of S.
 */
const T = '123e4567-e89b-42d3-a456-426614176001';
const S = '123e4567-e89b-42d3-a456-426614176002';
const facilityId = '123e4567-e89b-42d3-a456-426614176003';
const otherFacilityId = '123e4567-e89b-42d3-a456-426614176013';
const accountId = '123e4567-e89b-42d3-a456-426614176004';
const membershipId = '123e4567-e89b-42d3-a456-426614176005';
const visitS = '123e4567-e89b-42d3-a456-426614176006';
const rowId = '123e4567-e89b-42d3-a456-426614176007';

const context = { correlationId: 'correlation-q1-0001', facilityId, membershipId, purposeOfUse: 'direct-care',
  authorization: 'Bearer staff', actor: { id: accountId, subject: 'staff:fictional', accountId, roles: ['doctor'],
    permissions: [], facilityIds: [facilityId], facilities: [], authenticationMethod: 'local' } } as unknown as DataAccessContext;

interface Call { sql: string; values: unknown[] }
type Answer = [RegExp, (values: unknown[]) => unknown[]];

/** A client that answers by the first matching statement and records each one. */
function fakeClient(answers: Answer[]) {
  const calls: Call[] = [];
  const query = jest.fn(async (sql: string, values: unknown[] = []) => {
    calls.push({ sql, values });
    const found = answers.find(([pattern]) => pattern.test(sql));
    const rows = found ? found[1](values) : [];
    return { rows, rowCount: rows.length };
  });
  return { client: { query } as unknown as PoolClient, calls };
}

/** The real repository over one transaction on the fake client; Identity allows the chart patient. */
function repositoryOver(client: PoolClient) {
  const database = { withTransaction: jest.fn(async (_context: unknown, operation: (c: PoolClient) => unknown) =>
    operation(client)) };
  const audit = { record: jest.fn(async () => undefined), recordWithClient: jest.fn(async () => undefined) };
  const identity = { authorize: jest.fn(async () => ({ allowed: true, breakGlass: false })) };
  return { repository: new ClinicalRepository(database as never, audit as never, identity as never), audit, identity };
}

/** The audit row the repository wrote last: under the chart patient, with its details. */
const lastAudit = (audit: { recordWithClient: jest.Mock }) =>
  (audit.recordWithClient.mock.calls.at(-1) as unknown[])[1] as { patientId: string; outcome: string;
    action: string; details: Record<string, unknown> };

/**
 * The statements every correction sends for a row of table: the chart read
 * (existsForRead, and the named correction's read of the row's patient) finds
 * it as S's; a lookup on the chart patient alone finds nothing; the lock and
 * the update answer only when they name S.
 */
function linkedRow(table: string, row: Record<string, unknown>, lockPatientAt: number, updatePatientAt: number,
  updated: (values: unknown[]) => Record<string, unknown>): Answer[] {
  return [
    [new RegExp(`^select 1 from ehr\\.${table}\\s+where id = \\$1 and patient_id = any\\(\\(select identity\\.patient_record_ids`),
      () => [{ one: 1 }]],
    [new RegExp(`^select 1 from ehr\\.${table} where id = \\$1 and patient_id = \\$2`), (values) => (values[1] === S ? [{ one: 1 }] : [])],
    [new RegExp(`^select patient_id::text as "patientId" from ehr\\.${table}`), () => [{ patientId: S }]],
    [/for (no key )?update$/, (values) => (values[lockPatientAt] === S ? [row] : [])],
    [new RegExp(`^\\s*update ehr\\.${table}`), (values) => (values[updatePatientAt] === S ? [updated(values)] : [])],
    [/from ehr\.record_versions/, () => [{ createdSeen: 1, reached: 0 }]],
  ];
}

const writes = (calls: Call[], table: string) => calls.filter((call) => new RegExp(`^\\s*update ehr\\.${table}`).test(call.sql));
const inserts = (calls: Call[]) => calls.filter((call) => /insert into ehr\./.test(call.sql));

describe('ID-8b, Q1: the helpers', () => {
  it('compares patients without letter case and adds viaMerge and the row\'s own patient only for a linked record', () => {
    expect(isChartPatient(T.toUpperCase(), T)).toBe(true);
    expect(mergedCorrectionDetails(T, T.toUpperCase())).toEqual({});
    expect(mergedCorrectionDetails(S.toUpperCase(), T)).toEqual({ viaMerge: true, recordPatientId: S });
  });

  it('finds the row\'s patient through the chart\'s record ids, never with a lock', () => {
    expect(correctionRecordSql('prescriptions', true)).toContain(
      'where id = $1 and patient_id = any((select identity.patient_record_ids($2::uuid))::uuid[]) and facility_id = $3 and encounter_id = $4');
    expect(correctionRecordSql('encounters', false)).not.toContain('encounter_id');
    for (const table of ['prescriptions', 'diagnoses', 'lab_requests', 'encounters'] as const) {
      expect(correctionRecordSql(table, table !== 'encounters')).not.toMatch(/for (no key )?update|for share/);
    }
  });
});

describe('ID-8b, Q1 (1): stop or hold a linked record\'s medicine from the kept record\'s chart', () => {
  const noRoutes = { summaries: jest.fn(async () => new Map()), summary: jest.fn(async () => null),
    crossFacilityOrdersEnabled: async () => false };
  const prescription = (status: OrderStatus) => ({ id: rowId, encounterId: visitS, patientId: S, facilityId, status,
    rowVersion: '3', medicationDisplay: 'Fictional amoxicillin 500 mg', medicationCode: null });
  function setup(status: OrderStatus) {
    // lock: [id, visit, patient, facility]; update: [..., $7 patient].
    const { client, calls } = fakeClient(linkedRow('prescriptions', prescription(status), 2, 6,
      (values) => ({ ...prescription(values[0] as OrderStatus), rowVersion: '4' })));
    const { repository, audit, identity } = repositoryOver(client);
    return { service: new PrescriptionsService(repository, {} as never, noRoutes as never), calls, audit, identity };
  }

  it.each([[OrderStatus.Active, OrderStatus.Cancelled], [OrderStatus.Active, OrderStatus.OnHold],
    [OrderStatus.OnHold, OrderStatus.Cancelled]] as const)('MR-Q1-1: %s to %s, written on the row\'s own patient',
    async (from, to) => {
      const { service, calls, audit, identity } = setup(from);
      const row = await service.update(context, T, visitS, rowId, { status: to, expectedRowVersion: 3,
        changeReason: 'Recorded on the wrong record before the merge' } as never);
      expect(row).toMatchObject({ id: rowId, patientId: S, status: to });
      // Identity is asked for the chart patient, as for any write from this chart.
      expect(identity.authorize).toHaveBeenCalledWith(T, 'write_records', 'direct-care', context);
      // The row lock and the update name the row's own patient; nothing is inserted.
      const lock = calls.find((call) => /for update$/.test(call.sql))!;
      expect(lock.values).toEqual([rowId, visitS, S, facilityId]);
      expect(writes(calls, 'prescriptions').map((call) => call.values[6])).toEqual([S]);
      expect(inserts(calls)).toEqual([]);
      // The command's own audit row, under the chart patient, naming the linked record.
      expect(lastAudit(audit)).toMatchObject({ action: 'ehr.prescription.update', patientId: T, outcome: 'success',
        details: { rowVersion: '4', viaMerge: true, recordPatientId: S } });
    });

  it.each([
    ['an edit of its frequency', { frequency: 'Twice daily', expectedRowVersion: 3, changeReason: 'Change' }],
    ['a stop that also edits its instructions', { status: OrderStatus.Cancelled, instructions: 'x', expectedRowVersion: 3,
      changeReason: 'Change' }],
    ['a resume (activation)', { status: OrderStatus.Active, expectedRowVersion: 3, changeReason: 'Resume' }],
    ['a completion', { status: OrderStatus.Completed, expectedRowVersion: 3, changeReason: 'Done' }],
    ['entering it in error', { status: OrderStatus.EnteredInError, expectedRowVersion: 3, changeReason: 'Wrong' }],
  ])('refuses %s as for a prescription not on this chart (404), writing nothing', async (_label, input) => {
    const { service, calls, audit } = setup(OrderStatus.Active);
    await expect(service.update(context, T, visitS, rowId, input as never))
      .rejects.toMatchObject({ status: 404, code: 'CLINICAL_RESOURCE_NOT_FOUND' });
    expect(writes(calls, 'prescriptions')).toEqual([]);
    expect(lastAudit(audit)).toMatchObject({ outcome: 'failure', patientId: T, details: { reason: 'not_found' } });
  });

  it('refuses the same status again on a linked record\'s prescription (409), writing nothing', async () => {
    const { service, calls } = setup(OrderStatus.Cancelled);
    await expect(service.update(context, T, visitS, rowId, { status: OrderStatus.Cancelled, expectedRowVersion: 3,
      changeReason: 'Stop' } as never)).rejects.toMatchObject({ status: 409, code: 'INVALID_PRESCRIPTION_TRANSITION' });
    expect(writes(calls, 'prescriptions')).toEqual([]);
  });

  it('keeps a new prescription on a linked record\'s visit refused: every create writes the chart patient', async () => {
    const { service, calls } = setup(OrderStatus.Active);
    await expect(service.create(context, T, visitS, { medicationDisplay: 'Fictional', frequency: 'Daily',
      instructions: 'x', status: OrderStatus.Active } as never, 'key-q1-0001'))
      .rejects.toMatchObject({ status: 404, code: 'CLINICAL_RESOURCE_NOT_FOUND' });
    expect(inserts(calls)).toEqual([]);
  });
});

describe('ID-8b, Q1 (2) and F13: mark a linked record\'s allergy entered in error from the kept record\'s chart', () => {
  const allergy = (overrides: Record<string, unknown> = {}) => ({ id: rowId, patientId: S, facilityId, createdBy: accountId,
    createdByMembershipId: membershipId, substance: 'Fictional penicillin', reaction: 'Rash', severity: 'moderate',
    status: 'active', enteredInErrorBy: null, enteredInErrorAt: null, enteredInErrorReason: null, rowVersion: '1',
    createdAt: new Date('2026-11-01T08:00:00Z'), updatedAt: new Date('2026-11-01T08:00:00Z'), ...overrides });
  function setup(row = allergy()) {
    const { client, calls } = fakeClient([
      // The list and the correction's read go through the chart's record ids and find S's allergy.
      [/patient_id = any\(\(select identity\.patient_record_ids/, () => [row]],
      // The lock names the allergy's own patient.
      [/where id = \$1 and patient_id = \$2 for update$/, (values) => (values[1] === S ? [row] : [])],
      [/^\s*update ehr\.recorded_allergies/, (values) => (values[3] === S
        ? [{ ...row, status: 'entered_in_error', rowVersion: '2' }] : [])],
    ]);
    const { repository, audit, identity } = repositoryOver(client);
    return { service: new AllergiesService(repository), calls, audit, identity };
  }

  it('MR-Q1-2: the list offers it (recordedHere: recorded at this facility) and the command marks it', async () => {
    const { service, calls, audit, identity } = setup();
    const list = await service.list(context, T, false);
    expect(list.recorded).toEqual([expect.objectContaining({ id: rowId, patientId: S, recordedHere: true })]);
    const marked = await service.markEnteredInError(context, T, rowId, { expectedRowVersion: 1,
      reason: 'Recorded on the wrong record before the merge' });
    expect(marked).toMatchObject({ id: rowId, patientId: S, status: 'entered_in_error', recordedHere: true });
    expect(identity.authorize).toHaveBeenLastCalledWith(T, 'write_records', 'direct-care', context);
    const update = calls.find((call) => /^\s*update ehr\.recorded_allergies/.test(call.sql))!;
    expect(update.values).toEqual([accountId, 'Recorded on the wrong record before the merge', rowId, S, facilityId, 1]);
    expect(lastAudit(audit)).toMatchObject({ action: 'ehr.allergy.entered-in-error', patientId: T, outcome: 'success',
      details: { rowVersion: '2', viaMerge: true, recordPatientId: S } });
  });

  it('still refuses one recorded at another facility (409), before any lock: recordedHere is false there', async () => {
    const { service, calls } = setup(allergy({ facilityId: otherFacilityId }));
    expect((await service.list(context, T, false)).recorded[0]).toMatchObject({ recordedHere: false });
    await expect(service.markEnteredInError(context, T, rowId, { expectedRowVersion: 1, reason: 'Wrong record' }))
      .rejects.toMatchObject({ status: 409, code: 'ALLERGY_RECORDED_ELSEWHERE' });
    expect(calls.some((call) => /for update/.test(call.sql))).toBe(false);
  });

  it('keeps a new allergy on the chart patient alone', async () => {
    const { client, calls } = fakeClient([[/insert into ehr\.idempotency_keys/, () => [{ id: 'key' }]],
      [/insert into ehr\.recorded_allergies/, (values) => [allergy({ patientId: values[0] })]]]);
    const { repository } = repositoryOver(client);
    await new AllergiesService(repository).create(context, T, { substance: 'Fictional latex', severity: 'mild' } as never,
      'key-q1-0002');
    expect(calls.find((call) => /insert into ehr\.recorded_allergies/.test(call.sql))!.values[0]).toBe(T);
  });
});

describe('ID-8b, Q1 (3): mark a linked record\'s diagnosis entered in error from the kept record\'s chart', () => {
  const diagnosis = (verificationStatus: string) => ({ id: rowId, encounterId: visitS, patientId: S, facilityId,
    codeSystem: 'ICD-10', code: 'B50.9', display: 'Fictional malaria', clinicalStatus: 'active', verificationStatus,
    rowVersion: '2' });
  function setup(verificationStatus = 'confirmed') {
    const { client, calls } = fakeClient(linkedRow('diagnoses', diagnosis(verificationStatus), 2, 6,
      (values) => ({ ...diagnosis(String(values[1])), rowVersion: '3' })));
    const { repository, audit } = repositoryOver(client);
    return { service: new DiagnosesService(repository), calls, audit };
  }

  it('MR-Q1-3: marks it, on the row\'s own patient, audited under the chart', async () => {
    const { service, calls, audit } = setup();
    const row = await service.update(context, T, visitS, rowId, { verificationStatus: DiagnosisVerificationStatus.EnteredInError,
      expectedRowVersion: 2, changeReason: 'Recorded on the wrong record before the merge' } as never);
    expect(row).toMatchObject({ patientId: S, verificationStatus: 'entered_in_error' });
    expect(writes(calls, 'diagnoses').map((call) => call.values[6])).toEqual([S]);
    expect(lastAudit(audit)).toMatchObject({ action: 'ehr.diagnosis.update', patientId: T,
      details: { rowVersion: '3', viaMerge: true, recordPatientId: S } });
  });

  it.each([
    ['its notes', { notes: 'Changed', expectedRowVersion: 2, changeReason: 'Edit' }],
    ['entered in error with a new clinical status', { verificationStatus: DiagnosisVerificationStatus.EnteredInError,
      clinicalStatus: 'resolved', expectedRowVersion: 2, changeReason: 'Edit' }],
    ['refuting it', { verificationStatus: DiagnosisVerificationStatus.Refuted, expectedRowVersion: 2, changeReason: 'Edit' }],
  ])('refuses an edit of %s as for a diagnosis not on this chart (404)', async (_label, input) => {
    const { service, calls } = setup();
    await expect(service.update(context, T, visitS, rowId, input as never))
      .rejects.toMatchObject({ status: 404, code: 'CLINICAL_RESOURCE_NOT_FOUND' });
    expect(writes(calls, 'diagnoses')).toEqual([]);
  });

  it('refuses one already entered in error (409), writing nothing', async () => {
    const { service, calls } = setup('entered_in_error');
    await expect(service.update(context, T, visitS, rowId, { verificationStatus: DiagnosisVerificationStatus.EnteredInError,
      expectedRowVersion: 2, changeReason: 'Again' } as never))
      .rejects.toMatchObject({ status: 409, code: 'DIAGNOSIS_ALREADY_ENTERED_IN_ERROR' });
    expect(writes(calls, 'diagnoses')).toEqual([]);
  });
});

describe('ID-8b, Q1 (4): cancel a linked record\'s open lab request from the kept record\'s chart', () => {
  const request = (status: OrderStatus) => ({ id: rowId, encounterId: visitS, patientId: S, facilityId, status,
    rowVersion: '1', testCodeSystem: 'HID-LAB', testCode: 'FBC', testDisplay: 'Fictional blood count', priority: 'routine' });
  function setup(status: OrderStatus) {
    const routes = { summaries: jest.fn(async () => new Map()), summary: jest.fn(async () => null),
      crossFacilityOrdersEnabled: async () => false };
    const { client, calls } = fakeClient(linkedRow('lab_requests', request(status), 2, 5,
      (values) => ({ ...request(values[1] as OrderStatus), rowVersion: '2', createdAtExact: '2026-11-18T08:00:00.000001Z' })));
    const { repository, audit } = repositoryOver(client);
    const labApi = { acceptEhrOrder: jest.fn() };
    return { service: new LabRequestsService(repository, labApi as never, routes as never), calls, audit, routes, labApi };
  }

  it.each([OrderStatus.Active, OrderStatus.OnHold])('MR-Q1-4: cancels one %s, its route read under its own patient',
    async (from) => {
      const { service, calls, audit, routes, labApi } = setup(from);
      const answer = await service.update(context, T, visitS, rowId, { status: OrderStatus.Cancelled, expectedRowVersion: 1,
        changeReason: 'Not needed after the merge' } as never);
      expect(answer).toMatchObject({ patientId: S, status: 'cancelled', labWorkItem: null, labHandoff: null });
      // C4 answers an order only under its own patient.
      expect(routes.summary.mock.calls.map((call) => (call as unknown[])[3])).toEqual([S]);
      expect(calls.find((call) => /for no key update$/.test(call.sql))!.values).toEqual([rowId, visitS, S, facilityId]);
      expect(writes(calls, 'lab_requests').map((call) => call.values[5])).toEqual([S]);
      expect(labApi.acceptEhrOrder).not.toHaveBeenCalled();
      expect(lastAudit(audit)).toMatchObject({ action: 'ehr.lab-request.update', patientId: T,
        details: { rowVersion: '2', viaMerge: true, recordPatientId: S } });
    });

  it.each([
    ['a priority change', { priority: 'stat', expectedRowVersion: 1, changeReason: 'Edit' }],
    ['a cancel that also edits its clinical information', { status: OrderStatus.Cancelled, clinicalInformation: 'x',
      expectedRowVersion: 1, changeReason: 'Edit' }],
    ['a hold', { status: OrderStatus.OnHold, expectedRowVersion: 1, changeReason: 'Hold' }],
  ])('refuses %s as for a request not on this chart (404)', async (_label, input) => {
    const { service, calls } = setup(OrderStatus.Active);
    await expect(service.update(context, T, visitS, rowId, input as never))
      .rejects.toMatchObject({ status: 404, code: 'CLINICAL_RESOURCE_NOT_FOUND' });
    expect(writes(calls, 'lab_requests')).toEqual([]);
  });

  it('refuses one already cancelled (409) and keeps sending to Lab on the chart patient alone (404)', async () => {
    const cancelled = setup(OrderStatus.Cancelled);
    await expect(cancelled.service.update(context, T, visitS, rowId, { status: OrderStatus.Cancelled, expectedRowVersion: 1,
      changeReason: 'Again' } as never)).rejects.toMatchObject({ status: 409, code: 'INVALID_LAB_REQUEST_TRANSITION' });
    const active = setup(OrderStatus.Active);
    await expect(active.service.sendToLab(context, T, visitS, rowId, { expectedRowVersion: 1 } as never))
      .rejects.toMatchObject({ status: 404, code: 'CLINICAL_RESOURCE_NOT_FOUND' });
    expect(active.labApi.acceptEhrOrder).not.toHaveBeenCalled();
  });
});

describe('ID-8b, Q1 (5) and F15: end a linked record\'s visit from the kept record\'s chart', () => {
  const visit = (status: EncounterStatus) => ({ id: visitS, patientId: S, facilityId, createdBy: accountId,
    createdByMembershipId: membershipId, encounterNumber: null, encounterType: 'ambulatory', status,
    startedAt: new Date('2026-11-17T08:00:00Z'), endedAt: null, chiefComplaint: 'Fever', rowVersion: '2',
    createdAt: new Date('2026-11-17T08:00:00Z'), updatedAt: new Date('2026-11-17T08:00:00Z'), importedPaperRecords: false });
  function setup(status: EncounterStatus) {
    // lock: [id, patient, facility]; update: [status, endedAt, chiefComplaint, id, $5 patient, ...].
    const { client, calls } = fakeClient(linkedRow('encounters', visit(status), 1, 4,
      (values) => ({ ...visit(values[0] as EncounterStatus), rowVersion: '3' })));
    const { repository, audit, identity } = repositoryOver(client);
    const service = new EncountersService(repository);
    return { service, calls, audit, identity };
  }

  it('MR-Q1-5 (F15): finishes an in-progress visit shown on the chart, with the fixed reason, on its own patient',
    async () => {
      const { service, calls, audit, identity } = setup(EncounterStatus.InProgress);
      const row = await service.update(context, T, visitS, { status: EncounterStatus.Completed,
        endedAt: '2026-11-17T10:00:00Z', expectedRowVersion: 2 } as never);
      expect(row).toMatchObject({ id: visitS, patientId: S, status: 'completed' });
      expect(identity.authorize).toHaveBeenCalledWith(T, 'write_records', 'direct-care', context);
      expect(calls.find((call) => /for update$/.test(call.sql))!.values).toEqual([visitS, S, facilityId]);
      expect(writes(calls, 'encounters').map((call) => call.values[4])).toEqual([S]);
      const reason = calls.find((call) => /set_config\('app\.change_reason'/.test(call.sql))!;
      expect(reason.values).toEqual([VISIT_FINISH_REASON]);
      expect(lastAudit(audit)).toMatchObject({ action: 'ehr.encounter.update', patientId: T,
        details: { rowVersion: '3', fixedReason: 'visit_finish', viaMerge: true, recordPatientId: S } });
    });

  it.each([EncounterStatus.Planned, EncounterStatus.InProgress, EncounterStatus.OnHold])(
    'cancels a linked record\'s %s visit, with a typed reason', async (from) => {
      const { service, calls, audit } = setup(from);
      await expect(service.update(context, T, visitS, { status: EncounterStatus.Cancelled, expectedRowVersion: 2,
        changeReason: 'Opened on the wrong record' } as never)).resolves.toMatchObject({ status: 'cancelled', patientId: S });
      expect(writes(calls, 'encounters')).toHaveLength(1);
      expect(lastAudit(audit)).toMatchObject({ details: { viaMerge: true, recordPatientId: S } });
    });

  it.each([
    ['a start', EncounterStatus.Planned, { status: EncounterStatus.InProgress }],
    ['a hold', EncounterStatus.InProgress, { status: EncounterStatus.OnHold, changeReason: 'Hold' }],
    ['entering it in error', EncounterStatus.InProgress, { status: EncounterStatus.EnteredInError, changeReason: 'Wrong' }],
    ['a chief complaint edit', EncounterStatus.InProgress, { chiefComplaint: 'Cough', changeReason: 'Edit' }],
    ['a finish that also edits the chief complaint', EncounterStatus.InProgress,
      { status: EncounterStatus.Completed, chiefComplaint: 'Cough', changeReason: 'Edit' }],
  ] as const)('refuses %s as for a visit not on this chart (404)', async (_label, from, change) => {
    const { service, calls } = setup(from);
    await expect(service.update(context, T, visitS, { expectedRowVersion: 2, ...change } as never))
      .rejects.toMatchObject({ status: 404, code: 'CLINICAL_RESOURCE_NOT_FOUND' });
    expect(writes(calls, 'encounters')).toEqual([]);
  });

  it('refuses to finish a linked record\'s visit that is not in progress (409), writing nothing', async () => {
    const { service, calls } = setup(EncounterStatus.Planned);
    await expect(service.update(context, T, visitS, { status: EncounterStatus.Completed, expectedRowVersion: 2,
      changeReason: 'Done' } as never)).rejects.toMatchObject({ status: 409, code: 'INVALID_ENCOUNTER_TRANSITION' });
    expect(writes(calls, 'encounters')).toEqual([]);
  });
});
