jest.mock('jose', () => ({ createRemoteJWKSet: jest.fn(), jwtVerify: jest.fn(), SignJWT: jest.fn() }));
import { RequestMethod, ValidationPipe, type ArgumentMetadata } from '@nestjs/common';
import { HEADERS_METADATA, METHOD_METADATA, PATH_METADATA } from '@nestjs/common/constants';
import { AUDIT_ACTION, REQUIRED_PERMISSIONS } from '../../common/decorators';
import type { HidRequest, PlatformAdminContext } from '../../common/request-context';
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

  it('securityScanFindings needs platform.dashboard.read, has its own audit action and is never cached', () => {
    const handler = AdminDashboardController.prototype.securityScanFindings;
    expect(Reflect.getMetadata(REQUIRED_PERMISSIONS, handler)).toEqual(['platform.dashboard.read']);
    expect(Reflect.getMetadata(AUDIT_ACTION, handler)).toMatch(/^admin\.operations\.security-findings\.read\.request$/);
    expect(Reflect.getMetadata(PATH_METADATA, handler)).toBe('operations/security-findings');
    expect(Reflect.getMetadata(METHOD_METADATA, handler)).toBe(RequestMethod.GET);
    expect(Reflect.getMetadata(HEADERS_METADATA, handler)).toEqual([{ name: 'Cache-Control', value: 'no-store' }]);
  });

  it('answers the findings only for an admin context, from the findings service', async () => {
    const findings = { findings: jest.fn(async () => ({ state: 'unavailable', reason: 'NOT_FOUND' })) };
    const controller = new AdminDashboardController({} as never, {} as never, findings as never);
    const request = (platformPermissions: string[]) => ({ correlationId: 'findings-correlation-0001',
      actor: { kind: 'staff', platformPermissions }, header: () => undefined }) as unknown as HidRequest;
    await expect(controller.securityScanFindings(request(['platform.admin.access', 'platform.dashboard.read'])))
      .resolves.toEqual({ state: 'unavailable', reason: 'NOT_FOUND' });
    expect(() => controller.securityScanFindings(request(['platform.dashboard.read']))).toThrow(
      expect.objectContaining({ status: 403 }));
    expect(findings.findings).toHaveBeenCalledTimes(1);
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
  const summary = { accounts: '40', verified_accounts: '30', profiles_complete: '10', active_in_period: '12',
    shared_with_facility: '8', access_pins: '5', new_in_period: '3', prev_new_in_period: '2', visits: '9',
    emergency_access: '1', outreach_signups: '4', pages_read: null };
  const visits = { state: 'unavailable' as const, reason: 'NOT_CONFIGURED' };
  const answer = (sql: string) => ({ rows: sql.includes('admin_activity_summary') ? [summary] : rows });

  function setup(queryImpl: jest.Mock = jest.fn(async (sql: string) => answer(sql))) {
    const database = { withPlatformTransaction: jest.fn(async (_context: unknown, run: (client: unknown) => unknown) =>
      run({ query: queryImpl })) };
    const site = { visits: jest.fn(async () => visits) };
    const service = new AdminActivityService(database as unknown as DatabaseService, site as unknown as PublicSiteVisits);
    return { service, database, site, queryImpl };
  }

  it('answers the shape the website reads, counts by day with totals, and the visits section as Cloudflare answered it', async () => {
    const { service, database, site, queryImpl } = setup();
    const result = await service.activity(context, 7);
    expect(result).toEqual({
      days: 7, generatedAt: expect.any(String),
      people: { accounts: 40, verifiedPct: 75, profilesCompletePct: 25, activeInPeriod: 12, sharedWithFacility: 8, accessPins: 5,
        newInPeriod: 3, prevNewInPeriod: 2 },
      care: { healthRecords: null, visits: 9, labRequests: null, prescriptions: null, emergencyAccess: 1, outreachSignups: 4 },
      migrateAsk: { pagesRead: null, recordsMoved: null, questionsAnswered: null, answersWithSourcesPct: null },
      daily: [{ date: '2026-12-01', signups: 2, activeAccounts: 5 }, { date: '2026-12-02', signups: 0, activeAccounts: 4 },
        { date: '2026-12-03', signups: 1, activeAccounts: 6 }],
      recentSignups: [],
      recentUploads: [],
      signups: { total: 3, byDay: [{ day: '2026-12-01', count: 2 }, { day: '2026-12-02', count: 0 }, { day: '2026-12-03', count: 1 }] },
      registrationsCompleted: { total: 3, byDay: [{ day: '2026-12-01', count: 1 }, { day: '2026-12-02', count: 0 },
        { day: '2026-12-03', count: 2 }] },
      appointmentsBooked: { total: 4, byDay: [{ day: '2026-12-01', count: 0 }, { day: '2026-12-02', count: 3 },
        { day: '2026-12-03', count: 1 }] },
      activeAccounts: { daily: [{ day: '2026-12-01', count: 5 }, { day: '2026-12-02', count: 4 }, { day: '2026-12-03', count: 6 }] },
      webVisits: visits,
    });
    expect(queryImpl).toHaveBeenCalledWith(expect.stringContaining('identity.admin_activity_counts($1)'), [7]);
    expect(queryImpl).toHaveBeenCalledWith(expect.stringContaining('identity.admin_activity_summary($1)'), [7]);
    expect(database.withPlatformTransaction).toHaveBeenCalledWith(context, expect.any(Function), { readOnly: true });
    expect(site.visits).toHaveBeenCalledWith(7, expect.any(Date));
    expect(JSON.stringify(result)).not.toContain(context.correlationId);
  });

  it('gives no percentage when there are no accounts yet', async () => {
    const empty = jest.fn(async (sql: string) => ({ rows: sql.includes('admin_activity_summary')
      ? [{ ...summary, accounts: '0', verified_accounts: '0', profiles_complete: '0' }] : rows }));
    const { service } = setup(empty);
    await expect(service.activity(context, 30)).resolves.toMatchObject({ people: { accounts: 0, verifiedPct: null,
      profilesCompletePct: null } });
  });

  it('keeps each period for 60 seconds', async () => {
    const { service, queryImpl } = setup();
    await service.activity(context, 30);
    await service.activity(context, 30);
    await service.activity(context, 90);
    expect(queryImpl).toHaveBeenCalledTimes(4);
  });

  it('answers 503 ADMIN_DATA_UNAVAILABLE when the counts cannot be read, and tries again next time', async () => {
    const failing = jest.fn().mockRejectedValueOnce(Object.assign(new Error('function does not exist'), { code: '42883' }))
      .mockImplementation(async (sql: string) => answer(sql));
    const { service } = setup(failing);
    await expect(service.activity(context, 30)).rejects.toMatchObject({ status: 503, code: 'ADMIN_DATA_UNAVAILABLE' });
    await expect(service.activity(context, 30)).resolves.toMatchObject({ signups: { total: 3 } });
  });
});
