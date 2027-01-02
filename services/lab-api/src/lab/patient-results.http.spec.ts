import 'reflect-metadata';
import { type INestApplication, Logger, ValidationPipe } from '@nestjs/common';
import { APP_GUARD, APP_INTERCEPTOR } from '@nestjs/core';
import { Test } from '@nestjs/testing';
import request from 'supertest';
import { IdentityApiClient, IdentityApiProblem } from '@hid/api-client';
import { AuditInterceptor } from '../audit/audit.interceptor';
import { AuditService } from '../audit/audit.service';
import { GuardRefusalAuditService } from '../audit/guard-refusal-audit.service';
import { AuditedLabSecurityGuard } from '../auth/audited-lab-security.guard';
import { LabRemoteSecurityGuard } from '../auth/lab-remote-security.guard';
import { LabWorkloadIdentityService } from '../auth/lab-workload-identity.service';
import { CorrelationMiddleware } from '../common/correlation.middleware';
import { DomainProblem, ProblemDetailsFilter } from '../common/problem';
import type { ActorContext } from '../common/request-context';
import { resetEnvironmentForTests } from '../config/environment';
import { DatabaseService } from '../database/database.service';
import { StaffResultsController } from './patient-results.controller';
import { PatientResultsService, STAFF_LAB_MARKED_QUERY, STAFF_LAB_QUERY } from './patient-results.service';
import { PATIENT_READABLE_SQL } from './patient-readable';

// #258, 7432011384 (from #404's S2): the interceptor copied the raw :patientId into audit.events.patient_id. A path id
// that is not a UUID failed the row with 22P02 and an unknown v4 id with 23503, so the route's 400, 403 or 404 became a
// 503 with no row, and 503 against 403 told a caller whether a patient exists. The staff chat's internal read, the one
// lab-api route with :patientId here, over the real guard, interceptor and AuditService and a database double that
// refuses a row as audit.events does. Synthetic identifiers only.
const facilityId = '1a258100-0000-4000-8000-000000000001';
const knownPatient = '1a258100-0000-4000-8000-000000000002';
const unknownPatient = '1a258100-0000-4000-8000-0000000000ff';
const action = 'api.get./api/v1/lab/internal/patients/:patientId/released-results';
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const databaseError = (code: string, extra: Record<string, unknown> = {}) =>
  Object.assign(new Error('synthetic driver text'), { code, ...extra });

const member: ActorContext = { kind: 'staff', id: 'staff:chat', subject: 'synthetic:chat-doctor', sessionId: 'synthetic-session',
  accountId: '1a258100-0000-4000-8000-000000000003', roles: ['doctor'], permissions: [], facilityIds: [facilityId],
  authenticationMethod: 'local', facilities: [{ id: facilityId, membershipId: '1a258100-0000-4000-8000-000000000004',
    organizationId: '1a258100-0000-4000-8000-000000000005', name: 'Chat Clinic', roles: ['doctor'],
    permissions: ['lab.result.released.read'], isPrimary: true }] };

describe('The staff chat\'s results read: a :patientId that is no patient, or no UUID, keeps its answer and its row', () => {
  const rows: Array<{ patientId: unknown; action: unknown; outcome: unknown; details: Record<string, unknown> }> = [];
  const refused: string[] = [];
  let failAll: string | undefined;
  const insertAudit = (values: readonly unknown[]) => {
    const patientId = values[7];
    if (failAll) { refused.push(failAll); throw databaseError(failAll); }
    if (typeof patientId === 'string' && !UUID.test(patientId)) { refused.push('22P02'); throw databaseError('22P02'); }
    if (typeof patientId === 'string' && patientId !== knownPatient) {
      refused.push('23503');
      throw databaseError('23503', { constraint: 'events_patient_id_fkey' });
    }
    rows.push({ patientId, action: values[8], outcome: values[11], details: JSON.parse(String(values[15])) as Record<string, unknown> });
    return { rows: [] };
  };
  const database = {
    query: jest.fn(async (sql: string, values: readonly unknown[] = []) => {
      if (sql.includes('insert into audit.events')) return insertAudit(values);
      throw new Error(`unexpected statement ${sql}`);
    }),
    withTransaction: jest.fn(),
  };
  const authenticate = jest.spyOn(IdentityApiClient.prototype, 'authenticateActor');
  const authorize = jest.spyOn(IdentityApiClient.prototype, 'authorizeStaffRecordRead');
  jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
  jest.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);
  let app: INestApplication;

  beforeAll(() => {
    Object.assign(process.env, { NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost:5432/hid', DATABASE_SSL: 'false',
      CORS_ORIGINS: 'https://ehr.test', LAB_SERVICE_IDENTITY_MODE: 'local-secret', LAB_INTERNAL_SERVICE_TOKEN: 'z'.repeat(32) });
    resetEnvironmentForTests();
    authenticate.mockResolvedValue(member);
  });
  afterAll(() => { jest.restoreAllMocks(); });
  beforeEach(async () => {
    rows.length = 0;
    refused.length = 0;
    failAll = undefined;
    authorize.mockReset();
    authenticate.mockClear();
    database.withTransaction.mockReset();
    const moduleRef = await Test.createTestingModule({
      controllers: [StaffResultsController],
      providers: [PatientResultsService, LabWorkloadIdentityService, LabRemoteSecurityGuard, AuditedLabSecurityGuard,
        AuditService, GuardRefusalAuditService, { provide: DatabaseService, useValue: database },
        { provide: APP_GUARD, useExisting: AuditedLabSecurityGuard }, { provide: APP_INTERCEPTOR, useClass: AuditInterceptor }],
    }).compile();
    app = moduleRef.createNestApplication({ logger: false });
    app.setGlobalPrefix('api/v1');
    const correlation = new CorrelationMiddleware();
    app.use(correlation.use.bind(correlation));
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, transform: true,
      exceptionFactory: () => new DomainProblem(400, 'VALIDATION_FAILED', 'One or more request fields are invalid.') }));
    app.useGlobalFilters(new ProblemDetailsFilter());
    await app.init();
  });
  afterEach(async () => { await app.close(); });

  const read = (patient: string, internal = true, query = '') => {
    const call = request(app.getHttpServer())
      .get(`/api/v1/lab/internal/patients/${patient}/released-results${query ? `?${query}` : ''}`)
      .set('Authorization', 'Bearer synthetic-chat').set('X-Facility-ID', facilityId).set('X-Purpose-Of-Use', 'direct-care')
      .set('X-Correlation-ID', 'lab-chat-read-0001');
    return internal ? call.set('X-HID-Internal-Caller', 'ehr-api').set('X-HID-Service-Token', 'z'.repeat(32)) : call;
  };

  it('answers a path id that is not a UUID 400, with the interceptor\'s row and no id in it', async () => {
    const response = await read('not-a-patient-id');
    expect([response.status, response.body.code, response.body.detail]).toEqual([400, 'BAD_REQUEST', 'Validation failed (uuid is expected)']);
    expect(refused).toEqual([]);
    expect(rows).toEqual([{ patientId: null, action, outcome: 'failure',
      details: expect.not.objectContaining({ requestedPatientId: expect.anything() }) }]);
    expect(JSON.stringify(rows)).not.toContain('not-a-patient-id');
    expect(authorize).not.toHaveBeenCalled();
  });

  it.each([
    [403, 'PATIENT_ACCESS_DENIED'],
    [404, 'PATIENT_NOT_FOUND'],
  ] as const)('answers a v4 id that is no patient Identity\'s %i, with a row that names no patient and keeps the id in details',
    async (status, code) => {
      authorize.mockRejectedValue(new IdentityApiProblem(status, { code, detail: 'Synthetic Identity refusal' }));
      const response = await read(unknownPatient);
      expect([response.status, response.body.code]).toEqual([status, code]);
      expect(refused).toEqual(['23503']);
      expect(rows).toEqual([{ patientId: null, action, outcome: 'failure',
        details: expect.objectContaining({ method: 'GET', requestedPatientId: unknownPatient }) }]);
    });

  // What identity-api answers today for a v4 id that is no patient (the review's F3): its own audit row fails on the
  // patient key, so it answers 503, and lab-api passes that on. lab-api's own row is still written, naming no patient;
  // the 403 or 404 above is what this route answers once identity-api writes its rows as lab-api now does (#258).
  it('passes on Identity\'s 503 for a v4 id that is no patient, and still writes its own row naming no patient', async () => {
    authorize.mockRejectedValue(new IdentityApiProblem(503, { code: 'DEPENDENCY_UNAVAILABLE',
      detail: 'Audit persistence is unavailable; request was denied' }));
    const response = await read(unknownPatient);
    expect([response.status, response.body.code]).toEqual([503, 'DEPENDENCY_UNAVAILABLE']);
    expect(refused).toEqual(['23503']);
    expect(rows).toEqual([{ patientId: null, action, outcome: 'failure',
      details: expect.objectContaining({ method: 'GET', requestedPatientId: unknownPatient }) }]);
  });

  it('answers a known patient the member may not see the same 403, its row naming the patient', async () => {
    authorize.mockRejectedValue(new IdentityApiProblem(403, { code: 'PATIENT_ACCESS_DENIED', detail: 'Synthetic Identity refusal' }));
    const response = await read(knownPatient);
    expect([response.status, response.body.code]).toEqual([403, 'PATIENT_ACCESS_DENIED']);
    expect(refused).toEqual([]);
    expect(rows).toEqual([{ patientId: knownPatient, action, outcome: 'failure',
      details: expect.not.objectContaining({ requestedPatientId: expect.anything() }) }]);
  });

  it.each([
    ['corrections=marked', 'marked'],
    ['', undefined],
    ['corrections=other', undefined],
    ['corrections=marked&corrections=marked', undefined],
  ])('answers a page that says marked for the one known value only (query "%s")', async (query, corrections) => {
    authorize.mockResolvedValue({ allowed: true, breakGlass: false, patientId: knownPatient, facilityId,
      membershipId: member.facilities[0]!.membershipId } as never);
    const statements: string[] = [];
    database.withTransaction.mockImplementation(async (_context: unknown, work: (client: unknown) => unknown) => work({
      query: async (sql: string) => { statements.push(sql); return { rows: sql === PATIENT_READABLE_SQL ? [{ allowed: true }] : [] }; } }));
    const response = await read(knownPatient, true, query);
    expect([response.status, response.body]).toEqual([200, { records: [], nextCursor: null,
      ...(corrections ? { corrections, moreReleased: false, moreBeingCorrected: false } : {}) }]);
    expect(statements.filter((sql) => sql.startsWith('with chart'))).toEqual([corrections ? STAFF_LAB_MARKED_QUERY : STAFF_LAB_QUERY]);
  });

  it('answers a marked read that ran out of time 503 with a code of its own and nothing of the statement; its one row says failure', async () => {
    authorize.mockResolvedValue({ allowed: true, breakGlass: false, patientId: knownPatient, facilityId,
      membershipId: member.facilities[0]!.membershipId } as never);
    database.withTransaction.mockImplementation(async (_context: unknown, work: (client: unknown) => unknown) => work({
      query: async (sql: string) => { if (sql === STAFF_LAB_MARKED_QUERY) throw databaseError('57014'); return { rows: [] }; } }));
    const response = await read(knownPatient, true, 'corrections=marked');
    expect([response.status, response.body.code, response.body.detail])
      .toEqual([503, 'RELEASED_RESULTS_TOO_SLOW', 'The service could not complete the request.']);
    expect(JSON.stringify(response.body)).not.toMatch(/57014|synthetic driver text/);
    // A planned stop: the log has the SQL state, and no crash report goes out.
    expect(Logger.prototype.warn).toHaveBeenCalledWith(expect.objectContaining({ sqlState: '57014', code: 'RELEASED_RESULTS_TOO_SLOW' }));
    expect(rows).toEqual([expect.objectContaining({ patientId: knownPatient, action, outcome: 'failure' })]);
  });

  it('refuses a cursor together with corrections=marked, which is one page, and reads nothing', async () => {
    const response = await read(knownPatient, true, `corrections=marked&cursor=${unknownPatient}`);
    expect([response.status, response.body.code]).toEqual([400, 'INVALID_CURSOR']);
    expect(authorize).not.toHaveBeenCalled();
    expect(database.withTransaction).not.toHaveBeenCalled();
  });

  it('still fails closed when the row cannot be written for any other reason', async () => {
    authorize.mockRejectedValue(new IdentityApiProblem(403, { code: 'PATIENT_ACCESS_DENIED', detail: 'Synthetic Identity refusal' }));
    failAll = '08006';
    const response = await read(knownPatient);
    expect([response.status, response.body.code]).toEqual([503, 'DEPENDENCY_UNAVAILABLE']);
    expect(refused).toEqual(['08006']);
  });

  it('records the guard\'s refusal of a call without the internal caller under the route\'s action, with the path id in details', async () => {
    const response = await read(unknownPatient, false);
    expect([response.status, response.body.code]).toEqual([401, 'INTERNAL_SERVICE_AUTH_REQUIRED']);
    expect(rows).toEqual([{ patientId: null, action: 'auth.refusal.get./api/v1/lab/internal/patients/:patientId/released-results',
      outcome: 'denied', details: { status: 401, code: 'INTERNAL_SERVICE_AUTH_REQUIRED', method: 'GET',
        route: '/api/v1/lab/internal/patients/:patientId/released-results', requestedFacilityId: facilityId,
        requestedPatientId: unknownPatient } }]);
    expect(authenticate).not.toHaveBeenCalled();
  });
});
