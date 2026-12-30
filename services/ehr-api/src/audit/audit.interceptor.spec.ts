import { NotFoundException, ServiceUnavailableException, type CallHandler, type ExecutionContext } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { firstValueFrom, throwError } from 'rxjs';
import { answeredProblem, DomainProblem } from '../common/problem';
import { AuditInterceptor } from './audit.interceptor';
import type { AuditService } from './audit.service';

// A failure row carries the status and problem code the ProblemDetailsFilter answers (never the error's message),
// so server errors (status >= 500) can be counted from the database apart from refusals.
class Routes {
  handler() { return undefined; }
}

function executionContext(patientId = 'p'): ExecutionContext {
  const request = { method: 'GET', correlationId: 'audit-interceptor-test', facilityId: 'f',
    route: { path: '/api/v1/patients/:patientId/notes' }, params: { patientId },
    actor: { subject: 'staff:v', accountId: 'a', kind: 'staff', facility: { membershipId: 'm' } },
    header: () => undefined, query: {} };
  return {
    getHandler: () => Routes.prototype.handler, getClass: () => Routes,
    switchToHttp: () => ({ getRequest: () => request, getResponse: () => ({ statusCode: 200 }) }),
  } as unknown as ExecutionContext;
}

describe('AuditInterceptor failure rows', () => {
  const audit = { record: jest.fn().mockResolvedValue(undefined) };
  const interceptor = new AuditInterceptor(new Reflector(), audit as unknown as AuditService);
  beforeEach(() => audit.record.mockClear());

  it.each([
    ['an unexpected error', new TypeError('Cannot read properties of undefined (reading \'Adaeze\')'), 500, 'INTERNAL_ERROR'],
    ['a coded domain problem', new DomainProblem(503, 'CLINICAL_STORE_UNAVAILABLE', 'Records are unavailable'), 503,
      'CLINICAL_STORE_UNAVAILABLE'],
    ['a refusal', new NotFoundException('Patient Adaeze not found'), 404, 'NOT_FOUND'],
  ])('writes the answered status and problem code of %s, never its message', async (_name, error, status, code) => {
    const failing: CallHandler = { handle: () => throwError(() => error) };
    await expect(firstValueFrom(interceptor.intercept(executionContext(), failing))).rejects.toBe(error);
    expect(audit.record).toHaveBeenCalledTimes(1);
    const [row] = audit.record.mock.calls[0]!;
    expect(row.outcome).toBe('failure');
    expect(row.details).toEqual({ method: 'GET', route: '/api/v1/patients/:patientId/notes', status, code,
      durationMs: expect.any(Number) });
    expect(JSON.stringify(row.details)).not.toContain('Adaeze');
  });

  it('names the path\'s patient only when it is a UUID: another id refused the row, and the 400 became a 503', async () => {
    const failing: CallHandler = { handle: () => throwError(() => new NotFoundException()) };
    const patientId = '123E4567-e89b-42d3-a456-426614176002';
    for (const id of [patientId, 'p', '', `${patientId} `, 'undefined', patientId.slice(1)]) {
      await expect(firstValueFrom(interceptor.intercept(executionContext(id), failing))).rejects.toBeInstanceOf(NotFoundException);
    }
    expect(audit.record.mock.calls.map(([row]) => row.patientId)).toEqual([patientId, ...Array(5).fill(undefined)]);
  });

  it('answers with the same status and code as the ProblemDetailsFilter', () => {
    expect(answeredProblem(new Error('x'))).toEqual({ status: 500, code: 'INTERNAL_ERROR' });
    expect(answeredProblem(new ServiceUnavailableException())).toEqual({ status: 503, code: 'DEPENDENCY_UNAVAILABLE' });
    expect(answeredProblem(Object.assign(new Error('x'), { type: 'entity.parse.failed' })))
      .toEqual({ status: 400, code: 'BAD_REQUEST' });
  });
});
