import { Logger } from '@nestjs/common';
import type { ArgumentsHost } from '@nestjs/common';
import type { Response } from 'express';
import type { HidRequest } from './request-context';
import { DomainProblem, ProblemDetailsFilter } from './problem';

describe('ProblemDetailsFilter PHI safety', () => {
  it('does not log or echo a raw exception, stack, concrete patient path, or query string', () => {
    const patientId = '50000000-0000-4000-8000-000000000001';
    const secret = 'sensitive-upstream-sql-value';
    const request = {
      correlationId: '01J5A2C3D4E5F6G7H8J9K0MNPQ',
      method: 'GET',
      path: `/api/v1/ehr/patients/${patientId}/encounters`,
      originalUrl: `/api/v1/ehr/patients/${patientId}/encounters?search=${secret}`,
      route: { path: '/ehr/patients/:patientId/encounters' },
    } as unknown as HidRequest;
    const response = {
      status: jest.fn().mockReturnThis(),
      type: jest.fn().mockReturnThis(),
      json: jest.fn().mockReturnThis(),
    } as unknown as Response;
    const host = {
      switchToHttp: () => ({
        getRequest: () => request,
        getResponse: () => response,
      }),
    } as unknown as ArgumentsHost;
    const log = jest.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);

    new ProblemDetailsFilter().catch(new Error(`${secret} at ${request.path}\nstack:${patientId}`), host);

    const logged = JSON.stringify(log.mock.calls);
    expect(logged).not.toContain(secret);
    expect(logged).not.toContain(patientId);
    expect(logged).not.toContain(request.path);
    expect(logged).toContain('/ehr/patients/:patientId/encounters');
    const problem = (response.json as jest.Mock).mock.calls[0]?.[0] as { instance: string; detail: string };
    expect(problem.instance).toBe(`urn:hid:request:${request.correlationId}`);
    expect(JSON.stringify(problem)).not.toContain(secret);
    expect(JSON.stringify(problem)).not.toContain(patientId);
  });

  it('normalizes an oversized JSON body to RFC7807 413 without echoing parser content', () => {
    const request = {
      correlationId: '01J5A2C3D4E5F6G7H8J9K0MNPQ',
      method: 'POST',
      route: { path: '/ehr/patients/:patientId/encounters/:encounterId/clinical-notes' },
    } as unknown as HidRequest;
    const response = {
      status: jest.fn().mockReturnThis(),
      type: jest.fn().mockReturnThis(),
      json: jest.fn().mockReturnThis(),
    } as unknown as Response;
    const host = {
      switchToHttp: () => ({ getRequest: () => request, getResponse: () => response }),
    } as unknown as ArgumentsHost;
    const parserError = Object.assign(new Error('raw oversized clinical note content'), {
      type: 'entity.too.large',
      status: 413,
    });

    new ProblemDetailsFilter().catch(parserError, host);

    expect(response.status).toHaveBeenCalledWith(413);
    expect(response.type).toHaveBeenCalledWith('application/problem+json');
    const problem = (response.json as jest.Mock).mock.calls[0]?.[0] as { status: number; code: string; detail: string };
    expect(problem).toMatchObject({ status: 413, code: 'PAYLOAD_TOO_LARGE' });
    expect(JSON.stringify(problem)).not.toContain('raw oversized clinical note content');
  });

  it('sends a domain problem\'s extension members at the top level, never one that replaces a standard member (D17)', () => {
    const request = { correlationId: '01J5A2C3D4E5F6G7H8J9K0MNPQ', method: 'POST',
      route: { path: '/admin/wrong-patient-reports/:reportId/review' } } as unknown as HidRequest;
    const response = { status: jest.fn().mockReturnThis(), type: jest.fn().mockReturnThis(), json: jest.fn().mockReturnThis() } as
      unknown as Response;
    const host = { switchToHttp: () => ({ getRequest: () => request, getResponse: () => response }) } as unknown as ArgumentsHost;
    new ProblemDetailsFilter().catch(new DomainProblem(400, 'WRONG_PATIENT_REVIEW_REFERRAL_REQUIRED', 'Refer it first', undefined,
      { extensions: { required: 'referred_to_dpo', code: 'OTHER', status: 200, detail: 'x', correlationId: 'x' } }), host);
    const problem = (response.json as jest.Mock).mock.calls[0]?.[0] as Record<string, unknown>;
    expect(problem).toMatchObject({ status: 400, code: 'WRONG_PATIENT_REVIEW_REFERRAL_REQUIRED', detail: 'Refer it first',
      correlationId: '01J5A2C3D4E5F6G7H8J9K0MNPQ', required: 'referred_to_dpo' });
    expect(problem).not.toHaveProperty('extensions');
    new ProblemDetailsFilter().catch(new DomainProblem(400, 'BAD', 'No extensions'), host);
    expect(Object.keys((response.json as jest.Mock).mock.calls[1]?.[0] as object)).toEqual(['type', 'title', 'status', 'detail',
      'instance', 'correlationId', 'code']);
  });

  it('sends a list of strings as an extension member (ID-8b `open`), and drops a list holding anything else', () => {
    const request = { correlationId: '01J5A2C3D4E5F6G7H8J9K0MNPQ', method: 'POST',
      route: { path: '/identity/patient-merges/:mergeId/approve' } } as unknown as HidRequest;
    const response = { status: jest.fn().mockReturnThis(), type: jest.fn().mockReturnThis(), json: jest.fn().mockReturnThis() } as
      unknown as Response;
    const host = { switchToHttp: () => ({ getRequest: () => request, getResponse: () => response }) } as unknown as ArgumentsHost;
    const open = ['waiting_list', 'appointments'];
    new ProblemDetailsFilter().catch(new DomainProblem(409, 'MERGE_SOURCE_IN_CARE', 'Still in care', undefined,
      { extensions: { open, errors: ['x'], mixed: ['a', 1] as unknown as string[] } }), host);
    const problem = (response.json as jest.Mock).mock.calls[0]?.[0] as Record<string, unknown>;
    expect(problem).toMatchObject({ status: 409, code: 'MERGE_SOURCE_IN_CARE', open: ['waiting_list', 'appointments'] });
    // A copy, never the problem's own list; no standard member replaced; a mixed list is not sent.
    expect(problem.open).not.toBe(open);
    expect(problem).not.toHaveProperty('errors');
    expect(problem).not.toHaveProperty('mixed');
  });
});
