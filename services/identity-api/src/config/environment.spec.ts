import { StartRefused } from '../common/start-refusal';
import { getEnvironment, PROVIDER_SELF_SERVICE_QOREID_DAILY_CAP_DEFAULT, resetEnvironmentForTests } from './environment';

describe('Identity production database transport', () => {
  const original = { ...process.env };
  afterEach(() => {
    for (const key of Object.keys(process.env)) if (!(key in original)) delete process.env[key];
    Object.assign(process.env, original);
    resetEnvironmentForTests();
  });

  function production(): void {
    Object.assign(process.env, {
      NODE_ENV: 'production', DATABASE_URL: 'postgresql://identity:test@db.example/hid',
      DATABASE_SSL: 'true', DATABASE_SSL_ROOT_CERT_BASE64: 'trusted-ca',
      CORS_ORIGINS: 'https://www.healthidentitydirectory.com', TRUST_PROXY_CIDRS: '10.0.0.0/8',
      AUTH_MODE: 'oidc', AUTH_COOKIE_SECURE: 'true', OIDC_ISSUER_URL: 'https://issuer.example',
      OIDC_AUDIENCE: 'hid-api', OIDC_JWKS_URL: 'https://issuer.example/jwks',
      IDENTITY_SERVICE_IDENTITY_MODE: 'jwt',
      WORKLOAD_ISSUER_URL: 'https://workloads.example', WORKLOAD_AUDIENCE: 'hid-identity-api', HID_DEPLOYMENT_ENV: 'production',
      WORKLOAD_JWKS_URL: 'https://workloads.example/jwks', IDENTITY_EHR_CALLER_SUBJECT: 'workload:ehr',
      IDENTITY_LAB_CALLER_SUBJECT: 'workload:lab', IDENTITY_PHARMACY_CALLER_SUBJECT: 'workload:pharmacy',
      IDENTITY_OCR_CALLER_SUBJECT: 'workload:ocr', OUTREACH_CALLER_SUBJECT: 'workload:outreach',
      TURNSTILE_MODE: 'required', TURNSTILE_SECRET_KEY: 'server-only-turnstile-secret',
      OTP_HMAC_KEY_B64: Buffer.alloc(32, 7).toString('base64'),
      CONTACT_LOOKUP_HMAC_KEY_B64: Buffer.alloc(32, 8).toString('base64'),
      NOTIFICATION_API_URL: 'https://notification.internal.example',
      NOTIFICATION_SERVICE_IDENTITY_MODE: 'jwt',
      NOTIFICATION_IDENTITY_WORKLOAD_TOKEN_FILE: '/var/run/secrets/notification.jwt',
    });
  }

  it.each([
    'DATABASE_URL',
    'QOREID_BASE_URL',
    'NOTIFICATION_API_URL',
    'TURNSTILE_SITEVERIFY_URL',
    'OIDC_ISSUER_URL',
    'OIDC_JWKS_URL',
    'WORKLOAD_ISSUER_URL',
    'WORKLOAD_JWKS_URL',
  ])('names %s in production when its address cannot be read, without what it holds', (name) => {
    for (const held of ['https://made-up:pa#ss/word@db.example:5432/hid', 'made-up.example']) {
      production(); Object.assign(process.env, { QOREID_ENABLED: 'true', QOREID_CLIENT_ID: 'x', QOREID_CLIENT_SECRET: 'x' });
      process.env[name] = held;
      resetEnvironmentForTests();
      let refusal: unknown;
      try { getEnvironment(); } catch (error) { refusal = error; }
      expect(refusal).toBeInstanceOf(StartRefused);
      expect((refusal as Error).message).toContain(name);
      expect((refusal as Error).message).not.toMatch(/made-up|pa#ss/);
    }
  });

  it('falls back to the outreach Health ID per-volunteer defaults for an unset or invalid value, never 0 or no limit', () => {
    const defaults = { OUTREACH_HEALTH_ID_VOLUNTEER_WINDOW_MAX: 120, OUTREACH_HEALTH_ID_VOLUNTEER_DAILY_MAX: 1000,
      OUTREACH_HEALTH_ID_CREATIONS_PER_HOUR: 150 };
    production();
    expect(getEnvironment()).toMatchObject(defaults);
    for (const invalid of ['', ' ', '0', '-5', '2.5', 'abc', '1e3', '999999', 'Infinity', 'NaN']) {
      resetEnvironmentForTests();
      Object.assign(process.env, { OUTREACH_HEALTH_ID_VOLUNTEER_WINDOW_MAX: invalid,
        OUTREACH_HEALTH_ID_VOLUNTEER_DAILY_MAX: invalid, OUTREACH_HEALTH_ID_CREATIONS_PER_HOUR: invalid });
      expect(getEnvironment()).toMatchObject(defaults);
    }
    resetEnvironmentForTests();
    Object.assign(process.env, { OUTREACH_HEALTH_ID_CREATIONS_PER_HOUR: '1001' });
    expect(getEnvironment()).toMatchObject({ OUTREACH_HEALTH_ID_CREATIONS_PER_HOUR: 150 });
    resetEnvironmentForTests();
    Object.assign(process.env, { OUTREACH_HEALTH_ID_VOLUNTEER_WINDOW_MAX: '300',
      OUTREACH_HEALTH_ID_VOLUNTEER_DAILY_MAX: ' 1500 ', OUTREACH_HEALTH_ID_CREATIONS_PER_HOUR: '1000' });
    expect(getEnvironment()).toMatchObject({ OUTREACH_HEALTH_ID_VOLUNTEER_WINDOW_MAX: 300,
      OUTREACH_HEALTH_ID_VOLUNTEER_DAILY_MAX: 1500, OUTREACH_HEALTH_ID_CREATIONS_PER_HOUR: 1000 });
  });

  it('gives patient sign-up a per-network ceiling of 1000 by default, and falls back to it for an unset, empty or invalid value', () => {
    production();
    expect(getEnvironment().PATIENT_SIGNUP_NETWORK_MAX).toBe(1000);
    for (const invalid of ['', ' ', '0', '-5', '2.5', 'abc', '1e3', '5001', '999999', 'Infinity', 'NaN']) {
      resetEnvironmentForTests();
      process.env.PATIENT_SIGNUP_NETWORK_MAX = invalid;
      expect(getEnvironment().PATIENT_SIGNUP_NETWORK_MAX).toBe(1000);
    }
    for (const [value, parsed] of [['1', 1], [' 30 ', 30], ['5000', 5000]] as const) {
      resetEnvironmentForTests();
      process.env.PATIENT_SIGNUP_NETWORK_MAX = value;
      expect(getEnvironment().PATIENT_SIGNUP_NETWORK_MAX).toBe(parsed);
    }
    // The NIN path's per-network limit is a separate setting.
    expect(getEnvironment()).toMatchObject({ NIN_START_NETWORK_MAX: 60, OTP_RATE_MAX_REQUESTS: 5 });
  });

  it('gives the NIN start 1,000 a day per network by default, and falls back to it for an unset, empty or invalid value', () => {
    production();
    expect(getEnvironment().NIN_START_NETWORK_DAILY_MAX).toBe(1000);
    for (const invalid of ['', '0', '-5', '2.5', 'abc', '50001', 'Infinity']) {
      resetEnvironmentForTests();
      process.env.NIN_START_NETWORK_DAILY_MAX = invalid;
      expect(getEnvironment().NIN_START_NETWORK_DAILY_MAX).toBe(1000);
    }
    resetEnvironmentForTests();
    process.env.NIN_START_NETWORK_DAILY_MAX = '2000';
    expect(getEnvironment()).toMatchObject({ NIN_START_NETWORK_DAILY_MAX: 2000, NIN_START_NETWORK_MAX: 60 });
  });

  it('gives the NIN start a per-network ceiling of 60 by default, and falls back to it for an unset, empty or invalid value', () => {
    production();
    expect(getEnvironment().NIN_START_NETWORK_MAX).toBe(60);
    for (const invalid of ['', ' ', '0', '-5', '2.5', 'abc', '1e2', '501', '999999', 'Infinity', 'NaN']) {
      resetEnvironmentForTests();
      process.env.NIN_START_NETWORK_MAX = invalid;
      expect(getEnvironment().NIN_START_NETWORK_MAX).toBe(60);
    }
    for (const [value, parsed] of [['1', 1], [' 30 ', 30], ['500', 500]] as const) {
      resetEnvironmentForTests();
      process.env.NIN_START_NETWORK_MAX = value;
      expect(getEnvironment().NIN_START_NETWORK_MAX).toBe(parsed);
    }
    // Raising it loosens no other limit.
    expect(getEnvironment()).toMatchObject({ OTP_RATE_MAX_REQUESTS: 5, PATIENT_SIGNUP_NETWORK_MAX: 1000 });
  });


  it('rejects database URL TLS overrides and a global verification bypass', () => {
    production(); process.env.DATABASE_URL += '?sslmode=no-verify'; resetEnvironmentForTests();
    expect(() => getEnvironment()).toThrow(/must not override/);
    production(); process.env.NODE_TLS_REJECT_UNAUTHORIZED = '0'; resetEnvironmentForTests();
    expect(() => getEnvironment()).toThrow(/cannot be disabled globally/);
  });

  it('keeps the support Health ID caller optional in production and refuses its local secret there (0109)', () => {
    production(); resetEnvironmentForTests();
    expect(getEnvironment().IDENTITY_SUPPORT_CALLER_SUBJECT).toBeUndefined();
    production(); process.env.IDENTITY_SUPPORT_CALLER_SUBJECT = 'hid:staging:support-api'; resetEnvironmentForTests();
    expect(getEnvironment().IDENTITY_SUPPORT_CALLER_SUBJECT).toBe('hid:staging:support-api');
    production(); process.env.IDENTITY_SUPPORT_INTERNAL_SERVICE_TOKEN = 'support-local-development-secret-0123456789';
    resetEnvironmentForTests();
    expect(() => getEnvironment()).toThrow(/Local service tokens are forbidden in production/);
  });

  it('rejects a production cookie domain and missing Turnstile secret', () => {
    production(); process.env.AUTH_COOKIE_DOMAIN = '.healthidentitydirectory.com'; resetEnvironmentForTests();
    expect(() => getEnvironment()).toThrow(/host-only cookies/);
    production(); delete process.env.TURNSTILE_SECRET_KEY; resetEnvironmentForTests();
    expect(() => getEnvironment()).toThrow(/Turnstile secret/);
  });

  it('requires an explicit staging or production deployment profile', () => {
    production(); delete process.env.HID_DEPLOYMENT_ENV; resetEnvironmentForTests();
    expect(() => getEnvironment()).toThrow(/deployment profile/);
  });

  it('keeps QoreID disabled by default and requires approved server-only configuration when enabled', () => {
    production(); resetEnvironmentForTests();
    expect(getEnvironment().QOREID_ENABLED).toBe(false);

    production(); process.env.QOREID_ENABLED = 'true'; resetEnvironmentForTests();
    expect(() => getEnvironment()).toThrow(/QOREID_CLIENT_ID/);

    production(); Object.assign(process.env, {
      QOREID_ENABLED: 'true', QOREID_CLIENT_ID: 'synthetic-client', QOREID_CLIENT_SECRET: 'synthetic-secret',
      QOREID_BASE_URL: 'https://unapproved.example',
    }); resetEnvironmentForTests();
    expect(() => getEnvironment()).toThrow(/approved QoreID API origin/);

    production(); Object.assign(process.env, {
      QOREID_ENABLED: 'true', QOREID_CLIENT_ID: 'synthetic-client', QOREID_CLIENT_SECRET: 'synthetic-secret',
      QOREID_BASE_URL: 'https://api.qoreid.com',
    }); resetEnvironmentForTests();
    expect(getEnvironment().QOREID_ENABLED).toBe(true);
    expect(getEnvironment().QOREID_MAX_RETRIES).toBe(0);
  });

  it('waits 11 s for QoreID by default (Q118), at most 20 s, when QOREID_TIMEOUT_MS is not set', () => {
    // A NIN answer often takes longer than 5 s. QoreID charges for a check it finishes even when HID has
    // stopped waiting, so a short wait made people press again and pay twice (owner, 28 Oct 2026). 11 s (owner
    // Q118) keeps a desk request's worst case (two waits and the guard's 3 s) inside the gateway's 30 s read
    // timeout when the database answers or fails at once. Every AWS environment sets 5 s; this default applies
    // where it is unset (local, CI).
    production(); resetEnvironmentForTests();
    expect(getEnvironment().QOREID_TIMEOUT_MS).toBe(11_000);
    production(); process.env.QOREID_TIMEOUT_MS = '20000'; resetEnvironmentForTests();
    expect(getEnvironment().QOREID_TIMEOUT_MS).toBe(20_000);
    production(); process.env.QOREID_TIMEOUT_MS = '20001'; resetEnvironmentForTests();
    expect(() => getEnvironment()).toThrow(/QOREID_TIMEOUT_MS/);
  });

  it('turns emergency-contact delivery on by default in production, every 60 s, and lets it be switched off (main refuses it there)', () => {
    // Production's task definitions set none of these keys (owner approval, 2026-10-24).
    production(); resetEnvironmentForTests();
    expect(getEnvironment()).toMatchObject({ EMERGENCY_CONTACT_DELIVERY_ENABLED: true,
      EMERGENCY_CONTACT_CHANNELS: ['email'], EMERGENCY_CONTACT_PILOT_ACCOUNT_IDS: [],
      PATIENT_LIFECYCLE_SWEEP_SECONDS: 60, EMERGENCY_CONTACT_ALERT_TIMEOUT_MS: 12_000 });
    expect(getEnvironment().HID_DEPLOYMENT_ENV).toBe('production');

    production(); process.env.EMERGENCY_CONTACT_DELIVERY_ENABLED = 'false'; resetEnvironmentForTests();
    expect(getEnvironment().EMERGENCY_CONTACT_DELIVERY_ENABLED).toBe(false);
  });

  it('reads emergency-contact channels as a non-empty subset of email and SMS', () => {
    for (const [value, channels] of [['', ['email']], ['sms', ['sms']], [' email , sms ', ['email', 'sms']]] as const) {
      production(); process.env.EMERGENCY_CONTACT_CHANNELS = value; resetEnvironmentForTests();
      expect(getEnvironment().EMERGENCY_CONTACT_CHANNELS).toEqual(channels);
    }
    for (const value of ['whatsapp', 'email,', 'email,email', ',']) {
      production(); process.env.EMERGENCY_CONTACT_CHANNELS = value; resetEnvironmentForTests();
      expect(() => getEnvironment()).toThrow(/EMERGENCY_CONTACT_CHANNELS/);
    }
  });

  it('reads the emergency-contact pilot as at most 20 distinct account UUIDs, empty meaning every patient', () => {
    const ids = Array.from({ length: 21 }, (_, index) => `70000000-0000-4000-8000-${String(index).padStart(12, '0')}`);
    production(); process.env.EMERGENCY_CONTACT_PILOT_ACCOUNT_IDS = ' '; resetEnvironmentForTests();
    expect(getEnvironment().EMERGENCY_CONTACT_PILOT_ACCOUNT_IDS).toEqual([]);
    production(); process.env.EMERGENCY_CONTACT_PILOT_ACCOUNT_IDS = ` ${ids[0]!.toUpperCase()} ,${ids[1]}`;
    resetEnvironmentForTests();
    expect(getEnvironment().EMERGENCY_CONTACT_PILOT_ACCOUNT_IDS).toEqual([ids[0], ids[1]]);
    production(); process.env.EMERGENCY_CONTACT_PILOT_ACCOUNT_IDS = ids.slice(0, 20).join(','); resetEnvironmentForTests();
    expect(getEnvironment().EMERGENCY_CONTACT_PILOT_ACCOUNT_IDS).toHaveLength(20);
    for (const value of [ids.join(','), `${ids[0]},${ids[0]}`, 'not-a-uuid', `${ids[0]},`,
      '70000000-0000-4000-8000-00000000001', '70000000-0000-4000-c000-000000000001']) {
      production(); process.env.EMERGENCY_CONTACT_PILOT_ACCOUNT_IDS = value; resetEnvironmentForTests();
      expect(() => getEnvironment()).toThrow(/EMERGENCY_CONTACT_PILOT_ACCOUNT_IDS/);
    }
  });

  it('bounds the dispatch interval and the alert timeout', () => {
    for (const [key, value] of [['PATIENT_LIFECYCLE_SWEEP_SECONDS', '0'], ['PATIENT_LIFECYCLE_SWEEP_SECONDS', '3600'],
      ['EMERGENCY_CONTACT_ALERT_TIMEOUT_MS', '1000'], ['EMERGENCY_CONTACT_ALERT_TIMEOUT_MS', '20000']] as const) {
      production(); process.env[key] = value; resetEnvironmentForTests();
      expect(getEnvironment()[key]).toBe(Number(value));
    }
    for (const [key, value] of [['PATIENT_LIFECYCLE_SWEEP_SECONDS', '-1'], ['PATIENT_LIFECYCLE_SWEEP_SECONDS', '3601'],
      ['EMERGENCY_CONTACT_ALERT_TIMEOUT_MS', '999'], ['EMERGENCY_CONTACT_ALERT_TIMEOUT_MS', '20001']] as const) {
      production(); process.env[key] = value; resetEnvironmentForTests();
      expect(() => getEnvironment()).toThrow(new RegExp(key));
    }
  });
});

describe('Public patient enrollment contact-code failure budget', () => {
  const original = { ...process.env };
  const keys = ['PATIENT_ENROLLMENT_CONTACT_FAILURE_MAX', 'PATIENT_ENROLLMENT_CONTACT_FAILURE_WINDOW_SECONDS'];
  afterEach(() => {
    for (const key of Object.keys(process.env)) if (!(key in original)) delete process.env[key];
    Object.assign(process.env, original);
    resetEnvironmentForTests();
  });

  function local(values: Record<string, string> = {}): void {
    for (const key of keys) delete process.env[key];
    Object.assign(process.env, {
      NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid',
      CORS_ORIGINS: 'https://www.healthidentitydirectory.com', AUTH_MODE: 'local',
      AUTH_SIGNING_SECRET: '01234567890123456789012345678901',
      AUTH_LOGIN_PEPPER: 'abcdefghijklmnopqrstuvwxyz123456',
    }, values);
    resetEnvironmentForTests();
  }

  function budget(): { max: unknown; windowSeconds: unknown } {
    const environment: Record<string, unknown> = getEnvironment();
    return { max: environment.PATIENT_ENROLLMENT_CONTACT_FAILURE_MAX,
      windowSeconds: environment.PATIENT_ENROLLMENT_CONTACT_FAILURE_WINDOW_SECONDS };
  }

  it('defaults to the documented six-digit-code budget: the fifth wrong code in 15 minutes blocks for 15 minutes', () => {
    local();
    expect(budget()).toEqual({ max: 5, windowSeconds: 900 });
  });

  it('accepts a budget within its bounds and refuses one outside them', () => {
    for (const [max, windowSeconds] of [[2, 900], [10, 86_400]] as const) {
      local({ PATIENT_ENROLLMENT_CONTACT_FAILURE_MAX: String(max),
        PATIENT_ENROLLMENT_CONTACT_FAILURE_WINDOW_SECONDS: String(windowSeconds) });
      expect(budget()).toEqual({ max, windowSeconds });
    }
    const outside: Array<[string, string]> = [[keys[0]!, '1'], [keys[0]!, '11'], [keys[1]!, '899'], [keys[1]!, '86401']];
    for (const [key, value] of outside) {
      local({ [key]: value });
      expect(() => getEnvironment()).toThrow(new RegExp(`${key}: `));
    }
  });
});

describe('Facility self sign-up daily QoreID cap (PROVIDER_SELF_SERVICE_QOREID_DAILY_CAP)', () => {
  const original = { ...process.env };
  afterEach(() => {
    for (const key of Object.keys(process.env)) if (!(key in original)) delete process.env[key];
    Object.assign(process.env, original);
    resetEnvironmentForTests();
  });

  function cap(value: string | undefined): unknown {
    delete process.env.PROVIDER_SELF_SERVICE_QOREID_DAILY_CAP;
    Object.assign(process.env, {
      NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid',
      CORS_ORIGINS: 'https://app.healthidentitydirectory.com', AUTH_MODE: 'local',
      AUTH_SIGNING_SECRET: '01234567890123456789012345678901',
      AUTH_LOGIN_PEPPER: 'abcdefghijklmnopqrstuvwxyz123456',
    }, value === undefined ? {} : { PROVIDER_SELF_SERVICE_QOREID_DAILY_CAP: value });
    resetEnvironmentForTests();
    return getEnvironment().PROVIDER_SELF_SERVICE_QOREID_DAILY_CAP;
  }

  it('defaults to 200 when unset or empty', () => {
    expect(PROVIDER_SELF_SERVICE_QOREID_DAILY_CAP_DEFAULT).toBe(200);
    expect(cap(undefined)).toBe(200);
    expect(cap('')).toBe(200);
    expect(cap('   ')).toBe(200);
  });

  it('accepts an integer from 1 to 100000', () => {
    for (const [value, parsed] of [['1', 1], ['37', 37], [' 500 ', 500], ['100000', 100_000]] as const) {
      expect(cap(value)).toBe(parsed);
    }
  });

  it('turns any other value into null (self sign-up closed) without refusing to boot', () => {
    for (const value of ['0', '100001', '-5', '2.5', '1e3', 'abc', '0x10', '200 lookups', '9999999']) {
      expect(cap(value)).toBeNull();
    }
  });
});

describe('Session lifetimes (patients: owner decision of 2026-10-28)', () => {
  const original = { ...process.env };
  const keys = ['AUTH_REFRESH_TTL_SECONDS', 'AUTH_ABSOLUTE_TTL_SECONDS',
    'AUTH_PATIENT_REFRESH_TTL_SECONDS', 'AUTH_PATIENT_ABSOLUTE_TTL_SECONDS'] as const;
  afterEach(() => {
    for (const key of Object.keys(process.env)) if (!(key in original)) delete process.env[key];
    Object.assign(process.env, original);
    resetEnvironmentForTests();
  });

  function local(values: Record<string, string> = {}): void {
    for (const key of keys) delete process.env[key];
    Object.assign(process.env, {
      NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid',
      CORS_ORIGINS: 'https://www.healthidentitydirectory.com', AUTH_MODE: 'local',
      AUTH_SIGNING_SECRET: '01234567890123456789012345678901',
      AUTH_LOGIN_PEPPER: 'abcdefghijklmnopqrstuvwxyz123456',
    }, values);
    resetEnvironmentForTests();
  }

  function lifetimes() {
    const environment = getEnvironment();
    return Object.fromEntries(keys.map((key) => [key, environment[key]]));
  }

  it('defaults to 7 days idle and 30 days at most for patients, and keeps staff at 8 hours and 24 hours', () => {
    local();
    expect(lifetimes()).toEqual({
      AUTH_REFRESH_TTL_SECONDS: 28_800, AUTH_ABSOLUTE_TTL_SECONDS: 86_400,
      AUTH_PATIENT_REFRESH_TTL_SECONDS: 604_800, AUTH_PATIENT_ABSOLUTE_TTL_SECONDS: 2_592_000,
    });
  });

  it('accepts patient lifetimes within their bounds and refuses ones outside them', () => {
    local({ AUTH_PATIENT_REFRESH_TTL_SECONDS: '900', AUTH_PATIENT_ABSOLUTE_TTL_SECONDS: '3600' });
    expect(lifetimes()).toMatchObject({ AUTH_PATIENT_REFRESH_TTL_SECONDS: 900, AUTH_PATIENT_ABSOLUTE_TTL_SECONDS: 3600 });
    const outside: Array<[string, string]> = [
      ['AUTH_PATIENT_REFRESH_TTL_SECONDS', '899'], ['AUTH_PATIENT_REFRESH_TTL_SECONDS', '604801'],
      ['AUTH_PATIENT_ABSOLUTE_TTL_SECONDS', '3599'], ['AUTH_PATIENT_ABSOLUTE_TTL_SECONDS', '2592001'],
    ];
    for (const [key, value] of outside) {
      local({ [key]: value });
      expect(() => getEnvironment()).toThrow(new RegExp(`${key}: `));
    }
  });
});

describe('Staff facility selection mode (STAFF_FACILITY_SELECTION_MODE, 0129)', () => {
  const original = { ...process.env };
  afterEach(() => {
    for (const key of Object.keys(process.env)) if (!(key in original)) delete process.env[key];
    Object.assign(process.env, original);
    resetEnvironmentForTests();
  });

  function mode(value: string | undefined): unknown {
    delete process.env.STAFF_FACILITY_SELECTION_MODE;
    Object.assign(process.env, {
      NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid',
      CORS_ORIGINS: 'https://ehr.healthidentitydirectory.com', AUTH_MODE: 'local',
      AUTH_SIGNING_SECRET: '01234567890123456789012345678901',
      AUTH_LOGIN_PEPPER: 'abcdefghijklmnopqrstuvwxyz123456',
    }, value === undefined ? {} : { STAFF_FACILITY_SELECTION_MODE: value });
    resetEnvironmentForTests();
    const environment: Record<string, unknown> = getEnvironment();
    return environment.STAFF_FACILITY_SELECTION_MODE;
  }

  it('is off (today\'s behaviour) when unset or empty, so an image can ship before 0129', () => {
    expect(mode(undefined)).toBe('off');
    expect(mode('')).toBe('off');
    expect(mode('  ')).toBe('off');
  });

  it('accepts off, keep and ask', () => {
    for (const value of ['off', 'keep', 'ask']) expect(mode(value)).toBe(value);
  });

  it('refuses any other value at boot, naming the setting', () => {
    for (const value of ['on', 'true', 'false', 'KEEP', ' keep', 'default', 'selected', 'keep,ask']) {
      expect(() => mode(value)).toThrow(/STAFF_FACILITY_SELECTION_MODE: /);
    }
  });
});
