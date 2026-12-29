import 'reflect-metadata';
import { type ExecutionContext, type INestApplication, Module, ValidationPipe } from '@nestjs/common';
import { APP_GUARD } from '@nestjs/core';
import { Test } from '@nestjs/testing';
import request from 'supertest';
import { DomainProblem, ProblemDetailsFilter } from '../common/problem';
import type { ActorContext, HidRequest } from '../common/request-context';
import { LabExecutionsController } from './lab-executions.controller';
import { LabExecutionsService } from './lab-executions.service';

// The check body of owner decision 33.3 (migration 0179) over HTTP, with the global ValidationPipe exactly as main.ts
// sets it: selfCheck is an optional boolean on verify only; release still refuses it. Both routes answer 201, as
// before. The service is a fake, so a 400 here never reaches the database.
const facilityId = '10000000-0000-4000-8000-000000000001';
const resultId = 'b0000000-0000-4000-8000-000000000001';
const permissions = ['lab.result.verify', 'lab.result.release'];
const actor: ActorContext = { kind: 'staff', id: 'staff:lab', subject: 'staff:lab', accountId: '20000000-0000-4000-8000-000000000001',
  roles: ['lab'], permissions, facilityIds: [facilityId], authenticationMethod: 'local',
  facilities: [{ id: facilityId, membershipId: '40000000-0000-4000-8000-000000000001',
    organizationId: '30000000-0000-4000-8000-000000000001', name: 'Synthetic Laboratory', roles: ['lab'], permissions, isPrimary: true }] };
const executions = { verifyResult: jest.fn(async () => ({ id: resultId })), releaseResult: jest.fn(async () => ({ id: resultId })) };
const guard = { canActivate: jest.fn((execution: ExecutionContext) => {
  const incoming = execution.switchToHttp().getRequest<HidRequest>();
  incoming.actor = { ...actor, facility: actor.facilities[0], permissions };
  incoming.facilityId = facilityId;
  incoming.correlationId = 'lab-verify-body-0001';
  return true;
}) };

@Module({
  controllers: [LabExecutionsController],
  providers: [{ provide: LabExecutionsService, useValue: executions }, { provide: APP_GUARD, useFactory: () => guard }],
})
class LabVerifyHttpModule {}

describe('POST lab/results/:id/verify and /release bodies (owner decision 33.3, 0179)', () => {
  let app: INestApplication;
  beforeEach(async () => {
    jest.clearAllMocks();
    const moduleRef = await Test.createTestingModule({ imports: [LabVerifyHttpModule] }).compile();
    app = moduleRef.createNestApplication({ logger: false });
    app.setGlobalPrefix('api/v1');
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, forbidUnknownValues: true,
      transform: true, transformOptions: { enableImplicitConversion: false }, stopAtFirstError: false,
      exceptionFactory: (errors) => new DomainProblem(400, 'VALIDATION_FAILED', 'One or more request fields are invalid.',
        errors.map((error) => ({ field: error.property, messages: Object.values(error.constraints ?? {}) }))) }));
    app.useGlobalFilters(new ProblemDetailsFilter());
    await app.init();
  });
  afterEach(async () => { await app.close(); });

  const base = { expectedResultVersion: 1, occurredAt: '2026-11-03T10:00:00Z', reason: 'Only scientist on duty today' };
  const post = (operation: 'verify' | 'release', body: Record<string, unknown>) => request(app.getHttpServer())
    .post(`/api/v1/lab/results/${resultId}/${operation}`).set('Authorization', 'Bearer synthetic')
    .set('X-Facility-ID', facilityId).set('X-Purpose-Of-Use', 'direct-care').set('Idempotency-Key', 'verify-body-key-00001')
    .send(body);

  it.each([[{ selfCheck: true }, true], [{ selfCheck: false }, false], [{}, undefined]])(
    'verify accepts %j and passes selfCheck on as sent', async (extra, expected) => {
      const answer = await post('verify', { ...base, ...extra });
      expect(answer.status).toBe(201);
      expect(executions.verifyResult).toHaveBeenCalledTimes(1);
      const input = (executions.verifyResult.mock.calls[0] as unknown[])[2] as Record<string, unknown>;
      expect(input.selfCheck).toBe(expected);
      expect(input.reason).toBe(base.reason);
      // Nothing else reaches the service (a DTO may carry selfCheck as an own key left undefined: the service
      // digests an ordinary check from its three fields, lab-executions.service.spec.ts).
      expect(Object.entries(input).filter(([, value]) => value !== undefined).map(([name]) => name).sort())
        .toEqual(['expectedResultVersion', 'occurredAt', 'reason', ...(expected === undefined ? [] : ['selfCheck'])]);
    });

  it.each([['true'], [1], [0], [null], [{}], [[true]]])('verify refuses selfCheck %j with 400 VALIDATION_FAILED before the service',
    async (value) => {
      const answer = await post('verify', { ...base, selfCheck: value });
      expect(answer.status).toBe(400);
      expect(answer.body).toMatchObject({ code: 'VALIDATION_FAILED' });
      expect(JSON.stringify(answer.body)).toContain('selfCheck');
      expect(executions.verifyResult).not.toHaveBeenCalled();
    });

  it('a self-check keeps the check\'s own reason rules in the body (3 to 500); the 10 is the service\'s', async () => {
    const short = await post('verify', { ...base, reason: 'OK', selfCheck: true });
    expect([short.status, short.body.code]).toEqual([400, 'VALIDATION_FAILED']);
    const long = await post('verify', { ...base, reason: 'r'.repeat(501), selfCheck: true });
    expect([long.status, long.body.code]).toEqual([400, 'VALIDATION_FAILED']);
    expect(executions.verifyResult).not.toHaveBeenCalled();
    const nine = await post('verify', { ...base, reason: 'Nine char', selfCheck: true });
    expect(nine.status).toBe(201);
    expect(executions.verifyResult).toHaveBeenCalledTimes(1);
  });

  // The check's own rule counts its 3 after trimming and its 500 before trimming (as class-validator counts, without
  // the variation selectors), so a self-check reason of only whitespace, or of 2 characters in 10 with the spaces, is
  // VALIDATION_FAILED here and never reaches the service's 10 to 500 (LAB_RESULT_SELF_CHECK_REASON_INVALID).
  it.each([['ten spaces', ' '.repeat(10)], ['ab in spaces', '    ab    '], ['whitespace of every kind', '\t\n 　﻿    '],
    ['500 letters and a space', `${'r'.repeat(500)} `]])(
    'a self-check reason of %s is 400 VALIDATION_FAILED before the service', async (_name, reason) => {
      const answer = await post('verify', { ...base, reason, selfCheck: true });
      expect([answer.status, answer.body.code]).toEqual([400, 'VALIDATION_FAILED']);
      expect(JSON.stringify(answer.body)).toContain('reason');
      expect(executions.verifyResult).not.toHaveBeenCalled();
    });

  it('a self-check reason the check\'s own rule counts as 500 or fewer reaches the service, which counts code points', async () => {
    // 300 "✔️" are 600 code points; class-validator's MaxLength counts 300, so the body passes and the service's
    // 10 to 500 (in code points) is what refuses it, with LAB_RESULT_SELF_CHECK_REASON_INVALID.
    const reason = '✔️'.repeat(300);
    const answer = await post('verify', { ...base, reason, selfCheck: true });
    expect(answer.status).toBe(201);
    expect(executions.verifyResult).toHaveBeenCalledTimes(1);
    expect(((executions.verifyResult.mock.calls[0] as unknown[])[2] as Record<string, unknown>).reason).toBe(reason);
  });

  it('answers the service\'s refusals as problems with their codes', async () => {
    for (const [status, code] of [[400, 'LAB_RESULT_SELF_CHECK_REASON_INVALID'], [409, 'LAB_RESULT_SELF_CHECK_REASON_REQUIRED'],
      [409, 'LAB_RESULT_SECOND_CHECK_REQUIRED'], [409, 'LAB_RESULT_SELF_CHECK_NOT_YOURS'],
      [409, 'LAB_RESULT_VERIFIER_NOT_INDEPENDENT']] as const) {
      executions.verifyResult.mockRejectedValueOnce(new DomainProblem(status, code, 'Synthetic words'));
      const answer = await post('verify', { ...base, selfCheck: true });
      expect([answer.status, answer.body.code]).toEqual([status, code]);
    }
  });

  it('release keeps its body: selfCheck is refused with 400, the ordinary body passes', async () => {
    const refused = await post('release', { ...base, selfCheck: true });
    expect(refused.status).toBe(400);
    expect(refused.body).toMatchObject({ code: 'VALIDATION_FAILED' });
    expect(executions.releaseResult).not.toHaveBeenCalled();
    const released = await post('release', base);
    expect(released.status).toBe(201);
    expect(executions.releaseResult).toHaveBeenCalledTimes(1);
  });

  it('answers the release\'s refusals as problems with their codes', async () => {
    for (const code of ['LAB_RESULT_SECOND_PERSON_RELEASE_REQUIRED', 'RESULT_NOT_VERIFIED', 'ORDER_ROUTE_CLOSED']) {
      executions.releaseResult.mockRejectedValueOnce(new DomainProblem(409, code, 'Synthetic words'));
      const answer = await post('release', base);
      expect([answer.status, answer.body.code]).toEqual([409, code]);
    }
  });
});
