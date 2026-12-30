import { AuditService } from './audit.service';

const patientId = '11111111-1111-4111-8111-111111111111';
const context = { correlationId: 'requested-patient', facilityId: '22222222-2222-4222-8222-222222222222',
  membershipId: '33333333-3333-4333-8333-333333333333', purposeOfUse: 'direct-care',
  actor: { subject: 'pharmacist', accountId: '44444444-4444-4444-8444-444444444444' } } as never;
const resource = { patientId, resourceType: 'pharmacy-work-item-collection', resourceId: 'facility' };
const refused = (constraint: string, code = '23503') => Object.assign(new Error('insert failed'), { code, constraint });

function client(first?: Error) {
  const statements: string[] = [];
  const rows: Array<{ patientId: unknown; details: unknown; outcome: unknown }> = [];
  let failure = first;
  return { statements, rows, query: async (sql: string, values?: unknown[]) => {
    statements.push(sql.startsWith('insert') ? 'insert' : sql);
    if (!values) return { rows: [] };
    if (failure) { const error = failure; failure = undefined; throw error; }
    rows.push({ patientId: values[6], details: JSON.parse(values[11] as string), outcome: values[12] });
    return { rows: [] };
  } };
}

describe('a refusal whose patient may be none (recordRequestedPatientWithClient)', () => {
  const service = new AuditService();
  const write = (target: ReturnType<typeof client>) => service.recordRequestedPatientWithClient(target as never, context,
    'pharmacy.work-item.progress.read', resource, { reason: 'identity_refusal' }, 'denied');

  it('names the patient when there is one', async () => {
    const target = client();
    await write(target);
    expect(target.rows).toEqual([{ patientId, details: { reason: 'identity_refusal' }, outcome: 'denied' }]);
    expect(target.statements).toEqual(['savepoint pharmacy_audit_requested_patient', 'insert',
      'release savepoint pharmacy_audit_requested_patient']);
  });

  it('keeps the row, with the id in its details, when audit.events knows no such patient', async () => {
    const target = client(refused('events_patient_id_fkey'));
    await write(target);
    expect(target.rows).toEqual([{ patientId: null, outcome: 'denied',
      details: { reason: 'identity_refusal', requestedPatientId: patientId } }]);
    expect(target.statements).toEqual(['savepoint pharmacy_audit_requested_patient', 'insert',
      'rollback to savepoint pharmacy_audit_requested_patient', 'insert',
      'release savepoint pharmacy_audit_requested_patient']);
  });

  it.each([['another reference', refused('events_facility_id_fkey')], ['a lost connection', refused('', '08006')]])(
    'throws any other failure (%s) and writes nothing', async (_name, error) => {
      const target = client(error);
      await expect(write(target)).rejects.toBe(error);
      expect(target.rows).toEqual([]);
    });
});
