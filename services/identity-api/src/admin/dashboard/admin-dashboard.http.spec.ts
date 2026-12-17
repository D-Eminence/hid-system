jest.mock('jose', () => ({ createRemoteJWKSet: jest.fn(), jwtVerify: jest.fn(), SignJWT: jest.fn() }));

import { type INestApplication, ValidationPipe } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import type { NextFunction, Response } from 'express';
import request from 'supertest';
import { DomainProblem, ProblemDetailsFilter } from '../../common/problem';
import type { HidRequest } from '../../common/request-context';
import { AdminActivityService } from './activity.service';
import { AdminDashboardController } from './admin-dashboard.controller';
import { SecurityFindingsService } from './security-findings.service';
import { SystemHealthService } from './system-health.service';

/**
 * The super admin's dashboard routes over HTTP, with the global validation pipe as main.ts sets it and the problem
 * filter: an unexpected query parameter is refused with 400 VALIDATION_FAILED on every route, before any service runs,
 * like overview/activity's ?patientId=x. Guards and audit are covered by admin-dashboard.spec.ts. Fictional data only.
 */
describe('AdminDashboardController over HTTP', () => {
  let app: INestApplication;
  const health = { health: jest.fn(async () => ({ generatedAt: '2026-12-09T10:00:00.000Z' })) };
  const activity = { activity: jest.fn(async () => ({ days: 30 })) };
  const findings = { findings: jest.fn(async () => ({ state: 'unavailable', reason: 'NOT_FOUND' })) };

  beforeEach(async () => {
    jest.clearAllMocks();
    const moduleRef = await Test.createTestingModule({
      controllers: [AdminDashboardController],
      providers: [
        { provide: SystemHealthService, useValue: health },
        { provide: AdminActivityService, useValue: activity },
        { provide: SecurityFindingsService, useValue: findings },
      ],
    }).compile();
    app = moduleRef.createNestApplication({ logger: false });
    app.setGlobalPrefix('api/v1');
    app.use((incoming: HidRequest, _response: Response, next: NextFunction) => {
      incoming.correlationId = 'dashboard-http-correlation-0001';
      incoming.actor = { kind: 'staff', platformPermissions: ['platform.admin.access', 'platform.dashboard.read'] } as never;
      next();
    });
    // As main.ts sets it.
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, forbidUnknownValues: true,
      transform: true, transformOptions: { enableImplicitConversion: false }, stopAtFirstError: false,
      exceptionFactory: (errors) => new DomainProblem(400, 'VALIDATION_FAILED', 'One or more request fields are invalid.',
        errors.map((error) => ({ field: error.property, messages: Object.values(error.constraints ?? {}) }))) }));
    app.useGlobalFilters(new ProblemDetailsFilter());
    await app.init();
  });

  afterEach(async () => {
    await app.close();
  });

  const get = (path: string) => request(app.getHttpServer()).get(`/api/v1/admin/${path}`);

  it('answers the security findings with no query string, never cached', async () => {
    const answer = await get('operations/security-findings');
    expect(answer.status).toBe(200);
    expect(answer.headers['cache-control']).toBe('no-store');
    expect(answer.body).toEqual({ state: 'unavailable', reason: 'NOT_FOUND' });
    expect(findings.findings).toHaveBeenCalledTimes(1);
  });

  it('answers System health with no query string', async () => {
    const answer = await get('operations/health');
    expect(answer.status).toBe(200);
    expect(health.health).toHaveBeenCalledTimes(1);
  });

  it.each([
    ['operations/security-findings', '?patientId=x'],
    ['operations/security-findings', '?unexpected=1&patientId=x'],
    ['operations/security-findings', '?days=30'],
    ['operations/health', '?patientId=x'],
    ['overview/activity', '?days=30&patientId=x'],
  ])('refuses %s%s with 400 VALIDATION_FAILED before any service runs', async (path, query) => {
    const answer = await get(`${path}${query}`);
    expect(answer.status).toBe(400);
    expect(answer.body).toMatchObject({ code: 'VALIDATION_FAILED' });
    expect(JSON.stringify(answer.body)).not.toContain('NOT_FOUND');
    expect(findings.findings).not.toHaveBeenCalled();
    expect(health.health).not.toHaveBeenCalled();
    expect(activity.activity).not.toHaveBeenCalled();
  });

  it('names the refused field, never its value', async () => {
    const answer = await get('operations/security-findings?patientName=Ada%20Fictional');
    expect(answer.status).toBe(400);
    expect(answer.body.errors).toEqual([{ field: 'patientName', messages: ['property patientName should not exist'] }]);
    expect(JSON.stringify(answer.body)).not.toContain('Fictional');
  });
});
