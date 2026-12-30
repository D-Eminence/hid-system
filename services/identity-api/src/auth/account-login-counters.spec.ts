jest.mock('argon2', () => ({ argon2id: 2, hash: jest.fn().mockResolvedValue('$argon2id$test-password-hash') }));
import { createCipheriv, createHmac } from 'node:crypto';
import type { PoolClient } from 'pg';
import { resetEnvironmentForTests } from '../config/environment';
import type { DatabaseService } from '../database/database.service';
import { createContactLookupHmac } from '../identity/contact-lookup';
import { accountLoginCounters } from './account-login-counters';
import type { NotificationOtpClient } from './notification-otp.client';
import { OtpService } from './otp.service';

// A new password signs in at once: a completed reset clears the account's sign-in counters, a patient's own and those of
// the names Identity can work out. Fictional data.

const PEPPER = 'abcdefghijklmnopqrstuvwxyz123456';
const NIN_KEY = Buffer.alloc(32, 8);
const OTP_KEY = Buffer.alloc(32, 7);
const ACCOUNT = '10000000-0000-4000-8000-000000000001';
const ENROLLMENT = '20000000-0000-4000-8000-000000000001';
const CHALLENGE = '86e1e934-dac3-40a4-b15f-bd76904a9a32';
const TOKEN = 'opaque-completion-token-with-more-than-32-characters';
const HID = 'HID-ABCDEFGH';
const PHONE = '+2348031234567';
const counter = (name: string) => createHmac('sha256', PEPPER).update(name, 'utf8').digest('hex');

function encrypted(purpose: 'phone' | 'contact', value: string, enrollment = ENROLLMENT): Buffer {
  const nonce = Buffer.alloc(12, 3);
  const cipher = createCipheriv('aes-256-gcm', NIN_KEY, nonce);
  cipher.setAAD(Buffer.from(`identity:public-patient-enrollment:${enrollment}:${purpose}`));
  return Buffer.concat([Buffer.from([1]), nonce, cipher.update(value, 'utf8'), cipher.final(), cipher.getAuthTag()]);
}
const enrolled = (fields: Record<string, unknown> = {}) => ({ id: ENROLLMENT, key_version: 'local-v1', contact_channel: 'email',
  contact_ciphertext: encrypted('contact', 'ada@example.test'), signup_phone_ciphertext: encrypted('phone', PHONE), ...fields });

function database(options: { hid?: string | null; enrollment?: Record<string, unknown>; phoneHolder?: string; completed?: boolean } = {}) {
  const calls: { sql: string; values: readonly unknown[] }[] = [];
  const query = jest.fn(async (sql: string, values: readonly unknown[] = []) => {
    calls.push({ sql, values });
    if (sql.includes('from auth.otp_challenges')) return { rows: [{ id: CHALLENGE, account_id: ACCOUNT, email: 'ada@example.test',
      completion_token_hmac: createHmac('sha256', OTP_KEY).update(['otp-completion', CHALLENGE, TOKEN].join('\u001f')).digest('hex'),
      completion_expires_at: new Date(Date.now() + 60_000) }] };
    if (sql.includes('auth.complete_recovery_otp')) return { rows: [{ completed: options.completed !== false }] };
    if (sql.includes('auth.find_patient_account')) {
      if (values[0] === 'phone') return { rows: options.phoneHolder ? [{ account_id: options.phoneHolder }] : [] };
      return { rows: options.hid ? [{ patient_first_name: 'Ada', patient_hid_code: options.hid }] : [] };
    }
    if (sql.includes('identity.public_patient_enrollments')) return { rows: options.enrollment ? [options.enrollment] : [] };
    return { rows: [] };
  });
  const client = { query } as unknown as PoolClient;
  const withSystemTransaction = jest.fn(async (_correlation: string, work: (value: PoolClient) => Promise<unknown>) => work(client));
  return { calls, client, database: { withSystemTransaction, query } as unknown as DatabaseService, withSystemTransaction };
}

const original = { ...process.env };
beforeEach(() => {
  Object.assign(process.env, { NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid',
    CORS_ORIGINS: 'https://www.healthidentitydirectory.com', AUTH_MODE: 'local', AUTH_SIGNING_SECRET: '01234567890123456789012345678901',
    AUTH_LOGIN_PEPPER: PEPPER, OTP_HMAC_KEY_B64: OTP_KEY.toString('base64'), NIN_ENCRYPTION_KEY_B64: NIN_KEY.toString('base64'),
    NIN_KEY_VERSION: 'local-v1', CONTACT_LOOKUP_HMAC_KEY_B64: Buffer.alloc(32, 9).toString('base64') });
  resetEnvironmentForTests();
});
afterEach(() => {
  for (const key of Object.keys(process.env)) if (!(key in original)) delete process.env[key];
  Object.assign(process.env, original);
  resetEnvironmentForTests();
});

describe('accountLoginCounters', () => {
  const account = { id: ACCOUNT, email: ' Ada@Example.test ' };
  const person = [counter('ada@example.test'), counter(`patient-account:${ACCOUNT}`)];

  it('a patient: the email, the person, the Health ID and the phone sign-up stored', async () => {
    const { client, calls } = database({ hid: HID, enrollment: enrolled(), phoneHolder: ACCOUNT });
    expect(await accountLoginCounters(client, account)).toEqual([...person, counter(HID.toLowerCase()), counter(PHONE)]);
    expect(calls.at(-1)!.values).toEqual(['phone', expect.stringContaining(createContactLookupHmac('phone', PHONE))]);
  });

  it('the NIN route\'s phone, which is its contact', async () => {
    const { client } = database({ hid: HID, phoneHolder: ACCOUNT, enrollment: enrolled({ contact_channel: 'phone',
      contact_ciphertext: encrypted('contact', PHONE), signup_phone_ciphertext: null }) });
    expect(await accountLoginCounters(client, account)).toContain(counter(PHONE));
  });

  it('a phone the NIN route stored with the trunk 0 is cleared as sign-in counts it', async () => {
    const { client } = database({ hid: HID, phoneHolder: ACCOUNT, enrollment: enrolled({ contact_channel: 'phone',
      contact_ciphertext: encrypted('contact', '+23408031234567'), signup_phone_ciphertext: null }) });
    expect(await accountLoginCounters(client, account)).toEqual([...person, counter(HID.toLowerCase()), counter(PHONE)]);
  });

  it.each([
    ['now finds another account', { enrollment: enrolled(), phoneHolder: '30000000-0000-4000-8000-000000000001' }],
    ['finds none', { enrollment: enrolled() }],
    ['does not decrypt', { enrollment: enrolled({ key_version: 'other-v9' }), phoneHolder: ACCOUNT }],
    ['is not stored by an enrollment (a migrated patient)', { phoneHolder: ACCOUNT }],
  ])('a phone that %s is left alone', async (_what, options) => {
    expect(await accountLoginCounters(database({ hid: HID, ...options }).client, account)).toEqual([...person, counter(HID.toLowerCase())]);
  });

  it('without the phone lookup key: the phone is left alone, and nothing fails', async () => {
    delete process.env.CONTACT_LOOKUP_HMAC_KEY_B64;
    resetEnvironmentForTests();
    expect(await accountLoginCounters(database({ hid: HID, enrollment: enrolled(), phoneHolder: ACCOUNT }).client, account))
      .toEqual([...person, counter(HID.toLowerCase())]);
  });

  it('an account that is no patient: the email and the account; without an email, the account', async () => {
    const { client, calls } = database();
    expect(await accountLoginCounters(client, account)).toEqual(person);
    expect(calls).toHaveLength(1);
    expect(await accountLoginCounters(client, { id: ACCOUNT, email: null })).toEqual([person[1]]);
  });
});

describe('a completed reset', () => {
  const complete = (db: DatabaseService) => {
    const service = new OtpService(db, { deliverPasswordUpdated: jest.fn(async () => ({ outcome: 'accepted' })) } as unknown as NotificationOtpClient);
    return service.complete({ challengeId: CHALLENGE, purpose: 'PASSWORD_RESET', verificationToken: TOKEN,
      newPassword: 'a-strong-test-password', correlationId: 'reset-counters-0001' });
  };
  const cleared = (calls: { sql: string; values: readonly unknown[] }[]) =>
    calls.filter(({ sql }) => sql.startsWith('delete from auth.login_attempts')).map(({ values }) => values);

  it('clears the account\'s sign-in counters in the same transaction, once the new password is stored', async () => {
    const store = database({ hid: HID, enrollment: enrolled(), phoneHolder: ACCOUNT });
    await expect(complete(store.database)).resolves.toEqual({ completed: true });
    expect(store.withSystemTransaction).toHaveBeenCalledTimes(1);
    expect(cleared(store.calls)).toEqual(['ada@example.test', `patient-account:${ACCOUNT}`, HID.toLowerCase(), PHONE]
      .map(counter).sort().map((key) => [key, 1]));
    const first = store.calls.findIndex(({ sql }) => sql.startsWith('delete from auth.login_attempts'));
    expect(first).toBeGreaterThan(store.calls.findIndex(({ sql }) => sql.includes('auth.complete_recovery_otp')));
  });

  it('clears nothing when it is refused', async () => {
    const store = database({ hid: HID, completed: false });
    await expect(complete(store.database)).rejects.toMatchObject({ code: 'OTP_INVALID_OR_EXPIRED' });
    expect(cleared(store.calls)).toEqual([]);
  });
});
