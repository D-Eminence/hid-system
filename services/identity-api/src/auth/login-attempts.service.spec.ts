import { createHmac } from 'node:crypto';
import * as argon2 from 'argon2';
jest.mock('argon2', () => ({
  argon2id: 2,
  hash: jest.fn().mockResolvedValue('$argon2id$dummy-hash'),
  verify: jest.fn(),
}));
jest.mock('bcryptjs', () => ({ __esModule: true, default: { compare: jest.fn(async () => false),
  hash: jest.fn().mockResolvedValue('$2a$10$dummy') } }));
jest.mock('jose', () => ({ createRemoteJWKSet: jest.fn(), jwtVerify: jest.fn(), SignJWT: jest.fn() }));
import { ServiceUnavailableException, UnauthorizedException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { resetEnvironmentForTests } from '../config/environment';
import type { DatabaseService } from '../database/database.service';
import { AuthService } from './auth.service';
import { AuthSessionAuditService } from './auth-session-audit.service';
import { LocalAuthProvider } from './local-auth.provider';
import { countedTry, LoginAttemptsService, RefusedLoginTry, settleSql } from './login-attempts.service';
import type { TokenService } from './token.service';

const PEPPER = 'abcdefghijklmnopqrstuvwxyz123456';
const hmac = (value: string) => createHmac('sha256', PEPPER).update(value, 'utf8').digest('hex');
const HID = 'HID-ABCDEFGH';
const EMAIL = 'ada@example.test';
const PHONE = '+2348031234567';
const RIGHT = 'fictional right password';
const account = { id: '10000000-0000-4000-8000-000000000001', subject: 'patient-subject', email: EMAIL,
  display_name: 'Ada Fictional', password_hash: '$argon2id$account-hash', password_algorithm: 'argon2id', row_version: '1',
  token_version: '4', status: 'active', disabled_now: false, workforce: false };
const PERSON = hmac(`patient-account:${account.id}`);

/**
 * auth.login_attempts in memory. settle's one text is one step, as its lock
 * makes it in PostgreSQL; every statement first gives other work a turn.
 */
function store(found: (typeof account) | null = account) {
  const counts = new Map<string, number>();
  const events: Record<string, unknown>[] = [];
  const statements: string[] = [];
  let open = 0;
  const locked = (keys: string[]) => keys.some((key) => (counts.get(key) ?? 0) >= 5);
  const count = (keys: string[]) => keys.forEach((key) => counts.set(key, (counts.get(key) ?? 0) + 1));
  const run = async (sql: string, values: unknown[] = []) => {
    statements.push(sql);
    await new Promise((resolve) => setImmediate(resolve));
    if (sql.includes('pg_advisory_xact_lock')) {
      const keys = [...new Set(sql.match(/[0-9a-f]{64}/g))];
      const was = locked(keys);
      if (was || sql.includes('or not false')) count(keys.filter((key) => !locked([key])));
      return [{ rows: [] }, { rows: [] }, { rows: [{ locked: was }] }];
    }
    if (sql.startsWith('select locked_until is not null')) return { rows: [{ locked: locked([values[0] as string]) }] };
    if (sql.includes('insert into auth.login_attempts') && !locked([values[0] as string])) count([values[0] as string]);
    if (sql.includes('insert into auth.session_events')) events.push(JSON.parse(values[3] as string) as Record<string, unknown>);
    return { rows: sql.includes('password_hash') && found ? [found] : [] };
  };
  const database = {
    query: jest.fn(run),
    withSystemTransaction: jest.fn(async (_correlation: string, work: (client: PoolClient) => Promise<unknown>) => {
      open += 1;
      try {
        return await work({ query: run } as unknown as PoolClient);
      } finally {
        open -= 1;
      }
    }),
  } as unknown as DatabaseService;
  return { database, counts, events, statements, open: () => open };
}

function copies(shared: ReturnType<typeof store>) {
  const attempts = new LoginAttemptsService(shared.database);
  const provider = new LocalAuthProvider(shared.database, attempts);
  const audit = new AuthSessionAuditService(shared.database);
  const settle = jest.spyOn(attempts, 'settle');
  /** One try, as the controller makes it: 'in', or the refusal once its row is written. */
  const attempt = async (name: string, password: string, kind: 'staff' | 'patient' = 'patient') => {
    try {
      return (await provider.authenticate(name, password, kind, 'login-attempts-test')).subject;
    } catch (error) {
      if (!(error instanceof UnauthorizedException)) throw error;
      await audit.recordLoginFailure(name, countedTry(error, { correlationId: 'login-attempts-test' }));
      return error.message;
    }
  };
  return { attempt, provider, settle, audit, attempts };
}

const original = { ...process.env };
beforeEach(() => {
  Object.assign(process.env, { NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid',
    CORS_ORIGINS: 'https://www.healthidentitydirectory.com', AUTH_MODE: 'local',
    AUTH_SIGNING_SECRET: '01234567890123456789012345678901', AUTH_LOGIN_PEPPER: PEPPER,
    CONTACT_LOOKUP_HMAC_KEY_B64: Buffer.alloc(32, 9).toString('base64') });
  resetEnvironmentForTests();
  (argon2.verify as jest.Mock).mockReset().mockImplementation(async (hash: string, password: string) =>
    hash === account.password_hash && password === RIGHT);
});
afterEach(() => {
  for (const key of Object.keys(process.env)) if (!(key in original)) delete process.env[key];
  Object.assign(process.env, original);
  resetEnvironmentForTests();
});

const REFUSED = 'Invalid credentials';

describe('sign-in tries that arrive together', () => {
  it.each(['staff', 'patient'] as const)('%s: a right password decided after five wrong ones of the same moment is refused, '
    + 'on two copies too', async (kind) => {
    const shared = store();
    const [one, two] = [copies(shared), copies(shared)];
    // Eight at once, four on each copy: all pass the first look at the lock, and every password is checked.
    const answers = await Promise.all(Array.from({ length: 8 }, (_, index) =>
      (index % 2 ? one : two).attempt(EMAIL, index === 7 ? RIGHT : `wrong ${index}`, kind)));
    expect(argon2.verify).toHaveBeenCalledTimes(8);
    expect(argon2.verify).toHaveBeenCalledWith(account.password_hash, RIGHT);
    expect(answers).toEqual(Array.from({ length: 8 }, () => REFUSED));
    // Every try has its one login_failed row; the counter stops at the fifth, which locks it.
    expect(shared.events).toHaveLength(8);
    expect(shared.counts.get(hmac(EMAIL))).toBe(5);
  });

  it.each(['staff', 'patient'] as const)('%s: fifty at once are all refused, and those that waited for their turn are not checked '
    + 'once the name is locked', async (kind) => {
    const shared = store();
    const [one, two] = [copies(shared), copies(shared)];
    const answers = await Promise.all(Array.from({ length: 50 }, (_, index) =>
      (index % 2 ? one : two).attempt(EMAIL, index === 40 ? RIGHT : `wrong ${index}`, kind)));
    expect(answers).toEqual(Array.from({ length: 50 }, () => REFUSED));
    expect((argon2.verify as jest.Mock).mock.calls.length).toBeLessThanOrEqual(16);
    expect(shared.events).toHaveLength(50);
    expect(shared.counts.get(hmac(EMAIL))).toBe(5);
  });

  it('a right password decided before the fifth wrong one signs in; six right ones at once all do', async () => {
    const shared = store();
    const { attempt } = copies(shared);
    const answers = await Promise.all([...['a', 'b', 'c', 'd'].map((wrong) => attempt(EMAIL, wrong)), attempt(EMAIL, RIGHT)]);
    expect(answers).toEqual([REFUSED, REFUSED, REFUSED, REFUSED, account.subject]);
    const again = store();
    const six = copies(again);
    expect(await Promise.all(Array.from({ length: 6 }, () => six.attempt(EMAIL, RIGHT)))).toEqual(
      Array.from({ length: 6 }, () => account.subject));
    expect(again.counts.size).toBe(0);
  });

  it('no transaction is open while a password is checked', async () => {
    const shared = store();
    const { attempt } = copies(shared);
    const open: number[] = [];
    (argon2.verify as jest.Mock).mockImplementation(async () => { open.push(shared.open()); return false; });
    await attempt(HID, 'wrong');
    expect(open).toEqual([0]);
  });
});

describe('a patient\'s tries count for the person', () => {
  it('five wrong tries spread over the email, the Health ID and the phone lock all three', async () => {
    const shared = store();
    const { attempt } = copies(shared);
    for (const name of [EMAIL, HID, PHONE, '08031234567', EMAIL]) expect(await attempt(name, 'wrong')).toBe(REFUSED);
    for (const name of [EMAIL, HID, PHONE]) expect(await attempt(name, RIGHT)).toBe(REFUSED);
    // The person's lock stays as it is; each of these tries, a right password too, counts for its name.
    expect([PERSON, hmac(EMAIL), hmac(HID.toLowerCase()), hmac(PHONE)].map((key) => shared.counts.get(key))).toEqual([5, 3, 2, 3]);
  });

  it.each([['wrong', 'wrong'], ['right', RIGHT]])('every name has its own five tries, whoever it belongs to and whatever else is locked (a %s password)', async (_label, password) => {
    const checks = async (found: typeof account | null) => {
      const shared = store(found);
      const { attempt } = copies(shared);
      if (found) shared.counts.set(PERSON, 5);
      const each: number[] = [];
      for (let index = 0; index < 7; index += 1) {
        (argon2.verify as jest.Mock).mockClear();
        expect(await attempt(PHONE, password)).toBe(REFUSED);
        each.push((argon2.verify as jest.Mock).mock.calls.length);
      }
      expect(shared.counts.get(hmac(PHONE))).toBe(5);
      return each;
    };
    expect(await checks(account)).toEqual([1, 1, 1, 1, 1, 0, 0]);
    expect(await checks(null)).toEqual([1, 1, 1, 1, 1, 0, 0]);
  });

  it('a person locked under one name is not answered faster under another: the passwords are checked', async () => {
    const shared = store();
    const { attempt } = copies(shared);
    for (let index = 0; index < 5; index += 1) await attempt(EMAIL, 'wrong');
    (argon2.verify as jest.Mock).mockClear();
    expect(await attempt(HID, 'wrong')).toBe(REFUSED);
    expect(argon2.verify).toHaveBeenCalledTimes(1);
  });

  it('a name with no account does the same database work as a patient\'s; so do a right and a wrong password under a lock', async () => {
    const work = async (found: typeof account | null, password: string, lockedBefore: boolean) => {
      const shared = store(found);
      if (lockedBefore) shared.counts.set(PERSON, 5);
      await copies(shared).attempt(EMAIL, password);
      // The statements but for the counters' names and the password's answer, which the lock's state makes moot.
      return shared.statements.map((sql) => sql.replace(/'[0-9a-f]{64}'/g, 'key').replace(/or not (true|false)/, 'or not answer'));
    };
    const known = await work(account, 'wrong', false);
    expect(await work(null, 'wrong', false)).toEqual(known);
    expect(await work(account, 'wrong', true)).toEqual(known);
    expect(await work(account, RIGHT, true)).toEqual(known);
  });

  it('a staff try never counts for a patient, nor a patient\'s phone or Health ID for the staff email', async () => {
    const shared = store();
    const { attempt } = copies(shared);
    for (let index = 0; index < 5; index += 1) await attempt(HID, 'wrong');
    expect(await attempt(EMAIL, RIGHT, 'staff')).toBe(account.subject);
    const staff = store();
    await copies(staff).attempt(EMAIL, 'wrong', 'staff');
    expect([...staff.counts.keys()]).toEqual([hmac(EMAIL)]);
  });

  it('a successful sign-in names both counters for the reset; a staff one only the email\'s', async () => {
    const shared = store();
    const { provider } = copies(shared);
    const issue = jest.fn(async () => ({}));
    const auth = new AuthService(provider, { issue } as unknown as TokenService);
    await auth.login({ email: HID, password: RIGHT } as never, { correlationId: 'login-attempts-test' }, 'patient');
    expect(issue).toHaveBeenLastCalledWith(expect.anything(),
      expect.objectContaining({ principalHmac: hmac(HID.toLowerCase()), personHmac: PERSON, pepperVersion: 1 }));
    await auth.login({ email: EMAIL, password: RIGHT } as never, { correlationId: 'login-attempts-test' }, 'staff');
    expect((issue.mock.calls[1] as unknown[])[1]).toEqual({ correlationId: 'login-attempts-test',
      principalHmac: hmac(EMAIL), pepperVersion: 1 });
  });
});

describe('LoginAttemptsService.settle', () => {
  const [one, two] = ['a'.repeat(64), 'b'.repeat(64)];

  it('sends one text with no parameters: the counters\' locks first, then the decision', async () => {
    const shared = store();
    await new LoginAttemptsService(shared.database).settle([two, one], false);
    expect(shared.database.query).toHaveBeenCalledTimes(1);
    expect((shared.database.query as jest.Mock).mock.calls[0]).toHaveLength(1);
    const [isolation, lock, decide, ...rest] = shared.statements[0]!.split(';');
    expect(rest).toEqual([]);
    // Nothing may come before it: PostgreSQL takes it only as the first statement of a transaction.
    expect(isolation).toBe('set transaction isolation level read committed');
    expect(lock).toMatch(/^\s+select pg_advisory_xact_lock[\s\S]*order by id/);
    expect(decide).toContain('insert into auth.login_attempts');
    // A locked counter never counts: the insert is for an open one only, and so is its update. An open one counts a wrong
    // password, and any password while another of the try's counters is locked.
    expect(decide).toMatch(/where key not in \(select principal_hmac from locked\)\s+and \(exists \(select from locked\) or not false\)\s+order by key/);
    expect(decide).toMatch(/where coalesce\(auth\.login_attempts\.locked_until <= clock_timestamp\(\), true\)\s+\)/);
    // The order the counters are named in does not matter.
    expect(settleSql([one, two], false, 1)).toBe(shared.statements[0]);
  });

  it('puts nothing in the text but HMACs in hex', () => {
    for (const key of ["ada@example.test", `${'a'.repeat(63)}'`, 'A'.repeat(64), `${one}\n`, '']) {
      expect(() => settleSql([one, key], false, 1)).toThrow('Not a login-attempt counter');
    }
    expect(() => settleSql([], false, 1)).toThrow('Not a login-attempt counter');
    expect(() => settleSql([one], false, 1.5)).toThrow('Not a login-attempt counter');
  });

  it('answers wrong for the first five and locked after them, right password or not', async () => {
    const service = new LoginAttemptsService(store().database);
    expect(await service.settle([one], true)).toBe('accepted');
    for (let index = 0; index < 5; index += 1) expect(await service.settle([one], false)).toBe('wrong');
    expect(await service.settle([one], false)).toBe('locked');
    expect(await service.settle([one], true)).toBe('locked');
  });

  it.each([
    ['fails', jest.fn().mockRejectedValue(new Error('pool ended'))],
    ['answers nothing', jest.fn().mockResolvedValue([{ rows: [] }, { rows: [] }])],
    ['answers one result', jest.fn().mockResolvedValue({ rows: [{ locked: false }] })],
  ])('a try is refused (503), never accepted, when the database %s', async (_label, query) => {
    await expect(new LoginAttemptsService({ query } as unknown as DatabaseService).settle([one], true))
      .rejects.toBeInstanceOf(ServiceUnavailableException);
  });

  it('countedTry marks only a try that settle counted', () => {
    const event = { correlationId: 'login-attempts-test' };
    expect(countedTry(new RefusedLoginTry(), event)).toEqual({ ...event, tryCounted: true });
    expect(countedTry(new UnauthorizedException('Patient account is unavailable'), event)).toBe(event);
  });
});
