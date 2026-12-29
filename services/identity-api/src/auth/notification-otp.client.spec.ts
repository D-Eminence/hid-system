import { Logger } from '@nestjs/common';
import * as telemetry from '@hid/server-telemetry';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { resetEnvironmentForTests } from '../config/environment';
import type { IntegrationRuntimeService } from '../integrations/integration-runtime.service';
import { NotificationOtpClient } from './notification-otp.client';

const originalEnvironment = { ...process.env };
const originalFetch = global.fetch;

describe('NotificationOtpClient signup delivery', () => {
  beforeEach(() => {
    Object.assign(process.env, {
      NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid',
      CORS_ORIGINS: 'https://www.healthidentitydirectory.com', AUTH_MODE: 'local',
      AUTH_SIGNING_SECRET: '01234567890123456789012345678901',
      AUTH_LOGIN_PEPPER: 'abcdefghijklmnopqrstuvwxyz123456',
      NOTIFICATION_API_URL: 'http://127.0.0.1:3007',
      NOTIFICATION_SERVICE_IDENTITY_MODE: 'local-secret',
      NOTIFICATION_IDENTITY_INTERNAL_SERVICE_TOKEN: 'test-service-token-with-32-characters',
    });
    resetEnvironmentForTests();
  });

  afterEach(() => {
    global.fetch = originalFetch;
    for (const key of Object.keys(process.env)) if (!(key in originalEnvironment)) delete process.env[key];
    Object.assign(process.env, originalEnvironment);
    resetEnvironmentForTests();
  });

  it('sends signup OTP through the SMS delivery plan and stable challenge idempotency key', async () => {
    const plan = { primary: { provider: 'test_sms' }, fallback: null };
    const integrations = { deliveryPlan: jest.fn().mockResolvedValue(plan) };
    global.fetch = jest.fn().mockResolvedValue(new Response(JSON.stringify({
      outcome: 'accepted', primary: { provider: 'test_sms' },
    }), { status: 200 }));
    const client = new NotificationOtpClient(integrations as unknown as IntegrationRuntimeService);
    const result = await client.deliver({ challengeId: 'challenge-7', recipient: '+2348012345678',
      code: '012345', purpose: 'SIGNUP_VERIFY', channel: 'sms', correlationId: 'request-7' });

    expect(integrations.deliveryPlan).toHaveBeenCalledWith('sms');
    expect(result).toEqual({ outcome: 'accepted', provider: 'test_sms' });
    const [url, init] = (global.fetch as jest.Mock).mock.calls[0] as [string, RequestInit];
    expect(url).toBe('http://127.0.0.1:3007/api/v1/notifications/otp');
    expect(init.headers).toEqual(expect.objectContaining({
      'idempotency-key': 'otp:challenge-7', 'x-correlation-id': 'request-7',
      'x-hid-service-token': 'test-service-token-with-32-characters',
    }));
    expect(JSON.parse(String(init.body))).toEqual({ channel: 'sms', recipient: '+2348012345678',
      code: '012345', purpose: 'SIGNUP_VERIFY', plan });
  });

  it('fails closed when the chosen channel has no runtime delivery plan', async () => {
    const integrations = { deliveryPlan: jest.fn().mockRejectedValue(new Error('no SMS plan')) };
    global.fetch = jest.fn();
    const client = new NotificationOtpClient(integrations as unknown as IntegrationRuntimeService);
    await expect(client.deliver({ challengeId: 'challenge-7', recipient: '+2348012345678',
      code: '012345', purpose: 'SIGNUP_VERIFY', channel: 'sms', correlationId: 'request-7' }))
      .resolves.toEqual({ outcome: 'definitive_failure' });
    expect(global.fetch).not.toHaveBeenCalled();
  });

  it('retains email as the default channel for account recovery', async () => {
    const integrations = { deliveryPlan: jest.fn().mockResolvedValue({ primary: { provider: 'ses' } }) };
    global.fetch = jest.fn().mockResolvedValue(new Response(JSON.stringify({ outcome: 'accepted' }), { status: 200 }));
    const client = new NotificationOtpClient(integrations as unknown as IntegrationRuntimeService);
    await client.deliver({ challengeId: 'challenge-8', recipient: 'patient@example.test', code: '012345',
      purpose: 'PASSWORD_RESET', correlationId: 'request-8' });
    expect(integrations.deliveryPlan).toHaveBeenCalledWith('email');
    expect(JSON.parse(String((global.fetch as jest.Mock).mock.calls[0][1].body)).channel).toBe('email');
  });

  const invitation = { sendId: 'e0000000-0000-4000-8000-000000000001', invitationId: '3f2a9c1b-7d4e-4a5b-8c6d-0e1f2a3b4c5d',
    recipient: 'bola.adeyemi@example.test', facilityName: 'Synthetic Laboratory Ltd', roleCode: 'cashier',
    token: 'Ab3_-Zx9Qw8Er7Ty6Ui5Op4As3Df2Gh1Jk0LzXcVbNm', code: '482913', expiresAt: new Date('2026-11-01T13:35:00.000Z'),
    correlationId: 'request-10' };

  // A cashier's or billing officer's site (0157): sent only when given, so
  // every other invitation's body is exactly as before.
  it('sends a staff invitation\'s site only when given', async () => {
    const plan = { capability: 'email', primary: 'ses' };
    const integrations = { deliveryPlan: jest.fn().mockResolvedValue(plan) };
    global.fetch = jest.fn().mockImplementation(async () =>
      new Response(JSON.stringify({ outcome: 'accepted', primary: { provider: 'ses' } }), { status: 202 }));
    const client = new NotificationOtpClient(integrations as unknown as IntegrationRuntimeService);
    await expect(client.deliverStaffInvitation({ ...invitation, site: 'lab' })).resolves.toEqual({ outcome: 'accepted',
      provider: 'ses' });
    await client.deliverStaffInvitation({ ...invitation, roleCode: 'doctor' });
    const [[url, first], [, second]] = (global.fetch as jest.Mock).mock.calls as [[string, RequestInit], [string, RequestInit]];
    expect(url).toBe('http://127.0.0.1:3007/api/v1/notifications/staff-invitation');
    const fixed = { channel: 'email', recipient: 'bola.adeyemi@example.test', facilityName: 'Synthetic Laboratory Ltd',
      invitationId: invitation.invitationId, token: invitation.token, code: '482913', expiresAt: '2026-11-01T13:35:00.000Z',
      plan };
    expect(JSON.parse(String(first.body))).toEqual({ ...fixed, roleCode: 'cashier', site: 'lab' });
    expect(JSON.parse(String(second.body))).toEqual({ ...fixed, roleCode: 'doctor' });
  });

  const alert = {
    notificationId: 'c0000000-0000-4000-8000-000000000001', channel: 'email' as const, recipient: 'chidi@example.test',
    patientFullName: 'Amina Okafor', patientHidSuffix: 'EF23', clinicianName: 'Dr Bola Adeyemi',
    facilityName: 'Lagos General', facilityPhone: '+2348030000000', occurredAt: new Date('2026-10-23T13:35:00.000Z'),
    correlationId: 'request-9',
  };

  it('sends the emergency-contact alert fields with a stable notification idempotency key', async () => {
    const plan = { capability: 'email', primary: 'brevo', fallback: null, configuration: {} };
    const integrations = { deliveryPlan: jest.fn().mockResolvedValue(plan) };
    global.fetch = jest.fn().mockResolvedValue(new Response(JSON.stringify({
      outcome: 'accepted', primary: { provider: 'brevo' },
    }), { status: 202 }));
    const client = new NotificationOtpClient(integrations as unknown as IntegrationRuntimeService);
    await expect(client.deliverEmergencyContactAlert(alert)).resolves.toEqual({ outcome: 'accepted', provider: 'brevo' });
    expect(integrations.deliveryPlan).toHaveBeenCalledWith('email');
    const [url, init] = (global.fetch as jest.Mock).mock.calls[0] as [string, RequestInit];
    expect(url).toBe('http://127.0.0.1:3007/api/v1/notifications/emergency-contact-alert');
    expect(init.headers).toEqual(expect.objectContaining({
      'idempotency-key': 'emergency-contact:c0000000-0000-4000-8000-000000000001', 'x-correlation-id': 'request-9',
      'x-hid-service-token': 'test-service-token-with-32-characters',
    }));
    // No reason field and no full Health ID: the body has no free-text slot.
    expect(JSON.parse(String(init.body))).toEqual({ channel: 'email', recipient: 'chidi@example.test',
      patientFullName: 'Amina Okafor', patientHidSuffix: 'EF23', clinicianName: 'Dr Bola Adeyemi',
      facilityName: 'Lagos General', facilityPhone: '+2348030000000', occurredAt: '2026-10-23T13:35:00.000Z', plan });
  });

  it('sends null for a missing clinician, facility and facility phone', async () => {
    const integrations = { deliveryPlan: jest.fn().mockResolvedValue({ primary: 'brevo' }) };
    global.fetch = jest.fn().mockResolvedValue(new Response(JSON.stringify({ outcome: 'accepted' }), { status: 202 }));
    const client = new NotificationOtpClient(integrations as unknown as IntegrationRuntimeService);
    await client.deliverEmergencyContactAlert({ ...alert, clinicianName: null, facilityName: null, facilityPhone: null });
    expect(JSON.parse(String((global.fetch as jest.Mock).mock.calls[0][1].body))).toMatchObject({
      clinicianName: null, facilityName: null, facilityPhone: null });
  });

  it('treats a missing delivery plan for an alert as retryable, not as sent', async () => {
    const integrations = { deliveryPlan: jest.fn().mockRejectedValue(new Error('no plan')) };
    global.fetch = jest.fn();
    const client = new NotificationOtpClient(integrations as unknown as IntegrationRuntimeService);
    await expect(client.deliverEmergencyContactAlert({ ...alert, notificationId: 'c0000000-0000-4000-8000-000000000002' }))
      .resolves.toEqual({ outcome: 'unknown', safeCode: 'delivery_policy_unavailable' });
    expect(global.fetch).not.toHaveBeenCalled();
  });

  it.each([
    [503, 'unknown'], [502, 'unknown'], [500, 'unknown'], [429, 'unknown'], [408, 'unknown'], [401, 'unknown'],
    [403, 'definitive_failure'], [400, 'definitive_failure'], [404, 'definitive_failure'],
  ] as const)('maps an alert answered %i to %s with a safe code', async (status, outcome) => {
    const integrations = { deliveryPlan: jest.fn().mockResolvedValue({ primary: 'brevo' }) };
    global.fetch = jest.fn().mockResolvedValue(new Response(JSON.stringify({ code: 'ANY' }), { status }));
    const client = new NotificationOtpClient(integrations as unknown as IntegrationRuntimeService);
    await expect(client.deliverEmergencyContactAlert(alert)).resolves.toEqual({ outcome, safeCode: `http_${status}` });
  });

  // notification-api also answers 401 when it cannot fetch its verification keys.
  it('retries an alert answered 401, but not a code answered 401 nor an alert answered 403', async () => {
    const integrations = { deliveryPlan: jest.fn().mockResolvedValue({ primary: 'brevo' }) };
    const answer = (status: number) => async () => new Response(JSON.stringify({ code: 'ANY' }), { status });
    global.fetch = jest.fn().mockImplementation(answer(401));
    const client = new NotificationOtpClient(integrations as unknown as IntegrationRuntimeService);
    await expect(client.deliverEmergencyContactAlert(alert)).resolves.toEqual({ outcome: 'unknown', safeCode: 'http_401' });
    for (const purpose of ['SIGNUP_VERIFY', 'PASSWORD_RESET', 'EMERGENCY_CONTACT_VERIFY'] as const) {
      await expect(client.deliver({ challengeId: 'challenge-401', recipient: 'ada@example.test', code: '012345',
        purpose, channel: 'email', correlationId: 'request-401' }))
        .resolves.toEqual({ outcome: 'definitive_failure', safeCode: 'http_401' });
    }
    (global.fetch as jest.Mock).mockImplementation(answer(403));
    await expect(client.deliverEmergencyContactAlert(alert))
      .resolves.toEqual({ outcome: 'definitive_failure', safeCode: 'http_403' });
    expect((global.fetch as jest.Mock).mock.calls.map(([url]) => String(url).split('/').at(-1)))
      .toEqual(['emergency-contact-alert', 'otp', 'otp', 'otp', 'emergency-contact-alert']);
  });

  it('keeps a transport failure retryable', async () => {
    const integrations = { deliveryPlan: jest.fn().mockResolvedValue({ primary: 'brevo' }) };
    global.fetch = jest.fn().mockRejectedValue(new Error('timeout'));
    const client = new NotificationOtpClient(integrations as unknown as IntegrationRuntimeService);
    await expect(client.deliverEmergencyContactAlert(alert)).resolves.toEqual({ outcome: 'unknown', safeCode: 'transport_error' });
  });

  it('waits up to the alert timeout (12 s by default) for an alert and 5 s for a code', async () => {
    const timeout = jest.spyOn(AbortSignal, 'timeout');
    try {
      const integrations = { deliveryPlan: jest.fn().mockResolvedValue({ primary: 'brevo' }) };
      global.fetch = jest.fn().mockImplementation(async () => new Response(JSON.stringify({ outcome: 'accepted' }), { status: 202 }));
      const client = new NotificationOtpClient(integrations as unknown as IntegrationRuntimeService);
      await client.deliverEmergencyContactAlert(alert);
      await client.deliver({ challengeId: 'challenge-9', recipient: 'ada@example.test', code: '012345',
        purpose: 'EMERGENCY_CONTACT_VERIFY', channel: 'email', correlationId: 'request-9' });
      expect(timeout.mock.calls.map(([ms]) => ms)).toEqual([12_000, 5_000]);
      process.env.EMERGENCY_CONTACT_ALERT_TIMEOUT_MS = '20000'; resetEnvironmentForTests();
      await new NotificationOtpClient(integrations as unknown as IntegrationRuntimeService).deliverEmergencyContactAlert(alert);
      expect(timeout.mock.calls.at(-1)?.[0]).toBe(20_000);
    } finally {
      timeout.mockRestore();
    }
  });

  it('sends an emergency-contact verification code through the OTP route', async () => {
    const integrations = { deliveryPlan: jest.fn().mockResolvedValue({ primary: 'brevo' }) };
    global.fetch = jest.fn().mockResolvedValue(new Response(JSON.stringify({ outcome: 'accepted' }), { status: 200 }));
    const client = new NotificationOtpClient(integrations as unknown as IntegrationRuntimeService);
    await client.deliver({ challengeId: 'challenge-10', recipient: 'ada@example.test', code: '012345',
      purpose: 'EMERGENCY_CONTACT_VERIFY', channel: 'email', correlationId: 'request-10' });
    const [url, init] = (global.fetch as jest.Mock).mock.calls[0] as [string, RequestInit];
    expect(url).toBe('http://127.0.0.1:3007/api/v1/notifications/otp');
    expect(JSON.parse(String(init.body))).toMatchObject({ purpose: 'EMERGENCY_CONTACT_VERIFY', channel: 'email' });
  });
});

describe('NotificationOtpClient workload token in JWT mode', () => {
  let directory: string;
  let warn: jest.SpyInstance;
  const otp = { challengeId: 'challenge-11', recipient: '+2348012345678', code: '654321',
    purpose: 'SIGNUP_VERIFY' as const, channel: 'sms' as const, correlationId: 'request-11' };
  const alert = { notificationId: 'c0000000-0000-4000-8000-000000000011', channel: 'email' as const,
    recipient: 'chidi@example.test', patientFullName: 'Amina Okafor', patientHidSuffix: 'EF23',
    clinicianName: 'Dr Bola Adeyemi', facilityName: 'Lagos General', facilityPhone: null,
    occurredAt: new Date('2026-10-08T09:15:00.000Z'), correlationId: 'request-12' };
  const integrations = { deliveryPlan: jest.fn().mockResolvedValue({ primary: { provider: 'test_sms' } }) };
  const client = () => new NotificationOtpClient(integrations as unknown as IntegrationRuntimeService);

  beforeEach(async () => {
    directory = await mkdtemp(join(tmpdir(), 'hid-notification-token-'));
    Object.assign(process.env, {
      NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid',
      CORS_ORIGINS: 'https://www.healthidentitydirectory.com', AUTH_MODE: 'local',
      AUTH_SIGNING_SECRET: '01234567890123456789012345678901',
      AUTH_LOGIN_PEPPER: 'abcdefghijklmnopqrstuvwxyz123456',
      NOTIFICATION_API_URL: 'http://127.0.0.1:3007',
      NOTIFICATION_SERVICE_IDENTITY_MODE: 'jwt',
      NOTIFICATION_IDENTITY_WORKLOAD_TOKEN_FILE: join(directory, 'notification.jwt'),
    });
    delete process.env.NOTIFICATION_IDENTITY_INTERNAL_SERVICE_TOKEN;
    resetEnvironmentForTests();
    warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    global.fetch = jest.fn().mockResolvedValue(new Response(JSON.stringify({
      outcome: 'accepted', primary: { provider: 'test_sms' } }), { status: 200 }));
  });

  afterEach(async () => {
    warn.mockRestore();
    global.fetch = originalFetch;
    for (const key of Object.keys(process.env)) if (!(key in originalEnvironment)) delete process.env[key];
    Object.assign(process.env, originalEnvironment);
    resetEnvironmentForTests();
    await rm(directory, { recursive: true, force: true });
  });

  it('sends the token file as the workload bearer credential', async () => {
    await writeFile(join(directory, 'notification.jwt'), 'header.payload.signature-from-the-agent\n');
    await expect(client().deliver(otp)).resolves.toEqual({ outcome: 'accepted', provider: 'test_sms' });
    const [, init] = (global.fetch as jest.Mock).mock.calls[0] as [string, RequestInit];
    expect(init.headers).toEqual(expect.objectContaining({
      'x-hid-service-authorization': 'Bearer header.payload.signature-from-the-agent' }));
    expect(warn).not.toHaveBeenCalled();
  });

  it('sends no code without a token file, and logs and counts each refusal without personal data', async () => {
    const notification = client();
    await expect(notification.deliver(otp))
      .resolves.toEqual({ outcome: 'definitive_failure', safeCode: 'workload_token_unavailable' });
    await expect(notification.deliver({ ...otp, challengeId: 'challenge-12' }))
      .resolves.toEqual({ outcome: 'definitive_failure', safeCode: 'workload_token_unavailable' });
    expect(global.fetch).not.toHaveBeenCalled();
    expect(notification.workloadTokenUnavailableCount).toBe(2);
    expect(warn).toHaveBeenCalledTimes(2);
    const lines = warn.mock.calls.map(([message]) => String(message));
    expect(lines[1]).toContain('notification_workload_token_unavailable');
    expect(lines[1]).toContain('reason=missing');
    expect(lines[1]).toContain('count=2');
    for (const line of lines) {
      for (const secret of [otp.recipient, otp.code, otp.challengeId, directory]) expect(line).not.toContain(secret);
    }
  });

  it('logs a missing or expired agent token as NOTIFICATION_WORKLOAD_TOKEN_UNAVAILABLE, by its code only', async () => {
    const report = jest.spyOn(telemetry, 'reportAbnormality').mockImplementation(() => undefined);
    try {
      await client().deliver(otp);
      expect(report.mock.calls).toEqual([['NOTIFICATION_WORKLOAD_TOKEN_UNAVAILABLE']]);
      await writeFile(join(directory, 'notification.jwt'), 'header.payload.signature-from-the-agent\n');
      await client().deliver(otp);
      expect(report).toHaveBeenCalledTimes(1);
    } finally {
      report.mockRestore();
    }
  });

  it('refuses an empty or malformed token file the same way', async () => {
    await writeFile(join(directory, 'notification.jwt'), 'two words');
    const notification = client();
    await expect(notification.deliver(otp))
      .resolves.toEqual({ outcome: 'definitive_failure', safeCode: 'workload_token_unavailable' });
    expect(global.fetch).not.toHaveBeenCalled();
    expect(notification.workloadTokenUnavailableCount).toBe(1);
    expect(String(warn.mock.calls[0]?.[0])).toContain('reason=invalid');
  });

  const workloadToken = (exp: number) => [{ alg: 'ES256', typ: 'JWT', kid: 'synthetic-key' },
    { sub: 'hid:staging:identity-api', aud: 'hid-notification-api', iat: exp - 300, exp }]
    .map((part) => Buffer.from(JSON.stringify(part)).toString('base64url')).join('.') + '.synthetic-signature';

  it('treats an expired token file as unavailable: a code is not sent and an alert stays retryable', async () => {
    await writeFile(join(directory, 'notification.jwt'), `${workloadToken(Math.floor(Date.now() / 1000) - 1)}\n`);
    const notification = client();
    await expect(notification.deliver(otp))
      .resolves.toEqual({ outcome: 'definitive_failure', safeCode: 'workload_token_unavailable' });
    await expect(notification.deliverEmergencyContactAlert(alert))
      .resolves.toEqual({ outcome: 'unknown', safeCode: 'workload_token_unavailable' });
    expect(global.fetch).not.toHaveBeenCalled();
    expect(notification.workloadTokenUnavailableCount).toBe(2);
    const lines = warn.mock.calls.map(([message]) => String(message));
    expect(lines[1]).toContain('reason=expired');
  });

  it('sends a token whose expiry has not passed', async () => {
    const token = workloadToken(Math.floor(Date.now() / 1000) + 120);
    await writeFile(join(directory, 'notification.jwt'), token);
    await expect(client().deliver(otp)).resolves.toEqual({ outcome: 'accepted', provider: 'test_sms' });
    const [, init] = (global.fetch as jest.Mock).mock.calls[0] as [string, RequestInit];
    expect(init.headers).toEqual(expect.objectContaining({ 'x-hid-service-authorization': `Bearer ${token}` }));
    expect(warn).not.toHaveBeenCalled();
  });

  it('keeps an emergency-contact alert retryable while the token is missing, and logs no alert field', async () => {
    const notification = client();
    await expect(notification.deliverEmergencyContactAlert(alert))
      .resolves.toEqual({ outcome: 'unknown', safeCode: 'workload_token_unavailable' });
    expect(global.fetch).not.toHaveBeenCalled();
    expect(notification.workloadTokenUnavailableCount).toBe(1);
    for (const secret of [alert.recipient, alert.patientFullName, alert.patientHidSuffix, alert.notificationId]) {
      expect(String(warn.mock.calls[0]?.[0])).not.toContain(secret);
    }
  });
});

// Facility staff invitations (P4b, SPEC 4.6 and 6.2).
describe('NotificationOtpClient staff invitation delivery', () => {
  const invitation = {
    sendId: 'e0000000-0000-4000-8000-000000000001', invitationId: '3f2a9c1b-7d4e-4a5b-8c6d-0e1f2a3b4c5d',
    recipient: 'invitee@example.test', facilityName: 'Synthetic Clinic Ltd', roleCode: 'nurse',
    token: 'A'.repeat(43), code: '048213', expiresAt: new Date('2026-11-01T13:35:00.000Z'), correlationId: 'request-21',
  };
  const plan = { capability: 'email', primary: 'ses', fallback: 'brevo', configuration: {} };
  let directory: string;
  let warn: jest.SpyInstance;

  beforeEach(async () => {
    directory = await mkdtemp(join(tmpdir(), 'hid-notification-token-'));
    Object.assign(process.env, {
      NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid',
      CORS_ORIGINS: 'https://www.healthidentitydirectory.com', AUTH_MODE: 'local',
      AUTH_SIGNING_SECRET: '01234567890123456789012345678901',
      AUTH_LOGIN_PEPPER: 'abcdefghijklmnopqrstuvwxyz123456',
      NOTIFICATION_API_URL: 'http://127.0.0.1:3007',
      NOTIFICATION_SERVICE_IDENTITY_MODE: 'local-secret',
      NOTIFICATION_IDENTITY_INTERNAL_SERVICE_TOKEN: 'test-service-token-with-32-characters',
    });
    resetEnvironmentForTests();
    warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
  });

  afterEach(async () => {
    warn.mockRestore();
    global.fetch = originalFetch;
    for (const key of Object.keys(process.env)) if (!(key in originalEnvironment)) delete process.env[key];
    Object.assign(process.env, originalEnvironment);
    resetEnvironmentForTests();
    await rm(directory, { recursive: true, force: true });
  });

  const client = (deliveryPlan: jest.Mock = jest.fn().mockResolvedValue(plan)) =>
    new NotificationOtpClient({ deliveryPlan } as unknown as IntegrationRuntimeService);

  it('posts the fixed fields, keyed by the send, to the staff-invitation route, with the email plan', async () => {
    const deliveryPlan = jest.fn().mockResolvedValue(plan);
    global.fetch = jest.fn().mockResolvedValue(new Response(JSON.stringify({ outcome: 'accepted',
      primary: { provider: 'ses' } }), { status: 202 }));
    await expect(client(deliveryPlan).deliverStaffInvitation(invitation)).resolves.toEqual({ outcome: 'accepted',
      provider: 'ses' });
    expect(deliveryPlan).toHaveBeenCalledWith('email');
    const [url, init] = (global.fetch as jest.Mock).mock.calls[0] as [string, RequestInit];
    expect(url).toBe('http://127.0.0.1:3007/api/v1/notifications/staff-invitation');
    expect(init.headers).toEqual(expect.objectContaining({ 'idempotency-key': `staff-invitation:${invitation.sendId}`,
      'x-correlation-id': 'request-21', 'x-hid-internal-caller': 'identity-api' }));
    // No person's name, no free text: exactly these keys.
    expect(JSON.parse(String(init.body))).toEqual({ channel: 'email', recipient: 'invitee@example.test',
      facilityName: 'Synthetic Clinic Ltd', roleCode: 'nurse', invitationId: invitation.invitationId,
      token: 'A'.repeat(43), code: '048213', expiresAt: '2026-11-01T13:35:00.000Z', plan });
    const timeout = jest.spyOn(AbortSignal, 'timeout');
    await client().deliverStaffInvitation(invitation);
    expect(timeout).toHaveBeenLastCalledWith(5_000);
    timeout.mockRestore();
  });

  it('sends testGroup for a test group\'s helper only when true, and no outreach invitation without a true or false', async () => {
    const sent = async (input: Parameters<NotificationOtpClient['deliverStaffInvitation']>[0]) => {
      global.fetch = jest.fn().mockResolvedValue(new Response(JSON.stringify({ outcome: 'accepted' }), { status: 202 }));
      const result = await client().deliverStaffInvitation(input);
      const [call] = (global.fetch as jest.Mock).mock.calls as [string, RequestInit][];
      return { result, body: call ? JSON.parse(String(call[1].body)) as Record<string, unknown> : null };
    };
    const helper = { ...invitation, roleCode: 'outreach_volunteer' };
    expect((await sent({ ...helper, testGroup: true })).body).toMatchObject({ roleCode: 'outreach_volunteer', testGroup: true });
    // A real group's request is as it was before QA item B3, so an older notification-api accepts it.
    expect((await sent({ ...helper, testGroup: false })).body).not.toHaveProperty('testGroup');
    for (const undecided of [{}, { testGroup: null }, { testGroup: 'true' }]) {
      expect(await sent({ ...helper, ...undecided } as typeof helper)).toEqual({ body: null,
        result: { outcome: 'definitive_failure', safeCode: 'test_group_undecided' } });
    }
    expect((await sent(invitation)).body).not.toHaveProperty('testGroup');
  });

  it('sends a test group\'s Health ID code with testGroup, a real group\'s without, and none without a true or false', async () => {
    const code = { challengeId: 'e0000000-0000-4000-8000-000000000002', recipient: 'ada@example.test', code: '482913',
      groupName: 'Lagos Health Walk', expiresInMinutes: 10, correlationId: 'request-22' };
    const sent = async (testGroup: unknown) => {
      global.fetch = jest.fn().mockResolvedValue(new Response(JSON.stringify({ outcome: 'accepted' }), { status: 202 }));
      const result = await client().deliverOutreachHealthIdCode({ ...code, testGroup: testGroup as boolean });
      const [call] = (global.fetch as jest.Mock).mock.calls as [string, RequestInit][];
      return { outcome: result.outcome, safeCode: result.safeCode, url: call?.[0],
        body: call ? JSON.parse(String(call[1].body)) as Record<string, unknown> : null };
    };
    const real = { channel: 'email', recipient: 'ada@example.test', code: '482913', purpose: 'OUTREACH_HEALTH_ID_VERIFY',
      groupName: 'Lagos Health Walk', expiresInMinutes: 10, plan };
    expect(await sent(false)).toMatchObject({ outcome: 'accepted', body: real });
    expect((await sent(false)).body).not.toHaveProperty('testGroup');
    expect((await sent(true)).body).toEqual({ ...real, testGroup: true });
    for (const undecided of [undefined, null, 'true']) {
      expect(await sent(undecided)).toEqual({ outcome: 'definitive_failure', safeCode: 'test_group_undecided',
        url: undefined, body: null });
    }
  });

  it('omits the facility name when Identity left it out', async () => {
    global.fetch = jest.fn().mockResolvedValue(new Response(JSON.stringify({ outcome: 'accepted' }), { status: 202 }));
    const { facilityName: _name, ...withoutName } = invitation;
    await client().deliverStaffInvitation(withoutName);
    expect(JSON.parse(String((global.fetch as jest.Mock).mock.calls[0][1].body))).not.toHaveProperty('facilityName');
  });

  it('answers no delivery plan as definitive_failure and sends nothing', async () => {
    global.fetch = jest.fn();
    await expect(client(jest.fn().mockRejectedValue(new Error('no plan'))).deliverStaffInvitation(invitation))
      .resolves.toMatchObject({ outcome: 'definitive_failure' });
    expect(global.fetch).not.toHaveBeenCalled();
  });

  it.each([
    [404, 'definitive_failure'], [400, 'definitive_failure'], [403, 'definitive_failure'], [401, 'unknown'],
    [429, 'unknown'], [500, 'unknown'], [503, 'unknown'],
  ])('maps an HTTP %i (404: a notification-api without the route) to %s', async (status, outcome) => {
    global.fetch = jest.fn().mockResolvedValue(new Response('{}', { status }));
    await expect(client().deliverStaffInvitation(invitation)).resolves.toMatchObject({ outcome,
      safeCode: `http_${status}` });
  });

  it('keeps a transport failure unknown', async () => {
    global.fetch = jest.fn().mockRejectedValue(new Error('socket hang up'));
    await expect(client().deliverStaffInvitation(invitation)).resolves.toEqual({ outcome: 'unknown',
      safeCode: 'transport_error' });
  });

  it('answers a missing workload token unknown (the invitation stays resendable), logging no field', async () => {
    Object.assign(process.env, { NOTIFICATION_SERVICE_IDENTITY_MODE: 'jwt',
      NOTIFICATION_IDENTITY_WORKLOAD_TOKEN_FILE: join(directory, 'notification.jwt') });
    delete process.env.NOTIFICATION_IDENTITY_INTERNAL_SERVICE_TOKEN;
    resetEnvironmentForTests();
    global.fetch = jest.fn();
    await expect(client().deliverStaffInvitation(invitation)).resolves.toEqual({ outcome: 'unknown',
      safeCode: 'workload_token_unavailable' });
    expect(global.fetch).not.toHaveBeenCalled();
    const line = String(warn.mock.calls[0]?.[0]);
    for (const secret of [invitation.recipient, invitation.token, invitation.code, invitation.invitationId,
      invitation.sendId, 'Synthetic Clinic']) {
      expect(line).not.toContain(secret);
    }
  });
});

describe('NotificationOtpClient patient emails (owner decision of 2026-10-28)', () => {
  const plan = { capability: 'email', primary: 'ses', fallback: 'brevo', configuration: {} };
  const accepted = () => new Response(JSON.stringify({ outcome: 'accepted', primary: { provider: 'ses' } }), { status: 202 });

  beforeEach(() => {
    Object.assign(process.env, {
      NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid',
      CORS_ORIGINS: 'https://www.healthidentitydirectory.com', AUTH_MODE: 'local',
      AUTH_SIGNING_SECRET: '01234567890123456789012345678901',
      AUTH_LOGIN_PEPPER: 'abcdefghijklmnopqrstuvwxyz123456',
      NOTIFICATION_API_URL: 'http://127.0.0.1:3007',
      NOTIFICATION_SERVICE_IDENTITY_MODE: 'local-secret',
      NOTIFICATION_IDENTITY_INTERNAL_SERVICE_TOKEN: 'test-service-token-with-32-characters',
    });
    resetEnvironmentForTests();
  });

  afterEach(() => {
    global.fetch = originalFetch;
    for (const key of Object.keys(process.env)) if (!(key in originalEnvironment)) delete process.env[key];
    Object.assign(process.env, originalEnvironment);
    resetEnvironmentForTests();
  });

  function client() {
    const integrations = { deliveryPlan: jest.fn().mockResolvedValue(plan) };
    return { integrations, client: new NotificationOtpClient(integrations as unknown as IntegrationRuntimeService) };
  }
  const calls = () => (global.fetch as jest.Mock).mock.calls.map(([url, init]: [string, RequestInit]) => ({
    route: String(url).split('/api/v1/notifications/')[1],
    key: (init.headers as Record<string, string>)['idempotency-key'],
    body: JSON.parse(String(init.body)) as Record<string, unknown>,
  }));

  it('posts the welcome email to patient-welcome, keyed by the patient, with the email plan', async () => {
    global.fetch = jest.fn().mockResolvedValue(accepted());
    const { client: notification, integrations } = client();
    await expect(notification.deliverPatientWelcome({ patientId: 'patient-7', recipient: 'ada@example.test',
      firstName: 'Ada', healthId: 'HID-ABC234', correlationId: 'request-11' }))
      .resolves.toEqual({ outcome: 'accepted', provider: 'ses' });
    expect(integrations.deliveryPlan).toHaveBeenCalledWith('email');
    expect(calls()).toEqual([{ route: 'patient-welcome', key: 'patient-welcome:patient-7',
      body: { channel: 'email', recipient: 'ada@example.test', firstName: 'Ada', healthId: 'HID-ABC234', plan } }]);
  });

  it('posts the named reset code to password-reset-code under the challenge\'s OTP key', async () => {
    global.fetch = jest.fn().mockResolvedValue(accepted());
    const { client: notification } = client();
    await expect(notification.deliverPasswordResetCode({ challengeId: 'challenge-12', recipient: 'ada@example.test',
      code: '012345', firstName: 'Ada', healthId: 'HID-ABC234', expiresInMinutes: 5, correlationId: 'request-12' }))
      .resolves.toEqual({ outcome: 'accepted', provider: 'ses' });
    expect(calls()).toEqual([{ route: 'password-reset-code', key: 'otp:challenge-12',
      body: { channel: 'email', recipient: 'ada@example.test', code: '012345', firstName: 'Ada',
        healthId: 'HID-ABC234', expiresInMinutes: 5, plan } }]);
  });

  it('falls back once to the generic OTP route, under the same key, when an older notification-api answers 404', async () => {
    global.fetch = jest.fn().mockResolvedValueOnce(new Response('{}', { status: 404 })).mockResolvedValueOnce(accepted());
    const { client: notification } = client();
    await expect(notification.deliverPasswordResetCode({ challengeId: 'challenge-13', recipient: 'ada@example.test',
      code: '012345', healthId: 'HID-ABC234', expiresInMinutes: 5, correlationId: 'request-13' }))
      .resolves.toEqual({ outcome: 'accepted', provider: 'ses' });
    expect(calls()).toEqual([
      { route: 'password-reset-code', key: 'otp:challenge-13', body: expect.objectContaining({ healthId: 'HID-ABC234' }) },
      { route: 'otp', key: 'otp:challenge-13',
        body: { channel: 'email', recipient: 'ada@example.test', code: '012345', purpose: 'PASSWORD_RESET', plan } },
    ]);
  });

  it.each([[500, 'unknown'], [503, 'unknown'], [400, 'definitive_failure'], [401, 'definitive_failure']] as const)(
    'never sends the code twice after a %s from the new route', async (status, outcome) => {
      global.fetch = jest.fn().mockResolvedValue(new Response('{}', { status }));
      const { client: notification } = client();
      await expect(notification.deliverPasswordResetCode({ challengeId: 'challenge-14', recipient: 'ada@example.test',
        code: '012345', healthId: 'HID-ABC234', expiresInMinutes: 5, correlationId: 'request-14' }))
        .resolves.toEqual({ outcome, safeCode: `http_${status}` });
      expect(global.fetch).toHaveBeenCalledTimes(1);
    });

  it('never sends the code twice after a transport failure', async () => {
    global.fetch = jest.fn().mockRejectedValue(new Error('timeout'));
    const { client: notification } = client();
    await expect(notification.deliverPasswordResetCode({ challengeId: 'challenge-15', recipient: 'ada@example.test',
      code: '012345', healthId: 'HID-ABC234', expiresInMinutes: 5, correlationId: 'request-15' }))
      .resolves.toEqual({ outcome: 'unknown', safeCode: 'transport_error' });
    expect(global.fetch).toHaveBeenCalledTimes(1);
  });

  it('posts the password-updated email keyed by the reset challenge, with or without a name and Health ID', async () => {
    global.fetch = jest.fn().mockImplementation(async () => accepted());
    const { client: notification } = client();
    await notification.deliverPasswordUpdated({ challengeId: 'challenge-16', recipient: 'ada@example.test',
      firstName: 'Ada', healthId: 'HID-ABC234', correlationId: 'request-16' });
    await notification.deliverPasswordUpdated({ challengeId: 'challenge-17', recipient: 'doctor@example.test',
      correlationId: 'request-17' });
    expect(calls()).toEqual([
      { route: 'password-updated', key: 'password-updated:challenge-16',
        body: { channel: 'email', recipient: 'ada@example.test', firstName: 'Ada', healthId: 'HID-ABC234', plan } },
      { route: 'password-updated', key: 'password-updated:challenge-17',
        body: { channel: 'email', recipient: 'doctor@example.test', plan } },
    ]);
  });

  it('sends nothing without an email delivery plan', async () => {
    global.fetch = jest.fn();
    const integrations = { deliveryPlan: jest.fn().mockRejectedValue(new Error('no plan')) };
    const notification = new NotificationOtpClient(integrations as unknown as IntegrationRuntimeService);
    await expect(notification.deliverPatientWelcome({ patientId: 'p', recipient: 'ada@example.test',
      healthId: 'HID-ABC234', correlationId: 'r' })).resolves.toMatchObject({ outcome: 'definitive_failure' });
    await expect(notification.deliverPasswordResetCode({ challengeId: 'c', recipient: 'ada@example.test', code: '012345',
      healthId: 'HID-ABC234', expiresInMinutes: 5, correlationId: 'r' })).resolves.toMatchObject({ outcome: 'definitive_failure' });
    await expect(notification.deliverPasswordUpdated({ challengeId: 'c', recipient: 'ada@example.test',
      correlationId: 'r' })).resolves.toMatchObject({ outcome: 'definitive_failure' });
    expect(global.fetch).not.toHaveBeenCalled();
  });

  it('without a workload token, a reset code is not delivered (as an OTP) and the other emails are unknown; nothing personal is logged', async () => {
    Object.assign(process.env, { NOTIFICATION_SERVICE_IDENTITY_MODE: 'jwt',
      NOTIFICATION_IDENTITY_WORKLOAD_TOKEN_FILE: '/nonexistent/notification.jwt' });
    delete process.env.NOTIFICATION_IDENTITY_INTERNAL_SERVICE_TOKEN;
    resetEnvironmentForTests();
    global.fetch = jest.fn();
    const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    const { client: notification } = client();
    await expect(notification.deliverPasswordResetCode({ challengeId: 'c', recipient: 'ada@example.test', code: '012345',
      healthId: 'HID-ABC234', expiresInMinutes: 5, correlationId: 'r' })).resolves.toMatchObject({ outcome: 'definitive_failure' });
    await expect(notification.deliverPatientWelcome({ patientId: 'p', recipient: 'ada@example.test',
      healthId: 'HID-ABC234', correlationId: 'r' })).resolves.toMatchObject({ outcome: 'unknown' });
    await expect(notification.deliverPasswordUpdated({ challengeId: 'c', recipient: 'ada@example.test',
      correlationId: 'r' })).resolves.toMatchObject({ outcome: 'unknown' });
    expect(global.fetch).not.toHaveBeenCalled();
    const logged = warn.mock.calls.flat().join('\n');
    for (const secret of ['ada@example.test', 'HID-ABC234', '012345']) expect(logged).not.toContain(secret);
    warn.mockRestore();
  });
});

describe('NotificationOtpClient contact-change emails (0094)', () => {
  const plan = { capability: 'email', primary: 'ses', fallback: 'brevo', configuration: {} };
  const accepted = () => new Response(JSON.stringify({ outcome: 'accepted', primary: { provider: 'ses' } }), { status: 202 });

  beforeEach(() => {
    Object.assign(process.env, {
      NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid',
      CORS_ORIGINS: 'https://www.healthidentitydirectory.com', AUTH_MODE: 'local',
      AUTH_SIGNING_SECRET: '01234567890123456789012345678901',
      AUTH_LOGIN_PEPPER: 'abcdefghijklmnopqrstuvwxyz123456',
      NOTIFICATION_API_URL: 'http://127.0.0.1:3007',
      NOTIFICATION_SERVICE_IDENTITY_MODE: 'local-secret',
      NOTIFICATION_IDENTITY_INTERNAL_SERVICE_TOKEN: 'test-service-token-with-32-characters',
    });
    resetEnvironmentForTests();
  });
  afterEach(() => {
    global.fetch = originalFetch;
    for (const key of Object.keys(process.env)) if (!(key in originalEnvironment)) delete process.env[key];
    Object.assign(process.env, originalEnvironment);
    resetEnvironmentForTests();
  });
  const notification = () => new NotificationOtpClient({ deliveryPlan: jest.fn().mockResolvedValue(plan) } as
    unknown as IntegrationRuntimeService);
  const calls = () => (global.fetch as jest.Mock).mock.calls.map(([url, init]: [string, RequestInit]) => ({
    route: String(url).split('/api/v1/notifications/')[1],
    key: (init.headers as Record<string, string>)['idempotency-key'],
    body: JSON.parse(String(init.body)) as Record<string, unknown>,
  }));

  it('posts the new address\'s code to email-change-code, keyed by the change, and falls back to EMAIL_VERIFY on 404', async () => {
    global.fetch = jest.fn().mockResolvedValue(accepted());
    await expect(notification().deliverEmailChangeCode({ changeId: 'change-1', recipient: 'new@example.test',
      code: '012345', expiresInMinutes: 5, correlationId: 'request-21' }))
      .resolves.toEqual({ outcome: 'accepted', provider: 'ses' });
    // The new address is not yet proved to be the patient's: no name, no Health ID.
    expect(calls()).toEqual([{ route: 'email-change-code', key: 'contact-change:change-1',
      body: { channel: 'email', recipient: 'new@example.test', code: '012345', expiresInMinutes: 5, plan } }]);
    global.fetch = jest.fn().mockResolvedValueOnce(new Response('{}', { status: 404 })).mockResolvedValueOnce(accepted());
    await notification().deliverEmailChangeCode({ changeId: 'change-2', recipient: 'new@example.test', code: '012345',
      expiresInMinutes: 5, correlationId: 'request-22' });
    expect(calls()).toEqual([
      { route: 'email-change-code', key: 'contact-change:change-2', body: expect.objectContaining({ code: '012345' }) },
      { route: 'otp', key: 'contact-change:change-2',
        body: { channel: 'email', recipient: 'new@example.test', code: '012345', purpose: 'EMAIL_VERIFY', plan } },
    ]);
  });

  it('posts the notice to contact-changed with the masked new contact, and never retries another route', async () => {
    global.fetch = jest.fn().mockResolvedValue(new Response('{}', { status: 404 }));
    await expect(notification().deliverContactChanged({ changeId: 'change-3', recipient: 'old@example.test', kind: 'email',
      newContactHint: 'n•••@example.test', firstName: 'Ada', healthId: 'HID-ABC234', correlationId: 'request-23' }))
      .resolves.toEqual({ outcome: 'definitive_failure', safeCode: 'http_404' });
    expect(calls()).toEqual([{ route: 'contact-changed', key: 'contact-changed:change-3',
      body: { channel: 'email', recipient: 'old@example.test', kind: 'email', newContactHint: 'n•••@example.test',
        firstName: 'Ada', healthId: 'HID-ABC234', plan } }]);
  });
});
