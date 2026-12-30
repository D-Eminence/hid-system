jest.mock('jose', () => ({
  createRemoteJWKSet: jest.fn(),
  jwtVerify: jest.fn(),
  SignJWT: class {
    setProtectedHeader() { return this; }
    setSubject() { return this; }
    setIssuer() { return this; }
    setAudience() { return this; }
    setJti() { return this; }
    setIssuedAt() { return this; }
    setExpirationTime() { return this; }
    async sign() { return 'signed-access-token'; }
  },
}));

import { UnauthorizedException } from '@nestjs/common';
import { jwtVerify } from 'jose';
import type { PoolClient } from 'pg';
import type { ActorContext } from '../common/request-context';
import { resetEnvironmentForTests } from '../config/environment';
import type { DatabaseService } from '../database/database.service';
import type { CurrentPatientContextService } from './current-patient-context.service';
import type { CurrentStaffContextService } from './current-staff-context.service';
import { CLEAR_LOGIN_ATTEMPTS_SQL } from './login-attempts.service';
import {
  CredentialsChangedDuringSignIn, isOutreachOrigin, REFRESH_CREDENTIALS_CHANGED_SQL, SIGN_IN_ACCOUNT_UNCHANGED_SQL,
  TokenService,
} from './token.service';

const actor: ActorContext = {
  id: '30000000-0000-4000-8000-000000000001',
  subject: '30000000-0000-4000-8000-000000000001',
  accountId: '40000000-0000-4000-8000-000000000001',
  email: 'clinician@example.test',
  displayName: 'Test Clinician',
  authenticationMethod: 'local',
  roles: ['clinician'],
  permissions: ['ehr.encounter.read'],
  facilityIds: ['10000000-0000-4000-8000-000000000001'],
  facilities: [{
    id: '10000000-0000-4000-8000-000000000001',
    membershipId: '20000000-0000-4000-8000-000000000001',
    organizationId: '60000000-0000-4000-8000-000000000001',
    name: 'Test Facility',
    roles: ['clinician'],
    permissions: ['ehr.encounter.read'],
    isPrimary: true,
  }],
};

describe('TokenService legacy password continuity', () => {
  beforeEach(() => {
    Object.assign(process.env, {
      NODE_ENV: 'test',
      DATABASE_URL: 'postgresql://test:test@localhost:5432/hid',
      CORS_ORIGINS: 'http://localhost:5173',
      AUTH_MODE: 'local',
      AUTH_SIGNING_SECRET: 'test-signing-secret-with-at-least-32-characters',
      AUTH_LOGIN_PEPPER: 'test-login-pepper-with-at-least-32-characters',
      STORAGE_MODE: 'disabled',
    });
    resetEnvironmentForTests();
  });

  afterEach(() => resetEnvironmentForTests());

  it('issues a platform-only session without clinical assignments', async () => {
    const principal = { ...actor, roles: [], permissions: [], facilities: [], facilityIds: [],
      platformRoles: ['platform_super_admin'], platformPermissions: ['platform.admin.access'] };
    const { service } = serviceWithUpgradeResult(true, principal);
    const result = await service.issue({ subject: principal.subject, accountId: principal.accountId,
      displayName: 'Administrator', facilities: [], authenticationMethod: 'local' }, { correlationId: 'platform-session-test' });
    expect(result.actor.platformPermissions).toEqual(['platform.admin.access']);
    expect(result.actor.facilities).toEqual([]);
    expect(result.actor.permissions).toEqual([]);
  });

  it('rechecks current platform authority when verifying an existing signed session', async () => {
    const { service, resolve } = serviceWithUpgradeResult(true);
    jest.mocked(jwtVerify).mockResolvedValue({ payload: { sub: actor.subject, sid: 'session-id', jti: 'access-id',
      token_version: 1, auth_method: 'local', actor_kind: 'staff', platform_permissions: ['platform.admin.access'] } } as never);
    resolve.mockRejectedValueOnce(new UnauthorizedException('Role revoked'));
    await expect(service.verify('signed-access-token')).rejects.toBeInstanceOf(UnauthorizedException);
    expect(resolve).toHaveBeenCalledWith(actor.subject, 'local', 'session-id');
  });

  it('refuses refresh after current platform authority is revoked, before creating a new session', async () => {
    const { service, resolve, accountQuery, clientQuery } = serviceWithUpgradeResult(true);
    accountQuery.mockResolvedValueOnce({ rows: [{ id: 'old-session', account_id: actor.accountId,
      actor_subject: actor.subject, family_id: 'session-family', token_version: '1', authentication_method: 'password',
      session_kind: 'staff', revoked_at: null, expires_at: new Date(Date.now() + 60000),
      absolute_expires_at: new Date(Date.now() + 60000) }], rowCount: 1 } as never);
    resolve.mockRejectedValueOnce(new UnauthorizedException('Role revoked'));
    await expect(service.refresh('old-session.random.local', { correlationId: 'platform-refresh-test' }))
      .rejects.toBeInstanceOf(UnauthorizedException);
    expect(resolve).toHaveBeenCalledWith(actor.subject, 'local', undefined);
    expect(clientQuery).not.toHaveBeenCalled();
  });

  it('uses the constrained database command instead of direct account-table UPDATE', async () => {
    const { service, clientQuery } = serviceWithUpgradeResult(true);
    await service.issue({
      subject: actor.subject,
      email: actor.email ?? '',
      displayName: actor.displayName ?? '',
      facilities: [...actor.facilities],
      authenticationMethod: 'local',
      passwordUpgrade: { hash: policyHash(), expectedRowVersion: 3 },
    }, { correlationId: '01J5A2C3D4E5F6G7H8J9K0MNPQ' });

    const calls = clientQuery.mock.calls.map(([sql]) => String(sql));
    expect(calls.some((sql) => sql.includes('auth.upgrade_legacy_password'))).toBe(true);
    expect(calls.some((sql) => /update\s+auth\.accounts/i.test(sql))).toBe(false);
    const upgrade = clientQuery.mock.calls.find(([sql]) => String(sql).includes('auth.upgrade_legacy_password'));
    expect(upgrade?.[1]).toEqual([actor.accountId, actor.subject, 3, policyHash()]);
  });

  it('fails closed when the compare-and-swap upgrade loses a concurrency race', async () => {
    const { service, clientQuery } = serviceWithUpgradeResult(false);
    await expect(service.issue({
      subject: actor.subject,
      email: actor.email ?? '',
      displayName: actor.displayName ?? '',
      facilities: [...actor.facilities],
      authenticationMethod: 'local',
      passwordUpgrade: { hash: policyHash(), expectedRowVersion: 3 },
    }, { correlationId: '01J5A2C3D4E5F6G7H8J9K0MNPQ' })).rejects.toBeInstanceOf(UnauthorizedException);

    expect(clientQuery.mock.calls.some(([sql]) => String(sql).includes('insert into auth.sessions'))).toBe(false);
  });

  it('fails closed when an authenticated identity does not map to the resolved account', async () => {
    const { service, clientQuery } = serviceWithUpgradeResult(true);

    await expect(service.issue({
      subject: actor.subject,
      accountId: '50000000-0000-4000-8000-000000000001',
      email: actor.email ?? '',
      displayName: actor.displayName ?? '',
      facilities: [...actor.facilities],
      authenticationMethod: 'oidc',
    }, { correlationId: '01J5A2C3D4E5F6G7H8J9K0MNPQ' })).rejects.toBeInstanceOf(UnauthorizedException);

    expect(clientQuery.mock.calls.some(([sql]) => String(sql).includes('insert into auth.sessions'))).toBe(false);
  });

  it('only accepts refresh sessions for a currently active, unsuspended account at the current token version', async () => {
    const query = jest.fn(async (_sql: string, _values?: readonly unknown[]) => ({ rows: [], rowCount: 0 }));
    const database = { query } as unknown as DatabaseService;
    const currentStaff = { resolve: jest.fn() } as unknown as CurrentStaffContextService;
    const service = new TokenService(database, currentStaff);

    await expect(service.refresh(
      '00000000-0000-4000-8000-000000000001.local.refresh-secret',
      { correlationId: '01J5A2C3D4E5F6G7H8J9K0MNPQ' },
    )).rejects.toBeInstanceOf(UnauthorizedException);

    const sql = String(query.mock.calls[0]?.[0]);
    expect(sql).toContain("account.status = 'active'");
    expect(sql).toContain('account.disabled_until');
    expect(sql).toContain('account.token_version = session.account_token_version');
    expect(currentStaff.resolve).not.toHaveBeenCalled();
  });
});

// Ola's S4 and N4 on #349 (SX-6): a password sign-in that straddles a password change, and a refresh that loses its
// rotation race to one.
describe('TokenService and a change of credentials meanwhile (SX-6)', () => {
  beforeEach(() => {
    Object.assign(process.env, {
      NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost:5432/hid', CORS_ORIGINS: 'http://localhost:5173',
      AUTH_MODE: 'local', AUTH_SIGNING_SECRET: 'test-signing-secret-with-at-least-32-characters',
      AUTH_LOGIN_PEPPER: 'test-login-pepper-with-at-least-32-characters', STORAGE_MODE: 'disabled',
    });
    resetEnvironmentForTests();
  });
  afterEach(() => resetEnvironmentForTests());

  const signIn = (verifiedAccount?: { rowVersion: number; tokenVersion: number }) => ({
    subject: actor.subject, accountId: actor.accountId, email: actor.email ?? '', displayName: actor.displayName ?? '',
    facilities: [...actor.facilities], authenticationMethod: 'local' as const,
    ...(verifiedAccount ? { verifiedAccount } : {}),
  });
  const inserted = (clientQuery: jest.Mock) =>
    clientQuery.mock.calls.some(([sql]) => String(sql).includes('insert into auth.sessions'));

  it('stores the session at the verified token version, after reading the account unchanged in the same transaction', async () => {
    const { service, clientQuery } = serviceWithUpgradeResult(true);
    await service.issue(signIn({ rowVersion: 5, tokenVersion: 1 }), { correlationId: 's4-unchanged' });
    const statements = clientQuery.mock.calls.map(([sql]) => String(sql));
    const check = statements.indexOf(SIGN_IN_ACCOUNT_UNCHANGED_SQL);
    expect(check).toBeGreaterThanOrEqual(0);
    expect(clientQuery.mock.calls[check]![1]).toEqual([actor.accountId, 5, 1]);
    expect(statements.findIndex((sql) => sql.includes('insert into auth.sessions'))).toBeGreaterThan(check);
    const session = clientQuery.mock.calls.find(([sql]) => String(sql).includes('insert into auth.sessions'));
    expect(session?.[1]).toContain(1);
    expect(SIGN_IN_ACCOUNT_UNCHANGED_SQL).toMatch(/account\.row_version = \$2::bigint and account\.token_version = \$3::bigint/);
    expect(SIGN_IN_ACCOUNT_UNCHANGED_SQL).not.toMatch(/for (share|update)/i);
  });

  it('refuses when the token version moved between the password check and the issue: no session (401)', async () => {
    const { service, clientQuery, accountQuery } = serviceWithUpgradeResult(true);
    accountQuery.mockResolvedValueOnce({ rows: [{ token_version: '2' }], rowCount: 1 });
    const refusal = await service.issue(signIn({ rowVersion: 5, tokenVersion: 1 }), { correlationId: 's4-moved' })
      .catch((error: unknown) => error);
    expect(refusal).toBeInstanceOf(CredentialsChangedDuringSignIn);
    expect((refusal as CredentialsChangedDuringSignIn).getStatus()).toBe(401);
    expect(clientQuery).not.toHaveBeenCalled();
  });

  it('refuses when the account changed after the token read, inside the transaction: no session (401)', async () => {
    const { service, clientQuery } = serviceWithUpgradeResult(true);
    clientQuery.mockImplementation(async (sql: string) => sql === SIGN_IN_ACCOUNT_UNCHANGED_SQL
      ? { rows: [], rowCount: 0 } : { rows: [], rowCount: 1 });
    await expect(service.issue(signIn({ rowVersion: 5, tokenVersion: 1 }), { correlationId: 's4-changed' }))
      .rejects.toBeInstanceOf(CredentialsChangedDuringSignIn);
    expect(inserted(clientQuery)).toBe(false);
  });

  it('clears the sign-in\'s counters after the session is stored: the account first, as a reset takes them', async () => {
    const { service, clientQuery } = serviceWithUpgradeResult(true);
    await service.issue(signIn({ rowVersion: 5, tokenVersion: 1 }), { correlationId: 'counters-last',
      principalHmac: 'b'.repeat(64), personHmac: 'a'.repeat(64), pepperVersion: 1 });
    const statements = clientQuery.mock.calls.map(([sql]) => String(sql));
    const cleared = statements.flatMap((sql, index) => sql === CLEAR_LOGIN_ATTEMPTS_SQL ? [index] : []);
    expect(cleared).toEqual([statements.length - 2, statements.length - 1]);
    expect(cleared[0]).toBeGreaterThan(statements.findIndex((sql) => sql.includes('insert into auth.sessions')));
    expect(cleared.map((index) => clientQuery.mock.calls[index]![1])).toEqual([['a'.repeat(64), 1], ['b'.repeat(64), 1]]);
  });

  it('asks nothing more of a sign-in that carries no verified versions (single sign-on, OIDC)', async () => {
    const { service, clientQuery } = serviceWithUpgradeResult(true);
    await service.issue(signIn(), { correlationId: 's4-none' });
    expect(clientQuery.mock.calls.some(([sql]) => sql === SIGN_IN_ACCOUNT_UNCHANGED_SQL)).toBe(false);
    expect(inserted(clientQuery)).toBe(true);
  });

  function refreshRace(credentialsChanged: boolean | undefined) {
    const clientQuery = jest.fn(async (sql: string, _values?: readonly unknown[]) =>
      sql.includes("revocation_reason = 'rotated'") ? { rows: [], rowCount: 0 } : { rows: [], rowCount: 1 });
    const query = jest.fn(async (sql: string, _values?: readonly unknown[]) => {
      if (sql === REFRESH_CREDENTIALS_CHANGED_SQL) {
        return { rows: credentialsChanged === undefined ? [] : [{ changed: credentialsChanged }], rowCount: 1 };
      }
      return { rows: [{ id: '00000000-0000-4000-8000-0000000000a1', account_id: actor.accountId,
        actor_subject: actor.subject, family_id: 'family-1', token_version: '3', authentication_method: 'password',
        session_kind: 'staff', revoked_at: null, revocation_reason: null, expires_at: new Date(Date.now() + 60_000),
        absolute_expires_at: new Date(Date.now() + 600_000) }], rowCount: 1 };
    });
    const database = { query, withSystemTransaction: jest.fn(async (_correlationId: string,
      operation: (client: PoolClient) => Promise<unknown>) => operation({ query: clientQuery } as unknown as PoolClient)),
    } as unknown as DatabaseService;
    const service = new TokenService(database, { resolve: jest.fn(async () => actor) } as unknown as CurrentStaffContextService);
    return { service, clientQuery, query };
  }
  const refreshToken = '00000000-0000-4000-8000-0000000000a1.refresh-secret.local';
  const familyRevoked = (clientQuery: jest.Mock) => clientQuery.mock.calls.some(([sql]) =>
    String(sql).includes('where family_id = $1 and revoked_at is null'));
  const events = (clientQuery: jest.Mock) => clientQuery.mock.calls
    .filter(([sql]) => String(sql).includes('insert into auth.session_events'))
    .map(([, values]) => (values as unknown[]).find((value) => typeof value === 'string'
      && ['rotated', 'refresh', 'reuse_detected'].includes(value)));

  it('a refresh that lost its rotation to a password change: 401, the family and its renewed sign-in left alone, no reuse (N4)', async () => {
    const race = refreshRace(true);
    await expect(race.service.refresh(refreshToken, { correlationId: 'n4-changed' }))
      .rejects.toMatchObject({ status: 401, message: 'Refresh session ended' });
    expect(race.query).toHaveBeenCalledWith(REFRESH_CREDENTIALS_CHANGED_SQL, ['00000000-0000-4000-8000-0000000000a1']);
    expect(familyRevoked(race.clientQuery)).toBe(false);
    expect(events(race.clientQuery)).toEqual(['refresh']);
    const denied = race.clientQuery.mock.calls.filter(([sql]) => String(sql).includes('insert into auth.session_events')).at(-1);
    expect(JSON.stringify(denied?.[1])).toContain('credentials_changed');
  });

  it.each([[false], [undefined]])('a refresh that lost its rotation to another refresh (credentials changed: %p) is still reuse', async (changed) => {
    const race = refreshRace(changed);
    await expect(race.service.refresh(refreshToken, { correlationId: 'n4-reuse' }))
      .rejects.toMatchObject({ status: 401, message: 'Concurrent refresh token reuse detected' });
    expect(familyRevoked(race.clientQuery)).toBe(true);
    expect(events(race.clientQuery)).toContain('reuse_detected');
  });
});

describe('TokenService session lifetimes (patients: owner decision of 2026-10-28)', () => {
  const HOUR = 3_600_000;
  const DAY = 24 * HOUR;
  const now = new Date('2026-10-28T09:00:00.000Z');
  const patientActor: ActorContext = { kind: 'patient', patientId: '51000000-0000-4000-8000-000000000001',
    id: 'patient:41000000-0000-4000-8000-000000000001', subject: 'patient:41000000-0000-4000-8000-000000000001',
    accountId: '41000000-0000-4000-8000-000000000001', roles: [], permissions: [], platformRoles: [],
    platformPermissions: [], facilities: [], facilityIds: [], authenticationMethod: 'local' };

  beforeEach(() => {
    Object.assign(process.env, {
      NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost:5432/hid',
      CORS_ORIGINS: 'http://localhost:5173', AUTH_MODE: 'local',
      AUTH_SIGNING_SECRET: 'test-signing-secret-with-at-least-32-characters',
      AUTH_LOGIN_PEPPER: 'test-login-pepper-with-at-least-32-characters',
    });
    for (const key of ['AUTH_REFRESH_TTL_SECONDS', 'AUTH_ABSOLUTE_TTL_SECONDS',
      'AUTH_PATIENT_REFRESH_TTL_SECONDS', 'AUTH_PATIENT_ABSOLUTE_TTL_SECONDS']) delete process.env[key];
    resetEnvironmentForTests();
    jest.useFakeTimers({ now, doNotFake: ['nextTick', 'setImmediate', 'queueMicrotask'] });
  });

  afterEach(() => {
    jest.useRealTimers();
    for (const key of ['AUTH_REFRESH_TTL_SECONDS', 'AUTH_ABSOLUTE_TTL_SECONDS',
      'AUTH_PATIENT_REFRESH_TTL_SECONDS', 'AUTH_PATIENT_ABSOLUTE_TTL_SECONDS']) delete process.env[key];
    resetEnvironmentForTests();
  });

  function harness(oldSession?: Record<string, unknown>) {
    const clientQuery = jest.fn(async (_sql: string, _values?: readonly unknown[]) => ({ rows: [], rowCount: 1 }));
    const query = jest.fn(async (sql: string) => sql.includes('from auth.sessions session')
      ? { rows: oldSession ? [oldSession] : [], rowCount: oldSession ? 1 : 0 }
      : { rows: [{ token_version: '1' }], rowCount: 1 });
    const database = { query, withSystemTransaction: jest.fn(async (_id: string,
      work: (client: PoolClient) => Promise<unknown>) => work({ query: clientQuery } as unknown as PoolClient)) };
    const staff = { resolve: jest.fn(async () => actor) };
    const patient = { resolve: jest.fn(async () => patientActor) };
    const service = new TokenService(database as unknown as DatabaseService,
      staff as unknown as CurrentStaffContextService, patient as unknown as CurrentPatientContextService);
    const insertedSession = () => {
      const insert = clientQuery.mock.calls.find(([sql]) => String(sql).includes('insert into auth.sessions'));
      const values = insert?.[1] as unknown[];
      return { issuedAt: values[7] as Date, expiresAt: values[8] as Date, absoluteExpiresAt: values[9] as Date };
    };
    return { service, insertedSession };
  }

  it('issues a patient session for 7 days idle and 30 days at most; the cookies follow the idle expiry', async () => {
    const { service, insertedSession } = harness();
    const result = await service.issue({ subject: patientActor.subject, accountId: patientActor.accountId,
      actorKind: 'patient', displayName: '', facilities: [], authenticationMethod: 'local' }, { correlationId: 'patient-ttl' });
    expect(result.refreshExpiresAt).toEqual(new Date(now.getTime() + 7 * DAY));
    expect(result.expiresAt).toEqual(new Date(now.getTime() + 15 * 60_000));
    expect(insertedSession()).toEqual({ issuedAt: now, expiresAt: new Date(now.getTime() + 7 * DAY),
      absoluteExpiresAt: new Date(now.getTime() + 30 * DAY) });
  });

  it('keeps staff and platform sessions at 8 hours idle and 24 hours at most', async () => {
    const { service, insertedSession } = harness();
    const result = await service.issue({ subject: actor.subject, accountId: actor.accountId, displayName: '',
      facilities: [], authenticationMethod: 'local' }, { correlationId: 'staff-ttl' });
    expect(result.refreshExpiresAt).toEqual(new Date(now.getTime() + 8 * HOUR));
    expect(insertedSession()).toEqual({ issuedAt: now, expiresAt: new Date(now.getTime() + 8 * HOUR),
      absoluteExpiresAt: new Date(now.getTime() + DAY) });
  });

  it('caps a configured idle lifetime above the absolute one at the absolute expiry', async () => {
    Object.assign(process.env, { AUTH_PATIENT_REFRESH_TTL_SECONDS: '604800', AUTH_PATIENT_ABSOLUTE_TTL_SECONDS: '86400' });
    resetEnvironmentForTests();
    const { service, insertedSession } = harness();
    const result = await service.issue({ subject: patientActor.subject, accountId: patientActor.accountId,
      actorKind: 'patient', displayName: '', facilities: [], authenticationMethod: 'local' }, { correlationId: 'patient-cap' });
    expect(result.refreshExpiresAt).toEqual(new Date(now.getTime() + DAY));
    expect(insertedSession().expiresAt).toEqual(insertedSession().absoluteExpiresAt);
  });

  function stored(kind: 'staff' | 'patient', absoluteExpiresAt: Date) {
    return { id: '00000000-0000-4000-8000-000000000001', account_id: kind === 'patient' ? patientActor.accountId : actor.accountId,
      actor_subject: kind === 'patient' ? patientActor.subject : actor.subject, family_id: 'family-1',
      access_jti: 'jti', token_version: '1', authentication_method: 'password', session_kind: kind,
      patient_id: kind === 'patient' ? patientActor.patientId : null, revoked_at: null,
      expires_at: new Date(now.getTime() + HOUR), absolute_expires_at: absoluteExpiresAt };
  }

  it('renews a patient session for 7 more days idle, keeping the family\'s absolute expiry', async () => {
    const absolute = new Date(now.getTime() + 20 * DAY);
    const { service, insertedSession } = harness(stored('patient', absolute));
    const result = await service.refresh('00000000-0000-4000-8000-000000000001.secret.local', { correlationId: 'patient-refresh' });
    expect(result.refreshExpiresAt).toEqual(new Date(now.getTime() + 7 * DAY));
    expect(insertedSession()).toEqual({ issuedAt: now, expiresAt: new Date(now.getTime() + 7 * DAY), absoluteExpiresAt: absolute });
  });

  it('never renews past the family\'s absolute expiry: min(now + 7 days, absolute)', async () => {
    const absolute = new Date(now.getTime() + 2 * DAY);
    const { service, insertedSession } = harness(stored('patient', absolute));
    const result = await service.refresh('00000000-0000-4000-8000-000000000001.secret.local', { correlationId: 'patient-refresh-cap' });
    expect(result.refreshExpiresAt).toEqual(absolute);
    expect(insertedSession()).toMatchObject({ expiresAt: absolute, absoluteExpiresAt: absolute });
  });

  it('renews a staff session for 8 hours idle only', async () => {
    const absolute = new Date(now.getTime() + 20 * HOUR);
    const { service } = harness(stored('staff', absolute));
    const result = await service.refresh('00000000-0000-4000-8000-000000000001.secret.local', { correlationId: 'staff-refresh' });
    expect(result.refreshExpiresAt).toEqual(new Date(now.getTime() + 8 * HOUR));
  });
  it('keeps a staff session signed in on outreach. for 24 hours however long it sits idle (owner, 2026-11-14)', async () => {
    const { service, insertedSession } = harness();
    const result = await service.issue({ subject: actor.subject, accountId: actor.accountId, displayName: '',
      facilities: [], authenticationMethod: 'local' },
    { correlationId: 'outreach-ttl', origin: 'https://outreach.healthidentitydirectory.com' });
    expect(result.refreshExpiresAt).toEqual(new Date(now.getTime() + DAY));
    expect(insertedSession()).toEqual({ issuedAt: now, expiresAt: new Date(now.getTime() + DAY),
      absoluteExpiresAt: new Date(now.getTime() + DAY) });
  });

  it('renews from outreach. up to the 24-hour absolute expiry, and for 8 hours idle from another staff site', async () => {
    const absolute = new Date(now.getTime() + 20 * HOUR);
    const outreach = harness(stored('staff', absolute));
    await expect(outreach.service.refresh('00000000-0000-4000-8000-000000000001.secret.local',
      { correlationId: 'outreach-refresh', origin: 'https://outreach.staging.healthidentitydirectory.com' }))
      .resolves.toMatchObject({ refreshExpiresAt: absolute });
    const ehr = harness(stored('staff', absolute));
    await expect(ehr.service.refresh('00000000-0000-4000-8000-000000000001.secret.local',
      { correlationId: 'ehr-refresh', origin: 'https://ehr.healthidentitydirectory.com' }))
      .resolves.toMatchObject({ refreshExpiresAt: new Date(now.getTime() + 8 * HOUR) });
  });

  it('reads only https outreach. hosts of Health ID as outreach origins', () => {
    expect(isOutreachOrigin('https://outreach.healthidentitydirectory.com')).toBe(true);
    expect(isOutreachOrigin('https://outreach.staging.healthidentitydirectory.com')).toBe(true);
    for (const origin of [undefined, '', 'http://outreach.healthidentitydirectory.com', 'https://ehr.healthidentitydirectory.com',
      'https://outreach.example.test', 'not a url']) expect(isOutreachOrigin(origin)).toBe(false);
  });
});

function serviceWithUpgradeResult(upgraded: boolean, principal: ActorContext = actor) {
  const clientQuery = jest.fn(async (sql: string, _values?: readonly unknown[]) => {
    if (sql.includes('auth.upgrade_legacy_password')) {
      return { rows: [{ upgraded }], rowCount: 1 };
    }
    return { rows: [], rowCount: 1 };
  });
  const accountQuery = jest.fn(async () => ({ rows: [{ token_version: '1' }], rowCount: 1 }));
  const database = {
    query: accountQuery,
    withSystemTransaction: jest.fn(async (
      _correlationId: string,
      operation: (client: PoolClient) => Promise<unknown>,
    ) => operation({ query: clientQuery } as unknown as PoolClient)),
  } as unknown as DatabaseService;
  const resolve = jest.fn(async () => principal);
  const currentStaff = { resolve } as unknown as CurrentStaffContextService;
  return { service: new TokenService(database, currentStaff), clientQuery, resolve, accountQuery };
}

function policyHash(): string {
  return '$argon2id$v=19$m=65536,t=3,p=1$c2FsdHNhbHRzYWx0c2FsdA$dmFsaWRoYXNoZm9ydGVzdGluZ29ubHk';
}
