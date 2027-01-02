import type { PoolClient } from 'pg';
import type { AuditService } from '../audit/audit.service';
import type { DatabaseService } from '../database/database.service';
import type { IdentityService } from '../identity/identity.service';
import { LabImportsService } from './lab-imports.service';
import { PATIENT_READABLE_SQL } from './patient-readable';

const importId = 'b0000000-0000-4000-8000-000000000001', patientId = '10000000-0000-4000-8000-000000000001';
const facilityId = '30000000-0000-4000-8000-000000000001';
const context = { correlationId: 'import-by-id', facilityId, membershipId: '40000000-0000-4000-8000-000000000001', purposeOfUse: 'direct-care',
  actor: { id: 'a', subject: 'staff:doctor', accountId: '20000000-0000-4000-8000-000000000001', roles: ['doctor'], permissions: ['lab.import.read'],
    facilityIds: [facilityId], facilities: [], authenticationMethod: 'local' } } as never;
/** One entry per read: whether the row is there, and what the rule answers after the last statement. */
const harness = (reads: { row: boolean; readable?: boolean }[], decision = { allowed: true, breakGlass: false }) => {
  let turn = -1;
  const client = { query: jest.fn(async (sql: string) => {
    const now = reads[turn]!;
    if (sql === PATIENT_READABLE_SQL) return { rows: [{ allowed: now.readable }] };
    if (sql.includes('from lab.imported_evidence')) return { rows: now.row ? [{ id: importId, patient_id: patientId, facility_id: facilityId }] : [] };
    if (sql.includes('from lab.imported_observations')) return { rows: now.readable ? [{ id: 'o1', testName: 'Haemoglobin', value: '6.1' }] : [] };
    throw new Error(`unexpected ${sql}`);
  }) };
  const database = { withTransaction: jest.fn(async (_c: unknown, fn: (c: PoolClient) => Promise<unknown>) => { turn++; return fn(client as never); }) };
  const identity = { authorize: jest.fn().mockResolvedValue(decision) };
  const audit = { recordWithClient: jest.fn(), record: jest.fn() };
  return { service: new LabImportsService(database as unknown as DatabaseService, identity as unknown as IdentityService,
    audit as unknown as AuditService), database, identity, audit, client };
};
const denied = { action: 'lab.import.read', outcome: 'denied', patientId, resourceType: 'lab-imported-evidence', resourceId: importId,
  facilityId, details: { reason: 'row_policy' } };

describe('GET lab/imports/:importId when the access ends during the read', () => {
  it.each([['the row is hidden at the second read', [{ row: true, readable: false }, { row: false }]],
    ['the row is still shown at the second read (a received order)', [{ row: true, readable: false }, { row: true, readable: false }]]])(
    'answers 403 with one denied row, never an import without values and never 404: %s', async (_name, reads) => {
      const h = harness(reads);
      await expect(h.service.get(context, importId)).rejects.toMatchObject({ status: 403, code: 'LAB_IMPORT_ACCESS_DENIED' });
      expect(h.database.withTransaction).toHaveBeenCalledTimes(2);
      expect(h.identity.authorize).toHaveBeenCalledTimes(1);
      expect(h.audit.recordWithClient).not.toHaveBeenCalled();
      expect(h.audit.record.mock.calls).toEqual([[expect.objectContaining(denied)]]);
    });
  it('answers the import when the grant was replaced meanwhile, with one success row', async () => {
    const h = harness([{ row: true, readable: false }, { row: true, readable: true }]);
    await expect(h.service.get(context, importId)).resolves.toMatchObject({ id: importId, observations: [{ value: '6.1' }] });
    expect(h.audit.recordWithClient).toHaveBeenCalledTimes(1);
    expect(h.audit.record).not.toHaveBeenCalled();
  });
  it('asks the rule after its last statement', async () => {
    const h = harness([{ row: true, readable: true }]);
    await h.service.get(context, importId);
    expect(String(h.client.query.mock.calls.at(-1)![0])).toBe(PATIENT_READABLE_SQL);
  });
  it('answers 404 for an id that is no import and for one hidden from the start alike: one read, Identity not asked, no row', async () => {
    const h = harness([{ row: false }]);
    await expect(h.service.get(context, importId)).rejects.toMatchObject({ status: 404, code: 'LAB_IMPORT_NOT_FOUND' });
    expect(h.database.withTransaction).toHaveBeenCalledTimes(1);
    expect(h.identity.authorize).not.toHaveBeenCalled();
    expect(h.audit.record).not.toHaveBeenCalled(); expect(h.audit.recordWithClient).not.toHaveBeenCalled();
  });
  it('answers 403 at Identity\'s no, read once', async () => {
    const h = harness([{ row: true, readable: true }], { allowed: false, breakGlass: false });
    await expect(h.service.get(context, importId)).rejects.toMatchObject({ status: 403, code: 'LAB_IMPORT_ACCESS_DENIED' });
    expect(h.database.withTransaction).toHaveBeenCalledTimes(1); expect(h.audit.record).not.toHaveBeenCalled();
  });
});
