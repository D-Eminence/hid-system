jest.mock('jose', () => ({ createRemoteJWKSet: jest.fn(), jwtVerify: jest.fn() }));

import { ForbiddenException, Logger, UnauthorizedException } from '@nestjs/common';
import type { Response } from 'express';
import { DomainProblem } from '../common/problem';
import type { HidRequest } from '../common/request-context';
import { resetEnvironmentForTests } from '../config/environment';
import { ProviderEnrollmentController } from '../identity/provider-enrollment.controller';
import { OutreachInvitationsPublicController } from '../outreach-organisers/outreach-invitations.controller';
import { OutreachOrganiserController } from '../outreach-organisers/outreach-organiser.controller';

/*
 * A new administrator, organiser or helper is signed in by the request that makes their account. The account is there
 * before the sign-in, so when only the sign-in fails the answer says so: no error, no cookie, and they sign in as usual.
 */
const ORIGIN = 'https://outreach.healthidentitydirectory.com';
const EMAIL = 'ada.organiser@example.test';
const PASSWORD = 'a-long-fictional-password';
const session = { actor: { subject: 'staff:acc-1', accountId: 'acc-1', kind: 'staff' }, accessToken: 'access', refreshToken: 'refresh',
  csrfToken: 'csrf', expiresAt: new Date('2030-01-01T00:00:00.000Z'), refreshExpiresAt: new Date('2030-01-01T00:15:00.000Z') };
const made = { organizationId: 'org-1', facilityId: 'fac-1', accountId: 'acc-1', email: EMAIL };
const joined = { facilityId: 'fac-1', membershipId: 'mem-1', roleCode: 'outreach_volunteer', email: EMAIL };
const request = () => ({ correlationId: 'correlation-1', ip: '203.0.113.10',
  header: (name: string) => ({ origin: ORIGIN, 'user-agent': 'synthetic-agent' } as Record<string, string>)[name] }) as unknown as HidRequest;
const response = () => ({ cookie: jest.fn(), clearCookie: jest.fn(), setHeader: jest.fn() });

const original = { ...process.env };
let warn: jest.SpyInstance;
beforeEach(() => {
  Object.assign(process.env, { NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid', CORS_ORIGINS: ORIGIN,
    AUTH_MODE: 'local', AUTH_SIGNING_SECRET: 'test-signing-secret-with-at-least-32-characters',
    AUTH_LOGIN_PEPPER: 'test-login-pepper-with-at-least-32-characters', AUTH_COOKIE_SECURE: 'true' });
  resetEnvironmentForTests();
  warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
});
afterEach(() => {
  for (const key of Object.keys(process.env)) if (!(key in original)) delete process.env[key];
  Object.assign(process.env, original);
  resetEnvironmentForTests();
  jest.restoreAllMocks();
});

type Login = jest.Mock<Promise<typeof session>, unknown[]>;
type Service = { readonly fails?: Error; readonly replayed?: boolean };
const answers = <T>(value: T, { fails, replayed = false }: Service = {}) => async () => { if (fails) throw fails; return { ...value, replayed }; };
const turnstile = { verify: async () => undefined };
const ROUTES = [
  ['a facility\'s sign-up', { activated: true, organizationId: 'org-1', facilityId: 'fac-1', accountId: 'acc-1' }, 1,
    (login: Login, res: Response, service?: Service) => new ProviderEnrollmentController({ assertSelfServiceOpen: async () => undefined } as never,
      { activate: answers(made, service) } as never, turnstile as never, { login } as never).activate({ password: PASSWORD }, request(), res)],
  ['an organiser\'s sign-up', { activated: true, organizationId: 'org-1', facilityId: 'fac-1', accountId: 'acc-1', organiserStatus: 'active', label: 'Unverified organiser' }, 1,
    (login: Login, res: Response, service?: Service) => new OutreachOrganiserController({ activate: answers(made, service) } as never, turnstile as never, { login } as never)
      .activate({ termsVersion: '2026-11-14', acceptTerms: true, password: PASSWORD } as never, request(), res)],
  ['a helper\'s accepted invitation', { accepted: true, facilityId: 'fac-1', membershipId: 'mem-1', roleCode: 'outreach_volunteer' }, 0,
    (login: Login, res: Response, service?: Service) => new OutreachInvitationsPublicController({ acceptWithPassword: answers(joined, service) } as never, turnstile as never,
      { login } as never, {} as never, {} as never).accept({ turnstileAction: 'outreach-invitation', password: PASSWORD } as never, request(), res)],
] as const;

describe.each(ROUTES)('%s', (_name, answer, cleared, send) => {
  it('signs them in, and says so', async () => {
    const res = response();
    const login: Login = jest.fn(async () => session);
    await expect(send(login, res as unknown as Response)).resolves
      .toEqual({ ...answer, signedIn: true, actor: session.actor, expiresAt: '2030-01-01T00:00:00.000Z' });
    expect(login).toHaveBeenCalledTimes(1);
    expect(login).toHaveBeenCalledWith({ email: EMAIL, password: PASSWORD }, expect.objectContaining({ correlationId: 'correlation-1' }), 'staff');
    expect(res.cookie).toHaveBeenCalledTimes(3);
    expect(res.setHeader).toHaveBeenCalledWith('x-csrf-token', 'csrf');
    expect(res.clearCookie).toHaveBeenCalledTimes(cleared);
    expect(warn).not.toHaveBeenCalled();
  });

  it.each([
    ['401, UnauthorizedException', new UnauthorizedException('Email or password is wrong'), null],
    ['403, ForbiddenException', new ForbiddenException('Product not authorised'), null],
    ['503, DomainProblem', new DomainProblem(503, 'DEPENDENCY_UNAVAILABLE', 'Not now'), 'DEPENDENCY_UNAVAILABLE'],
    ['500, TypeError', new TypeError(`connection terminated for ${EMAIL}`), 'INTERNAL_ERROR'],
  ])('is done when only the sign-in fails (%s): no error, no session, and nothing of theirs in the log', async (kind, failure, counted) => {
    const lines = jest.spyOn(process.stderr, 'write').mockImplementation(() => true);
    const res = response();
    const login: Login = jest.fn(async () => { throw failure; });
    await expect(send(login, res as unknown as Response)).resolves.toEqual({ ...answer, signedIn: false });
    expect(res.cookie).not.toHaveBeenCalled();
    expect(res.setHeader).not.toHaveBeenCalled();
    // The sign-up's own cookie goes all the same: what it was for is done.
    expect(res.clearCookie).toHaveBeenCalledTimes(cleared);
    expect(warn).toHaveBeenCalledTimes(1);
    const line = String(warn.mock.calls[0]?.[0]);
    expect(line).toContain(`(correlation correlation-1, status ${kind})`);
    expect(line).not.toContain(EMAIL);
    expect(line).not.toContain(PASSWORD);
    // A server fault is counted as before, when it was the answer; a refusal is not.
    const written = lines.mock.calls.map((call) => String(call[0])).filter((text) => text.includes('hid.server_problem'));
    expect(written.map((text) => (JSON.parse(text) as { code: string }).code)).toEqual(counted ? [counted] : []);
  });

  it('stays an error, and signs nobody in, when the account is not made', async () => {
    const res = response();
    const login: Login = jest.fn(async () => session);
    const refused = new DomainProblem(409, 'CONFLICT', 'Already used');
    await expect(send(login, res as unknown as Response, { fails: refused })).rejects.toBe(refused);
    expect(login).not.toHaveBeenCalled();
    expect(res.cookie).not.toHaveBeenCalled();
    expect(res.clearCookie).not.toHaveBeenCalled();
  });
});

/* The organiser's activation can be sent again while the browser holds the sign-up's cookie (its answer was lost, say). It
 * then finds the account made before, and takes no new password. */
describe('an organiser\'s sign-up sent again', () => {
  const send = ROUTES[1][3];

  it('signs them in with the password they set', async () => {
    const res = response();
    await expect(send(jest.fn(async () => session), res as unknown as Response, { replayed: true })).resolves.toMatchObject({ activated: true, signedIn: true });
    expect(res.cookie).toHaveBeenCalledTimes(3);
  });

  it('is refused with another password: nothing was made and that password was not taken', async () => {
    const res = response();
    const wrong = new UnauthorizedException('Email or password is wrong');
    await expect(send(jest.fn(async () => { throw wrong; }), res as unknown as Response, { replayed: true })).rejects.toBe(wrong);
    expect(res.cookie).not.toHaveBeenCalled();
    // The cookie stays, so they can try again with the right one.
    expect(res.clearCookie).not.toHaveBeenCalled();
    expect(warn).not.toHaveBeenCalled();
  });
});
