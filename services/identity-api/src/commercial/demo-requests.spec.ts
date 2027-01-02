import 'reflect-metadata';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { Logger, ValidationPipe } from '@nestjs/common';
import { REQUIRED_PERMISSIONS, PUBLIC_ROUTE } from '../common/decorators';
import type { HidRequest, PlatformAdminContext } from '../common/request-context';
import type { NotificationOtpClient } from '../auth/notification-otp.client';
import * as environment from '../config/environment';
import { AdminDemoRequestsController, PublicDemoRequestsController } from './demo-requests.controller';
import { CreateDemoRequestDto, ListDemoRequestsDto } from './demo-request.dto';
import { decodeDemoRequestCursor, DemoRequestsService, encodeDemoRequestCursor } from './demo-requests.service';

const input: CreateDemoRequestDto = {
  contactName: 'Ada Example', contactEmail: 'Ada@Example.Invalid',
  organizationName: 'Example Clinic', productCode: 'ehr',
  turnstileAction: 'book-demo', turnstileToken: 'opaque-proof',
};
const request = {
  correlationId: 'demo-correlation-0001', ip: '203.0.113.1',
  header: jest.fn((name: string) => name === 'origin' ? 'https://www.healthidentitydirectory.com' : undefined),
} as unknown as HidRequest;

function team(outcome: () => Promise<unknown> = () => Promise.resolve({ outcome: 'accepted' })) {
  const deliver = jest.fn(outcome);
  return { deliver, client: { deliverDemoRequest: deliver } as unknown as NotificationOtpClient };
}

describe('commercial demo intake boundary', () => {
  afterEach(() => jest.restoreAllMocks());

  it('requires an allowed origin and a completed Turnstile check before storing a public request', async () => {
    jest.spyOn(environment, 'getEnvironment').mockReturnValue({
      CORS_ORIGINS: 'https://www.healthidentitydirectory.com',
    } as environment.Environment);
    const submit = jest.fn().mockResolvedValue({ accepted: true, replayed: false });
    const verify = jest.fn().mockResolvedValue(undefined);
    const controller = new PublicDemoRequestsController(
      { submit } as unknown as DemoRequestsService, { verify } as never);
    await expect(controller.submit(input, 'public-demo-key-0001', request)).resolves.toEqual({
      accepted: true, replayed: false,
    });
    expect(verify).toHaveBeenCalledWith(expect.objectContaining({
      action: 'book-demo', origin: 'https://www.healthidentitydirectory.com',
    }));
    expect(submit).toHaveBeenCalledTimes(1);

    const denied = { ...request, header: () => 'https://untrusted.example' } as unknown as HidRequest;
    await expect(controller.submit(input, 'public-demo-key-0002', denied)).rejects.toMatchObject({
      code: 'ORIGIN_DENIED',
    });
    expect(verify).toHaveBeenCalledTimes(1);
    expect(submit).toHaveBeenCalledTimes(1);
  });

  it('keeps admin list and state changes behind explicit platform permissions', () => {
    expect(Reflect.getMetadata(PUBLIC_ROUTE, PublicDemoRequestsController.prototype.submit)).toBe(true);
    expect(Reflect.getMetadata(REQUIRED_PERMISSIONS, AdminDemoRequestsController.prototype.list))
      .toEqual(['platform.demo.read']);
    expect(Reflect.getMetadata(REQUIRED_PERMISSIONS, AdminDemoRequestsController.prototype.transition))
      .toEqual(['platform.demo.manage']);
  });

  it('deduplicates a public retry and never writes contact details to semantic audit', async () => {
    const query = jest.fn().mockResolvedValueOnce({ rowCount: 1 }).mockResolvedValueOnce({ rowCount: 0 });
    const database = { withSystemTransaction: jest.fn(async (_id, operation) => operation({ query })) };
    const audit = { recordWithClient: jest.fn() };
    const service = new DemoRequestsService(database as never, audit as never, team().client);
    await expect(service.submit(input, 'public-demo-key-0001', request)).resolves.toEqual({
      accepted: true, replayed: false,
    });
    await expect(service.submit(input, 'public-demo-key-0001', request)).resolves.toEqual({
      accepted: true, replayed: true,
    });
    expect(query.mock.calls[0]?.[1]?.[3]).toBe('ada@example.invalid');
    // Without a column: with one, PostgreSQL asks the read policy of the new row too, and the public form may not read
    // (demo-requests.integration.sql runs both forms as this service's role).
    expect(String(query.mock.calls[0]?.[0])).toMatch(/on conflict do nothing\s*$/);
    expect(query.mock.calls[0]?.[1]?.[1]).toMatch(/^[a-f0-9]{64}$/);
    expect(audit.recordWithClient).toHaveBeenCalledTimes(1);
    const event = audit.recordWithClient.mock.calls[0]?.[1];
    expect(JSON.stringify(event)).not.toContain('Ada@Example.Invalid');
    expect(JSON.stringify(event)).not.toContain('Example Clinic');
  });

  it('refuses a phone or an email longer than the database keeps, counted as it is stored', async () => {
    const pipe = new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, transform: true });
    const body = (extra: Record<string, unknown>) => pipe.transform({ ...input, ...extra }, { type: 'body', metatype: CreateDemoRequestDto });
    await expect(body({ contactPhone: `+${'2'.repeat(31)}`, contactEmail: '  Ada@Example.COM ' })).resolves
      .toMatchObject({ contactPhone: `+${'2'.repeat(31)}`, contactEmail: 'ada@example.com' });
    await expect(body({ contactPhone: `+${'2'.repeat(32)}`, contactEmail: 'ada@example.com' })).rejects.toMatchObject({ status: 400 });
  });

  describe('the email to the Health ID team', () => {
    const service = (client: NotificationOtpClient, rowCount = 1, transaction?: () => Promise<never>) => new DemoRequestsService({
      withSystemTransaction: transaction ?? jest.fn(async (_id, operation) => operation({ query: jest.fn().mockResolvedValue({ rowCount }) })),
    } as never, { recordWithClient: jest.fn() } as never, client);

    it('tells the team once about a stored request, with what was typed and no security-check proof', async () => {
      const { deliver, client } = team();
      await service(client).submit({ ...input, message: 'We would like a walkthrough.' }, 'public-demo-key-0001', request);
      expect(deliver).toHaveBeenCalledTimes(1);
      expect(deliver).toHaveBeenCalledWith({ requestId: expect.stringMatching(/^[0-9a-f-]{36}$/), receivedAt: expect.any(Date),
        correlationId: 'demo-correlation-0001', details: { contactName: 'Ada Example', contactEmail: 'ada@example.invalid',
          organizationName: 'Example Clinic', productCode: 'ehr', message: 'We would like a walkthrough.' } });
    });

    it('sends nothing for a repeated request or one that was not stored', async () => {
      const { deliver, client } = team();
      await expect(service(client, 0).submit(input, 'public-demo-key-0001', request)).resolves.toEqual({ accepted: true, replayed: true });
      await expect(service(client, 1, () => Promise.reject(new Error('down'))).submit(input, 'public-demo-key-0001', request)).rejects.toThrow('down');
      expect(deliver).not.toHaveBeenCalled();
    });

    it('answers the visitor without waiting for the email, and shutting down waits for it', async () => {
      let finish: (value: unknown) => void = () => undefined;
      const { client } = team(() => new Promise((resolve) => { finish = resolve; }));
      const demo = service(client);
      await expect(demo.submit(input, 'public-demo-key-0001', request)).resolves.toEqual({ accepted: true, replayed: false });
      let stopped = false;
      const stopping = demo.beforeApplicationShutdown().then(() => { stopped = true; });
      await Promise.resolve();
      expect(stopped).toBe(false);
      finish({ outcome: 'accepted' });
      await stopping;
    });

    it.each([
      ['refused', () => Promise.resolve({ outcome: 'definitive_failure', safeCode: 'http_404' })],
      ['broken', () => Promise.reject(new Error('ada@example.invalid'))],
    ])('a %s email never fails the request, and is logged without what the visitor typed', async (_name, outcome) => {
      const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
      jest.spyOn(console, 'log').mockImplementation(() => undefined);
      jest.spyOn(console, 'error').mockImplementation(() => undefined);
      const demo = service(team(outcome).client);
      await expect(demo.submit(input, 'public-demo-key-0001', request)).resolves.toEqual({ accepted: true, replayed: false });
      await demo.beforeApplicationShutdown();
      const logged = JSON.stringify(warn.mock.calls);
      expect(logged).toContain('demo-correlation-0001');
      expect(logged).not.toMatch(/ada@|Ada Example|Example Clinic/i);
    });
  });

  describe('the administrators\' list, page by page', () => {
    const context = { actor: { kind: 'staff', subject: 'admin-subject', accountId: '0b1f6c9e-2d4a-4c1b-8e7f-3a2b1c0d9e8f' },
      correlationId: 'admin-demo-correlation', purposeOfUse: 'healthcare-operations' } as unknown as PlatformAdminContext;
    const id = (index: number) => `7f1c2c1e-6a43-4c8e-9a8f-1d0f7a3b9${String(index).padStart(3, '0')}`;
    const row = (index: number) => ({ id: id(index), contactName: 'Ada Example', contactEmail: 'ada@example.invalid', status: 'new', version: '1',
      createdAt: new Date('2026-11-02T08:00:00.123Z'), updatedAt: new Date('2026-11-02T08:00:00.123Z'), cursorTime: '2026-11-02T08:00:00.123456Z' });
    const listing = (count: number) => {
      const query = jest.fn(async () => ({ rows: Array.from({ length: count }, (_, index) => row(index)) }));
      const audit = { recordWithClient: jest.fn() };
      const database = { withPlatformTransaction: jest.fn(async (_context, operation) => operation({ query })) };
      return { query, audit, database, service: new DemoRequestsService(database as never, audit as never, team().client) };
    };

    it('gives a cursor after a full page with more behind it, and asks for the page after it by time and id', async () => {
      const first = listing(3);
      const page = await first.service.list(context, { limit: 2, status: 'new' });
      expect(page.items.map((item) => item.id)).toEqual([id(0), id(1)]);
      // Read to say whether more follows, never sent.
      expect(first.query.mock.calls[0]).toEqual([expect.stringMatching(/order by created_at desc, demo_requests\.id desc limit \$3$/), ['new', null, 3, null, null]]);
      expect(JSON.stringify(page)).not.toMatch(/cursorTime/);
      expect(page.nextCursor).toMatch(/^[A-Za-z0-9_-]{16,200}$/);
      expect(first.audit.recordWithClient.mock.calls[0]?.[1].details).toEqual({ returnedCount: 2, page: 'first' });

      const second = listing(1);
      const last = await second.service.list(context, { limit: 2, status: 'new', cursor: page.nextCursor! });
      // To the microsecond: the milliseconds alone would skip or repeat the requests of that same millisecond.
      expect(second.query.mock.calls[0]).toEqual([expect.stringContaining('(created_at, id) < ($4::timestamptz, $5::uuid)'),
        ['new', null, 3, '2026-11-02T08:00:00.123456Z', id(1)]]);
      expect(last.nextCursor).toBeNull();
      expect(second.audit.recordWithClient.mock.calls[0]?.[1].details).toEqual({ returnedCount: 1, page: 'next' });
    });

    it('gives none after a page that is exactly full with nothing behind it, nor on an empty list', async () => {
      await expect(listing(2).service.list(context, { limit: 2 })).resolves.toMatchObject({ items: [{}, {}], nextCursor: null });
      await expect(listing(0).service.list(context, {})).resolves.toEqual({ items: [], nextCursor: null });
    });

    it('takes its own cursor back and refuses any other as a field that is wrong, before the database is asked', async () => {
      const good = encodeDemoRequestCursor('2026-11-02T08:00:00.123456Z', id(1));
      expect(decodeDemoRequestCursor(good)).toEqual({ createdAt: '2026-11-02T08:00:00.123456Z', requestId: id(1) });
      expect(decodeDemoRequestCursor(undefined)).toBeNull();
      const made = (value: unknown) => Buffer.from(JSON.stringify(value), 'utf8').toString('base64url');
      for (const wrong of ['', 'not-a-cursor-at-all', made(null), made([]), made({ c: '2026-11-02T08:00:00.123456Z' }),
        made({ c: '2026-02-30T08:00:00.123456Z', r: id(1) }), made({ c: '2026-11-02T25:00:00.123456Z', r: id(1) }),
        made({ c: '0000-01-01T00:00:00.000000Z', r: id(1) }), made({ c: '2026-11-02', r: id(1) }), made({ c: 'now', r: id(1) }),
        made({ c: '2026-11-02T08:00:00.123456Z', r: 'x' })]) {
        const { service, database } = listing(0);
        await expect(service.list(context, { cursor: wrong })).rejects.toMatchObject({ status: 400, code: 'VALIDATION_FAILED',
          errors: [{ field: 'cursor' }] });
        expect(database.withPlatformTransaction).not.toHaveBeenCalled();
      }
      const pipe = new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, transform: true });
      const query = (value: Record<string, unknown>) => pipe.transform(value, { type: 'query', metatype: ListDemoRequestsDto });
      await expect(query({ limit: '50', cursor: good })).resolves.toMatchObject({ limit: 50, cursor: good });
      for (const cursor of ['', 'a b', ['x'.repeat(20), 'y'.repeat(20)]]) await expect(query({ cursor })).rejects.toMatchObject({ status: 400 });
    });
  });

  // Migration 0064 (audit_platform_scope_ck) accepts a platform actor's audit row only when its action starts with
  // 'admin.' or 'api.admin.' and it names no facility, membership or organization. A row outside that shape fails the
  // insert, which rolled back the whole list and answered the Overview with a 500.
  it('writes platform administrators\' demo-request audit rows in the shape the platform audit constraint accepts', async () => {
    const migration = readFileSync(join(__dirname, '../../../ehr-api/database/migrations/0064_standalone_platform_administration.sql'), 'utf8');
    const constraint = migration.slice(migration.indexOf('audit_platform_scope_ck'));
    expect(constraint).toMatch(/action like 'admin\.%' or action like 'api\.admin\.%'/);
    const accepted = (event: Record<string, unknown>) => event.actorType !== 'platform' || (
      typeof event.action === 'string' && (event.action.startsWith('admin.') || event.action.startsWith('api.admin.'))
      && event.facilityId == null && event.actorMembershipId == null && event.organizationId == null
      && event.patientId == null && event.purposeOfUse === 'healthcare-operations'
      && Boolean(event.actorAccountId) && Boolean(event.actorSubject));

    const row = { id: '7f1c2c1e-6a43-4c8e-9a8f-1d0f7a3b9c11', contactName: 'Ada Example', contactEmail: 'ada@example.invalid',
      contactPhone: null, contactRole: null, organizationName: null, organizationType: null, productCode: 'ehr',
      message: null, sourcePage: null, sourceSection: null, ctaLabel: null, status: 'new', version: '1',
      createdAt: new Date('2026-11-02T08:00:00Z'), updatedAt: new Date('2026-11-02T08:00:00Z') };
    const query = jest.fn(async (sql: string) => ({ rows: [sql.trimStart().startsWith('update')
      ? { ...row, status: 'contacted', version: '2' } : row], rowCount: 1 }));
    const database = { withPlatformTransaction: jest.fn(async (_context, operation) => operation({ query })) };
    const audit = { recordWithClient: jest.fn() };
    const service = new DemoRequestsService(database as never, audit as never, team().client);
    const context: PlatformAdminContext = {
      actor: { kind: 'staff', subject: 'admin-subject', accountId: '0b1f6c9e-2d4a-4c1b-8e7f-3a2b1c0d9e8f',
        platformPermissions: ['platform.admin.access', 'platform.demo.read', 'platform.demo.manage'] },
      correlationId: 'admin-demo-correlation', purposeOfUse: 'healthcare-operations',
    } as unknown as PlatformAdminContext;

    await expect(service.list(context, { status: 'new', limit: 100 })).resolves.toMatchObject({ items: [{ id: row.id }] });
    await expect(service.transition(context, row.id, 1, { status: 'contacted', reason: 'Called the clinic back' }))
      .resolves.toMatchObject({ status: 'contacted', replayed: false });
    const events = audit.recordWithClient.mock.calls.map(([, event]) => event as Record<string, unknown>);
    expect(events.map((event) => event.action)).toEqual(['admin.demo-requests.list', 'admin.demo-request.status']);
    for (const event of events) {
      expect(event.actorType).toBe('platform');
      expect(accepted(event)).toBe(true);
    }
  });
});
