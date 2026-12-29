import { type INestApplication, ValidationPipe } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { WorkloadAuthService } from '../auth/workload-auth.service';
import { resetEnvironmentForTests } from '../config/environment';
import type { OtpMessage, OtpProvider, ProviderResult } from '../providers/provider.types';
import { NotificationController } from './notification.controller';
import { NotificationService } from './notification.service';

jest.mock('../auth/workload-auth.service', () => ({ WorkloadAuthService: class WorkloadAuthService {} }));

/**
 * QA item B3 (0221): the two emails a test (sealed QA) outreach group sends to someone outside, as real HTTP requests
 * through the application's own pipe (main.ts), so that the field Identity sends is the field this service reads.
 */
describe('A test group\'s emails over HTTP (testGroup)', () => {
  const original = { ...process.env };
  const sentence = 'This is a test. If you go on, this email address gets a test login for good, '
    + 'and you can\'t use it for a real Health ID later.';
  const invitationId = '3f2a9c1b-7d4e-4a5b-8c6d-0e1f2a3b4c5d';
  const code = { channel: 'email', recipient: 'ada@example.test', code: '482913', purpose: 'OUTREACH_HEALTH_ID_VERIFY',
    expiresInMinutes: 10 };
  const invitation = { channel: 'email', recipient: 'helper@example.test', roleCode: 'outreach_volunteer', invitationId,
    token: 'Ab3_-Zx9Qw8Er7Ty6Ui5Op4As3Df2Gh1Jk0LzXcVbNm', code: '482913', expiresAt: '2026-11-01T13:35:00.000Z' };
  let app: INestApplication;
  let sent: OtpMessage[];

  beforeAll(async () => {
    Object.assign(process.env, { NODE_ENV: 'test', NOTIFICATION_PROVIDER_MODE: 'test', HID_DEPLOYMENT_ENV: 'production' });
    resetEnvironmentForTests();
    const provider: OtpProvider = { name: 'ses', send: async (message) => {
      sent.push(message);
      return { provider: 'ses', outcome: 'accepted' } satisfies ProviderResult;
    } };
    const moduleRef = await Test.createTestingModule({ controllers: [NotificationController], providers: [
      { provide: WorkloadAuthService, useValue: { authenticate: async () => undefined } },
      { provide: NotificationService, useValue: new NotificationService({
        primary: { email: provider, sms: provider, whatsapp: provider }, fallback: provider }) },
    ] }).compile();
    app = moduleRef.createNestApplication({ logger: false });
    app.setGlobalPrefix('api/v1');
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, transform: true }));
    await app.listen(0, '127.0.0.1');
  });
  beforeEach(() => { sent = []; });
  afterAll(async () => {
    await app.close();
    for (const key of Object.keys(process.env)) if (!(key in original)) delete process.env[key];
    Object.assign(process.env, original);
    resetEnvironmentForTests();
  });

  async function post(route: 'otp' | 'staff-invitation', body: Record<string, unknown>): Promise<number> {
    const { port } = app.getHttpServer().address() as { port: number };
    const response = await fetch(`http://127.0.0.1:${port}/api/v1/notifications/${route}`, { method: 'POST',
      headers: { 'content-type': 'application/json', 'idempotency-key': `test-group:${invitationId}` },
      body: JSON.stringify(body) });
    await response.arrayBuffer();
    return response.status;
  }

  it.each([
    ['otp', code, 'Your Health ID code', 'An outreach team is creating a Health ID for you.'],
    ['staff-invitation', invitation, 'Invitation to help an outreach group on Health ID Outreach', 'Hello,'],
  ] as const)('%s: true puts the sentence first and marks the subject; false or no field changes nothing',
    async (route, body, subject, start) => {
      expect(await post(route, { ...body, testGroup: true })).toBe(202);
      expect(await post(route, { ...body, testGroup: false })).toBe(202);
      expect(await post(route, body)).toBe(202);
      expect(sent.map((message) => message.content?.subject)).toEqual([`[Test] ${subject}`, subject, subject]);
      expect(sent[0]!.content!.text).toBe(`${sentence}\n\n${sent[2]!.content!.text}`);
      expect(sent[1]!.content!.text).toBe(sent[2]!.content!.text);
      expect(sent[2]!.content!.text.startsWith(start)).toBe(true);
    });

  it('sends nothing when the field is not true or false, or belongs to another email', async () => {
    for (const testGroup of [null, 'true', 1, {}]) {
      expect(await post('otp', { ...code, testGroup })).toBe(400);
      expect(await post('staff-invitation', { ...invitation, testGroup })).toBe(400);
    }
    const { expiresInMinutes: _minutes, ...generic } = code;
    expect(await post('otp', { ...generic, purpose: 'SIGNUP_VERIFY', testGroup: true })).toBe(400);
    expect(await post('staff-invitation', { ...invitation, roleCode: 'nurse', testGroup: false })).toBe(400);
    expect(sent).toEqual([]);
  });
});
