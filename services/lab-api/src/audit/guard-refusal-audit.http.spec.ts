import 'reflect-metadata';
import { Controller, Get, type INestApplication, Logger, Param, ValidationPipe } from '@nestjs/common';
import { APP_GUARD, APP_INTERCEPTOR } from '@nestjs/core';
import { Test } from '@nestjs/testing';
import type { Express } from 'express';
import request from 'supertest';
import { IdentityApiClient, IdentityApiProblem } from '@hid/api-client';
import { AuditedLabSecurityGuard } from '../auth/audited-lab-security.guard';
import { LabRemoteSecurityGuard } from '../auth/lab-remote-security.guard';
import { LabWorkloadIdentityService } from '../auth/lab-workload-identity.service';
import { CorrelationMiddleware } from '../common/correlation.middleware';
import { AuditAction, RequirePermissions } from '../common/decorators';
import { DomainProblem, ProblemDetailsFilter } from '../common/problem';
import type { ActorContext } from '../common/request-context';
import { resetEnvironmentForTests } from '../config/environment';
import { DatabaseService } from '../database/database.service';
import { AuditInterceptor } from './audit.interceptor';
import { AuditService } from './audit.service';
import { GuardRefusalAuditService, REFUSAL_AUDIT_CLOCK, REFUSAL_AUDIT_LIMITS } from './guard-refusal-audit.service';

// #258, 7426112096: lab-api's guard runs before its audit interceptor, so a request the guard refused wrote no
// lab-api row. Here the real guard (Identity's answer stubbed by token), the real refusal audit, interceptor and
// AuditService, over a database double that keeps each audit.events row by column. Synthetic identifiers only.
const facilityId = '1a258000-0000-4000-8000-000000000001';
const otherFacilityId = '1a258000-0000-4000-8000-000000000002';
const organizationId = '1a258000-0000-4000-8000-000000000003';
const membershipId = '1a258000-0000-4000-8000-000000000004';
const accountId = '1a258000-0000-4000-8000-000000000005';
const patientAccountId = '1a258000-0000-4000-8000-000000000006';
const patientId = '1a258000-0000-4000-8000-000000000007';
const route = '/api/v1/lab/refusal-probe/patients/:patientId/results';
const COLUMNS = ['correlationId', 'actorType', 'actorSubject', 'actorAccountId', 'actorMembershipId', 'organizationId',
  'facilityId', 'patientId', 'action', 'resourceType', 'resourceId', 'outcome', 'purposeOfUse', 'sourceIp', 'userAgent',
  'details', 'provenance', 'sourceSystem'] as const;
type Row = Record<(typeof COLUMNS)[number], unknown> & { details: Record<string, unknown> };

@Controller('lab/refusal-probe')
class RefusalProbeController {
  @Get('patients/:patientId/results') @RequirePermissions('lab.probe.read') @AuditAction('lab.probe.read.request')
  read(@Param('patientId') requested: string) { return { requested: requested.length }; }
}

function member(permissions: string[]): ActorContext {
  return { kind: 'staff', id: 'staff:probe', subject: 'synthetic:probe-member', accountId, sessionId: 'synthetic-session',
    roles: ['doctor'], permissions: [], facilityIds: [facilityId], authenticationMethod: 'local',
    facilities: [{ id: facilityId, membershipId, organizationId, name: 'Probe Clinic', roles: ['doctor'], permissions, isPrimary: true }] };
}
const patientActor: ActorContext = { kind: 'patient', id: 'patient:probe', subject: 'synthetic:probe-patient',
  accountId: patientAccountId, patientId, roles: [], permissions: [], facilityIds: [], facilities: [], authenticationMethod: 'local' };

describe('lab-api guard refusals write one ids-only audit row each (#258, 7426112096)', () => {
  const rows: Row[] = [];
  let failInserts: string | undefined;
  /** While set, the database does not answer until it settles (a database that accepts and never replies). */
  let silence: Promise<void> | undefined;
  const database = {
    query: jest.fn(async (sql: string, values: readonly unknown[] = []) => {
      if (!sql.includes('insert into audit.events')) throw new Error(`unexpected statement ${sql}`);
      if (silence) await silence;
      if (failInserts) throw Object.assign(new Error('synthetic driver text with a patient name'), { code: failInserts });
      rows.push(Object.fromEntries(COLUMNS.map((column, index) => [column,
        column === 'details' ? JSON.parse(String(values[index])) : values[index]])) as Row);
      return { rows: [] };
    }),
  };
  let now = Date.parse('2026-12-07T09:00:00.000Z');
  const limits = { perCaller: 3, perWindow: 50, windowMs: 60_000 };
  const authenticate = jest.spyOn(IdentityApiClient.prototype, 'authenticateActor');
  const warned = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);

  async function application(audited: boolean): Promise<INestApplication> {
    const moduleRef = await Test.createTestingModule({
      controllers: [RefusalProbeController],
      providers: [LabWorkloadIdentityService, LabRemoteSecurityGuard, AuditedLabSecurityGuard, AuditService,
        GuardRefusalAuditService, { provide: DatabaseService, useValue: database },
        { provide: REFUSAL_AUDIT_LIMITS, useValue: limits }, { provide: REFUSAL_AUDIT_CLOCK, useValue: () => now },
        { provide: APP_GUARD, useExisting: audited ? AuditedLabSecurityGuard : LabRemoteSecurityGuard },
        { provide: APP_INTERCEPTOR, useClass: AuditInterceptor }],
    }).compile();
    const app = moduleRef.createNestApplication({ logger: false });
    (app.getHttpAdapter().getInstance() as Express).set('trust proxy', 'loopback');
    app.setGlobalPrefix('api/v1');
    const correlation = new CorrelationMiddleware();
    app.use(correlation.use.bind(correlation));
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, transform: true,
      exceptionFactory: () => new DomainProblem(400, 'VALIDATION_FAILED', 'One or more request fields are invalid.') }));
    app.useGlobalFilters(new ProblemDetailsFilter());
    // Listen on IPv4 loopback, so request.ip is 127.0.0.1 whatever the host's stack. Left to supertest, the server
    // listens on every address and a dual-stack runner (CI) reports the caller as ::ffff:127.0.0.1.
    await app.listen(0, '127.0.0.1');
    return app;
  }

  let app: INestApplication;
  beforeAll(() => {
    Object.assign(process.env, { NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost:5432/hid', DATABASE_SSL: 'false',
      CORS_ORIGINS: 'https://ehr.test', LAB_SERVICE_IDENTITY_MODE: 'local-secret', LAB_INTERNAL_SERVICE_TOKEN: 'z'.repeat(32) });
    resetEnvironmentForTests();
    authenticate.mockImplementation(async (context) => {
      const token = context.authorization?.slice('Bearer '.length);
      if (token === 'synthetic-member') return member(['lab.probe.read']);
      if (token === 'synthetic-no-permission') return member(['lab.result.released.read']);
      if (token === 'synthetic-patient') return patientActor;
      throw new IdentityApiProblem(401, { code: 'INVALID_ACCESS_TOKEN', detail: 'The synthetic access token is not valid' });
    });
  });
  afterAll(() => { authenticate.mockRestore(); warned.mockRestore(); });
  beforeEach(async () => {
    rows.length = 0;
    failInserts = undefined;
    silence = undefined;
    now = Date.parse('2026-12-07T09:00:00.000Z');
    jest.clearAllMocks();
    app = await application(true);
  });
  afterEach(async () => { await app.close(); });

  const probe = (target: INestApplication, headers: Record<string, string>, patient = patientId) => {
    let call = request(target.getHttpServer()).get(`/api/v1/lab/refusal-probe/patients/${patient}/results?purpose=synthetic-query-value`)
      .set('User-Agent', 'synthetic-agent/1.0').set('X-Correlation-ID', 'lab-refusal-0001');
    for (const [name, value] of Object.entries(headers)) call = call.set(name, value);
    return call;
  };
  const kinds = [
    ['401 with no token', {}, 401, 'AUTHENTICATION_REQUIRED'],
    ['401 with a token Identity refuses', { Authorization: 'Bearer synthetic-refused' }, 401, 'INVALID_ACCESS_TOKEN'],
    ['403 FACILITY_ACCESS_DENIED', { Authorization: 'Bearer synthetic-member', 'X-Facility-ID': otherFacilityId }, 403, 'FACILITY_ACCESS_DENIED'],
    ['403 PERMISSION_DENIED', { Authorization: 'Bearer synthetic-no-permission', 'X-Facility-ID': facilityId }, 403, 'PERMISSION_DENIED'],
  ] as const;

  const common = { correlationId: 'lab-refusal-0001', action: 'auth.refusal.lab.probe.read.request', resourceType: 'authentication',
    resourceId: null, outcome: 'denied', purposeOfUse: null, sourceIp: '127.0.0.1', userAgent: null, patientId: null,
    sourceSystem: 'lab-api' };

  it.each(kinds)('answers a %s as the bare guard does, with one ids-only row', async (_name, headers, status, code) => {
    const response = await probe(app, headers);
    expect([response.status, response.body.code]).toEqual([status, code]);
    expect(rows).toHaveLength(1);
    const bare = await application(false);
    try {
      const unaudited = await probe(bare, headers);
      expect([unaudited.status, unaudited.body, unaudited.headers['content-type']])
        .toEqual([response.status, response.body, response.headers['content-type']]);
    } finally { await bare.close(); }
    expect(rows).toHaveLength(1);
    const written = JSON.stringify(rows);
    for (const text of ['synthetic-query-value', 'synthetic-agent', 'synthetic-refused', 'synthetic-member', 'Probe Clinic', 'Bearer'])
      expect(written).not.toContain(text);
  });

  it('writes the 401s as system rows with no actor, the address being the caller', async () => {
    await probe(app, { 'X-Facility-ID': facilityId });
    await probe(app, { Authorization: 'Bearer synthetic-refused', 'X-Facility-ID': facilityId });
    expect(rows).toEqual([401, 401].map((status, index) => ({ ...common, actorType: 'system', actorSubject: null,
      actorAccountId: null, actorMembershipId: null, organizationId: null, facilityId: null, provenance: 'system',
      details: { status, code: ['AUTHENTICATION_REQUIRED', 'INVALID_ACCESS_TOKEN'][index], method: 'GET', route,
        requestedFacilityId: facilityId, requestedPatientId: patientId } })));
  });

  it('writes a 403 FACILITY_ACCESS_DENIED with the actor\'s ids and the facility it named, which the row does not take', async () => {
    await probe(app, { Authorization: 'Bearer synthetic-member', 'X-Facility-ID': otherFacilityId });
    await probe(app, { Authorization: 'Bearer synthetic-patient', 'X-Facility-ID': facilityId });
    await probe(app, { Authorization: 'Bearer synthetic-member', 'X-Facility-ID': 'not-a-facility-id' });
    expect(rows).toEqual([
      { ...common, actorType: 'staff', actorSubject: 'synthetic:probe-member', actorAccountId: accountId, actorMembershipId: null,
        organizationId: null, facilityId: null, provenance: 'application',
        details: { status: 403, code: 'FACILITY_ACCESS_DENIED', method: 'GET', route, requestedFacilityId: otherFacilityId,
          requestedPatientId: patientId } },
      { ...common, actorType: 'patient', actorSubject: 'synthetic:probe-patient', actorAccountId: patientAccountId,
        actorMembershipId: null, organizationId: null, facilityId: null, provenance: 'application',
        details: { status: 403, code: 'FACILITY_ACCESS_DENIED', method: 'GET', route, requestedFacilityId: facilityId,
          requestedPatientId: patientId } },
      // A header that is no UUID is not stored at all.
      expect.objectContaining({ actorType: 'staff', facilityId: null,
        details: { status: 403, code: 'FACILITY_ACCESS_DENIED', method: 'GET', route, requestedPatientId: patientId } }),
    ]);
  });

  it('writes a 403 PERMISSION_DENIED with the member\'s facility, membership and organization', async () => {
    await probe(app, { Authorization: 'Bearer synthetic-no-permission', 'X-Facility-ID': facilityId }, 'not-a-patient-id');
    expect(rows).toEqual([{ ...common, actorType: 'staff', actorSubject: 'synthetic:probe-member', actorAccountId: accountId,
      actorMembershipId: membershipId, organizationId, facilityId, provenance: 'application',
      details: { status: 403, code: 'PERMISSION_DENIED', method: 'GET', route } }]);
    expect(JSON.stringify(rows)).not.toContain('not-a-patient-id');
  });

  it('writes no refusal row for a request the guard admits, only the interceptor\'s', async () => {
    const response = await probe(app, { Authorization: 'Bearer synthetic-member', 'X-Facility-ID': facilityId });
    expect(response.status).toBe(200);
    expect(rows.map((row) => [row.action, row.outcome])).toEqual([['api.lab.probe.read.request', 'success']]);
  });

  it('writes N rows for N+1 refusals from one caller in a window, then one row counting the one it left out', async () => {
    const refusals = limits.perCaller + 1;
    for (let index = 0; index < refusals; index += 1) {
      const response = await probe(app, {}).set('X-Correlation-ID', `lab-refusal-flood-${index}`);
      expect(response.status).toBe(401);
    }
    expect(rows).toHaveLength(limits.perCaller);
    expect(rows.every((row) => row.action === 'auth.refusal.lab.probe.read.request')).toBe(true);
    // Another caller (another address; then an account) still gets its own rows in the same window.
    await probe(app, { 'X-Forwarded-For': '203.0.113.7' });
    await probe(app, { Authorization: 'Bearer synthetic-member', 'X-Facility-ID': otherFacilityId });
    expect(rows.slice(limits.perCaller).map((row) => [row.sourceIp, row.actorAccountId]))
      .toEqual([['203.0.113.7', null], ['127.0.0.1', accountId]]);
    // The window ends: the next refusal (from anyone) starts writing the window's count, off the request path.
    now += limits.windowMs;
    rows.length = 0;
    await probe(app, { 'X-Forwarded-For': '203.0.113.8' });
    await app.get(GuardRefusalAuditService).flush();
    expect(rows).toHaveLength(2);
    expect(rows).toEqual(expect.arrayContaining([
      { ...common, correlationId: `lab-refusal-flood-${limits.perCaller}`, action: 'auth.refusal.suppressed', actorType: 'system',
        actorSubject: null, actorAccountId: null, actorMembershipId: null, organizationId: null, facilityId: null,
        provenance: 'system', details: { suppressed: 1, caller: 'address', codes: { AUTHENTICATION_REQUIRED: 1 },
          windowStartedAt: '2026-12-07T09:00:00.000Z', windowEndedAt: '2026-12-07T09:01:00.000Z', perCallerLimit: 3, perWindowLimit: 50 } },
      expect.objectContaining({ action: 'auth.refusal.lab.probe.read.request', sourceIp: '203.0.113.8' }),
    ]));
  });

  it('writes a window\'s count when the service stops, though no refusal follows', async () => {
    for (let index = 0; index < limits.perCaller + 2; index += 1) {
      await probe(app, { Authorization: 'Bearer synthetic-no-permission', 'X-Facility-ID': facilityId });
    }
    expect(rows).toHaveLength(limits.perCaller);
    await app.close();
    app = await application(true);
    expect(rows.slice(limits.perCaller)).toEqual([expect.objectContaining({ action: 'auth.refusal.suppressed',
      actorType: 'staff', actorAccountId: accountId, actorMembershipId: null, facilityId: null,
      details: expect.objectContaining({ suppressed: 2, caller: 'account', codes: { PERMISSION_DENIED: 2 } }) })]);
  });

  it('answers a refusal within the 200 ms write budget when the audit database does not answer, and writes its row after (review F2)',
    async () => {
      let answer: () => void = () => undefined;
      silence = new Promise<void>((resolve) => { answer = resolve; });
      const started = Date.now();
      const response = await probe(app, {});
      const took = Date.now() - started;
      expect([response.status, response.body.code]).toEqual([401, 'AUTHENTICATION_REQUIRED']);
      expect(took).toBeLessThan(1_000);
      expect(rows).toEqual([]);
      expect(warned).toHaveBeenCalledWith(expect.objectContaining({ message: 'Guard refusal answered before its audit row was written',
        status: 401, code: 'AUTHENTICATION_REQUIRED', waitedMs: 200 }));
      answer();
      await app.close();
      expect(rows.map((row) => row.action)).toEqual(['auth.refusal.lab.probe.read.request']);
      app = await application(true);
    });

  it.each(['08006', '23503', '57014'])('still answers the refusal when audit.events refuses its row (%s), and logs only the SQLSTATE',
    async (sqlState) => {
      failInserts = sqlState;
      for (const [, headers, status, code] of kinds) {
        const response = await probe(app, headers);
        expect([response.status, response.body.code]).toEqual([status, code]);
      }
      expect(rows).toEqual([]);
      expect(warned).toHaveBeenCalledTimes(kinds.length);
      for (const [entry] of warned.mock.calls) {
        expect(entry).toEqual({ message: 'Guard refusal audit row was not written', correlationId: 'lab-refusal-0001',
          status: expect.any(Number), code: expect.any(String), sqlState, failure: 'Error' });
      }
      expect(JSON.stringify(warned.mock.calls)).not.toContain('patient name');
    });
});
