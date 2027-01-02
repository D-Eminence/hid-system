jest.mock('jose', () => ({ createRemoteJWKSet: jest.fn(), jwtVerify: jest.fn() }));

import { randomUUID } from 'node:crypto';
import { type INestApplication, ValidationPipe } from '@nestjs/common';
import { APP_GUARD, APP_INTERCEPTOR, Reflector } from '@nestjs/core';
import { Test } from '@nestjs/testing';
import type { NextFunction, Response } from 'express';
import request from 'supertest';
import { AuditInterceptor } from '../audit/audit.interceptor';
import { AuditService } from '../audit/audit.service';
import { SecurityGuard } from '../auth/security.guard';
import { TokenService } from '../auth/token.service';
import { DomainProblem, ProblemDetailsFilter } from '../common/problem';
import type { ActorContext, FacilityAssignment, HidRequest } from '../common/request-context';
import { resetEnvironmentForTests } from '../config/environment';
import { DatabaseService } from '../database/database.service';
import { HidCodeGenerator } from './hid-code-generator.service';
import { NinIdentifierProtector } from './nin-identifier-protector';
import { NinProviderBreaker } from './nin-provider-breaker';
import { NinRegistrationController } from './nin-registration.controller';
import { NinRegistrationService } from './nin-registration.service';
import { NIN_VERIFICATION_PROVIDER } from './nin.types';

/**
 * POST /api/v1/identity/registration-cases/{caseId}/close over HTTP with the real
 * security guard, audit interceptor, the global validation pipe as main.ts
 * sets it, and the problem filter, on a fake database. The service itself is
 * stubbed: what closing does is tested in nin-registration's own specs.
 * Fictional people and identifiers only.
 */
const facilityId = '0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
const membershipId = 'c3d4e5f6-a7b8-4c9d-8e0f-1a2b3c4d5e6f';
const accountId = 'f0e1d2c3-b4a5-4968-8776-655443322110';
const caseId = '1a2b3c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d';

function deskAt(permissions: string[]): ActorContext {
  const facility: FacilityAssignment = { id: facilityId, membershipId, organizationId: '10000000-0000-4000-8000-000000000001',
    name: 'Synthetic Clinic', roles: ['receptionist'], permissions, isPrimary: true };
  return { kind: 'staff', id: 'staff:desk', subject: 'synthetic:desk', accountId, roles: ['receptionist'], permissions,
    platformRoles: [], platformPermissions: [], facilityIds: [facilityId], facilities: [facility], facility,
    authenticationMethod: 'local' };
}

describe('closing a registration with a NIN over HTTP', () => {
  const originalEnvironment = { ...process.env };
  let app: INestApplication;
  const respond = jest.fn(async (sql: string, values: unknown[] = []) => {
    if (sql.includes('platform.control_enabled($1)')) return { rows: [{ enabled: values[0] !== 'maintenance_mode' }] };
    return { rows: [] };
  });
  const database = {
    query: respond,
    withTransaction: jest.fn(async (_context: unknown, work: (client: unknown) => Promise<unknown>) => work({ query: respond })),
  };
  const tokens = { verify: jest.fn(), verifyCsrf: jest.fn() };
  const audit = { record: jest.fn(), recordWithClient: jest.fn() };

  beforeEach(async () => {
    Object.assign(process.env, {
      NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid',
      CORS_ORIGINS: 'https://ehr.healthidentitydirectory.com',
      AUTH_MODE: 'local', AUTH_SIGNING_SECRET: '01234567890123456789012345678901',
      AUTH_LOGIN_PEPPER: 'abcdefghijklmnopqrstuvwxyz123456', AUTH_COOKIE_SECURE: 'true', NIN_PROVIDER_MODE: 'test',
    });
    resetEnvironmentForTests();
    jest.clearAllMocks();
    tokens.verify.mockResolvedValue({ actor: deskAt(['identity.registration.approve']), claims: {} });
    tokens.verifyCsrf.mockReturnValue(true);
    audit.record.mockResolvedValue(undefined);
    audit.recordWithClient.mockResolvedValue(undefined);
    const moduleRef = await Test.createTestingModule({
      controllers: [NinRegistrationController],
      providers: [
        NinRegistrationService, NinProviderBreaker,
        { provide: DatabaseService, useValue: database },
        { provide: TokenService, useValue: tokens },
        { provide: AuditService, useValue: audit },
        { provide: NinIdentifierProtector, useValue: {} },
        { provide: HidCodeGenerator, useValue: {} },
        { provide: NIN_VERIFICATION_PROVIDER, useValue: { name: 'deterministic-test', verify: jest.fn() } },
        { provide: APP_GUARD, useFactory: (reflector: Reflector) => new SecurityGuard(reflector,
          tokens as unknown as TokenService, audit as unknown as AuditService, database as unknown as DatabaseService),
        inject: [Reflector] },
        { provide: APP_INTERCEPTOR, useFactory: (reflector: Reflector) => new AuditInterceptor(reflector,
          audit as unknown as AuditService), inject: [Reflector] },
      ],
    }).compile();
    app = moduleRef.createNestApplication({ logger: false });
    app.setGlobalPrefix('api/v1');
    app.use((incoming: HidRequest, _response: Response, next: NextFunction) => {
      incoming.correlationId = randomUUID();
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
    for (const key of Object.keys(process.env)) if (!(key in originalEnvironment)) delete process.env[key];
    Object.assign(process.env, originalEnvironment);
    resetEnvironmentForTests();
  });

  const key = '6f0f7a52-3c0f-4b55-9c42-0c8f3d1f2a10';
  const body = { expectedVersion: 2, reason: 'The patient left before the check', purpose: 'healthcare-operations' };
  const close = (input: object, headers: Record<string, string> = {}, id = caseId) => {
    const call = request(app.getHttpServer()).post(`/api/v1/identity/registration-cases/${id}/close`)
      .set('Authorization', 'Bearer synthetic').set('X-Facility-ID', facilityId)
      .set('X-Purpose-Of-Use', 'healthcare-operations');
    for (const [name, value] of Object.entries({ 'Idempotency-Key': key, ...headers })) if (value) void call.set(name, value);
    return call.send(input);
  };
  const stub = () => jest.spyOn(NinRegistrationService.prototype, 'close')
    .mockResolvedValue({ caseId, status: 'cancelled', version: 3 } as never);

  afterEach(() => jest.restoreAllMocks());

  it('takes the version, the reason and the purpose, and answers the closed case', async () => {
    const service = stub();
    const answer = await close({ ...body, reason: '  The patient left before the check ' });
    expect(answer.status).toBe(201);
    expect(answer.body).toEqual({ caseId, status: 'cancelled', version: 3 });
    expect(service).toHaveBeenCalledTimes(1);
    expect(service.mock.calls[0]?.slice(0, 3)).toEqual([caseId, body, key]);
    expect(service.mock.calls[0]?.[3]).toMatchObject({ purposeOfUse: 'healthcare-operations', membershipId });
  });

  it.each([
    ['no reason', { reason: undefined }, 'reason'],
    ['a short reason', { reason: ' short  ' }, 'reason'],
    ['no version', { expectedVersion: undefined }, 'expectedVersion'],
    ['another purpose', { purpose: 'treatment' }, 'purpose'],
    ['a field it does not know', { patientId: caseId }, 'patientId'],
  ])('refuses %s with 400 and closes nothing', async (_name, change, field) => {
    const service = stub();
    const answer = await close({ ...body, ...change });
    expect(answer.status).toBe(400);
    expect(answer.body).toMatchObject({ code: 'VALIDATION_FAILED', errors: [{ field }] });
    expect(service).not.toHaveBeenCalled();
  });

  it('refuses a request without an idempotency key and a case id that is not one', async () => {
    const service = stub();
    expect((await close(body, { 'Idempotency-Key': '' })).status).toBe(400);
    expect((await close(body, {}, 'not-a-case')).status).toBe(400);
    expect(service).not.toHaveBeenCalled();
  });

  it('is for approvers only', async () => {
    tokens.verify.mockResolvedValue({ actor: deskAt(['identity.registration.write']), claims: {} });
    const service = stub();
    expect((await close(body)).status).toBe(403);
    expect(service).not.toHaveBeenCalled();
  });
});
