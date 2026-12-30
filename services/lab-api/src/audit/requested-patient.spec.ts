import { ServiceUnavailableException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { DomainProblem } from '../common/problem';
import type { DataAccessContext } from '../common/request-context';
import type { DatabaseService } from '../database/database.service';
import { IdentityService } from '../identity/identity.service';
import type { IdentityProvider } from '../identity/identity.types';
import { LabWorkItemProgressService } from '../lab/work-item-progress.service';
import { PATIENT_READABLE_SQL } from '../lab/patient-readable';
import { AuditService } from './audit.service';

// #258, 7432011384 and the review's F4: a patient id a request names in its body or query (not its path) went raw into
// audit.events.patient_id, through IdentityService's rows and ORD-3's denied progress rows. An id that is no patient
// failed the row with 23503 and turned the caller's own answer into a 503 (or a failed transaction). Here the real
// AuditService, IdentityService and progress service, over database doubles that refuse a row as audit.events does.
// Fictional ids only.
const id = (n: number) => `1a2580f4-0000-4000-8000-${String(n).padStart(12, '0')}`;
const knownPatient = id(1);
const unknownPatient = id(2);
const facilityId = id(3);
const context = { correlationId: 'lab-requested-patient-0001', facilityId, membershipId: id(4), purposeOfUse: 'direct-care',
  actor: { id: id(5), subject: 'synthetic:requested-patient', accountId: id(5), roles: ['doctor'], permissions: ['ehr.lab-request.read'],
    facilityIds: [facilityId], facilities: [], authenticationMethod: 'local',
    facility: { id: facilityId, membershipId: id(4), organizationId: id(6), name: 'Requested Patient Clinic', roles: ['doctor'],
      permissions: ['ehr.lab-request.read'], isPrimary: true } } } as unknown as DataAccessContext;

const COLUMNS = ['correlationId', 'actorType', 'actorSubject', 'actorAccountId', 'actorMembershipId', 'organizationId',
  'facilityId', 'patientId', 'action', 'resourceType', 'resourceId', 'outcome', 'purposeOfUse', 'sourceIp', 'userAgent',
  'details', 'provenance', 'sourceSystem'] as const;
type Row = Record<(typeof COLUMNS)[number], unknown> & { details: Record<string, unknown> };
const foreignKey = () => Object.assign(new Error('insert or update on table "events" violates foreign key constraint'),
  { code: '23503', constraint: 'events_patient_id_fkey' });

/** A database (or one transaction's client) that refuses an audit row naming the unknown patient, as audit.events does. */
function refusingDatabase(failure: () => Error = foreignKey) {
  const rows: Row[] = [];
  const statements: string[] = [];
  const query = jest.fn(async (sql: string, values: readonly unknown[] = []) => {
    if (!sql.includes('insert into audit.events')) {
      statements.push(sql);
      return { rows: sql === PATIENT_READABLE_SQL ? [{ allowed: true }] : [] };
    }
    statements.push('insert');
    if (values[7] === unknownPatient) throw failure();
    rows.push(Object.fromEntries(COLUMNS.map((column, index) => [column,
      column === 'details' ? JSON.parse(String(values[index])) : values[index]])) as Row);
    return { rows: [] };
  });
  return { rows, statements, query };
}

const progressRow = { correlationId: context.correlationId, actorType: 'staff' as const, actorSubject: 'synthetic:requested-patient',
  actorAccountId: id(5), actorMembershipId: id(4), organizationId: id(6), facilityId, action: 'lab.work-item.progress.read',
  resourceType: 'lab-work-item-collection', resourceId: facilityId, outcome: 'denied' as const, details: { reason: 'identity_refusal' } };

describe('AuditService.recordRequestedPatientWithClient (#258, review F4)', () => {
  it('writes a known patient\'s row in a savepoint it releases', async () => {
    const db = refusingDatabase();
    await new AuditService({} as DatabaseService).recordRequestedPatientWithClient(db as unknown as PoolClient,
      { ...progressRow, patientId: knownPatient });
    expect(db.statements).toEqual(['savepoint lab_audit_requested_patient', 'insert', 'release savepoint lab_audit_requested_patient']);
    expect(db.rows.map((row) => [row.patientId, row.details])).toEqual([[knownPatient, { reason: 'identity_refusal' }]]);
  });

  it('rolls back only the refused insert for an id that is no patient, and writes the row again naming no patient', async () => {
    const db = refusingDatabase();
    await new AuditService({} as DatabaseService).recordRequestedPatientWithClient(db as unknown as PoolClient,
      { ...progressRow, patientId: unknownPatient });
    expect(db.statements).toEqual(['savepoint lab_audit_requested_patient', 'insert', 'rollback to savepoint lab_audit_requested_patient',
      'release savepoint lab_audit_requested_patient', 'insert']);
    expect(db.rows).toEqual([expect.objectContaining({ patientId: null, outcome: 'denied',
      details: { reason: 'identity_refusal', requestedPatientId: unknownPatient } })]);
  });

  it('throws any other failure as recordWithClient does, so the transaction fails as before', async () => {
    const db = refusingDatabase(() => Object.assign(new Error('check'), { code: '23514', constraint: 'events_check' }));
    await expect(new AuditService({} as DatabaseService).recordRequestedPatientWithClient(db as unknown as PoolClient,
      { ...progressRow, patientId: unknownPatient })).rejects.toMatchObject({ code: '23514' });
    expect(db.statements).toEqual(['savepoint lab_audit_requested_patient', 'insert']);
    expect(db.rows).toEqual([]);
  });

  it('writes a row that names no patient as recordWithClient does, with no savepoint', async () => {
    const db = refusingDatabase();
    await new AuditService({} as DatabaseService).recordRequestedPatientWithClient(db as unknown as PoolClient, progressRow);
    expect(db.statements).toEqual(['insert']);
  });
});

describe('IdentityService keeps the caller\'s answer for a body or query patient id that is no patient (#258, review F4, R4)', () => {
  function identityOver(provider: Partial<IdentityProvider>) {
    const db = refusingDatabase();
    const identity = new IdentityService(provider as IdentityProvider, new AuditService(db as unknown as DatabaseService));
    return { identity, rows: db.rows };
  }

  it('passes the provider\'s refusal on, with a row naming no patient, where it answered 503', async () => {
    const { identity, rows } = identityOver({
      authorize: jest.fn(async () => { throw new DomainProblem(404, 'PATIENT_NOT_FOUND', 'Patient was not found'); }) });
    await expect(identity.authorize(unknownPatient, 'read_records', 'direct-care', context))
      .rejects.toMatchObject({ code: 'PATIENT_NOT_FOUND' });
    await expect(identity.authorize(knownPatient, 'read_records', 'direct-care', context))
      .rejects.toMatchObject({ code: 'PATIENT_NOT_FOUND' });
    expect(rows.map((row) => [row.action, row.outcome, row.patientId, row.details.requestedPatientId])).toEqual([
      ['identity.authorization.check', 'failure', null, unknownPatient],
      ['identity.authorization.check', 'failure', knownPatient, undefined],
    ]);
  });

  it('answers a refused decision for an unknown id with its denied row, and a consent read the same way', async () => {
    const { identity, rows } = identityOver({
      authorize: jest.fn(async () => ({ allowed: false, breakGlass: false }) as never),
      consentStatus: jest.fn(async () => ({ readAllowed: false, writeAllowed: false }) as never) });
    await expect(identity.authorize(unknownPatient, 'read_records', 'direct-care', context)).resolves.toMatchObject({ allowed: false });
    await expect(identity.consentStatus(unknownPatient, 'direct-care', context)).resolves.toMatchObject({ readAllowed: false });
    expect(rows.map((row) => [row.action, row.outcome, row.patientId, row.details.requestedPatientId])).toEqual([
      ['identity.authorization.check', 'denied', null, unknownPatient],
      ['identity.consent.status.read', 'success', null, unknownPatient],
    ]);
  });

  it('still answers 503 when the row fails for any other reason (fail-closed)', async () => {
    const db = refusingDatabase(() => Object.assign(new Error('lost'), { code: '08006' }));
    const identity = new IdentityService({ authorize: jest.fn(async () => ({ allowed: false, breakGlass: false })) } as never,
      new AuditService(db as unknown as DatabaseService));
    await expect(identity.authorize(unknownPatient, 'read_records', 'direct-care', context))
      .rejects.toBeInstanceOf(ServiceUnavailableException);
  });
});

describe('ORD-3 progress keeps its refusal for a body patient id that is no patient (#258, review F4)', () => {
  function progressOver(decide: (patientId: string) => Promise<unknown>) {
    const client = refusingDatabase();
    const database = { withTransaction: jest.fn(async (_context: unknown, operation: (c: unknown) => unknown) => operation(client)) };
    const identity = { authorize: jest.fn(async (patientId: string) => decide(patientId)) };
    const service = new LabWorkItemProgressService(database as never, identity as never,
      new AuditService({} as DatabaseService));
    return { service, rows: client.rows, statements: client.statements };
  }
  const refusedByIdentity = async () => { throw new DomainProblem(403, 'CONSENT_REQUIRED', 'Consent is required'); };

  it('answers the one-patient read\'s 403 with its denied row, where the row\'s 23503 failed the transaction', async () => {
    const { service, rows } = progressOver(refusedByIdentity);
    await expect(service.read(context, { patientId: unknownPatient, sourceEhrOrderIds: [id(10)] }))
      .rejects.toMatchObject({ code: 'CONSENT_REQUIRED' });
    const refusedDecision = progressOver(async () => ({ allowed: false, breakGlass: false }));
    await expect(refusedDecision.service.read(context, { patientId: unknownPatient, sourceEhrOrderIds: [id(10)] }))
      .rejects.toMatchObject({ code: 'LAB_WORK_ITEM_ACCESS_DENIED' });
    expect([...rows, ...refusedDecision.rows].map((row) => [row.outcome, row.patientId, row.details])).toEqual([
      ['denied', null, { requestedCount: 1, reason: 'identity_refusal', requestedPatientId: unknownPatient }],
      ['denied', null, { requestedCount: 1, reason: 'identity_authorization', requestedPatientId: unknownPatient }],
    ]);
  });

  it('answers a batch entry for an unknown id as denied, and the other patients as before', async () => {
    const { service, rows } = progressOver(async (patientId) => (patientId === unknownPatient ? refusedByIdentity()
      : { allowed: true, breakGlass: false }));
    const answer = await service.readBatch(context, { patients: [{ patientId: unknownPatient, sourceEhrOrderIds: [id(10)] },
      { patientId: knownPatient, sourceEhrOrderIds: [id(11)] }] });
    expect(answer.patients).toEqual([
      { patientId: unknownPatient, outcome: 'denied', code: 'CONSENT_REQUIRED' },
      { patientId: knownPatient, outcome: 'answered', items: [expect.objectContaining({ sourceEhrOrderId: id(11), status: 'not_received' })] },
    ]);
    expect(rows.map((row) => [row.outcome, row.patientId, row.details.requestedPatientId ?? null])).toEqual([
      ['denied', null, unknownPatient], ['success', knownPatient, null]]);
  });
});
