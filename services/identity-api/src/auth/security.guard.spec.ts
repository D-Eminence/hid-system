jest.mock('jose', () => ({ createRemoteJWKSet: jest.fn(), jwtVerify: jest.fn(), SignJWT: jest.fn() }));
import { type ExecutionContext, UnauthorizedException } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import type { AuditService } from '../audit/audit.service';
import { ENDED_OUTREACH_MEMBERSHIP_WAITS, FacilityOptional, PatientAllowed, SignedOutAllowed } from '../common/decorators';
import { DomainProblem } from '../common/problem';
import type { ActorContext, FacilityAssignment, HidRequest } from '../common/request-context';
import { resetEnvironmentForTests } from '../config/environment';
import type { DatabaseService } from '../database/database.service';
import { IdentityController } from '../identity/identity.controller';
import { EmergencyContactController } from '../patient-safety/emergency-contact.controller';
import { PatientSelfController } from './patient-self.controller';
import { ENDED_OUTREACH_MEMBERSHIP_SQL, SecurityGuard } from './security.guard';
import type { TokenService } from './token.service';

// A9: a patient-only route refused a staff session in the handler, where the
// refusal's audit row was refused (a staff api.* row with no facility) and the
// answer became 503 with nothing recorded.

const facility: FacilityAssignment = {
  id: '10000000-0000-4000-8000-00000000000a', membershipId: '40000000-0000-4000-8000-00000000000a',
  organizationId: '30000000-0000-4000-8000-00000000000a', name: 'Facility A', roles: ['doctor'],
  permissions: ['identity.patient.read'], isPrimary: true,
};

const staff: ActorContext = {
  kind: 'staff', id: 'staff:doctor', subject: 'staff:doctor', accountId: '20000000-0000-4000-8000-000000000001',
  sessionId: '90000000-0000-4000-8000-000000000001', roles: ['doctor'], permissions: ['identity.patient.read'],
  platformRoles: [], platformPermissions: [], facilityIds: [facility.id], facilities: [facility],
  authenticationMethod: 'local',
};

const platformAdmin: ActorContext = { ...staff, id: 'staff:admin', subject: 'staff:admin', facilityIds: [], facilities: [],
  roles: [], permissions: [], platformRoles: ['support_admin'],
  platformPermissions: ['platform.admin.access', 'platform.emergency-contact.manage'] };

const patient: ActorContext = {
  kind: 'patient', id: 'patient:ada', subject: 'patient:ada', accountId: '20000000-0000-4000-8000-0000000000c1',
  patientId: '50000000-0000-4000-8000-000000000001', sessionId: '90000000-0000-4000-8000-0000000000c1',
  roles: [], permissions: [], platformRoles: [], platformPermissions: [], facilityIds: [], facilities: [],
  authenticationMethod: 'local',
};

function httpRequest(headers: Record<string, string>, method = 'GET'): HidRequest {
  const lower = Object.fromEntries(Object.entries(headers).map(([name, value]) => [name.toLowerCase(), value]));
  return { method, correlationId: 'security-guard-test', ip: '127.0.0.1',
    route: { path: '/identity/me/emergency-contacts' }, query: {}, cookies: {},
    header: (name: string) => lower[name.toLowerCase()] } as unknown as HidRequest;
}

function context(request: HidRequest, handler: (...args: never[]) => unknown, owner: object): ExecutionContext {
  return { switchToHttp: () => ({ getRequest: () => request, getResponse: () => ({ statusCode: 200 }) }),
    getHandler: () => handler, getClass: () => owner } as unknown as ExecutionContext;
}

function guardFor(actor: ActorContext) {
  const audit = { record: jest.fn(async () => undefined) };
  // Both portals on and maintenance mode off.
  const database = { query: jest.fn(async (_sql: string, parameters: unknown[]) =>
    ({ rows: [{ enabled: parameters[0] !== 'maintenance_mode' }], rowCount: 1 })) };
  const tokens = { verify: jest.fn(async () => ({ actor, claims: {} })), verifyCsrf: jest.fn(() => true) };
  const guard = new SecurityGuard(new Reflector(), tokens as unknown as TokenService,
    audit as unknown as AuditService, database as unknown as DatabaseService);
  return { guard, audit };
}

async function refusal(promise: Promise<unknown>): Promise<DomainProblem> {
  const error = await promise.then(() => undefined, (failure: unknown) => failure);
  expect(error).toBeInstanceOf(DomainProblem);
  return error as DomainProblem;
}

beforeEach(() => {
  Object.assign(process.env, { NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid',
    CORS_ORIGINS: 'http://localhost:5173', AUTH_MODE: 'local',
    AUTH_SIGNING_SECRET: 'test-signing-secret-with-at-least-32-characters',
    AUTH_LOGIN_PEPPER: 'test-login-pepper-with-at-least-32-characters' });
  resetEnvironmentForTests();
});
afterEach(() => resetEnvironmentForTests());

describe('SecurityGuard: patient-only routes refuse any other session as 403 PATIENT_SESSION_REQUIRED (A9)', () => {
  const emergencyContactRoutes: [string, (...args: never[]) => unknown][] = [
    ['GET /identity/me/emergency-contacts', EmergencyContactController.prototype.list],
    ['GET /identity/me/emergency-contacts/availability', EmergencyContactController.prototype.availability],
    ['POST /identity/me/emergency-contacts', EmergencyContactController.prototype.add],
    ['POST /identity/me/emergency-contacts/:id', EmergencyContactController.prototype.update],
    ['POST /identity/me/emergency-contacts/:id/deactivate', EmergencyContactController.prototype.deactivate],
    ['POST /identity/me/emergency-contacts/:id/verification', EmergencyContactController.prototype.sendVerification],
    ['POST /identity/me/emergency-contacts/:id/verification/confirm',
      EmergencyContactController.prototype.confirmVerification],
  ];

  it.each(emergencyContactRoutes)('%s: a staff session is refused before the handler, audited without a facility',
    async (label, handler) => {
      const { guard, audit } = guardFor(staff);
      // Even a staff session naming one of its own facilities is refused unbound.
      const request = httpRequest({ authorization: 'Bearer signed', 'x-facility-id': facility.id },
        label.startsWith('POST') ? 'POST' : 'GET');
      const problem = await refusal(guard.canActivate(context(request, handler, EmergencyContactController)));
      expect([problem.getStatus(), problem.code]).toEqual([403, 'PATIENT_SESSION_REQUIRED']);
      expect(audit.record).toHaveBeenCalledTimes(1);
      expect(audit.record).toHaveBeenCalledWith(expect.objectContaining({ actorType: 'staff',
        action: 'auth.authorization.denied', resourceType: 'authentication', outcome: 'denied' }));
      const row = audit.record.mock.calls[0] as unknown as [{ facilityId?: string; actorMembershipId?: string }];
      expect(row[0].facilityId).toBeUndefined();
      expect(row[0].actorMembershipId).toBeUndefined();
      expect(request.facilityId).toBeUndefined();
    });

  it('refuses a platform administrator session too', async () => {
    const { guard } = guardFor(platformAdmin);
    const problem = await refusal(guard.canActivate(context(httpRequest({ authorization: 'Bearer signed' }),
      EmergencyContactController.prototype.list, EmergencyContactController)));
    expect([problem.getStatus(), problem.code]).toEqual([403, 'PATIENT_SESSION_REQUIRED']);
  });

  it('admits a patient session on a patient-only route', async () => {
    const { guard, audit } = guardFor(patient);
    await expect(guard.canActivate(context(httpRequest({ authorization: 'Bearer signed' }),
      EmergencyContactController.prototype.list, EmergencyContactController))).resolves.toBe(true);
    expect(audit.record).not.toHaveBeenCalled();
  });

  it('leaves a patient-allowed route that is not patient-only unchanged for a staff session', async () => {
    const { guard } = guardFor(staff);
    await expect(guard.canActivate(context(httpRequest({ authorization: 'Bearer signed' }),
      PatientSelfController.prototype.profile, PatientSelfController))).resolves.toBe(true);
  });
});

describe('SecurityGuard: a SignedOutAllowed route (product sign-out) also admits a browser with no live sign-in', () => {
  class SignOutController {
    @SignedOutAllowed()
    @FacilityOptional()
    @PatientAllowed()
    signOut(): void { /* the handler does its own Origin and CSRF checks */ }

    @FacilityOptional()
    @PatientAllowed()
    plain(): void { /* any other route */ }
  }
  const owner = SignOutController;
  const signOut = SignOutController.prototype.signOut as (...args: never[]) => unknown;
  const plain = SignOutController.prototype.plain as (...args: never[]) => unknown;

  function guardWith(verify: jest.Mock, verifyCsrf = jest.fn(() => true)) {
    const audit = { record: jest.fn(async () => undefined) };
    const database = { query: jest.fn(async (_sql: string, parameters: unknown[]) =>
      ({ rows: [{ enabled: parameters[0] !== 'maintenance_mode' }], rowCount: 1 })) };
    const guard = new SecurityGuard(new Reflector(), { verify, verifyCsrf } as unknown as TokenService,
      audit as unknown as AuditService, database as unknown as DatabaseService);
    return { guard, audit };
  }
  const withCookie = (request: HidRequest, cookies: Record<string, string>) =>
    Object.assign(request, { cookies }) as HidRequest;

  it('admits a request with no access token, with no actor, and refuses it anywhere else', async () => {
    const { guard } = guardWith(jest.fn());
    const request = httpRequest({ Origin: 'http://localhost:5173' }, 'POST');
    await expect(guard.canActivate(context(request, signOut, owner))).resolves.toBe(true);
    expect(request.actor).toBeUndefined();
    expect((await refusal(guard.canActivate(context(httpRequest({}, 'POST'), plain, owner)))).getStatus()).toBe(401);
  });

  it('admits an access token that no longer verifies (401), with no actor', async () => {
    const { guard } = guardWith(jest.fn(async () => { throw new UnauthorizedException('Invalid or expired access token'); }));
    const request = withCookie(httpRequest({}, 'POST'), { hid_access: 'ended-access-token' });
    await expect(guard.canActivate(context(request, signOut, owner))).resolves.toBe(true);
    expect(request.actor).toBeUndefined();
  });

  it('still answers any other fault while reading the sign-in', async () => {
    const { guard } = guardWith(jest.fn(async () => { throw new DomainProblem(503, 'IDENTITY_UNAVAILABLE', 'down'); }));
    const request = withCookie(httpRequest({}, 'POST'), { hid_access: 'access-token' });
    expect((await refusal(guard.canActivate(context(request, signOut, owner)))).getStatus()).toBe(503);
  });

  it('checks a live cookie session exactly as on any other route: a write without its CSRF token is refused', async () => {
    const { guard } = guardWith(jest.fn(async () => ({ actor: staff, claims: {} })), jest.fn(() => false));
    const request = withCookie(httpRequest({ Origin: 'http://localhost:5173' }, 'POST'), { hid_access: 'access-token' });
    expect((await refusal(guard.canActivate(context(request, signOut, owner)))).code).toBe('CSRF_VALIDATION_FAILED');
  });

  it('sets the actor of a live session, as on any other route', async () => {
    const { guard } = guardWith(jest.fn(async () => ({ actor: patient, claims: {} })));
    const request = httpRequest({ Authorization: 'Bearer access-token' }, 'POST');
    await expect(guard.canActivate(context(request, signOut, owner))).resolves.toBe(true);
    expect(request.actor?.subject).toBe(patient.subject);
  });
});

// 0179: the phone of a volunteer whose access was ended keeps what it has not sent after a 401 and marks it refused
// after a named 403. The real answer of the question is checked in verify-outreach-organisers-runtime.mjs.
describe('SecurityGuard: the requests of a volunteer whose outreach membership was ended get 401 on Outreach\'s route (0179)', () => {
  const group = '10000000-0000-4000-8000-0000000000f1';
  const nowhereElse: ActorContext = { ...staff, id: 'staff:left', subject: 'staff:left', roles: [], permissions: [],
    facilityIds: [], facilities: [], accountOnly: true };
  const elsewhere = (roles: string[]): ActorContext => ({ ...staff, roles, facilities: [{ ...facility, roles }] });
  const standsAs = (actor: ActorContext, ended: boolean | undefined) => {
    const audit = { record: jest.fn(async () => undefined) };
    const query = jest.fn(async (sql: string, parameters: unknown[]) => sql === ENDED_OUTREACH_MEMBERSHIP_SQL
      ? { rows: ended === undefined ? [] : [{ ended }] } : { rows: [{ enabled: parameters[0] !== 'maintenance_mode' }] });
    const tokens = { verify: jest.fn(async () => ({ actor, claims: {} })), verifyCsrf: jest.fn(() => true) };
    const guard = new SecurityGuard(new Reflector(), tokens as unknown as TokenService,
      audit as unknown as AuditService, { query } as unknown as DatabaseService);
    const asked = () => query.mock.calls.filter(([sql]) => sql === ENDED_OUTREACH_MEMBERSHIP_SQL).map(([, values]) => values);
    return { guard, audit, asked };
  };
  const request = (facilityId = group) => httpRequest({ authorization: 'Bearer signed', 'x-facility-id': facilityId }, 'POST');
  const authorizeOutreach = IdentityController.prototype.authorizeOutreach;

  it.each([
    ['works nowhere else', nowhereElse],
    ['helps a second group', elsewhere(['outreach_volunteer'])],
    ['works at a hospital', elsewhere(['org_admin'])],
  ])('someone who %s: 401 OUTREACH_MEMBERSHIP_ENDED, still audited as refused', async (_who, actor) => {
    const { guard, audit, asked } = standsAs(actor, true);
    const sent = request();
    const problem = await refusal(guard.canActivate(context(sent, authorizeOutreach, IdentityController)));
    expect([problem.getStatus(), problem.code]).toEqual([401, 'OUTREACH_MEMBERSHIP_ENDED']);
    expect(asked()).toEqual([[actor.accountId, group]]);
    expect(sent.facilityId).toBeUndefined();
    expect(audit.record).toHaveBeenCalledTimes(1);
    expect(audit.record).toHaveBeenCalledWith(expect.objectContaining({ action: 'auth.authorization.denied', outcome: 'denied' }));
  });

  it.each([
    ['works nowhere else', nowhereElse, 'NO_ACTIVE_FACILITY_MEMBERSHIP'],
    ['helps a second group', elsewhere(['outreach_volunteer']), 'FACILITY_ACCESS_DENIED'],
    ['works at a hospital', elsewhere(['org_admin']), 'FACILITY_ACCESS_DENIED'],
  ])('someone who %s and was never ended there keeps the 403 (a wrong facility)', async (_who, actor, code) => {
    for (const ended of [false, undefined]) {
      const problem = await refusal(standsAs(actor, ended).guard
        .canActivate(context(request(), authorizeOutreach, IdentityController)));
      expect([problem.getStatus(), problem.code]).toEqual([403, code]);
    }
  });

  it('asks nothing for an active member, whose missing permission stays the route\'s own 403', async () => {
    const { guard, asked } = standsAs(elsewhere(['outreach_volunteer']), true);
    await expect(guard.canActivate(context(request(facility.id), authorizeOutreach, IdentityController))).resolves.toBe(true);
    expect(asked()).toEqual([]);
  });

  it('asks nothing without a valid X-Facility-ID', async () => {
    const { guard, asked } = standsAs(nowhereElse, true);
    const problem = await refusal(guard.canActivate(context(request('not-a-uuid'), authorizeOutreach, IdentityController)));
    expect([problem.getStatus(), problem.code]).toEqual([403, 'NO_ACTIVE_FACILITY_MEMBERSHIP']);
    expect(asked()).toEqual([]);
  });

  it('keeps the 403 on a route that is not marked', async () => {
    const { guard, asked } = standsAs(elsewhere(['org_admin']), true);
    const problem = await refusal(guard.canActivate(context(request(),
      IdentityController.prototype.authorizeOutreachPatient, IdentityController)));
    expect([problem.getStatus(), problem.code]).toEqual([403, 'FACILITY_ACCESS_DENIED']);
    expect(asked()).toEqual([]);
  });

  it('is marked on Outreach\'s route and no other route of the controller', () => {
    const marked = Object.getOwnPropertyNames(IdentityController.prototype).filter((name) => {
      const handler = (IdentityController.prototype as unknown as Record<string, unknown>)[name];
      return typeof handler === 'function' && Reflect.getMetadata(ENDED_OUTREACH_MEMBERSHIP_WAITS, handler) === true;
    });
    expect(marked).toEqual(['authorizeOutreach']);
  });
});
