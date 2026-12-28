import { resetEnvironmentForTests } from '../config/environment';
import type { IntegrationRuntimeService } from '../integrations/integration-runtime.service';
import { NotificationOtpClient } from './notification-otp.client';

const originalEnvironment = { ...process.env };
const originalFetch = global.fetch;
const plan = { primary: { provider: 'ses' }, fallback: null };

// Synthetic values only.
describe('NotificationOtpClient card-link emails (0182, E5 to E8)', () => {
  beforeEach(() => {
    Object.assign(process.env, {
      NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid',
      CORS_ORIGINS: 'https://www.healthidentitydirectory.com', AUTH_MODE: 'local',
      AUTH_SIGNING_SECRET: '01234567890123456789012345678901', AUTH_LOGIN_PEPPER: 'abcdefghijklmnopqrstuvwxyz123456',
      NOTIFICATION_API_URL: 'http://127.0.0.1:3007', NOTIFICATION_SERVICE_IDENTITY_MODE: 'local-secret',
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

  function client(status = 202, deliveryPlan: unknown = plan) {
    global.fetch = jest.fn().mockImplementation(async () => new Response(
      JSON.stringify({ outcome: 'accepted', primary: { provider: 'ses' } }), { status }));
    return new NotificationOtpClient({ deliveryPlan: jest.fn().mockResolvedValue(deliveryPlan) } as unknown as IntegrationRuntimeService);
  }
  const sent = () => (global.fetch as jest.Mock).mock.calls.map(([url, init]) => ({
    route: String(url).split('/api/v1/notifications/')[1],
    key: (init as RequestInit & { headers: Record<string, string> }).headers['idempotency-key'],
    body: JSON.parse(String((init as RequestInit).body)) as Record<string, unknown>,
  }));
  const id = '90000000-0000-4000-8000-000000000001';
  const shared = { recipient: 'reader@example.test', reference: 'K7P2-QX9M', correlationId: 'c-1' };
  const at = new Date('2026-12-29T10:00:00Z');
  const link = { ...shared, shareId: id, token: 'synthetic-link-token', expiresAt: at, stopToken: 'synthetic-stop' };
  const code = { ...shared, codeId: id, code: '123456', stopToken: 'synthetic-stop' };
  const opened = { ...shared, emailId: id, openedAt: at };
  const created = { ...shared, emailId: id, recipientHint: 'r•••@e•••.test', expiresAt: at, linkEmailed: true };

  it('posts each email\'s own fields under its own key: the link never with a code, the code never with the link', async () => {
    const notification = client();
    for (const answer of [await notification.deliverCardShareLink(link), await notification.deliverCardShareCode(code),
      await notification.deliverCardShareOpened(opened), await notification.deliverCardShareCreated(created)]) {
      expect(answer).toEqual({ outcome: 'accepted', provider: 'ses' });
    }
    const email = { channel: 'email', recipient: 'reader@example.test', reference: 'K7P2-QX9M', plan };
    expect(sent()).toEqual([
      { route: 'card-share', key: `card-share:${id}`, body: { ...email, token: 'synthetic-link-token',
        expiresAt: '2026-12-29T10:00:00.000Z', stopToken: 'synthetic-stop' } },
      { route: 'card-share-code', key: `card-share-code:${id}`, body: { ...email, code: '123456', stopToken: 'synthetic-stop' } },
      { route: 'card-share-opened', key: `card-share-email:${id}`, body: { ...email, openedAt: '2026-12-29T10:00:00.000Z' } },
      { route: 'card-share-created', key: `card-share-email:${id}`, body: { ...email, recipientHint: 'r•••@e•••.test',
        expiresAt: '2026-12-29T10:00:00.000Z', linkEmailed: true } },
    ]);
    for (const { key } of sent()) expect(key).toMatch(/^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$/);
  });

  it('a link or a code that cannot go out ends as not sent, as every other code; the security notices stay retryable', async () => {
    for (const [status, deliveryPlan] of [[401, plan], [202, null]] as const) {
      await expect(client(status, deliveryPlan).deliverCardShareLink(link)).resolves.toMatchObject({ outcome: 'definitive_failure' });
      await expect(client(status, deliveryPlan).deliverCardShareCode(code)).resolves.toMatchObject({ outcome: 'definitive_failure' });
      await expect(client(status, deliveryPlan).deliverCardShareOpened(opened)).resolves.toMatchObject({ outcome: 'unknown' });
      await expect(client(status, deliveryPlan).deliverCardShareCreated(created)).resolves.toMatchObject({ outcome: 'unknown' });
    }
  });

  it('without a workload token nothing is sent: the link and the code as not sent, the notices retryable', async () => {
    Object.assign(process.env, { NOTIFICATION_SERVICE_IDENTITY_MODE: 'jwt',
      NOTIFICATION_IDENTITY_WORKLOAD_TOKEN_FILE: '/nonexistent/synthetic/notification.jwt' });
    resetEnvironmentForTests();
    const notification = client();
    const safeCode = 'workload_token_unavailable';
    await expect(notification.deliverCardShareLink(link)).resolves.toEqual({ outcome: 'definitive_failure', safeCode });
    await expect(notification.deliverCardShareCode(code)).resolves.toEqual({ outcome: 'definitive_failure', safeCode });
    await expect(notification.deliverCardShareCreated(created)).resolves.toEqual({ outcome: 'unknown', safeCode });
    expect(global.fetch).not.toHaveBeenCalled();
  });

  it('an older notification-api, or one with card links off (404), is a definitive non-send', async () => {
    for (const answer of [await client(404).deliverCardShareLink(link), await client(404).deliverCardShareCode(code),
      await client(404).deliverCardShareOpened(opened), await client(404).deliverCardShareCreated(created)]) {
      expect(answer).toEqual({ outcome: 'definitive_failure', safeCode: 'http_404' });
    }
  });
});
