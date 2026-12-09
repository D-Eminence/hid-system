jest.mock('jose', () => ({
  createRemoteJWKSet: jest.fn(),
  jwtVerify: jest.fn(),
  SignJWT: class {},
}));

import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { Logger } from '@nestjs/common';
import type { Response } from 'express';
import type { AuditService } from '../audit/audit.service';
import type { ActorContext, FacilityAssignment, HidRequest } from '../common/request-context';
import { resetEnvironmentForTests } from '../config/environment';
import type { DatabaseService } from '../database/database.service';
import { AuthController } from './auth.controller';
import type { AuthService } from './auth.service';
import type { AuthSessionAuditService } from './auth-session-audit.service';
import { facilityModules } from './facility-modules';
import type { GoogleAuthenticationService } from './google-authentication.service';
import {
  SESSION_FACILITY_SEALS_SQL, SESSION_FACILITY_SEALS_UNAVAILABLE_EVENT, SessionFacilitySealsService,
} from './session-facility-seals';
import type { TokenService } from './token.service';
import type { TurnstileService } from './turnstile.service';
import type { WorkloadAuthService } from './workload-auth.service';

/**
 * QA item 17: each facility of a website-facing session answer carries `sealed`: 'demo' (the sealed demo tenant),
 * 'qa' (the sealed QA tenant) or null (a real facility), after its areas. It is a label: nothing treats a QA
 * facility like the demo one. Fictional facilities only.
 */
const SUITE = join(__dirname, '../../../ehr-api/test/database/qa-health-id-answers-migration.integration.sql');
const words = (text: string) => text.replace(/\s+/g, ' ').trim();
const originalEnvironment = { ...process.env };
const origin = 'https://www.healthidentitydirectory.com';

const REAL = '30000000-0000-4000-8000-000000000001';
const DEMO = '98d00002-0000-4000-8000-000000000001';
const QA = 'c0a00002-0000-4000-8000-000000000001';
const SEALS: Record<string, { demo: boolean; qa: boolean }> = {
  [REAL]: { demo: false, qa: false }, [DEMO]: { demo: true, qa: false }, [QA]: { demo: false, qa: true },
};

function facility(id: string, isPrimary: boolean): FacilityAssignment {
  return { id, membershipId: `4${id.slice(1)}`, organizationId: '10000000-0000-4000-8000-000000000001',
    name: `Fictional ${id.slice(0, 4)}`, roles: ['nurse'], permissions: ['identity.patient.read'], isPrimary };
}

function staffActor(ids: readonly string[]): ActorContext {
  const facilities = ids.map((id, index) => facility(id, index === 0));
  return { kind: 'staff', id: 'staff-subject', subject: 'staff-subject', accountId: '10000000-0000-4000-8000-000000000009',
    sessionId: '50000000-0000-4000-8000-000000000001', email: 'nurse@example.test', displayName: 'Ada Fictional',
    authenticationMethod: 'local', roles: ['nurse'], role: 'nurse', permissions: ['identity.patient.read'],
    platformRoles: [], platformPermissions: [], facilityIds: [...ids], facilities, facility: facilities[0] };
}

function requestFor(actor: ActorContext): HidRequest {
  return { correlationId: '01J5A2C3D4E5F6G7H8J9K0MNPQ', ip: '203.0.113.10', cookies: { hid_access_csrf: 'csrf-token' },
    actor, header: jest.fn((name: string) => (name === 'origin' ? origin : undefined)) } as unknown as HidRequest;
}
const responseFor = () => ({ cookie: jest.fn(), clearCookie: jest.fn(), setHeader: jest.fn() }) as unknown as Response;

/** The seals read answers each asked facility from SEALS, or throws `failure`. */
function sealsService(failure?: Error) {
  const query = jest.fn(async (sql: string, values: unknown[]) => {
    if (failure) throw failure;
    expect(sql).toBe(SESSION_FACILITY_SEALS_SQL);
    const ids = values[0] as string[];
    return { rows: ids.map((id) => ({ id, ...(SEALS[id] ?? { demo: false, qa: false }) })) };
  });
  return { service: new SessionFacilitySealsService({ query } as unknown as DatabaseService), query };
}

describe('QA item 17: the session facility\'s seal', () => {
  beforeEach(() => {
    Object.assign(process.env, { NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost:5432/hid',
      DATABASE_SSL: 'false', CORS_ORIGINS: origin, AUTH_MODE: 'local',
      AUTH_SIGNING_SECRET: 'test-signing-secret-with-at-least-32-characters',
      AUTH_LOGIN_PEPPER: 'test-login-pepper-with-at-least-32-characters', AUTH_COOKIE_NAME: 'hid_access',
      AUTH_COOKIE_SECURE: 'false', TURNSTILE_MODE: 'disabled' });
    resetEnvironmentForTests();
  });
  afterEach(() => {
    for (const key of Object.keys(process.env)) if (!(key in originalEnvironment)) delete process.env[key];
    Object.assign(process.env, originalEnvironment);
    resetEnvironmentForTests();
    jest.restoreAllMocks();
  });

  function controllerWith(seals?: SessionFacilitySealsService, auth: Partial<AuthService> = {},
    workloadAuth: Partial<WorkloadAuthService> = {}, tokens: Partial<TokenService> = {},
    google: Partial<GoogleAuthenticationService> = {}) {
    const audit = { record: jest.fn().mockResolvedValue(undefined) };
    const controller = new AuthController(auth as AuthService, tokens as TokenService,
      { record: jest.fn(), recordLoginFailure: jest.fn() } as unknown as AuthSessionAuditService,
      audit as unknown as AuditService, workloadAuth as WorkloadAuthService,
      { verifyLogin: jest.fn().mockResolvedValue(undefined) } as unknown as TurnstileService,
      google as GoogleAuthenticationService, undefined, undefined, seals);
    return { controller, audit };
  }

  /** A signed-in session for `actor`, as AuthService and GoogleAuthenticationService resolve one. */
  const issuedFor = (actor: ActorContext) => ({ actor, accessToken: 'access-token', refreshToken: 'refresh-token',
    csrfToken: 'csrf-token', expiresAt: new Date('2030-01-01T00:00:00.000Z'),
    refreshExpiresAt: new Date('2030-01-08T00:00:00.000Z') });

  it('runs, in the database suite, the seals read word for word', () => {
    const suite = readFileSync(SUITE, 'utf8');
    const body = /create function pg_temp\.session_facility_seals_sql\([\s\S]*?as \$\$([\s\S]*?)\$\$/.exec(suite)?.[1]
      ?? 'pg_temp.session_facility_seals_sql is missing';
    expect(words(body)).toBe(words(SESSION_FACILITY_SEALS_SQL));
    // The same two helpers the Health ID lookup reads the facility's side with; no member list is read.
    expect(SESSION_FACILITY_SEALS_SQL).toMatch(/identity\.sealed_demo_facility\(facility\.id\) as demo/);
    expect(SESSION_FACILITY_SEALS_SQL).toMatch(/identity\.sealed_qa_facility\(facility\.id\) as qa/);
  });

  it('reads the seals once for the asked facilities: real null, demo \'demo\', QA \'qa\'', async () => {
    const { service, query } = sealsService();
    const seals = await service.seals([REAL, DEMO, QA, QA]);
    expect([...seals.entries()]).toEqual([[REAL, null], [DEMO, 'demo'], [QA, 'qa']]);
    expect(query).toHaveBeenCalledTimes(1);
    expect(query).toHaveBeenCalledWith(SESSION_FACILITY_SEALS_SQL, [[REAL, DEMO, QA]]);
  });

  it('leaves out a facility the read does not answer with two booleans, marks both, or was not asked', async () => {
    const query = jest.fn(async () => ({ rows: [
      { id: REAL, demo: true, qa: true },
      { id: DEMO, demo: 'true', qa: false },
      { id: QA, demo: false, qa: null },
      { id: '30000000-0000-4000-8000-0000000000ff', demo: false, qa: true },
    ] }));
    const service = new SessionFacilitySealsService({ query } as unknown as DatabaseService);
    await expect(service.seals([REAL, DEMO, QA])).resolves.toEqual(new Map());
  });

  it('answers no seal (an empty map) when the read fails, logged once with no identifiers; asks nothing for none',
    async () => {
      const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
      const { service } = sealsService(new Error(`connection to ${QA} reset`));
      await expect(service.seals([QA])).resolves.toEqual(new Map());
      expect(warn).toHaveBeenCalledTimes(1);
      expect(warn).toHaveBeenCalledWith({ event: SESSION_FACILITY_SEALS_UNAVAILABLE_EVENT });
      const empty = sealsService();
      await expect(empty.service.seals([])).resolves.toEqual(new Map());
      expect(empty.query).not.toHaveBeenCalled();
    });

  it.each([
    ['a QA facility', [QA, REAL], 'qa', [ 'qa', null ]],
    ['the demo facility', [DEMO], 'demo', ['demo']],
    ['a real facility', [REAL, QA], null, [null, 'qa']],
  ] as const)('GET /auth/session at %s: each facility and the selected one carry sealed, after modules',
    async (_label, ids, selected, listed) => {
      const { service, query } = sealsService();
      const { controller, audit } = controllerWith(service);
      const actor = staffActor(ids);
      const before = JSON.parse(JSON.stringify(actor)) as ActorContext;
      const answer = await controller.session(requestFor(actor), responseFor());
      expect(answer.actor.facility).toEqual({ ...before.facility, modules: facilityModules(before.facility!.permissions),
        sealed: selected });
      expect(answer.actor.facilities.map((each) => (each as { sealed?: unknown }).sealed)).toEqual(listed);
      expect(Object.keys(answer.actor.facility!).slice(-2)).toEqual(['modules', 'sealed']);
      // The actor's own fields and order, and the request's actor, are unchanged; one read.
      expect(Object.keys(answer.actor)).toEqual(Object.keys(before));
      expect(actor).toEqual(before);
      expect(query).toHaveBeenCalledTimes(1);
      expect(audit.record).toHaveBeenCalledWith(expect.objectContaining({ action: 'auth.session.read' }));
    });

  it('never answers a QA facility as the demo one: \'qa\' is not \'demo\'', async () => {
    const { service } = sealsService();
    const { controller } = controllerWith(service);
    const answer = await controller.session(requestFor(staffActor([QA])), responseFor());
    expect((answer.actor.facility as { sealed?: unknown }).sealed).toBe('qa');
    expect(JSON.stringify(answer)).not.toContain('"sealed":"demo"');
  });

  it('answers the session without sealed, still 200, when the seals cannot be read', async () => {
    jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    const { service } = sealsService(new Error('connection reset'));
    const { controller } = controllerWith(service);
    const actor = staffActor([QA]);
    const answer = await controller.session(requestFor(actor), responseFor());
    expect(answer.actor.facility).not.toHaveProperty('sealed');
    expect(answer.actor.facilities[0]).not.toHaveProperty('sealed');
    expect(answer.actor.facility).toEqual({ ...actor.facility, modules: facilityModules(actor.facility!.permissions) });
  });

  it('answers as before, with no sealed and no read, when the controller is built without the seals service',
    async () => {
      const { controller } = controllerWith(undefined);
      const answer = await controller.session(requestFor(staffActor([QA])), responseFor());
      expect(answer.actor.facility).not.toHaveProperty('sealed');
    });

  it('POST /auth/facility answers the chosen facility with its seal', async () => {
    const { service } = sealsService();
    const { controller } = controllerWith(service);
    const actor = staffActor([REAL, QA]);
    const answer = await controller.selectFacility({ facilityId: QA }, requestFor(actor), responseFor());
    expect((answer.actor.facility as { sealed?: unknown }).sealed).toBe('qa');
    expect(answer.actor.facilities.map((each) => (each as { sealed?: unknown }).sealed)).toEqual([null, 'qa']);
  });

  it('POST /auth/facility, with the choice kept for the sign-in (keep mode), answers it selected with its seal',
    async () => {
      process.env.STAFF_FACILITY_SELECTION_MODE = 'keep';
      resetEnvironmentForTests();
      const { service, query } = sealsService();
      const recordFacilitySelection = jest.fn().mockResolvedValue('selected');
      const { controller } = controllerWith(service, {}, {}, { recordFacilitySelection } as Partial<TokenService>);
      const actor = staffActor([REAL, QA]);
      const answer = await controller.selectFacility({ facilityId: QA }, requestFor(actor), responseFor());
      expect(recordFacilitySelection).toHaveBeenCalledWith(expect.objectContaining({ facilityId: QA }),
        expect.any(Object), expect.any(Function));
      expect(answer.facilitySelection).toBe('selected');
      expect((answer.actor.facility as { sealed?: unknown }).sealed).toBe('qa');
      expect(answer.actor.facilities.map((each) => (each as { sealed?: unknown }).sealed)).toEqual([null, 'qa']);
      expect(query).toHaveBeenCalledTimes(1);
    });

  it('a sign-in answer (POST /auth/login) carries the seal', async () => {
    const { service } = sealsService();
    const issued = issuedFor(staffActor([DEMO]));
    const { controller } = controllerWith(service, { login: jest.fn().mockResolvedValue(issued) } as Partial<AuthService>);
    const answer = await controller.login({ email: 'nurse@example.test', password: 'a-strong-test-password',
      turnstileAction: 'staff-login', turnstileToken: 'proof' } as never, requestFor(issued.actor), responseFor());
    expect((answer.actor.facility as { sealed?: unknown }).sealed).toBe('demo');
  });

  it('a renewed session (POST /auth/refresh) carries the seal', async () => {
    const { service, query } = sealsService();
    const refresh = jest.fn().mockResolvedValue(issuedFor(staffActor([QA, REAL])));
    const verifyRefreshCsrf = jest.fn().mockReturnValue(true);
    const { controller } = controllerWith(service, { refresh } as Partial<AuthService>, {},
      { verifyRefreshCsrf } as Partial<TokenService>);
    const request = { ...requestFor(staffActor([QA, REAL])), actor: undefined,
      cookies: { hid_access_refresh: 'refresh-token', hid_access_csrf: 'csrf-token' },
      header: jest.fn((name: string) => ({ origin, 'x-csrf-token': 'csrf-token' } as Record<string, string>)[name]),
    } as unknown as HidRequest;
    const answer = await controller.refresh(request, responseFor());
    expect(verifyRefreshCsrf).toHaveBeenCalledWith('refresh-token', 'csrf-token', 'csrf-token');
    expect(refresh).toHaveBeenCalledWith('refresh-token', expect.any(Object));
    expect((answer.actor.facility as { sealed?: unknown }).sealed).toBe('qa');
    expect(answer.actor.facilities.map((each) => (each as { sealed?: unknown }).sealed)).toEqual(['qa', null]);
    expect(answer.expiresAt).toBe('2030-01-01T00:00:00.000Z');
    expect(query).toHaveBeenCalledTimes(1);
  });

  it('a Google sign-in answer (POST /auth/oidc/exchange) carries the seal', async () => {
    const { service, query } = sealsService();
    const login = jest.fn().mockResolvedValue(issuedFor(staffActor([DEMO])));
    const { controller } = controllerWith(service, {}, {}, {}, { login } as Partial<GoogleAuthenticationService>);
    const nonceResponse = responseFor();
    const { nonce } = controller.googleNonce(requestFor(staffActor([DEMO])), nonceResponse);
    const nonceCookie = (nonceResponse.cookie as jest.Mock).mock.calls[0]?.[1] as string;
    const request = { ...requestFor(staffActor([DEMO])), actor: undefined,
      cookies: { hid_access_google_nonce: nonceCookie } } as unknown as HidRequest;
    const answer = await controller.exchangeGoogleIdToken({ idToken: 'g'.repeat(64), turnstileToken: 'proof',
      turnstileAction: 'staff-login' } as never, request, responseFor());
    expect(login).toHaveBeenCalledWith('g'.repeat(64), nonce, 'staff', expect.any(Object));
    const session = answer as { actor: ActorContext };
    expect((session.actor.facility as { sealed?: unknown }).sealed).toBe('demo');
    expect(session.actor.facilities.map((each) => (each as { sealed?: unknown }).sealed)).toEqual(['demo']);
    expect(query).toHaveBeenCalledTimes(1);
  });

  it('the service-session answer is unchanged: no sealed and no read', async () => {
    const { service, query } = sealsService();
    const { controller } = controllerWith(service, {}, { authenticateService: jest.fn().mockResolvedValue(undefined) });
    const answer = await controller.serviceSession(requestFor(staffActor([QA])), responseFor());
    expect(answer.actor.facility).not.toHaveProperty('sealed');
    expect(query).not.toHaveBeenCalled();
  });

  it('a patient session answer is unchanged, byte for byte, with no read', async () => {
    const { service, query } = sealsService();
    const { controller } = controllerWith(service);
    const patient: ActorContext = { kind: 'patient', patientId: '20000000-0000-4000-8000-000000000001',
      id: 'patient-subject', subject: 'patient-subject', accountId: '10000000-0000-4000-8000-000000000001',
      authenticationMethod: 'oidc', roles: [], permissions: [], platformRoles: [], platformPermissions: [],
      facilityIds: [], facilities: [] };
    const answer = await controller.session(requestFor(patient), responseFor());
    expect(JSON.stringify(answer)).toBe(JSON.stringify({ actor: patient }));
    expect(query).not.toHaveBeenCalled();
  });
});
