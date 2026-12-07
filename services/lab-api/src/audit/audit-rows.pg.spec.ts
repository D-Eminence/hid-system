/**
 * #258 (7426112096 and 7432011384): the guard's refusal rows and the
 * interceptor's rows for a :patientId that is no patient, or no UUID, land in
 * audit.events as lab-api's runtime role, through its CHECKs, foreign keys and
 * triggers, with no migration.
 *
 * Runs only when LAB_AUDIT_REHEARSAL_URL names a disposable database whose
 * name ends in `_rehearsal`, with every migration applied and the runtime
 * roles bootstrapped, reached as a role that may SET ROLE hid_lab_api_runtime
 * (skipped otherwise, so CI without one is unchanged). Everything runs in one
 * transaction that is rolled back. The guard, the refusal audit, the
 * interceptor, AuditService and the staff chat's controller and service are
 * the real ones; Identity's answers are stubbed by token, and
 * DatabaseService.query runs each statement on that transaction, in a
 * savepoint, as hid_lab_api_runtime (lab-api's login inherits it). Fictional
 * data only; ids start 1a2580.
 */
import 'reflect-metadata';
import { Controller, Get, type INestApplication, Logger, Param } from '@nestjs/common';
import { APP_GUARD, APP_INTERCEPTOR } from '@nestjs/core';
import { Test } from '@nestjs/testing';
import { Pool, type PoolClient } from 'pg';
import request from 'supertest';
import { IdentityApiClient, IdentityApiProblem } from '@hid/api-client';
import { AuditedLabSecurityGuard } from '../auth/audited-lab-security.guard';
import { LabRemoteSecurityGuard } from '../auth/lab-remote-security.guard';
import { LabWorkloadIdentityService } from '../auth/lab-workload-identity.service';
import { CorrelationMiddleware } from '../common/correlation.middleware';
import { AuditAction, RequirePermissions } from '../common/decorators';
import { ProblemDetailsFilter } from '../common/problem';
import type { ActorContext } from '../common/request-context';
import { resetEnvironmentForTests } from '../config/environment';
import { DatabaseService } from '../database/database.service';
import { StaffResultsController } from '../lab/patient-results.controller';
import { PatientResultsService } from '../lab/patient-results.service';
import { AuditInterceptor } from './audit.interceptor';
import { AuditService } from './audit.service';
import { GuardRefusalAuditService, REFUSAL_AUDIT_CLOCK, REFUSAL_AUDIT_LIMITS } from './guard-refusal-audit.service';

const url = process.env.LAB_AUDIT_REHEARSAL_URL;
const rehearsal = url !== undefined && /\/[A-Za-z0-9_]*_rehearsal(\?|$)/.test(url);
const describeRehearsal = rehearsal ? describe : describe.skip;

const id = (n: number) => `1a258000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const organizationId = id(1);
const facilityId = id(2);
const strangerFacilityId = id(3);
const staffAccountId = id(4);
const staffId = id(5);
const membershipId = id(6);
const patientAccountId = id(7);
const knownPatient = id(8);
const unknownPatient = id(9);

@Controller('lab/refusal-probe')
class RefusalProbeController {
  @Get('patients/:patientId/results') @RequirePermissions('lab.probe.read') @AuditAction('lab.probe.read.request')
  read(@Param('patientId') requested: string) { return { requested: requested.length }; }
}

function member(permissions: string[]): ActorContext {
  return { kind: 'staff', id: 'staff:pg', subject: 'synthetic:lab-pg-member', accountId: staffAccountId, sessionId: 'synthetic-session',
    roles: ['doctor'], permissions: [], facilityIds: [facilityId], authenticationMethod: 'local',
    facilities: [{ id: facilityId, membershipId, organizationId, name: 'Lab PG Clinic', roles: ['doctor'], permissions, isPrimary: true }] };
}
const patientActor: ActorContext = { kind: 'patient', id: 'patient:pg', subject: 'synthetic:lab-pg-patient', accountId: patientAccountId,
  patientId: knownPatient, roles: [], permissions: [], facilityIds: [], facilities: [], authenticationMethod: 'local' };

interface StoredRow {
  correlation_id: string; actor_type: string; actor_subject: string | null; actor_account_id: string | null;
  actor_membership_id: string | null; organization_id: string | null; facility_id: string | null; patient_id: string | null;
  action: string; resource_type: string | null; outcome: string; purpose_of_use: string | null; source_ip: string | null;
  user_agent: string | null; provenance: string; source_system: string | null; details: Record<string, unknown>;
}

describeRehearsal('lab-api audit rows on PostgreSQL as hid_lab_api_runtime (#258)', () => {
  let pool: Pool;
  let client: PoolClient;
  let app: INestApplication;
  let now = Date.parse('2026-12-07T11:00:00.000Z');
  const refusedStatements: string[] = [];
  const authenticate = jest.spyOn(IdentityApiClient.prototype, 'authenticateActor');
  const authorize = jest.spyOn(IdentityApiClient.prototype, 'authorizeStaffRecordRead');
  jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
  jest.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);

  beforeAll(async () => {
    Object.assign(process.env, { NODE_ENV: 'test', DATABASE_URL: 'postgresql://lab:test@localhost:5432/hid', DATABASE_SSL: 'false',
      CORS_ORIGINS: 'https://ehr.test', LAB_SERVICE_IDENTITY_MODE: 'local-secret', LAB_INTERNAL_SERVICE_TOKEN: 'z'.repeat(32) });
    resetEnvironmentForTests();
    pool = new Pool({ connectionString: url, max: 1 });
    client = await pool.connect();
    await client.query('begin');
    await client.query('set local session_replication_role = replica');
    await client.query(`insert into identity.organizations (id, name, slug) values ($1, 'Lab PG Group', 'lab-pg-group-1a2580')`, [organizationId]);
    await client.query(`insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
      values ($1, $2, 'Lab PG Clinic', 'LAB-PG-1A2580', 'Africa/Lagos', true, 'verified')`, [facilityId, organizationId]);
    await client.query(`insert into auth.accounts (id, subject, email, display_name, status) values
      ($1, 'synthetic:lab-pg-member', 'lab-pg-member@example.invalid', 'Lab PG Member', 'active'),
      ($2, 'synthetic:lab-pg-patient', 'lab-pg-patient@example.invalid', 'Lab PG Patient', 'active')`, [staffAccountId, patientAccountId]);
    await client.query(`insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
      values ($1, $2, 'Lab PG Member', 'lab-pg-member@example.invalid', 'verified', 'doctor')`, [staffId, staffAccountId]);
    await client.query(`insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
      membership_role, app_role, is_primary, active) values ($1, $2, $3, $4, $5, 'doctor', 'doctor', true, true)`,
    [membershipId, staffId, staffAccountId, organizationId, facilityId]);
    await client.query(`insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, gender, dob, status)
      values ($1, $2, 'HID-LPGA22', 'Ada', 'Labpg', 'Ada Labpg', 'female', date '1990-01-02', 'active')`, [knownPatient, patientAccountId]);
    await client.query('set local session_replication_role = origin');

    let savepoint = 0;
    // One statement at a time on the one client, as a pool gives each its own connection: the refusal audit writes
    // count rows off the request path, beside the refusal's own row, and their savepoints must not interleave.
    let turn: Promise<unknown> = Promise.resolve();
    const serially = <T>(work: () => Promise<T>): Promise<T> => {
      const run = turn.then(work);
      turn = run.catch(() => undefined);
      return run;
    };
    const database = {
      query: (sql: string, values: readonly unknown[] = []) => serially(async () => {
        const name = `lab_pg_${savepoint += 1}`;
        await client.query(`savepoint ${name}`);
        try {
          await client.query('set local role hid_lab_api_runtime');
          const result = await client.query(sql, [...values]);
          await client.query('reset role');
          await client.query(`release savepoint ${name}`);
          return result;
        } catch (error) {
          refusedStatements.push(String((error as { code?: unknown }).code));
          await client.query(`rollback to savepoint ${name}`);
          await client.query('reset role');
          throw error;
        }
      }),
      withTransaction: async () => { throw new Error('not reached in this suite'); },
    };
    authenticate.mockImplementation(async (context) => {
      const token = context.authorization?.slice('Bearer '.length);
      if (token === 'synthetic-member') return member(['lab.probe.read', 'lab.result.released.read']);
      if (token === 'synthetic-no-permission') return member(['lab.result.released.read']);
      if (token === 'synthetic-patient') return patientActor;
      throw new IdentityApiProblem(401, { code: 'INVALID_ACCESS_TOKEN', detail: 'The synthetic access token is not valid' });
    });
    authorize.mockRejectedValue(new IdentityApiProblem(403, { code: 'PATIENT_ACCESS_DENIED', detail: 'Synthetic Identity refusal' }));
    const moduleRef = await Test.createTestingModule({
      controllers: [RefusalProbeController, StaffResultsController],
      providers: [PatientResultsService, LabWorkloadIdentityService, LabRemoteSecurityGuard, AuditedLabSecurityGuard, AuditService,
        GuardRefusalAuditService, { provide: DatabaseService, useValue: database },
        { provide: REFUSAL_AUDIT_LIMITS, useValue: { perCaller: 2, perWindow: 50, windowMs: 60_000 } },
        { provide: REFUSAL_AUDIT_CLOCK, useValue: () => now },
        { provide: APP_GUARD, useExisting: AuditedLabSecurityGuard }, { provide: APP_INTERCEPTOR, useClass: AuditInterceptor }],
    }).compile();
    app = moduleRef.createNestApplication({ logger: false });
    app.setGlobalPrefix('api/v1');
    const correlation = new CorrelationMiddleware();
    app.use(correlation.use.bind(correlation));
    app.useGlobalFilters(new ProblemDetailsFilter());
    await app.init();
  });

  afterAll(async () => {
    await app?.close();
    await client?.query('rollback');
    client?.release();
    await pool?.end();
    jest.restoreAllMocks();
  });

  const probe = (correlation: string, headers: Record<string, string>, patient = knownPatient) => {
    let call = request(app.getHttpServer()).get(`/api/v1/lab/refusal-probe/patients/${patient}/results`)
      .set('X-Correlation-ID', correlation).set('User-Agent', 'synthetic-agent/1.0');
    for (const [name, value] of Object.entries(headers)) call = call.set(name, value);
    return call;
  };
  const staffRead = (correlation: string, patient: string) => request(app.getHttpServer())
    .get(`/api/v1/lab/internal/patients/${patient}/released-results`).set('X-Correlation-ID', correlation)
    .set('Authorization', 'Bearer synthetic-member').set('X-Facility-ID', facilityId).set('X-Purpose-Of-Use', 'direct-care')
    .set('X-HID-Internal-Caller', 'ehr-api').set('X-HID-Service-Token', 'z'.repeat(32));
  const stored = async (correlation: string): Promise<StoredRow[]> => (await client.query<StoredRow>(`select correlation_id,
      actor_type, actor_subject, actor_account_id::text, actor_membership_id::text, organization_id::text, facility_id::text,
      patient_id::text, action, resource_type, outcome, purpose_of_use, host(source_ip) as source_ip, user_agent, provenance,
      source_system, details from audit.events where correlation_id = $1 order by sequence_id`, [correlation])).rows;

  it('may insert into audit.events as lab-api\'s runtime role, and not read it', async () => {
    const privileges = await client.query<{ insert: boolean; select: boolean }>(`select
      has_table_privilege('hid_lab_api_runtime', 'audit.events', 'INSERT') as insert,
      has_table_privilege('hid_lab_api_runtime', 'audit.events', 'SELECT') as select`);
    expect(privileges.rows).toEqual([{ insert: true, select: false }]);
  });

  it.each([
    ['lab-pg-401-none', {}, 401, 'AUTHENTICATION_REQUIRED', { actor_type: 'system', actor_subject: null, actor_account_id: null,
      provenance: 'system', facility_id: null, actor_membership_id: null, organization_id: null }, { requestedFacilityId: strangerFacilityId }],
    ['lab-pg-401-refused', { Authorization: 'Bearer synthetic-refused' }, 401, 'INVALID_ACCESS_TOKEN', { actor_type: 'system',
      actor_subject: null, actor_account_id: null, provenance: 'system', facility_id: null }, { requestedFacilityId: strangerFacilityId }],
    ['lab-pg-403-facility', { Authorization: 'Bearer synthetic-member' }, 403, 'FACILITY_ACCESS_DENIED', { actor_type: 'staff',
      actor_subject: 'synthetic:lab-pg-member', actor_account_id: staffAccountId, actor_membership_id: null, facility_id: null,
      provenance: 'application' }, { requestedFacilityId: strangerFacilityId }],
    ['lab-pg-403-patient', { Authorization: 'Bearer synthetic-patient' }, 403, 'FACILITY_ACCESS_DENIED', { actor_type: 'patient',
      actor_subject: 'synthetic:lab-pg-patient', actor_account_id: patientAccountId, facility_id: null }, { requestedFacilityId: strangerFacilityId }],
  ] as const)('writes the row of a refusal (%s) with no facility it was not bound to', async (correlation, headers, status, code, columns, extra) => {
    const response = await probe(correlation, { 'X-Facility-ID': strangerFacilityId, ...headers });
    expect([response.status, response.body.code]).toEqual([status, code]);
    expect(await stored(correlation)).toEqual([expect.objectContaining({ ...columns, action: 'auth.refusal.lab.probe.read.request',
      resource_type: 'authentication', outcome: 'denied', patient_id: null, purpose_of_use: null, source_ip: '127.0.0.1',
      user_agent: null, source_system: 'lab-api', details: { status, code, method: 'GET',
        route: '/api/v1/lab/refusal-probe/patients/:patientId/results', requestedPatientId: knownPatient, ...extra } })]);
  });

  it('writes a 403 PERMISSION_DENIED row bound to the member\'s facility, membership and organization', async () => {
    const response = await probe('lab-pg-403-permission', { Authorization: 'Bearer synthetic-no-permission', 'X-Facility-ID': facilityId },
      unknownPatient);
    expect([response.status, response.body.code]).toEqual([403, 'PERMISSION_DENIED']);
    expect(await stored('lab-pg-403-permission')).toEqual([expect.objectContaining({ actor_type: 'staff', actor_subject: 'synthetic:lab-pg-member',
      actor_account_id: staffAccountId, actor_membership_id: membershipId, organization_id: organizationId, facility_id: facilityId,
      patient_id: null, action: 'auth.refusal.lab.probe.read.request', outcome: 'denied',
      details: { status: 403, code: 'PERMISSION_DENIED', method: 'GET', route: '/api/v1/lab/refusal-probe/patients/:patientId/results',
        requestedPatientId: unknownPatient } })]);
  });

  it('writes N rows for N+1 refusals from one address in a window, then one row counting the other', async () => {
    now += 60_000; // a window of its own: the refusals above were from this address too
    for (const n of [1, 2, 3]) {
      const response = await probe(`lab-pg-flood-${n}`, { 'X-Facility-ID': facilityId });
      expect(response.status).toBe(401);
    }
    expect((await stored('lab-pg-flood-1')).length + (await stored('lab-pg-flood-2')).length).toBe(2);
    expect(await stored('lab-pg-flood-3')).toEqual([]);
    now += 60_000;
    // The next refusal, from anyone, queues the ended window's count, under the last refusal it counted.
    await probe('lab-pg-flood-after', { Authorization: 'Bearer synthetic-no-permission', 'X-Facility-ID': facilityId });
    await app.get(GuardRefusalAuditService).flush();
    expect(await stored('lab-pg-flood-3')).toEqual([expect.objectContaining({ actor_type: 'system', actor_subject: null, facility_id: null,
      patient_id: null, action: 'auth.refusal.suppressed', resource_type: 'authentication', outcome: 'denied', source_ip: '127.0.0.1',
      provenance: 'system', details: expect.objectContaining({ suppressed: 1, caller: 'address', codes: { AUTHENTICATION_REQUIRED: 1 } }) })]);
    expect(await stored('lab-pg-flood-after')).toEqual([expect.objectContaining({ action: 'auth.refusal.lab.probe.read.request',
      facility_id: facilityId })]);
  });

  it('writes only the interceptor\'s row for a request the guard admits, bound to the member and naming the patient', async () => {
    const response = await probe('lab-pg-admitted', { Authorization: 'Bearer synthetic-member', 'X-Facility-ID': facilityId });
    expect(response.status).toBe(200);
    expect(await stored('lab-pg-admitted')).toEqual([expect.objectContaining({ action: 'api.lab.probe.read.request', outcome: 'success',
      actor_type: 'staff', facility_id: facilityId, actor_membership_id: membershipId, patient_id: knownPatient })]);
  });

  it('answers the staff chat\'s read for a path id that is no UUID 400, its row naming no patient', async () => {
    refusedStatements.length = 0;
    const response = await staffRead('lab-pg-chat-malformed', 'not-a-patient-id');
    expect([response.status, response.body.code]).toEqual([400, 'BAD_REQUEST']);
    expect(refusedStatements).toEqual([]);
    const rows = await stored('lab-pg-chat-malformed');
    expect(rows).toEqual([expect.objectContaining({ action: 'api.get./api/v1/lab/internal/patients/:patientId/released-results',
      outcome: 'failure', patient_id: null, facility_id: facilityId })]);
    expect(JSON.stringify(rows)).not.toContain('not-a-patient-id');
  });

  it('answers it for a v4 id that is no patient Identity\'s 403, its row naming no patient and keeping the id in details', async () => {
    refusedStatements.length = 0;
    const response = await staffRead('lab-pg-chat-unknown', unknownPatient);
    expect([response.status, response.body.code]).toEqual([403, 'PATIENT_ACCESS_DENIED']);
    // audit.events refused the first try with its patient key, as the retry expects.
    expect(refusedStatements).toEqual(['23503']);
    expect(await stored('lab-pg-chat-unknown')).toEqual([expect.objectContaining({ outcome: 'failure', patient_id: null,
      details: expect.objectContaining({ requestedPatientId: unknownPatient }) })]);
  });

  it('answers it for a known patient the member may not see the same 403, its row naming the patient', async () => {
    refusedStatements.length = 0;
    const response = await staffRead('lab-pg-chat-known', knownPatient);
    expect([response.status, response.body.code]).toEqual([403, 'PATIENT_ACCESS_DENIED']);
    expect(refusedStatements).toEqual([]);
    expect(await stored('lab-pg-chat-known')).toEqual([expect.objectContaining({ outcome: 'failure', patient_id: knownPatient,
      details: expect.not.objectContaining({ requestedPatientId: expect.anything() }) })]);
  });

  it('keeps a denied progress row for a body patient id that is no patient inside the caller\'s transaction (review F4)', async () => {
    const denied = (correlationId: string, patientId: string) => ({ correlationId, actorType: 'staff' as const,
      actorSubject: 'synthetic:lab-pg-member', actorAccountId: staffAccountId, actorMembershipId: membershipId, organizationId, facilityId,
      patientId, action: 'lab.work-item.progress.read', resourceType: 'lab-work-item-collection', resourceId: facilityId,
      outcome: 'denied' as const, purposeOfUse: 'direct-care', details: { requestedCount: 1, reason: 'identity_refusal' },
      sourceSystem: 'lab-api' });
    const audit = app.get(AuditService);
    await client.query('savepoint lab_pg_progress');
    await client.query('set local role hid_lab_api_runtime');
    await audit.recordRequestedPatientWithClient(client, denied('lab-pg-progress-unknown', unknownPatient));
    // The transaction is still good: the next row in it is written.
    await audit.recordRequestedPatientWithClient(client, denied('lab-pg-progress-known', knownPatient));
    await client.query('reset role');
    await client.query('release savepoint lab_pg_progress');
    expect(await stored('lab-pg-progress-unknown')).toEqual([expect.objectContaining({ actor_type: 'staff', outcome: 'denied',
      patient_id: null, facility_id: facilityId, details: { requestedCount: 1, reason: 'identity_refusal', requestedPatientId: unknownPatient } })]);
    expect(await stored('lab-pg-progress-known')).toEqual([expect.objectContaining({ patient_id: knownPatient,
      details: { requestedCount: 1, reason: 'identity_refusal' } })]);
  });
});
