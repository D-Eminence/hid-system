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
import { randomInt, randomUUID } from 'node:crypto';
import request from 'supertest';
import {
  captureServerError,
  ErrorReportingInterceptor,
  flushErrorReporting,
  ErrorReportingShutdown,
  initErrorReporting,
  isDeliberateUnavailable,
  isHttpExceptionLike,
  isProgrammingError,
  isRouteTemplate,
  reportAbnormality,
  reportServerProblem,
  reportSweepFailed,
  resetErrorReportingForTests,
  routeTemplateOfRequest,
  scrubEvent,
} from '../src';
import { checkedTags } from '../src/tags';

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

describe('operational lines never reach Sentry', () => {
  it('sends no event for an abnormality or a failed sweep while Sentry is on', async () => {
    start();
    const write = jest.spyOn(process.stderr, 'write').mockImplementation(() => true);
    try {
      reportAbnormality('OTP_SEND_FAILED', { sqlstate: '57P01' });
      reportSweepFailed('patient-lifecycle-sweep', { step: 'web_push_dispatch', code: 'PATIENT_LIFECYCLE_WEB_PUSH_DISPATCH_FAILED' });
    } finally {
      write.mockRestore();
    }
    expect(await sent()).toHaveLength(0);
    expect(await sent('check_in')).toHaveLength(0);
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
  it('reports an unexpected exception answered as a 500 with its code, route and SQLSTATE only', async () => {
    start();
    const error = Object.assign(new Error('null value in column "nin" (12345678901)'), { code: '23502', severity: 'ERROR' });
    reportServerProblem(error, { status: 500, code: 'INTERNAL_ERROR', route: '/api/v1/x/:id' });
    const [event] = await sent();
    expect(event!.tags).toEqual({ service: 'identity-api', release_id: 'unknown', code: 'INTERNAL_ERROR',
      route: '/api/v1/x/:id', sqlstate: '23502' });
    expect(JSON.stringify(event)).not.toContain('12345678901');
  });

  it.each([
    [500, 'INTERNAL_ERROR'], [502, 'BAD_GATEWAY'], [503, 'DEPENDENCY_UNAVAILABLE'], [503, 'PLATFORM_CONTROL_UNAVAILABLE'],
    [503, 'WORKLOAD_IDENTITY_UNAVAILABLE'], [504, 'UPSTREAM_TIMEOUT'],
  ])('never reports an HttpException or DomainProblem, even a %p %s', async (status, code) => {
    start();
    reportServerProblem(new Problem(status, code), { status, code });
    reportServerProblem(new HttpException('x', status), { status });
    expect(await sent()).toHaveLength(0);
  });

  it.each([
    [400, 'BAD_REQUEST'], [404, 'NOT_FOUND'], [503, 'PLATFORM_MAINTENANCE'], [503, 'INTEGRATION_PAUSED'],
    [503, 'QOREID_DISABLED'], [503, 'ED_BOARD_NOT_AVAILABLE'], [503, 'EMERGENCY_CONTACT_DELIVERY_DISABLED'],
    [503, 'NIN_PROVIDER_DEFERRED'], [503, 'OCR_PUBLICATION_PAUSED'],
  ])('does not report %p %s, even from a plain error', async (status, code) => {
    start();
    reportServerProblem(new Error('x'), { status, code });
    expect(await sent()).toHaveLength(0);
  });

  it('takes only TypeError, ReferenceError, RangeError and SyntaxError for a programming error', () => {
    expect(isProgrammingError(new TypeError('x'))).toBe(true);
    expect(isProgrammingError(new ReferenceError('x'))).toBe(true);
    expect(isProgrammingError(new RangeError('x'))).toBe(true);
    expect(isProgrammingError(new SyntaxError('x'))).toBe(true);
    expect(isProgrammingError(new Error('x'))).toBe(false);
    expect(isProgrammingError(Object.assign(new Error('x'), { code: 'ECONNREFUSED' }))).toBe(false);
    expect(isProgrammingError('x')).toBe(false);
  });

  it('reports other 503s', () => {
    expect(isDeliberateUnavailable(503, 'DEPENDENCY_UNAVAILABLE')).toBe(false);
    expect(isDeliberateUnavailable(503, 'IDENTITY_SERVICE_UNAVAILABLE')).toBe(false);
    expect(isDeliberateUnavailable(503, 'METAMAP_NOT_CONFIGURED')).toBe(false);
    expect(isDeliberateUnavailable(503, 'QOREID_PROVIDER_UNAVAILABLE')).toBe(false);
    expect(isDeliberateUnavailable(500, 'PLATFORM_MAINTENANCE')).toBe(false);
    expect(isDeliberateUnavailable(503, undefined)).toBe(false);
  });

  it('never takes an all-digit value (a NIN, a phone number, an OTP) for a code', async () => {
    start();
    for (const value of ['12345678901', '08031234567', '482913']) reportServerProblem(new Error('x'), { status: 500, code: value });
    const events = await sent();
    expect(events).toHaveLength(3);
    const json = JSON.stringify(events);
    for (const value of ['12345678901', '08031234567', '482913']) expect(json).not.toContain(value);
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

  it('recognises an HttpException by shape', () => {
    expect(isHttpExceptionLike(new HttpException('x', 500))).toBe(true);
    expect(isHttpExceptionLike({ getStatus: () => 503 })).toBe(true);
    expect(isHttpExceptionLike(new Error('x'))).toBe(false);
    expect(isHttpExceptionLike(Object.assign(new Error('x'), { status: 500 }))).toBe(false);
    expect(isHttpExceptionLike('x')).toBe(false);
    expect(isHttpExceptionLike(null)).toBe(false);
  });
});

/** A service's ProblemDetailsFilter in miniature: it answers, and reports 5xx through reportServerProblem. */
@Catch()
class ProblemFilter implements ExceptionFilter {
  catch(exception: unknown, host: ArgumentsHost): void {
    const req = host.switchToHttp().getRequest<Request & { correlationId?: string }>();
    const status = exception instanceof HttpException ? exception.getStatus() : 500;
    const code = (exception as { code?: unknown }).code;
    reportServerProblem(exception, { status, code: typeof code === 'string' ? code : 'INTERNAL_ERROR',
      route: routeTemplateOfRequest(req) }, req);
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
class BrokenGuard implements CanActivate {
  canActivate(): boolean {
    throw new TypeError('Cannot read properties of undefined (reading \'Adaeze\')');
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

  @Get(':pid/broken-guard')
  @UseGuards(BrokenGuard)
  brokenGuard(): string {
    return 'never';
  }

  @Get(':pid/coded')
  coded(): never {
    throw new Problem(502, 'PROVIDER_CAC_VERIFICATION_UNAVAILABLE');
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

  it('reports a handler crash once (the interceptor), with no patient data, status or correlation id', async () => {
    const response = await request(app.getHttpServer()).get('/api/v1/patients/8f14e45f?nin=12345678901');
    expect(response.status).toBe(500);
    const events = await sent();
    expect(events).toHaveLength(1);
    expect(events[0]!.tags).toEqual({ service: 'identity-api', release_id: 'unknown', route: '/api/v1/patients/:pid' });
    const json = JSON.stringify(events);
    for (const secret of ['Adaeze', '12345678901', '8f14e45f', CORRELATION, '"status"', 'correlation']) {
      expect(json).not.toContain(secret);
    }
  });

  it('reports a plain error thrown in a guard (the filter), which the interceptor never sees', async () => {
    const response = await request(app.getHttpServer()).get('/api/v1/patients/8f14e45f/broken-guard');
    expect(response.status).toBe(500);
    const events = await sent();
    expect(events).toHaveLength(1);
    expect(events[0]!.exception.values[0].type).toBe('TypeError');
    expect(events[0]!.tags).toEqual({ service: 'identity-api', release_id: 'unknown',
      route: '/api/v1/patients/:pid/broken-guard', code: 'INTERNAL_ERROR' });
    expect(JSON.stringify(events)).not.toContain('Adaeze');
  });

  it('does not report a coded 503 thrown in a guard or a coded 502 from a handler', async () => {
    expect((await request(app.getHttpServer()).get('/api/v1/patients/8f14e45f/guarded')).status).toBe(503);
    expect((await request(app.getHttpServer()).get('/api/v1/patients/8f14e45f/coded')).status).toBe(502);
    expect(await sent()).toHaveLength(0);
  });

  it('does not report a maintenance 503', async () => {
    const response = await request(app.getHttpServer()).get('/api/v1/patients/8f14e45f/maintenance');
    expect(response.status).toBe(503);
    expect(await sent()).toHaveLength(0);
  });
});

describe('ErrorReportingShutdown', () => {
  it('sends queued crash events at application shutdown', async () => {
    start();
    captureServerError(new Error('x'));
    await new ErrorReportingShutdown().onApplicationShutdown();
    const items = envelopes.flatMap(([, items]) => items).map(([header]) => header.type);
    expect(items.filter((type) => type === 'event')).toHaveLength(1);
  });

  it('is a no-op while reporting is disabled', async () => {
    await expect(new ErrorReportingShutdown().onApplicationShutdown()).resolves.toBeUndefined();
  });
});

describe('scrubEvent tag rules', () => {
  it('keeps the tags only in their fixed shapes', () => {
    const event = { exception: { values: [{ type: 'Error' }] }, tags: {
      code: 'SWEEP_FAILED', sqlstate: '23505', route: '/api/v1/patients/:pid/notes',
    } };
    expect(scrubEvent(event)!.tags).toEqual(event.tags);
    const hostile = { exception: { values: [{ type: 'Error' }] }, tags: {
      code: '12345678901', sqlstate: '12345678901', nin: '12345678901',
    } };
    expect(scrubEvent(hostile)!.tags).toBeUndefined();
  });

  it('never keeps a status or correlation id tag', () => {
    const event = { exception: { values: [{ type: 'Error' }] }, tags: { status: '500', correlation_id: CORRELATION } };
    expect(scrubEvent(event)!.tags).toBeUndefined();
  });

  it.each([
    '/', '/api/v1/patients/:pid', '/api/v1/open-patient/:patientId/notes', '/api/v1/support/chat',
    '/api/v1/admin/operations/health', '/api/v2/lab-results', '/api/v1/ehr/patients/:patientId/encounters/:encounterId',
  ])('keeps the route template %p', (route) => {
    expect(scrubEvent({ exception: { values: [{ type: 'Error' }] }, tags: { route } })!.tags).toEqual({ route });
  });

  it.each([
    '', 'support chat', '/api/v1/patients/12345678901', '/api/v1/patients/8f14e45f-3d0a-4a43-9c1e-6a1f0c1f9a10',
    '/api/v1/patients/HID12345678', '/api/v1/patients?nin=12345678901', 'api/v1/patients', '/api/v1/patients/',
    '/api/v1//x', '/api/v1/patients/:pid with Adaeze', '/api/v1/cards/abc 123', '/api/v1/*splat', `/${'a'.repeat(201)}`,
    '/api/v1/patients/+2348031234567', '/api/v1/:1', '/api/v1/adaeze@example.com',
    // Rahman's review of #396 (4 Dec): each of these passed the earlier rule.
    '/api/v1/patients/HID-7K9M2PQR', '/api/v1/search/Adaeze', '/api/v1/search/adaeze.okonkwo',
    '/api/v1/patients/HID-7K9M2PQR/notes', '/api/v1/patients/abc12', '/api/v1/lab_results', '/api/v1/report.csv',
    // UUIDs of every version and variant, either case, including the all-letter max UUID.
    '/api/v1/patients/8F14E45F-3D0A-4A43-9C1E-6A1F0C1F9A10', '/api/v1/patients/ffffffff-ffff-ffff-ffff-ffffffffffff',
    '/api/v1/patients/FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF', '/api/v1/patients/00000000-0000-0000-0000-000000000000',
    '/api/v1/patients/abcdefab-cdef-abcd-efab-cdefabcdefab/notes', '/api/v1/patients/c232ab00-9414-11ec-b3c8-9f6bdeced846',
    '/api/v1/patients/017f22e2-79b0-7cc3-98c4-dc0c0c07398f',
  ])('drops the route %p, which is not a template', (route) => {
    expect(scrubEvent({ exception: { values: [{ type: 'Error' }] }, tags: { route } })!.tags).toBeUndefined();
    expect(isRouteTemplate(route)).toBe(false);
    expect(checkedTags({ route })).toEqual({});
  });

  it('drops every random UUID of any version and variant, in either case, as a route segment', () => {
    const hex = '0123456789abcdef';
    const randomHex = (length: number) => Array.from({ length }, () => hex[randomInt(16)]).join('');
    let kept = 0;
    for (let index = 0; index < 20_000; index += 1) {
      const uuid = index % 4 === 0 ? randomUUID()
        : `${randomHex(8)}-${randomHex(4)}-${randomHex(4)}-${randomHex(4)}-${randomHex(12)}`;
      const segment = index % 2 === 0 ? uuid : uuid.toUpperCase();
      for (const route of [`/api/v1/patients/${segment}`, `/api/v1/patients/${segment}/notes`]) {
        if (isRouteTemplate(route)) kept += 1;
      }
    }
    expect(kept).toBe(0);
  });
});
