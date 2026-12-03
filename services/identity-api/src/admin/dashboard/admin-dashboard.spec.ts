jest.mock('jose', () => ({ createRemoteJWKSet: jest.fn(), jwtVerify: jest.fn(), SignJWT: jest.fn() }));
import { ValidationPipe, type ArgumentMetadata } from '@nestjs/common';
import { AUDIT_ACTION, REQUIRED_PERMISSIONS } from '../../common/decorators';
import type { PlatformAdminContext } from '../../common/request-context';
import type { DatabaseService } from '../../database/database.service';
import { AdminController } from '../admin.controller';
import { AdminActivityService } from './activity.service';
import { ActivityQueryDto, AdminDashboardController, DASHBOARD_PERMISSION } from './admin-dashboard.controller';
import type { PublicSiteVisits } from './public-site-visits';

const context = { correlationId: 'activity-correlation-0001', actor: { platformPermissions: ['platform.admin.access'] },
  purposeOfUse: 'healthcare-operations' } as unknown as PlatformAdminContext;

const pipe = new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, forbidUnknownValues: true, transform: true,
  transformOptions: { enableImplicitConversion: false }, stopAtFirstError: false });
const query = (value: unknown) => pipe.transform(value, { type: 'query', metatype: ActivityQueryDto } as ArgumentMetadata);

describe('AdminDashboardController gate', () => {
  it.each(['systemHealth', 'platformActivity'] as const)('%s needs platform.dashboard.read, the super-admin dashboard code', (route) => {
    const handler = AdminDashboardController.prototype[route];
    expect(DASHBOARD_PERMISSION).toBe('platform.dashboard.read');
    expect(Reflect.getMetadata(REQUIRED_PERMISSIONS, handler)).toEqual(['platform.dashboard.read']);
    expect(Reflect.getMetadata(REQUIRED_PERMISSIONS, handler)).not.toContain('platform.operations.read');
    expect(Reflect.getMetadata(AUDIT_ACTION, handler)).toMatch(/^admin\.(operations\.health|overview\.activity)\.read\.request$/);
  });

  it('leaves the existing operations routes on platform.operations.read', () => {
    expect(Reflect.getMetadata(REQUIRED_PERMISSIONS, AdminController.prototype.services)).toEqual(['platform.operations.read']);
  });

  it('accepts 7, 30 or 90 days (30 when absent) and refuses anything else', async () => {
    await expect(query({})).resolves.toMatchObject({ days: 30 });
    for (const days of ['7', '30', '90']) await expect(query({ days })).resolves.toMatchObject({ days: Number(days) });
    for (const value of [{ days: '1' }, { days: '31' }, { days: 'all' }, { days: '30', patientId: 'x' }]) {
      await expect(query(value)).rejects.toMatchObject({ status: 400 });
    }
  });
});

describe('AdminActivityService', () => {
  const rows = [
    { day: '2026-12-01', signups: '2', registrations_completed: '1', appointments_booked: '0', active_accounts: '5' },
    { day: '2026-12-02', signups: '0', registrations_completed: '0', appointments_booked: '3', active_accounts: '4' },
    { day: '2026-12-03', signups: '1', registrations_completed: '2', appointments_booked: '1', active_accounts: '6' },
  ];
  const visits = { state: 'unavailable' as const, reason: 'NOT_CONFIGURED' };

  function setup(queryImpl: jest.Mock = jest.fn(async () => ({ rows }))) {
    const database = { withPlatformTransaction: jest.fn(async (_context: unknown, run: (client: unknown) => unknown) =>
      run({ query: queryImpl })) };
    const site = { visits: jest.fn(async () => visits) };
    const service = new AdminActivityService(database as unknown as DatabaseService, site as unknown as PublicSiteVisits);
    return { service, database, site, queryImpl };
  }

  it('answers counts by day with totals, and the visits section as Cloudflare answered it', async () => {
    const { service, database, site, queryImpl } = setup();
    const answer = await service.activity(context, 7);
    expect(answer).toEqual({
      days: 7, generatedAt: expect.any(String),
      signups: { total: 3, byDay: [{ day: '2026-12-01', count: 2 }, { day: '2026-12-02', count: 0 }, { day: '2026-12-03', count: 1 }] },
      registrationsCompleted: { total: 3, byDay: [{ day: '2026-12-01', count: 1 }, { day: '2026-12-02', count: 0 },
        { day: '2026-12-03', count: 2 }] },
      appointmentsBooked: { total: 4, byDay: [{ day: '2026-12-01', count: 0 }, { day: '2026-12-02', count: 3 },
        { day: '2026-12-03', count: 1 }] },
      activeAccounts: { daily: [{ day: '2026-12-01', count: 5 }, { day: '2026-12-02', count: 4 }, { day: '2026-12-03', count: 6 }] },
      webVisits: visits,
    });
    expect(queryImpl).toHaveBeenCalledWith(expect.stringContaining('identity.admin_activity_counts($1)'), [7]);
    expect(database.withPlatformTransaction).toHaveBeenCalledWith(context, expect.any(Function), { readOnly: true });
    expect(site.visits).toHaveBeenCalledWith(7, expect.any(Date));
    expect(JSON.stringify(answer)).not.toContain(context.correlationId);
  });

  it('keeps each period for 60 seconds', async () => {
    const { service, queryImpl } = setup();
    await service.activity(context, 30);
    await service.activity(context, 30);
    await service.activity(context, 90);
    expect(queryImpl).toHaveBeenCalledTimes(2);
  });

  it('answers 503 ADMIN_DATA_UNAVAILABLE when the counts cannot be read, and tries again next time', async () => {
    const failing = jest.fn().mockRejectedValueOnce(Object.assign(new Error('function does not exist'), { code: '42883' }))
      .mockResolvedValue({ rows });
    const { service } = setup(failing);
    await expect(service.activity(context, 30)).rejects.toMatchObject({ status: 503, code: 'ADMIN_DATA_UNAVAILABLE' });
    await expect(service.activity(context, 30)).resolves.toMatchObject({ signups: { total: 3 } });
  });
});
