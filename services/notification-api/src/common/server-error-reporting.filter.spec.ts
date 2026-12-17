import { CanActivate, Controller, Get, Injectable, Logger, NotFoundException, ServiceUnavailableException, UseGuards,
  type INestApplication } from '@nestjs/common';
import { HttpAdapterHost } from '@nestjs/core';
import { Test } from '@nestjs/testing';
import * as telemetry from '@hid/server-telemetry';
import { ServerErrorReportingFilter } from './server-error-reporting.filter';

@Injectable()
class Unconfigured implements CanActivate {
  canActivate(): boolean {
    throw new ServiceUnavailableException('Workload authentication is not configured');
  }
}

@Controller('notifications')
class Probe {
  @Get(':id/guarded') @UseGuards(Unconfigured) guarded(): string { return 'never'; }
  @Get(':id/missing') missing(): never { throw new NotFoundException('missing'); }
  @Get(':id/broken') broken(): never { throw new Error('provider said +2348000000000'); }
  // As NotificationController answers while emergency-contact delivery is switched off.
  // A coded 5xx: an HttpException (never sent to crash reporting) that the hid.server_problem line still counts.
  @Get(':id/token') token(): never {
    throw new ServiceUnavailableException({ statusCode: 503, error: 'Service Unavailable',
      code: 'NOTIFICATION_WORKLOAD_TOKEN_UNAVAILABLE', message: 'Workload token unavailable for +2348000000000' });
  }
  @Get(':id/off') off(): never {
    throw new ServiceUnavailableException({ statusCode: 503, error: 'Service Unavailable',
      code: 'EMERGENCY_CONTACT_DELIVERY_DISABLED', message: 'Emergency-contact delivery is disabled' });
  }
}

describe('ServerErrorReportingFilter', () => {
  let app: INestApplication;
  let report: jest.SpyInstance;

  beforeAll(async () => {
    const moduleRef = await Test.createTestingModule({ controllers: [Probe] }).compile();
    app = moduleRef.createNestApplication({ logger: false });
    app.setGlobalPrefix('api/v1');
    app.useGlobalFilters(new ServerErrorReportingFilter(app.get(HttpAdapterHost).httpAdapter));
    await app.init();
  });
  afterAll(async () => app.close());
  beforeEach(() => { report = jest.spyOn(telemetry, 'reportServerProblem').mockImplementation(() => undefined); });
  afterEach(() => report.mockRestore());

  async function get(path: string): Promise<{ status: number; body: unknown }> {
    const server = app.getHttpServer();
    const address = await new Promise<{ port: number }>((resolve) => {
      const listening = server.listen(0, () => resolve(listening.address() as { port: number }));
    });
    try {
      const response = await fetch(`http://127.0.0.1:${address.port}${path}`);
      return { status: response.status, body: await response.json() };
    } finally {
      await new Promise((resolve) => server.close(resolve));
    }
  }

  it('passes a 503 thrown in a guard to the reporter with its route template (an HttpException: never sent), and answers as Nest does', async () => {
    const response = await get('/api/v1/notifications/8f14e45f/guarded');
    expect(response).toEqual({ status: 503, body: { statusCode: 503, message: 'Workload authentication is not configured',
      error: 'Service Unavailable' } });
    expect(report).toHaveBeenCalledTimes(1);
    expect(report.mock.calls[0]![1]).toEqual({ status: 503, route: '/api/v1/notifications/:id/guarded' });
    expect(telemetry.isHttpExceptionLike(report.mock.calls[0]![0])).toBe(true);
  });

  it('passes the code of a switched-off 503 from its body, so the reporter does not send it', async () => {
    const response = await get('/api/v1/notifications/8f14e45f/off');
    expect(response.status).toBe(503);
    expect(report.mock.calls[0]![1]).toEqual({ status: 503, code: 'EMERGENCY_CONTACT_DELIVERY_DISABLED',
      route: '/api/v1/notifications/:id/off' });
    expect(telemetry.isDeliberateUnavailable(503, 'EMERGENCY_CONTACT_DELIVERY_DISABLED')).toBe(true);
  });

  it('answers a client error as Nest does (the reporter skips anything below 500)', async () => {
    const response = await get('/api/v1/notifications/8f14e45f/missing');
    expect(response).toEqual({ status: 404, body: { statusCode: 404, message: 'missing', error: 'Not Found' } });
    expect(report.mock.calls[0]![1]).toEqual({ status: 404, route: '/api/v1/notifications/:id/missing' });
  });

  it('passes an unknown error (a crash, which is sent) to the reporter, answers Nest\'s generic 500 and logs its type only', async () => {
    const log = jest.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);
    const response = await get('/api/v1/notifications/8f14e45f/broken');
    expect(response).toEqual({ status: 500, body: { statusCode: 500, message: 'Internal server error' } });
    expect(report.mock.calls[0]![1]).toEqual({ status: 500, route: '/api/v1/notifications/:id/broken' });
    expect(telemetry.isHttpExceptionLike(report.mock.calls[0]![0])).toBe(false);
    expect(log.mock.calls).toEqual([['Request failed (Error)']]);
    log.mockRestore();
  });

  it('writes one hid.server_problem line for every answered 5xx, coded HttpExceptions included, never for a switched-off 503 or a 4xx', async () => {
    // On stderr (the same CloudWatch log group under ECS), never on stdout.
    const lines: string[] = [];
    const stdoutLines: string[] = [];
    const write = jest.spyOn(process.stderr, 'write').mockImplementation((chunk: unknown) => {
      lines.push(String(chunk));
      return true;
    });
    const stdoutWrite = jest.spyOn(process.stdout, 'write').mockImplementation((chunk: unknown) => {
      stdoutLines.push(String(chunk));
      return true;
    });
    const log = jest.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);
    try {
      for (const path of ['guarded', 'token', 'off', 'missing', 'broken']) {
        await get(`/api/v1/notifications/8f14e45f/${path}`);
      }
    } finally {
      write.mockRestore();
      stdoutWrite.mockRestore();
      log.mockRestore();
    }
    expect(stdoutLines.filter((line) => line.includes('hid.'))).toEqual([]);
    const problems = lines.filter((line) => line.includes('hid.server_problem'));
    expect(problems).toEqual([
      '{"event":"hid.server_problem","status":503,"code":"UNCODED_SERVER_PROBLEM"}\n',
      '{"event":"hid.server_problem","status":503,"code":"NOTIFICATION_WORKLOAD_TOKEN_UNAVAILABLE"}\n',
      '{"event":"hid.server_problem","status":500,"code":"UNCODED_SERVER_PROBLEM"}\n',
    ]);
    // The same shape the six ProblemDetailsFilters write (ops-log.ts reportServerProblemLine), so one Terraform
    // pattern { $.event = "hid.server_problem" && $.status >= 500 } serves notification-api too.
    for (const line of problems) {
      const parsed = JSON.parse(line) as Record<string, unknown>;
      expect(Object.keys(parsed)).toEqual(['event', 'status', 'code']);
      expect(parsed.status).toEqual(expect.any(Number));
      expect(String(parsed.code)).toMatch(/^[A-Z][A-Z0-9_]{1,63}$/);
    }
    expect(problems.join('')).not.toContain('2348000000000');
  });
});
