jest.mock('jose', () => ({ createRemoteJWKSet: jest.fn(), jwtVerify: jest.fn(), SignJWT: jest.fn() }));

import { ServiceUnavailableException, UnauthorizedException } from '@nestjs/common';
import { plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import type { Response } from 'express';
import type { AuditService } from '../audit/audit.service';
import { AuthService } from '../auth/auth.service';
import type { AuthSessionAuditService } from '../auth/auth-session-audit.service';
import type { LocalAuthProvider } from '../auth/local-auth.provider';
import { ProductNotAuthorisedProblem } from '../auth/product-gate';
import { TokenService } from '../auth/token.service';
import type { TurnstileService } from '../auth/turnstile.service';
import { DomainProblem } from '../common/problem';
import type { HidRequest } from '../common/request-context';
import { resetEnvironmentForTests } from '../config/environment';
import type { CurrentStaffContextService } from '../auth/current-staff-context.service';
import type { DatabaseService } from '../database/database.service';
import { AcceptOutreachInvitationWithLoginDto } from './dto/outreach-organiser.dto';
import { OutreachInvitationsPublicController } from './outreach-invitations.controller';
import { invitationResultProblem, type OutreachInvitationsService } from './outreach-invitations.service';

// Accepting an outreach invitation with a login, in one request (owner
// decision of 30 December 2026). Fictional data only; the same run against
// PostgreSQL over HTTP is scripts/verify-outreach-accept-with-login-runtime.mjs.
const ORIGIN = 'https://outreach.healthidentitydirectory.com';
const input = { invitationId: '4b0b8f8e-3c56-4e1a-9d6b-1f2a3b4c5d6e', token: 'A'.repeat(43), email: 'nurse@example.test',
  password: 'six-ch', turnstileAction: 'outreach-invitation' as const, turnstileToken: 'opaque-proof' };
const identity = { subject: 'staff:nurse', accountId: 'account-1', email: input.email, facilities: [], authenticationMethod: 'local' as const,
  verifiedAccount: { rowVersion: 1, tokenVersion: 1 } };
const actor = { subject: 'staff:nurse', accountId: 'account-1', sessionId: 'session-1', roles: ['outreach_volunteer'], permissions: [],
  facilityIds: ['group-1'], facilities: [], authenticationMethod: 'local' };
const session = { actor, accessToken: 'access', refreshToken: 'refresh', csrfToken: 'csrf', expiresAt: new Date(1), refreshExpiresAt: new Date(2) };
const accepted = { accepted: true as const, facilityId: 'group-1', membershipId: 'membership-1', roleCode: 'outreach_volunteer' };

const original = { ...process.env };
beforeEach(() => {
  Object.assign(process.env, { NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid', CORS_ORIGINS: ORIGIN,
    AUTH_MODE: 'local', AUTH_SIGNING_SECRET: 'test-signing-secret-with-at-least-32-characters',
    AUTH_LOGIN_PEPPER: 'test-login-pepper-with-at-least-32-characters', AUTH_COOKIE_SECURE: 'true' });
  resetEnvironmentForTests();
});
afterEach(() => {
  for (const key of Object.keys(process.env)) if (!(key in original)) delete process.env[key];
  Object.assign(process.env, original);
  resetEnvironmentForTests();
});

/** The controller with every step recorded in the order it ran. */
function harness() {
  const steps: string[] = [];
  const does = <Value>(name: string, value?: Value) => jest.fn(async (..._args: unknown[]) => { steps.push(name); return value; });
  const turnstile = { verify: does('turnstile') };
  const invitations = { chargeTry: does('network'), acceptForAccount: does('accept', accepted) };
  const provider = { authenticate: does('password', identity), principalHash: jest.fn(() => 'principal-hmac') };
  const tokens = { issue: does('session', session), isStaffLogin: jest.fn(async () => true) };
  const audit = { record: does('audit') };
  const sessionAudit = { record: does('failure-row'), recordLoginFailure: does('counted') };
  const response = { cookie: jest.fn(), setHeader: jest.fn() };
  const controller = new OutreachInvitationsPublicController(invitations as unknown as OutreachInvitationsService,
    turnstile as unknown as TurnstileService,
    new AuthService(provider as unknown as LocalAuthProvider, tokens as unknown as TokenService),
    audit as unknown as AuditService, sessionAudit as unknown as AuthSessionAuditService);
  const send = (headers: Record<string, string | undefined> = { origin: ORIGIN }) => controller.acceptWithLogin(
    plainToInstance(AcceptOutreachInvitationWithLoginDto, input),
    { correlationId: 'with-login-test', ip: '203.0.113.10', header: (name: string) => headers[name] } as unknown as HidRequest,
    response as unknown as Response);
  const refusal = async (headers?: Record<string, string | undefined>) => {
    const error = await send(headers).then(() => undefined, (caught: unknown) => caught);
    expect(error).toBeDefined();
    expect(response.cookie).not.toHaveBeenCalled();
    expect(response.setHeader).not.toHaveBeenCalled();
    return error;
  };
  return { steps, turnstile, invitations, provider, tokens, audit, sessionAudit, response, send, refusal };
}

describe('POST identity/outreach-invitations/accept/with-login', () => {
  it('checks the person, the network and the password, then accepts as that account, then opens an ordinary session', async () => {
    const h = harness();
    await expect(h.send()).resolves.toEqual({ ...accepted, signedIn: true, actor, expiresAt: new Date(1).toISOString() });
    expect(h.steps).toEqual(['turnstile', 'network', 'password', 'accept', 'session', 'audit']);
    expect(h.turnstile.verify).toHaveBeenCalledWith({ token: 'opaque-proof', action: 'outreach-invitation', origin: ORIGIN,
      remoteIp: '203.0.113.10' });
    expect(h.provider.authenticate).toHaveBeenCalledWith(input.email, input.password, 'staff', 'with-login-test');
    expect(h.invitations.acceptForAccount).toHaveBeenCalledWith(expect.objectContaining({ facilityId: '', membershipId: '',
      purposeOfUse: 'healthcare-operations', actor: expect.objectContaining({ subject: identity.subject, roles: [], permissions: [] }) }),
    { invitationId: input.invitationId, token: input.token }, { countRefusal: true });
    // The session of any sign-in there: the verified account, the site's own product, the lockout cleared by it.
    expect(h.tokens.issue).toHaveBeenCalledWith({ ...identity, actorKind: 'staff' },
      expect.objectContaining({ product: 'outreach', origin: ORIGIN, principalHmac: 'principal-hmac' }));
    expect(h.audit.record).toHaveBeenCalledWith(expect.objectContaining({ action: 'auth.login', outcome: 'success' }));
    expect(h.response.cookie.mock.calls.map(([name]) => name)).toEqual(['hid_access', 'hid_access_refresh', 'hid_access_csrf']);
    expect(h.sessionAudit.recordLoginFailure).not.toHaveBeenCalled();
  });

  it.each([
    ['no Origin', {}, 403, 'ORIGIN_DENIED'],
    ['another Origin', { origin: 'https://outreach.example.test' }, 403, 'ORIGIN_DENIED'],
    ['a signed-in browser', { origin: ORIGIN, cookie: 'hid_access_csrf=x' }, 409, 'OUTREACH_INVITATION_REQUIRES_SIGN_OUT'],
  ])('refuses %s before anything else', async (_label, headers, status, code) => {
    const h = harness();
    expect(await h.refusal(headers)).toMatchObject({ status, code });
    expect(h.steps).toEqual([]);
  });

  it('looks at no password after a refused security check or on a network that tried too often', async () => {
    const h = harness();
    h.turnstile.verify.mockRejectedValueOnce(new DomainProblem(403, 'TURNSTILE_REJECTED', 'x'));
    expect(await h.refusal()).toMatchObject({ code: 'TURNSTILE_REJECTED' });
    h.invitations.chargeTry.mockRejectedValueOnce(new DomainProblem(429, 'OUTREACH_INVITATION_RATE_LIMITED', 'x'));
    expect(await h.refusal()).toMatchObject({ code: 'OUTREACH_INVITATION_RATE_LIMITED' });
    expect(h.provider.authenticate).not.toHaveBeenCalled();
    expect(h.sessionAudit.recordLoginFailure).not.toHaveBeenCalled();
  });

  it('counts a wrong password once, as POST /auth/login does, and leaves the invitation alone', async () => {
    const h = harness();
    h.provider.authenticate.mockRejectedValueOnce(new UnauthorizedException('Invalid credentials'));
    const error = await h.refusal();
    expect(error).toBeInstanceOf(UnauthorizedException);
    expect((error as UnauthorizedException).message).toBe('Invalid credentials');
    expect(h.steps).toEqual(['turnstile', 'network', 'counted']);
    expect(h.sessionAudit.recordLoginFailure).toHaveBeenCalledWith(input.email, expect.objectContaining({ correlationId: 'with-login-test' }));
  });

  it('answers a fault of the password check as it is, not counted, and leaves the invitation alone', async () => {
    const h = harness();
    const fault = new ServiceUnavailableException('Database is unavailable');
    h.provider.authenticate.mockRejectedValueOnce(fault);
    expect(await h.refusal()).toBe(fault);
    expect(h.steps).toEqual(['turnstile', 'network', 'failure-row']);
  });

  it.each(['used', 'expired', 'invalid', 'email_mismatch', 'group_unavailable', 'already_member', 'patient_login', 'not_eligible'])(
    'the right password with an invitation that is %s: its own answer, no session, no failed sign-in, one audit row naming the account', async (result) => {
      const h = harness();
      const problem = invitationResultProblem(result);
      h.invitations.acceptForAccount.mockRejectedValueOnce(problem);
      expect(await h.refusal()).toBe(problem);
      expect(h.steps).toEqual(['turnstile', 'network', 'password', 'audit']);
      // As a right password refused at POST /auth/login is recorded (auth.login.refused).
      expect(h.audit.record).toHaveBeenCalledWith({ correlationId: 'with-login-test', actorType: 'staff',
        actorSubject: identity.subject, action: 'auth.login.refused', resourceType: 'authentication', outcome: 'denied',
        sourceIp: '203.0.113.10', userAgent: undefined, details: { reason: problem.code.toLowerCase(), product: 'outreach' } });
    });

  it('a fault while accepting is answered as it is, and is no refused sign-in', async () => {
    const h = harness();
    const fault = invitationResultProblem(undefined);
    h.invitations.acceptForAccount.mockRejectedValueOnce(fault);
    expect(await h.refusal()).toBe(fault);
    expect(h.steps).toEqual(['turnstile', 'network', 'password']);
  });

  it('an account that is no staff login gets the wrong password\'s answer, counted, unless the invitation is its own', async () => {
    for (const result of ['used', 'expired', 'invalid', 'email_mismatch', 'group_unavailable']) {
      const h = harness();
      h.tokens.isStaffLogin.mockResolvedValue(false);
      h.invitations.acceptForAccount.mockRejectedValueOnce(invitationResultProblem(result));
      const error = await h.refusal();
      expect(error).toBeInstanceOf(UnauthorizedException);
      expect((error as UnauthorizedException).message).toBe('Invalid credentials');
      expect(h.steps).toEqual(['turnstile', 'network', 'password', 'counted']);
      // The invitation stays as it was.
      expect(h.invitations.acceptForAccount).toHaveBeenCalledWith(expect.anything(), expect.anything(), { countRefusal: false });
    }
    for (const result of ['patient_login', 'not_eligible', undefined]) {
      const h = harness();
      h.tokens.isStaffLogin.mockResolvedValue(false);
      const problem = invitationResultProblem(result);
      h.invitations.acceptForAccount.mockRejectedValueOnce(problem);
      expect(await h.refusal()).toBe(problem);
      expect(h.sessionAudit.recordLoginFailure).not.toHaveBeenCalled();
    }
  });

  it('leaves the invitation alone when it cannot be told whether the account is a staff login', async () => {
    const h = harness();
    const fault = new ServiceUnavailableException('Database is unavailable');
    h.tokens.isStaffLogin.mockRejectedValueOnce(fault);
    expect(await h.refusal()).toBe(fault);
    expect(h.invitations.acceptForAccount).not.toHaveBeenCalled();
    // A failed sign-in has its row, as at the sign-in, and a fault is no wrong password.
    expect(h.steps).toEqual(['turnstile', 'network', 'password', 'failure-row']);
  });

  it('gives no cookie when the session cannot be opened after accepting', async () => {
    const h = harness();
    const fault = new ServiceUnavailableException('Database is unavailable');
    h.tokens.issue.mockRejectedValueOnce(fault);
    expect(await h.refusal()).toBe(fault);
    expect(h.steps).toEqual(['turnstile', 'network', 'password', 'accept', 'failure-row']);
    // The password changed at that very moment: the wrong password's answer, as at the sign-in.
    const changed = harness();
    changed.tokens.issue.mockRejectedValueOnce(new UnauthorizedException('Credentials changed during authentication; retry login'));
    expect(await changed.refusal()).toMatchObject({ status: 401, message: 'Invalid credentials' });
    expect(changed.steps).toEqual(['turnstile', 'network', 'password', 'accept', 'counted']);
  });

  it('takes the email and password as the sign-in does, and nothing beyond the link and the security check', async () => {
    const errors = async (value: object) => (await validate(plainToInstance(AcceptOutreachInvitationWithLoginDto, value),
      { whitelist: true, forbidNonWhitelisted: true })).map((error) => error.property);
    expect(plainToInstance(AcceptOutreachInvitationWithLoginDto, { ...input, email: ' Nurse@Example.test ' }).email).toBe(input.email);
    expect(await errors(input)).toEqual([]);
    expect(await errors({ ...input, turnstileToken: undefined })).toEqual([]);
    expect(await errors({ ...input, password: 'short' })).toEqual(['password']);
    expect(await errors({ ...input, turnstileAction: 'outreach-login' })).toEqual(['turnstileAction']);
    expect(await errors({ ...input, token: 'short', facilityId: 'x' })).toEqual(['facilityId', 'token']);
  });
});

describe('TokenService.isStaffLogin', () => {
  it('is false only for an account the sign-in answers like a wrong password', async () => {
    const resolve = jest.fn();
    const tokens = new TokenService({} as DatabaseService, { resolve } as unknown as CurrentStaffContextService);
    const event = { correlationId: 'with-login-test', origin: ORIGIN };
    resolve.mockResolvedValueOnce(actor);
    await expect(tokens.isStaffLogin('staff:nurse', event)).resolves.toBe(true);
    expect(resolve).toHaveBeenCalledWith('staff:nurse', 'local', undefined, undefined, { product: 'outreach' });
    resolve.mockRejectedValueOnce(new ProductNotAuthorisedProblem('outreach', 'staff:nurse'));
    await expect(tokens.isStaffLogin('staff:nurse', event)).resolves.toBe(true);
    resolve.mockRejectedValueOnce(new UnauthorizedException('Staff account or facility membership is inactive'));
    await expect(tokens.isStaffLogin('staff:nurse', event)).resolves.toBe(false);
    resolve.mockRejectedValueOnce(new Error('connection lost'));
    await expect(tokens.isStaffLogin('staff:nurse', event)).rejects.toThrow('connection lost');
  });
});
