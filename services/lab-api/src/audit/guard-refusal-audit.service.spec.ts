import { HttpException, Logger, NotFoundException, ServiceUnavailableException } from '@nestjs/common';
import { DomainProblem } from '../common/problem';
import type { HidRequest } from '../common/request-context';
import type { AuditEventInput, AuditService } from './audit.service';
import {
  DEFAULT_REFUSAL_AUDIT_LIMITS,
  GuardRefusalAuditService,
  guardRefusal,
  RefusalRateLimiter,
} from './guard-refusal-audit.service';

// The window arithmetic and the service's edges, with no HTTP (guard-refusal-audit.http.spec.ts drives the guard).
const address = (sourceIp: string) => ({ kind: 'address' as const, sourceIp });

describe('RefusalRateLimiter', () => {
  let now = 0;
  const limiter = (perCaller: number, perWindow: number) => new RefusalRateLimiter({ perCaller, perWindow, windowMs: 1_000 }, () => now);
  beforeEach(() => { now = 0; });

  it('admits N refusals per caller in a window, counts the rest against that caller, and starts afresh in the next', () => {
    const limits = limiter(2, 100);
    expect([1, 2, 3, 4].map((n) => limits.admit('address:a', address('a'), 'AUTHENTICATION_REQUIRED', `c-${n}`)))
      .toEqual([true, true, false, false]);
    expect(limits.admit('address:b', address('b'), 'AUTHENTICATION_REQUIRED', 'c-b')).toBe(true);
    now = 999;
    expect(limits.roll()).toEqual([]);
    now = 1_000;
    expect(limits.roll()).toEqual([{ caller: address('a'), suppressed: 2, codes: { AUTHENTICATION_REQUIRED: 2 }, correlationId: 'c-4',
      windowStartedAt: 0, windowEndedAt: 1_000 }]);
    expect(limits.roll(true)).toEqual([]);
    expect(limits.admit('address:a', address('a'), 'AUTHENTICATION_REQUIRED', 'c-5')).toBe(true);
  });

  it('counts every refusal past the window\'s rows in one count for all callers, so its rows and counts stay bounded', () => {
    const limits = limiter(2, 3);
    expect(['x', 'x', 'y'].map((name, n) => limits.admit(`address:${name}`, address(name), 'AUTHENTICATION_REQUIRED', `c-${n}`)))
      .toEqual([true, true, true]);
    // The window's rows are spent. A caller that had all its rows is counted against itself; any other, against all.
    expect(limits.admit('address:x', address('x'), 'AUTHENTICATION_REQUIRED', 'c-x')).toBe(false);
    expect(limits.admit('address:y', address('y'), 'AUTHENTICATION_REQUIRED', 'c-y')).toBe(false);
    const others = Array.from({ length: 50 }, (_, n) => limits.admit(`address:${n}`, address(String(n)), 'PERMISSION_DENIED', `c-o${n}`));
    expect(others.some(Boolean)).toBe(false);
    expect(limits.roll(true)).toEqual([
      { caller: address('x'), suppressed: 1, codes: { AUTHENTICATION_REQUIRED: 1 }, correlationId: 'c-x', windowStartedAt: 0, windowEndedAt: 0 },
      { caller: { kind: 'any' }, suppressed: 51, codes: { AUTHENTICATION_REQUIRED: 1, PERMISSION_DENIED: 50 }, correlationId: 'c-o49',
        windowStartedAt: 0, windowEndedAt: 0 },
    ]);
    // Rows a window can write: perWindow refusals + perWindow / perCaller caller counts + the window's count.
    const bounded = limiter(2, 4);
    let rows = 0;
    for (let n = 0; n < 1_000; n += 1) if (bounded.admit(`address:${n % 7}`, address(String(n % 7)), 'AUTHENTICATION_REQUIRED', 'c')) rows += 1;
    expect(rows + bounded.roll(true).length).toBeLessThanOrEqual(4 + 4 / 2 + 1);
  });

  it('keeps at most 16 codes by name in a count, and the rest as OTHER', () => {
    const limits = limiter(1, 100);
    limits.admit('address:a', address('a'), 'CODE_FIRST', 'c');
    for (let n = 0; n < 20; n += 1) limits.admit('address:a', address('a'), `CODE_${String.fromCharCode(65 + n)}`, 'c');
    const [count] = limits.roll(true);
    expect(Object.keys(count!.codes)).toHaveLength(17);
    expect(count!.codes.OTHER).toBe(4);
    expect(count!.suppressed).toBe(20);
  });
});

describe('guardRefusal', () => {
  it('takes a 4xx with its code, and nothing else', () => {
    expect(guardRefusal(new DomainProblem(401, 'AUTHENTICATION_REQUIRED', 'x'))).toEqual({ status: 401, code: 'AUTHENTICATION_REQUIRED' });
    expect(guardRefusal(new NotFoundException())).toEqual({ status: 404, code: 'HTTP_404' });
    expect(guardRefusal(new DomainProblem(403, 'lower case or <script>', 'x'))).toEqual({ status: 403, code: 'UNRECOGNIZED_CODE' });
    expect(guardRefusal(new DomainProblem(503, 'IDENTITY_SERVICE_UNAVAILABLE', 'x'))).toBeUndefined();
    expect(guardRefusal(new ServiceUnavailableException())).toBeUndefined();
    expect(guardRefusal(new HttpException('moved', 302))).toBeUndefined();
    expect(guardRefusal(new Error('a bug'))).toBeUndefined();
  });
});

describe('GuardRefusalAuditService', () => {
  const written: AuditEventInput[] = [];
  const audit = { recordRefusal: jest.fn(async (event: AuditEventInput) => { written.push(event); }) };
  const incoming = (overrides: Partial<HidRequest> = {}) => ({ correlationId: 'lab-refusal-unit-0001', method: 'POST', ip: '198.51.100.4',
    route: { path: '/api/v1/lab/work-items' }, params: {}, header: () => undefined, ...overrides }) as unknown as HidRequest;
  const warned = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
  beforeEach(() => { written.length = 0; jest.clearAllMocks(); });
  afterAll(() => { warned.mockRestore(); jest.useRealTimers(); });

  it('defaults to 10 rows per caller and 600 per one-minute window', () => {
    expect(DEFAULT_REFUSAL_AUDIT_LIMITS).toEqual({ perCaller: 10, perWindow: 600, windowMs: 60_000 });
  });

  it('records nothing for a guard error that is not a 4xx refusal', async () => {
    const service = new GuardRefusalAuditService(audit as unknown as AuditService);
    await service.record(incoming(), () => 'lab.work-item.accept.request', new DomainProblem(503, 'IDENTITY_SERVICE_UNAVAILABLE', 'x'));
    await service.record(incoming(), () => 'lab.work-item.accept.request', new TypeError('a bug'));
    expect(written).toEqual([]);
  });

  it('never throws, whatever the audit store does, and keeps an action within audit.events\' 160 characters', async () => {
    const failing = { recordRefusal: jest.fn(() => { throw new Error('synchronous failure'); }) };
    const service = new GuardRefusalAuditService(failing as unknown as AuditService);
    await expect(service.record(incoming(), () => 'x'.repeat(400), new DomainProblem(401, 'AUTHENTICATION_REQUIRED', 'x'))).resolves.toBeUndefined();
    expect(failing.recordRefusal).toHaveBeenCalledWith(expect.objectContaining({ action: `auth.refusal.${'x'.repeat(147)}` }));
    expect(warned).toHaveBeenCalledWith(expect.objectContaining({ message: 'Guard refusal audit row was not written', sqlState: 'none' }));
    await expect(service.record(incoming(), () => { throw new Error('no route'); }, new DomainProblem(403, 'PERMISSION_DENIED', 'x')))
      .resolves.toBeUndefined();
    expect(warned).toHaveBeenLastCalledWith({ message: 'Guard refusal audit row was not written', status: 403, code: 'PERMISSION_DENIED',
      correlationId: 'lab-refusal-unit-0001', sqlState: 'none', failure: 'Error' });
  });

  it('writes a window\'s count on its timer, though no refusal follows', async () => {
    jest.useFakeTimers({ now: Date.parse('2026-12-07T10:00:00.000Z') });
    const service = new GuardRefusalAuditService(audit as unknown as AuditService, { perCaller: 1, perWindow: 10, windowMs: 1_000 });
    service.onModuleInit();
    for (let n = 0; n < 3; n += 1) {
      await service.record(incoming(), () => 'lab.work-item.accept.request', new DomainProblem(401, 'AUTHENTICATION_REQUIRED', 'x'));
    }
    expect(written.map((event) => event.action)).toEqual(['auth.refusal.lab.work-item.accept.request']);
    await jest.advanceTimersByTimeAsync(1_000);
    expect(written.map((event) => [event.action, event.details?.suppressed, event.sourceIp]))
      .toEqual([['auth.refusal.lab.work-item.accept.request', undefined, '198.51.100.4'], ['auth.refusal.suppressed', 2, '198.51.100.4']]);
    await service.onModuleDestroy();
    expect(written).toHaveLength(2);
    jest.useRealTimers();
  });
});
