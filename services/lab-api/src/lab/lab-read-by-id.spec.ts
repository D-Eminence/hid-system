import type { PoolClient } from 'pg';
import type { AuditService } from '../audit/audit.service';
import type { DatabaseService } from '../database/database.service';
import type { IdentityService } from '../identity/identity.service';
import { LabAccessionsService } from './lab-accessions.service';
import { LabExecutionsService } from './lab-executions.service';
import { LabOrderRouteAccess } from './order-route-access';
import { LabOwnWork } from './own-work-access';
import { PATIENT_READABLE_SQL } from './patient-readable';

// The reads by id other than an import's (lab-import-by-id.spec.ts), when the access ends after Identity's yes: the row
// policies then hide what is read next, and the answer was an order without results or an accession without samples.
const uuid = (n: number) => `${n}0000000-0000-4000-8000-000000000001`;
const [patientId, facilityId, accessionId, specimenId, executionId, resultId, workItemId, orderId] =
  [1, 2, 3, 4, 5, 6, 7, 8].map(uuid) as [string, string, string, string, string, string, string, string];
const contextWith = (permissions: string[]) => ({ correlationId: 'read-by-id', facilityId, membershipId: uuid(9),
  purposeOfUse: 'direct-care', actor: { id: 'a', subject: 'staff:reader', accountId: 'a0000000-0000-4000-8000-000000000001',
    roles: ['doctor'], permissions, facilityIds: [facilityId], facilities: [], authenticationMethod: 'local' } }) as never;
const staff = contextWith(['lab.accession.read', 'lab.execution.read', 'lab.result.released.read']);
const doctor = contextWith(['lab.result.released.read']);

type Turn = 'readable' | 'ends' | 'hidden' | 'own';
/**
 * One entry for each read: `readable` throughout, `ends` after the first row (what follows is hidden, and the rule says
 * no), `hidden` from the start, or `own`: the laboratory's own work, which its staff see without the grant that the rule
 * says no to. `ownWork` is the basis of each read there.
 */
function harness(turns: Turn[], { basis = 'none', allowed = true, ownWork = [] as string[] } = {}) {
  let turn = -1;
  const now = new Date('2026-12-30T10:00:00Z');
  const execution = { id: executionId, accession_id: accessionId, specimen_id: specimenId, requested_test_id: uuid(9), patient_id: patientId,
    facility_id: facilityId, status: 'completed', method: null, started_at: now, completed_at: now, row_version: '2',
    test_name: 'Haemoglobin', test_code: null, test_code_system: null };
  const revision = { result_id: resultId, version: '1', result_type: 'numeric', numeric_value: '6.1', text_value: null, unit: 'g/dL',
    reference_range: null, abnormal_flag: 'low', entered_at: now, entered_by: null, correction_reason: null, verified_at: now,
    released_at: now, invalidated_at: null };
  const client = { query: jest.fn(async (sql: string) => {
    const state = turns[turn]!;
    const first = (row: object) => ({ rows: state === 'hidden' ? [] : [row] });
    const later = (row: object) => ({ rows: state === 'readable' || state === 'own' ? [row] : [] });
    if (sql.includes('savepoint lab_own_work_access')) return { rows: [] };
    if (sql.includes('lab.own_work_access_for')) return { rows: [{ work_item_id: workItemId, basis: ownWork[turn] }] };
    if (sql === PATIENT_READABLE_SQL) return { rows: [{ allowed: state === 'readable' }] };
    if (sql.includes('lab.order_route_access_for')) return { rows: [{ outcome: basis === 'order-route' ? 'allowed' : 'none',
      route_id: basis === 'order-route' ? uuid(9) : null, work_item_id: workItemId }] };
    if (sql.includes('from lab.accessions where id=$1')) return first({ id: accessionId, accession_number: 'LAB-1', work_item_id: workItemId,
      patient_id: patientId, facility_id: facilityId, status: 'accessioned', priority: 'routine', row_version: '1', created_at: now });
    if (sql.includes('from lab.specimens where accession_id=$1')) return later({ id: specimenId, status: 'received', row_version: '3' });
    if (sql.includes('select patient_id::text from lab.specimens')) return first({ patient_id: patientId });
    if (sql.includes('select patient_id::text from lab.results')) return first({ patient_id: patientId });
    if (sql.includes('from lab.work_items')) return first({ id: workItemId, patient_id: patientId, source_ehr_order_id: orderId,
      source_ehr_order_version: '1', test_code_system: null, test_code: null, test_name: 'Haemoglobin', accepted_at: now });
    if (sql.includes('where e.id=$1')) return first(execution);
    if (sql.includes('where e.specimen_id=$1')) return later(execution);
    if (sql.includes('select id::text from lab.results where execution_id')) return later({ id: resultId });
    if (sql.includes('select r.id::text from lab.results r')) return later({ id: resultId });
    if (sql.includes('from lab.results where id=$1')) return later({ id: resultId, execution_id: executionId, status: 'released', current_version: '1' });
    if (sql.includes('from lab.result_revisions rr')) return later(revision);
    throw new Error(`unexpected ${sql}`);
  }) };
  const database = { withTransaction: jest.fn(async (_c: unknown, fn: (c: PoolClient) => Promise<unknown>) => {
    turn += 1; return fn(client as never); }) } as unknown as DatabaseService & { withTransaction: jest.Mock };
  const identity = { authorize: jest.fn().mockResolvedValue({ allowed, breakGlass: false }) } as unknown as IdentityService & { authorize: jest.Mock };
  const audit = { recordWithClient: jest.fn(), record: jest.fn() };
  const access = new LabOrderRouteAccess(identity, new LabOwnWork(ownWork.length > 0));
  return { accessions: new LabAccessionsService(database, audit as unknown as AuditService, access),
    executions: new LabExecutionsService(database, audit as unknown as AuditService, access), database, identity, audit, client };
}
type Harness = ReturnType<typeof harness>;

/** [the read, the call, its refusal, its 404, its audit row, what a full answer holds]. */
const READS: [string, (h: Harness) => Promise<unknown>, string, string, { action: string; resourceType: string; resourceId: string }, object][] = [
  ['an accession', (h) => h.accessions.get(staff, accessionId), 'LAB_OPERATION_ACCESS_DENIED', 'LAB_ACCESSION_NOT_FOUND',
    { action: 'lab.accession.read', resourceType: 'lab-accession', resourceId: accessionId }, { specimens: [{ id: specimenId }] }],
  ['an accession\'s samples', (h) => h.accessions.listSpecimens(staff, accessionId), 'LAB_OPERATION_ACCESS_DENIED', 'LAB_ACCESSION_NOT_FOUND',
    { action: 'lab.accession.read', resourceType: 'lab-accession', resourceId: accessionId }, { items: [{ id: specimenId }] }],
  ['a test', (h) => h.executions.get(staff, executionId), 'LAB_EXECUTION_ACCESS_DENIED', 'LAB_EXECUTION_NOT_FOUND',
    { action: 'lab.execution.read', resourceType: 'lab-execution', resourceId: executionId }, { result: { id: resultId } }],
  ['a sample\'s tests', (h) => h.executions.listForSpecimen(staff, specimenId), 'LAB_EXECUTION_ACCESS_DENIED', 'LAB_SPECIMEN_NOT_FOUND',
    { action: 'lab.execution.list', resourceType: 'lab-specimen', resourceId: specimenId }, { items: [{ id: executionId }] }],
  ['a result\'s full history', (h) => h.executions.getResultHistory(staff, resultId), 'LAB_EXECUTION_ACCESS_DENIED', 'LAB_RESULT_NOT_FOUND',
    { action: 'lab.result.history.read', resourceType: 'lab-result', resourceId: resultId }, { revisions: [{ numericValue: 6.1 }] }],
  ['a result\'s released history', (h) => h.executions.getResultHistory(doctor, resultId), 'LAB_EXECUTION_ACCESS_DENIED',
    'LAB_RESULT_NOT_FOUND', { action: 'lab.result.released.read', resourceType: 'lab-result', resourceId: resultId },
    { revisions: [{ numericValue: 6.1 }] }],
  ['the released results of an order', (h) => h.executions.listReleasedForEhrOrder(doctor, orderId), 'LAB_EXECUTION_ACCESS_DENIED',
    'LAB_WORK_ITEM_NOT_FOUND', { action: 'lab.result.released.read', resourceType: 'lab-work-item', resourceId: workItemId },
    { results: [{ revisions: [{ numericValue: 6.1 }] }] }],
];

describe('a laboratory read by id when the access ends during it', () => {
  it.each(READS)('%s: 403 with one denied row, never an answer without its contents, and never 404', async (_name, call, code, _missing, row) => {
    for (const second of ['ends', 'hidden'] as const) {
      const h = harness(['ends', second]);
      await expect(call(h)).rejects.toMatchObject({ status: 403, code });
      expect(h.database.withTransaction).toHaveBeenCalledTimes(2);
      expect(h.audit.recordWithClient).not.toHaveBeenCalled();
      expect(h.audit.record.mock.calls).toEqual([[expect.objectContaining({ ...row, outcome: 'denied', patientId, facilityId,
        details: { reason: 'row_policy' } })]]);
    }
  });

  it.each(READS)('%s: answered in full when the grant was replaced meanwhile', async (_name, call, _code, _missing, row, full) => {
    const h = harness(['ends', 'readable']);
    await expect(call(h)).resolves.toMatchObject(full);
    expect(h.audit.recordWithClient).toHaveBeenLastCalledWith(expect.anything(), expect.objectContaining({ ...row, outcome: 'success' }));
    expect(h.audit.record).not.toHaveBeenCalled();
  });

  it.each(READS)('%s: read once, and the rule asked after its last statement', async (_name, call, _code, _missing, _row, full) => {
    const h = harness(['readable']);
    await expect(call(h)).resolves.toMatchObject(full);
    expect(h.database.withTransaction).toHaveBeenCalledTimes(1);
    expect(h.audit.recordWithClient).toHaveBeenCalledTimes(1);
    expect(h.client.query.mock.calls.at(-1)?.[0]).toBe(PATIENT_READABLE_SQL);
  });

  it.each(READS)('%s: hidden from the start is the 404 of an id that does not exist, read once, without a word to Identity',
    async (_name, call, _code, missing) => {
      const h = harness(['hidden']);
      await expect(call(h)).rejects.toMatchObject({ status: 404, code: missing });
      expect(h.database.withTransaction).toHaveBeenCalledTimes(1);
      expect(h.identity.authorize).not.toHaveBeenCalled();
      expect(h.audit.record).not.toHaveBeenCalled(); expect(h.audit.recordWithClient).not.toHaveBeenCalled();
    });

  it.each(READS)('%s: Identity\'s no is 403 at once', async (_name, call, code) => {
    const h = harness(['readable'], { allowed: false });
    await expect(call(h)).rejects.toMatchObject({ status: 403, code });
    expect(h.database.withTransaction).toHaveBeenCalledTimes(1);
  });

  // Received work needs no consent, so the rule on consent is not asked of it, and its answer stays.
  it('a read on an order route is not asked about consent', async () => {
    const h = harness(['readable'], { basis: 'order-route', allowed: false });
    await expect(h.executions.get(staff, executionId)).resolves.toMatchObject({ id: executionId });
    expect(h.client.query.mock.calls.map(([sql]) => sql)).not.toContain(PATIENT_READABLE_SQL);
  });

  // A laboratory's own staff may hold the patient's grant as well. When it ends during the read, the work stays theirs.
  it.each(READS.filter(([, , , , row]) => !row.action.startsWith('lab.result.released')))(
    '%s: the laboratory\'s own work is answered in full when its reader\'s grant ends meanwhile', async (_name, call, _code, _missing, row, full) => {
      const h = harness(['own', 'own'], { ownWork: ['consent', 'own-work'] });
      await expect(call(h)).resolves.toMatchObject(full);
      expect(h.database.withTransaction).toHaveBeenCalledTimes(2);
      expect(h.identity.authorize).not.toHaveBeenCalled();
      expect(h.audit.record).not.toHaveBeenCalled();
      expect(h.audit.recordWithClient.mock.calls).toEqual([[expect.anything(), expect.objectContaining({ ...row, outcome: 'success',
        details: expect.objectContaining({ basis: 'own-work' }) })]]);
    });
});
