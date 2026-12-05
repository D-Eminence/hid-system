import 'reflect-metadata';
import { type ExecutionContext, type INestApplication, Logger, Module, ValidationPipe } from '@nestjs/common';
import { APP_GUARD, APP_INTERCEPTOR, Reflector } from '@nestjs/core';
import { Test } from '@nestjs/testing';
import request from 'supertest';
import { AuditInterceptor } from '../audit/audit.interceptor';
import { AuditService } from '../audit/audit.service';
import { REQUIRED_PERMISSIONS } from '../common/decorators';
import { DomainProblem, ProblemDetailsFilter } from '../common/problem';
import type { ActorContext, HidRequest } from '../common/request-context';
import { DatabaseService } from '../database/database.service';
import { ResultDiscussionsController } from './result-discussions.controller';
import { ResultDiscussionsService } from './result-discussions.service';

// The backend review of #404 (S2): an unknown or malformed patient id in the path. The real audit interceptor and
// audit service, over a database double that refuses an audit row as audit.events does: a patient_id that is no
// patient fails its foreign key (23503, events_patient_id_fkey), and one that is not a UUID fails its type (22P02).
// Synthetic identifiers only.
const facilityId = '10000000-0000-4000-8000-000000000179';
const knownPatient = '5a000000-0000-4000-8000-000000000179';
const unknownPatient = '5a000000-0000-4000-8000-0000000000ff';
const resultId = '5b000000-0000-4000-8000-000000000179';
const key = 'synthetic-discussion-http-0001';
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const databaseError = (code: string, message: string, extra: Record<string, unknown> = {}) =>
  Object.assign(new Error(message), { code, ...extra });

describe('"Discussed with the patient" over HTTP: a patient id that is no patient, or no UUID (S2)', () => {
  const actor = (permissions: string[]): ActorContext => ({ kind: 'staff', id: 'staff:doctor', subject: 'staff:doctor',
    accountId: '20000000-0000-4000-8000-000000000179', roles: ['doctor'], permissions, facilityIds: [facilityId],
    authenticationMethod: 'local', facilities: [{ id: facilityId, membershipId: '40000000-0000-4000-8000-000000000179',
      organizationId: '30000000-0000-4000-8000-000000000179', name: 'Synthetic Clinic', roles: ['doctor'], permissions,
      isPrimary: true }] });
  const permissions = ['lab.result.released.read', 'lab.result.discuss'];
  /** The rows audit.events keeps, as the insert's values name them. */
  const rows: Array<{ patientId: unknown; action: unknown; outcome: unknown; resourceId: unknown;
    details: Record<string, unknown> }> = [];
  const refusedRows: string[] = [];
  const insertAudit = (values: readonly unknown[]) => {
    const patientId = values[7];
    if (typeof patientId === 'string' && !UUID.test(patientId)) {
      refusedRows.push('22P02');
      throw databaseError('22P02', 'invalid input syntax for type uuid');
    }
    if (typeof patientId === 'string' && patientId !== knownPatient) {
      refusedRows.push('23503');
      throw databaseError('23503', 'insert or update on table "events" violates foreign key constraint',
        { constraint: 'events_patient_id_fkey' });
    }
    rows.push({ patientId, action: values[8], outcome: values[11], resourceId: values[10],
      details: JSON.parse(String(values[15])) as Record<string, unknown> });
    return { rows: [] };
  };
  // The 0179 commands: no direct-care grant for either patient (an unknown id has none), so each refuses as 0179 does.
  const client = { query: jest.fn(async (sql: string, values: readonly unknown[] = []) => {
    if (sql.includes('insert into audit.events')) return insertAudit(values);
    throw databaseError('42501', 'PATIENT_ACCESS_DENIED');
  }) };
  const database = {
    withTransaction: jest.fn(async (_context: unknown, work: (c: typeof client) => Promise<unknown>) => work(client)),
    query: jest.fn(async (sql: string, values: readonly unknown[] = []) => {
      if (sql.includes('insert into audit.events')) return insertAudit(values);
      throw new Error(`unexpected statement ${sql}`);
    }),
  };
  const guard = { canActivate: jest.fn((execution: ExecutionContext) => {
    const incoming = execution.switchToHttp().getRequest<HidRequest>();
    const session = actor(permissions);
    incoming.actor = { ...session, facility: session.facilities[0], permissions };
    incoming.facilityId = facilityId;
    const required = new Reflector().getAllAndOverride<string[]>(REQUIRED_PERMISSIONS,
      [execution.getHandler(), execution.getClass()]) ?? [];
    if (required.some((permission) => !permissions.includes(permission))) {
      throw new DomainProblem(403, 'PERMISSION_DENIED', 'Required Lab permission is missing');
    }
    return true;
  }) };

  @Module({
    controllers: [ResultDiscussionsController],
    providers: [ResultDiscussionsService, AuditService,
      { provide: DatabaseService, useValue: database },
      { provide: APP_GUARD, useFactory: () => guard },
      { provide: APP_INTERCEPTOR, useClass: AuditInterceptor }],
  })
  class DiscussionsHttpModule {}

  let app: INestApplication;
  const logged = (['log', 'error', 'warn', 'debug', 'verbose', 'fatal'] as const)
    .map((level) => jest.spyOn(Logger.prototype, level));

  beforeEach(async () => {
    jest.clearAllMocks();
    rows.length = 0;
    refusedRows.length = 0;
    const moduleRef = await Test.createTestingModule({ imports: [DiscussionsHttpModule] }).compile();
    app = moduleRef.createNestApplication({ logger: false });
    app.setGlobalPrefix('api/v1');
    app.use((incoming: HidRequest, _response: unknown, next: () => void) => { incoming.correlationId = 'lab-discussion-http-0001'; next(); });
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, forbidUnknownValues: true,
      transform: true, transformOptions: { enableImplicitConversion: false }, stopAtFirstError: false,
      exceptionFactory: (errors) => new DomainProblem(400, 'VALIDATION_FAILED', 'One or more request fields are invalid.',
        errors.map((error) => ({ field: error.property, messages: Object.values(error.constraints ?? {}) }))) }));
    app.useGlobalFilters(new ProblemDetailsFilter());
    await app.init();
    for (const spy of logged) spy.mockClear();
  });

  afterEach(async () => { await app.close(); });

  const headers = (call: request.Test) => call.set('Authorization', 'Bearer synthetic').set('X-Facility-ID', facilityId)
    .set('X-Purpose-Of-Use', 'direct-care');
  const list = (patient: string) => headers(request(app.getHttpServer()).get(`/api/v1/lab/patients/${patient}/result-discussions`));
  const mark = (patient: string) => headers(request(app.getHttpServer())
    .post(`/api/v1/lab/patients/${patient}/results/${resultId}/discussion`)).set('Idempotency-Key', key).send({ resultVersion: 1 });
  const withdraw = (patient: string) => headers(request(app.getHttpServer())
    .post(`/api/v1/lab/patients/${patient}/results/${resultId}/discussion/withdrawal`)).set('Idempotency-Key', key)
    .send({ resultVersion: 1, reasonCode: 'marked_in_error', reason: 'Synthetic withdrawal reason text' });

  it.each([
    ['the list', list, 'lab.result.discussion.list', unknownPatient],
    ['a mark', mark, 'lab.result.discussion.record', resultId],
    ['a withdrawal', withdraw, 'lab.result.discussion.withdraw', resultId],
  ] as const)('answers %s for a v4 id that is no patient 403 PATIENT_ACCESS_DENIED, with both rows and no patient in them',
    async (_name, call, action, resource) => {
      const response = await call(unknownPatient);
      expect([response.status, response.body.code]).toEqual([403, 'PATIENT_ACCESS_DENIED']);
      // Each row was refused once for the unknown patient and written again without it.
      expect(refusedRows).toEqual(['23503', '23503']);
      expect(rows).toEqual([
        { patientId: null, action, outcome: 'denied', resourceId: resource,
          details: expect.objectContaining({ code: 'PATIENT_ACCESS_DENIED', status: 403, requestedPatientId: unknownPatient }) },
        { patientId: null, action: `api.${action}.request`, outcome: 'failure', resourceId: null,
          details: expect.objectContaining({ requestedPatientId: unknownPatient }) },
      ]);
      expect(database.withTransaction).toHaveBeenCalledTimes(1);
    });

  it('answers a known patient the member may not see the same 403, its rows naming the patient', async () => {
    const response = await list(knownPatient);
    expect([response.status, response.body.code]).toEqual([403, 'PATIENT_ACCESS_DENIED']);
    expect(refusedRows).toEqual([]);
    expect(rows.map((row) => [row.patientId, row.action, row.outcome, row.details.requestedPatientId])).toEqual([
      [knownPatient, 'lab.result.discussion.list', 'denied', undefined],
      [knownPatient, 'api.lab.result.discussion.list.request', 'failure', undefined],
    ]);
  });

  it.each([
    ['the list', list, 'api.lab.result.discussion.list.request'],
    ['a mark', mark, 'api.lab.result.discussion.record.request'],
    ['a withdrawal', withdraw, 'api.lab.result.discussion.withdraw.request'],
  ] as const)('answers %s for a path id that is not a UUID the contract\'s 400, with the interceptor\'s row and no id in it',
    async (_name, call, action) => {
      const response = await call('not-a-patient-id');
      expect([response.status, response.body.code, response.body.detail])
        .toEqual([400, 'BAD_REQUEST', 'Validation failed (uuid v 4 is expected)']);
      expect(refusedRows).toEqual([]);
      expect(rows).toEqual([{ patientId: null, action, outcome: 'failure', resourceId: null,
        details: expect.not.objectContaining({ requestedPatientId: expect.anything() }) }]);
      expect(JSON.stringify(rows)).not.toContain('not-a-patient-id');
      expect(database.withTransaction).not.toHaveBeenCalled();
    });
});
