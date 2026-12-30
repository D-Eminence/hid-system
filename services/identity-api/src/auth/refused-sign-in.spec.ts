jest.mock('jose', () => ({ createRemoteJWKSet: jest.fn(), jwtVerify: jest.fn(), SignJWT: jest.fn() }));

import { UnauthorizedException } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import type { AuditService } from '../audit/audit.service';
import type { HidRequest } from '../common/request-context';
import { resetEnvironmentForTests } from '../config/environment';
import { DatabaseService } from '../database/database.service';
import { AuthSessionAuditService } from './auth-session-audit.service';
import { LocalAuthProvider } from './local-auth.provider';
import { refusedSignIn } from './refused-sign-in';

const original = { ...process.env };
beforeEach(() => {
  Object.assign(process.env, { NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid',
    CORS_ORIGINS: 'https://outreach.healthidentitydirectory.com', AUTH_MODE: 'local',
    AUTH_SIGNING_SECRET: 'test-signing-secret-with-at-least-32-characters',
    AUTH_LOGIN_PEPPER: 'test-login-pepper-with-at-least-32-characters' });
  resetEnvironmentForTests();
});
afterEach(() => {
  for (const key of Object.keys(process.env)) if (!(key in original)) delete process.env[key];
  Object.assign(process.env, original);
  resetEnvironmentForTests();
});

/** A database with no account and no lock. It keeps every statement that counts a failed try. */
function countingDatabase() {
  const counted: string[] = [];
  const query = async (sql: string) => {
    if (sql.includes('insert into auth.login_attempts')) counted.push(sql);
    // One statement's answer, and that of a text of two whose second tells whether the login is locked.
    return Object.assign([{ rows: [] }, { rows: [{ locked: false }] }], { rows: [], rowCount: 0 });
  };
  const transaction = async (_correlationId: string, work: (client: { query: typeof query }) => unknown) => work({ query });
  return { counted, database: { query, withSystemTransaction: transaction } };
}

// The password check and the record of its refusal are the real ones: whichever of the two counts the try, five
// wrong passwords lock a login, so one must count once.
it.each(['staff', 'patient'] as const)('one wrong password at the %s sign-in counts once', async (kind) => {
  const { counted, database } = countingDatabase();
  // Anything else the two are built from needs the database only.
  const module = await Test.createTestingModule({ providers: [LocalAuthProvider, AuthSessionAuditService,
    { provide: DatabaseService, useValue: database }] })
    .useMocker((token) => new (token as new (database: unknown) => object)(database)).compile();
  const request = { correlationId: 'refused-sign-in-test', ip: '203.0.113.10', header: () => undefined } as unknown as HidRequest;
  const email = 'nobody@example.test';
  const error = await module.get(LocalAuthProvider).authenticate(email, 'not-the-password', kind, request.correlationId)
    .then(() => undefined, (caught: unknown) => caught);
  expect(error).toBeInstanceOf(UnauthorizedException);
  const answer = await refusedSignIn({ audit: { record: jest.fn() } as unknown as AuditService,
    sessionAudit: module.get(AuthSessionAuditService) }, error, email, kind, request);
  expect(answer).toMatchObject({ status: 401, message: 'Invalid credentials' });
  expect(counted).toHaveLength(1);
});
