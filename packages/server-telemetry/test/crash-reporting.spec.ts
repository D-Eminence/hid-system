import {
  CanActivate,
  Catch,
  Controller,
  Get,
  HttpException,
  Injectable,
  UseGuards,
  type ArgumentsHost,
  type ExceptionFilter,
  type INestApplication,
} from '@nestjs/common';
import { Test } from '@nestjs/testing';
import type { Request, Response } from 'express';
import request from 'supertest';
import {
  ABNORMALITY_INTERVAL_MS,
  beginMonitoredRun,
  captureCheckIn,
  captureServerError,
  ErrorReportingInterceptor,
  flushErrorReporting,
  ErrorReportingShutdown,
  initErrorReporting,
  isDeliberateUnavailable,
  monitorConfig,
  reportAbnormality,
  reportServerProblem,
  resetErrorReportingForTests,
  routeTemplateOfRequest,
  scrubEvent,
} from '../src';

const FAKE_DSN = 'https://public@example.invalid/1';
const CORRELATION = '0b4f2f6e-3d0a-4a43-9c1e-6a1f0c1f9a10';

type Item = [{ type: string }, Record<string, any>];

function capturingTransport() {
  const envelopes: Array<[Record<string, unknown>, Item[]]> = [];
  const transport = () => ({
    send: async (envelope: unknown) => {
      envelopes.push(envelope as [Record<string, unknown>, Item[]]);
      return {};
    },
    flush: async () => true,
  });
  return { envelopes, transport };
}

let envelopes: Array<[Record<string, unknown>, Item[]]>;
const savedDsn = process.env.SENTRY_DSN;

function start(): void {
  process.env.SENTRY_DSN = FAKE_DSN;
  const capturing = capturingTransport();
  envelopes = capturing.envelopes;
  initErrorReporting({ service: 'identity-api', transport: capturing.transport });
}

async function sent(type = 'event'): Promise<Array<Record<string, any>>> {
  await flushErrorReporting(500);
  return envelopes.flatMap(([, items]) => items).filter(([header]) => header.type === type).map(([, body]) => body);
}

afterEach(async () => {
  await resetErrorReportingForTests();
  if (savedDsn === undefined) delete process.env.SENTRY_DSN;
  else process.env.SENTRY_DSN = savedDsn;
});

describe('reportAbnormality', () => {
  it('is a no-op while reporting is disabled', () => {
    expect(() => reportAbnormality('SWEEP_FAILED')).not.toThrow();
  });

  it('sends a synthetic exception typed by the code, with allow-listed tags and no message', async () => {
    start();
    reportAbnormality('OTP_SEND_FAILED', { correlationId: CORRELATION, sqlstate: '23505', status: 502 });
    const [event] = await sent();
    expect(event!.exception.values).toHaveLength(1);
    expect(event!.exception.values[0].type).toBe('OTP_SEND_FAILED');
    expect(event!.exception.values[0].value).toBeUndefined();
    expect(event!.exception.values[0].mechanism).toEqual({ type: 'abnormality', handled: true });
    // Thrown and caught, so the caller's frames are there.
    expect(event!.exception.values[0].stacktrace.frames.length).toBeGreaterThan(0);
    expect(event!.tags).toEqual({
      service: 'identity-api', release_id: 'unknown', code: 'OTP_SEND_FAILED', sqlstate: '23505', status: '502',
      correlation_id: CORRELATION,
    });
  });

  it('never sends a code or tag that is not of its fixed shape', async () => {
    start();
    reportAbnormality('Adaeze Okonkwo 12345678901', {
      correlationId: 'patient-HID-12345678', sqlstate: 'adaeze', status: 12345678901, route: '/api/v1/patients/:pid',
    });
    const [event] = await sent();
    const json = JSON.stringify(event);
    for (const secret of ['Adaeze', '12345678901', 'HID-12345678', 'adaeze']) expect(json).not.toContain(secret);
    expect(event!.exception.values[0].type).toBe('INVALID_ABNORMALITY_CODE');
    expect(event!.tags).toEqual({ service: 'identity-api', release_id: 'unknown', code: 'INVALID_ABNORMALITY_CODE',
      route: '/api/v1/patients/:pid' });
  });

  it('never takes an all-digit value (a NIN, a phone number, an OTP) for a code', async () => {
    start();
    for (const value of ['12345678901', '08031234567', '482913', '23505']) {
      reportAbnormality(value);
      reportServerProblem(new Error('x'), { status: 500, code: value });
    }
    const events = await sent();
    const json = JSON.stringify(events);
    for (const value of ['12345678901', '08031234567', '482913']) expect(json).not.toContain(value);
    expect(events.filter((event) => event.tags.code === 'INVALID_ABNORMALITY_CODE')).toHaveLength(1);
    expect(events.every((event) => event.tags.code === undefined || event.tags.code === 'INVALID_ABNORMALITY_CODE'))
      .toBe(true);
  });

  it('sends the same abnormality at most once per interval, and different ones separately', async () => {
    start();
    reportAbnormality('SWEEP_FAILED', {}, 1_000);
    reportAbnormality('SWEEP_FAILED', {}, 1_000 + ABNORMALITY_INTERVAL_MS - 1);
    reportAbnormality('SWEEP_FAILED', { sqlstate: '57P01' }, 1_000);
    reportAbnormality('EMAIL_SEND_FAILED', {}, 1_000);
    reportAbnormality('SWEEP_FAILED', {}, 1_000 + ABNORMALITY_INTERVAL_MS);
    const events = await sent();
    expect(events.map((event) => [event.tags.code, event.tags.sqlstate])).toEqual([
      ['SWEEP_FAILED', undefined], ['SWEEP_FAILED', '57P01'], ['EMAIL_SEND_FAILED', undefined], ['SWEEP_FAILED', undefined],
    ]);
  });
});

describe('captureServerError', () => {
  it('adds the SQLSTATE of a node-postgres error and sends one error once', async () => {
    start();
    const error = Object.assign(new Error('duplicate key (nin)=(12345678901)'), { code: '23505', severity: 'ERROR' });
    captureServerError(error, '/api/v1/patients/:pid');
    captureServerError(error, '/api/v1/patients/:pid');
    const events = await sent();
    expect(events).toHaveLength(1);
    expect(JSON.stringify(events)).not.toContain('12345678901');
    expect(events[0]!.tags.sqlstate).toBe('23505');
  });
});

describe('reportServerProblem', () => {
  it('reports a 5xx with its status, code, route and correlation id', async () => {
    start();
    const error = new Error('connection terminated');
    reportServerProblem(error, { status: 500, code: 'INTERNAL_ERROR', route: '/api/v1/x/:id', correlationId: CORRELATION });
    const [event] = await sent();
    expect(event!.tags).toMatchObject({ status: '500', code: 'INTERNAL_ERROR', route: '/api/v1/x/:id',
      correlation_id: CORRELATION });
  });

  it.each([
    [400, 'BAD_REQUEST'], [404, 'NOT_FOUND'], [503, 'PLATFORM_MAINTENANCE'], [503, 'INTEGRATION_PAUSED'],
    [503, 'QOREID_DISABLED'], [503, 'ED_BOARD_NOT_AVAILABLE'], [503, 'EMERGENCY_CONTACT_DELIVERY_DISABLED'],
    [503, 'NIN_PROVIDER_DEFERRED'], [503, 'OCR_PUBLICATION_PAUSED'],
  ])('does not report %p %s', async (status, code) => {
    start();
    reportServerProblem(new Error('x'), { status, code });
    expect(await sent()).toHaveLength(0);
  });

  it('reports other 503s', () => {
    expect(isDeliberateUnavailable(503, 'DEPENDENCY_UNAVAILABLE')).toBe(false);
    expect(isDeliberateUnavailable(503, 'IDENTITY_SERVICE_UNAVAILABLE')).toBe(false);
    expect(isDeliberateUnavailable(503, 'METAMAP_NOT_CONFIGURED')).toBe(false);
    expect(isDeliberateUnavailable(503, 'QOREID_PROVIDER_UNAVAILABLE')).toBe(false);
    expect(isDeliberateUnavailable(500, 'PLATFORM_MAINTENANCE')).toBe(false);
    expect(isDeliberateUnavailable(503, undefined)).toBe(false);
  });

  it('does not report a request or an error already reported', async () => {
    start();
    const req = {};
    const error = new Error('x');
    reportServerProblem(error, { status: 500 }, req);
    reportServerProblem(new Error('y'), { status: 500 }, req);
    reportServerProblem(error, { status: 500 }, {});
    expect(await sent()).toHaveLength(1);
  });
});

/** A service's ProblemDetailsFilter in miniature: it answers, and reports 5xx through reportServerProblem. */
@Catch()
class ProblemFilter implements ExceptionFilter {
  catch(exception: unknown, host: ArgumentsHost): void {
    const req = host.switchToHttp().getRequest<Request & { correlationId?: string }>();
    const status = exception instanceof HttpException ? exception.getStatus() : 500;
    const code = (exception as { code?: unknown }).code;
    reportServerProblem(exception, { status, code: typeof code === 'string' ? code : undefined,
      route: routeTemplateOfRequest(req), correlationId: req.correlationId }, req);
    host.switchToHttp().getResponse<Response>().status(status).json({ status });
  }
}

class Problem extends HttpException {
  constructor(status: number, public readonly code: string) {
    super(code, status);
  }
}

@Injectable()
class DependencyGuard implements CanActivate {
  canActivate(): boolean {
    throw new Problem(503, 'WORKLOAD_IDENTITY_UNAVAILABLE');
  }
}

@Injectable()
class MaintenanceGuard implements CanActivate {
  canActivate(): boolean {
    throw new Problem(503, 'PLATFORM_MAINTENANCE');
  }
}

@Controller('patients')
class PatientsController {
  @Get(':pid')
  find(): never {
    throw new Error('Patient Adaeze Okonkwo NIN 12345678901');
  }

  @Get(':pid/guarded')
  @UseGuards(DependencyGuard)
  guarded(): string {
    return 'never';
  }

  @Get(':pid/maintenance')
  @UseGuards(MaintenanceGuard)
  maintenance(): string {
    return 'never';
  }
}

describe('interceptor and ProblemDetailsFilter together', () => {
  let app: INestApplication;

  beforeEach(async () => {
    start();
    const moduleRef = await Test.createTestingModule({ controllers: [PatientsController] }).compile();
    app = moduleRef.createNestApplication({ logger: false });
    app.setGlobalPrefix('api/v1');
    app.use((req: Request & { correlationId?: string }, _res: Response, next: () => void) => {
      req.correlationId = CORRELATION;
      next();
    });
    app.useGlobalFilters(new ProblemFilter());
    app.useGlobalInterceptors(new ErrorReportingInterceptor());
    await app.init();
  });
  afterEach(async () => app.close());

  it('reports a handler failure once (the interceptor), with no patient data', async () => {
    const response = await request(app.getHttpServer()).get('/api/v1/patients/8f14e45f?nin=12345678901');
    expect(response.status).toBe(500);
    const events = await sent();
    expect(events).toHaveLength(1);
    expect(events[0]!.tags).toMatchObject({ route: '/api/v1/patients/:pid', status: '500', correlation_id: CORRELATION });
    const json = JSON.stringify(events);
    for (const secret of ['Adaeze', '12345678901', '8f14e45f']) expect(json).not.toContain(secret);
  });

  it('reports a 503 thrown in a guard (the filter), which the interceptor never sees', async () => {
    const response = await request(app.getHttpServer()).get('/api/v1/patients/8f14e45f/guarded');
    expect(response.status).toBe(503);
    const events = await sent();
    expect(events).toHaveLength(1);
    expect(events[0]!.tags).toMatchObject({ route: '/api/v1/patients/:pid/guarded', status: '503',
      code: 'WORKLOAD_IDENTITY_UNAVAILABLE' });
  });

  it('does not report a maintenance 503', async () => {
    const response = await request(app.getHttpServer()).get('/api/v1/patients/8f14e45f/maintenance');
    expect(response.status).toBe(503);
    expect(await sent()).toHaveLength(0);
  });
});

describe('cron check-ins', () => {
  it('are no-ops while reporting is disabled or for a slug of another shape', () => {
    expect(captureCheckIn('patient-lifecycle-sweep', 'in_progress')).toBeUndefined();
    start();
    expect(captureCheckIn('Patient Sweep', 'in_progress')).toBeUndefined();
  });

  it('carry only the slug, status, id, duration and monitor schedule', async () => {
    start();
    const run = beginMonitoredRun('outreach-retention-sweep', { intervalMinutes: 60 }, Date.now());
    run.finish(true);
    run.finish(false);
    const checkIns = await sent('check_in');
    expect(checkIns.map((checkIn) => checkIn.status)).toEqual(['in_progress', 'ok']);
    expect(checkIns[1]!.check_in_id).toBe(checkIns[0]!.check_in_id);
    for (const checkIn of checkIns) {
      expect(Object.keys(checkIn).sort()).toEqual(expect.arrayContaining(['check_in_id', 'monitor_slug', 'status']));
      for (const key of Object.keys(checkIn)) {
        expect(['check_in_id', 'monitor_slug', 'status', 'duration', 'release', 'environment', 'monitor_config', 'contexts'])
          .toContain(key);
      }
      expect(checkIn.monitor_slug).toBe('outreach-retention-sweep');
      // An interval monitor's margin is the interval plus 5: a new process first checks in one interval after it starts.
      expect(checkIn.monitor_config).toEqual({ schedule: { type: 'interval', value: 60, unit: 'minute' }, checkin_margin: 65,
        max_runtime: 30, timezone: 'UTC', failure_issue_threshold: 1, recovery_threshold: 1 });
      for (const key of Object.keys(checkIn.contexts ?? {})) expect(key).toBe('trace');
    }
    expect(await sent('event')).toHaveLength(0);
  });

  it('monitor a frequent job at most once per monitor interval', async () => {
    start();
    const schedule = { intervalMinutes: 5 };
    const t0 = 1_000_000;
    beginMonitoredRun('patient-lifecycle-sweep', schedule, t0).finish(true);
    beginMonitoredRun('patient-lifecycle-sweep', schedule, t0 + 60_000).finish(false);
    beginMonitoredRun('patient-lifecycle-sweep', schedule, t0 + 240_000).finish(true);
    beginMonitoredRun('patient-lifecycle-sweep', schedule, t0 + 300_000).finish(false);
    const checkIns = await sent('check_in');
    expect(checkIns.map((checkIn) => checkIn.status)).toEqual(['in_progress', 'ok', 'in_progress', 'error']);
  });
});

describe('monitorConfig', () => {
  it('tolerates the deploy gap of a job run from setInterval, and keeps an explicit margin', () => {
    expect(monitorConfig({ intervalMinutes: 10 }).checkinMargin).toBe(15);
    expect(monitorConfig({ intervalMinutes: 5 }).checkinMargin).toBe(10);
    expect(monitorConfig({ intervalMinutes: 60, checkinMarginMinutes: 10 }).checkinMargin).toBe(10);
    expect(monitorConfig({ crontab: '0 3 * * *' }).checkinMargin).toBe(5);
  });

  it.each([1, 5, 10, 60])('never counts the first run of a new %p-minute process as missed', (interval) => {
    // The old task checked in last at most one interval before the new one started (rolling deploy: the old task
    // stops after the new one is up); the new task's first run comes one interval after it starts.
    const intervalMs = interval * 60_000;
    const newStart = 1_000_000_000;
    const lastOld = newStart - intervalMs;
    const firstNew = newStart + intervalMs;
    const deadline = lastOld + intervalMs + monitorConfig({ intervalMinutes: interval }).checkinMargin * 60_000;
    expect(firstNew).toBeLessThan(deadline);
  });
});

describe('ErrorReportingShutdown', () => {
  it('sends queued check-ins and events at application shutdown', async () => {
    start();
    beginMonitoredRun('outreach-retention-sweep', { intervalMinutes: 60 }).finish(true);
    reportAbnormality('SWEEP_FAILED');
    await new ErrorReportingShutdown().onApplicationShutdown();
    const items = envelopes.flatMap(([, items]) => items).map(([header]) => header.type);
    expect(items.filter((type) => type === 'check_in')).toHaveLength(2);
    expect(items.filter((type) => type === 'event')).toHaveLength(1);
  });

  it('is a no-op while reporting is disabled', async () => {
    await expect(new ErrorReportingShutdown().onApplicationShutdown()).resolves.toBeUndefined();
  });
});

describe('scrubEvent tag rules', () => {
  it('keeps the new tags only in their fixed shapes', () => {
    const event = { exception: { values: [{ type: 'Error' }] }, tags: {
      code: 'SWEEP_FAILED', sqlstate: '23505', status: '503', correlation_id: CORRELATION, route: '/api/v1/x',
    } };
    expect(scrubEvent(event)!.tags).toEqual(event.tags);
    const hostile = { exception: { values: [{ type: 'Error' }] }, tags: {
      code: '12345678901', sqlstate: '12345678901', status: 'HID-1234', correlation_id: 'patient-12345678901',
      nin: '12345678901',
    } };
    expect(scrubEvent(hostile)!.tags).toBeUndefined();
  });
});
