import { HttpException, Logger, NotFoundException, ServiceUnavailableException } from '@nestjs/common';
import { DomainProblem } from '../common/problem';
import type { ActorContext, HidRequest } from '../common/request-context';
import type { AuditEventInput, AuditService } from './audit.service';
import {
  callerOf,
  DEFAULT_REFUSAL_AUDIT_LIMITS,
  GuardRefusalAuditService,
  guardRefusal,
  RefusalRateLimiter,
} from './guard-refusal-audit.service';

// The window arithmetic and the service's edges, with no HTTP (guard-refusal-audit.http.spec.ts drives the guard).
const address = (sourceIp: string) => ({ kind: 'address' as const, sourceIp });
const accountId = (n: number) => `1a258000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const account = (n: number) => ({ kind: 'account' as const, actor: { kind: 'staff' as const, subject: `synthetic:unit-${n}`, accountId: accountId(n) } });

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

  it('counts every refusal past the window\'s rows against its caller when it had a row, else in one count for all, so rows and counts stay bounded', () => {
    const limits = limiter(2, 3);
    expect(['x', 'x', 'y'].map((name, n) => limits.admit(`address:${name}`, address(name), 'AUTHENTICATION_REQUIRED', `c-${n}`)))
      .toEqual([true, true, true]);
    // The addresses' rows are spent. A caller that had a row is counted against itself (y had one of its two); any other, against all.
    expect(limits.admit('address:x', address('x'), 'AUTHENTICATION_REQUIRED', 'c-x')).toBe(false);
    expect(limits.admit('address:y', address('y'), 'AUTHENTICATION_REQUIRED', 'c-y')).toBe(false);
    const others = Array.from({ length: 50 }, (_, n) => limits.admit(`address:${n}`, address(String(n)), 'PERMISSION_DENIED', `c-o${n}`));
    expect(others.some(Boolean)).toBe(false);
    expect(limits.roll(true)).toEqual([
      { caller: address('x'), suppressed: 1, codes: { AUTHENTICATION_REQUIRED: 1 }, correlationId: 'c-x', windowStartedAt: 0, windowEndedAt: 0 },
      { caller: address('y'), suppressed: 1, codes: { AUTHENTICATION_REQUIRED: 1 }, correlationId: 'c-y', windowStartedAt: 0, windowEndedAt: 0 },
      { caller: { kind: 'any-address' }, suppressed: 50, codes: { PERMISSION_DENIED: 50 }, correlationId: 'c-o49',
        windowStartedAt: 0, windowEndedAt: 0 },
    ]);
    // Rows a window can write: for each kind of caller, perWindow refusals + a count for each caller that had one + the kind's count.
    const bounded = limiter(2, 4);
    let rows = 0;
    for (let n = 0; n < 1_000; n += 1) {
      if (bounded.admit(`address:${n % 7}`, address(String(n % 7)), 'AUTHENTICATION_REQUIRED', 'c')) rows += 1;
      if (bounded.admit(`account:${n % 9}`, account(n % 9), 'PERMISSION_DENIED', 'c')) rows += 1;
    }
    expect(rows + bounded.roll(true).length).toBeLessThanOrEqual(2 * (4 + 4 + 1));
  });

  it('keeps the accounts\' rows apart from the addresses\', so a flood of 401s cannot take an account\'s first row (review R1)', () => {
    const limits = new RefusalRateLimiter(DEFAULT_REFUSAL_AUDIT_LIMITS, () => now);
    for (let n = 0; n < 5_000; n += 1) {
      const { key, caller } = callerOf(undefined, `2001:db8:${(n % 1_000).toString(16)}:2::${(n % 7).toString(16)}`);
      limits.admit(key, caller, 'AUTHENTICATION_REQUIRED', `c-${n}`);
    }
    const prober = callerOf({ kind: 'staff', subject: 'synthetic:unit-prober', accountId: accountId(99) }, '192.0.2.50');
    expect(limits.admit(prober.key, prober.caller, 'FACILITY_ACCESS_DENIED', 'c-prober')).toBe(true);
  });

  it('counts an account that had a row against itself once the window is spent, so its count names it (review R7)', () => {
    const limits = limiter(10, 4);
    for (let n = 0; n < 3; n += 1) expect(limits.admit(`account:${accountId(77)}`, account(77), 'PERMISSION_DENIED', `c-${n}`)).toBe(true);
    for (let n = 0; n < 600; n += 1) limits.admit(`address:${n}`, address(String(n)), 'AUTHENTICATION_REQUIRED', `a-${n}`);
    expect(limits.admit(`account:${accountId(78)}`, account(78), 'PERMISSION_DENIED', 'c-78')).toBe(true);
    // The accounts' rows are spent now: account 77 is counted against itself, a new account against all accounts, by id.
    for (let n = 0; n < 5; n += 1) expect(limits.admit(`account:${accountId(77)}`, account(77), 'FACILITY_ACCESS_DENIED', `p-${n}`)).toBe(false);
    expect(limits.admit(`account:${accountId(79)}`, account(79), 'FACILITY_ACCESS_DENIED', 'c-79')).toBe(false);
    const ended = limits.roll(true);
    expect(ended.filter((count) => count.caller.kind !== 'any-address')).toEqual([
      { caller: account(77), suppressed: 5, codes: { FACILITY_ACCESS_DENIED: 5 }, correlationId: 'p-4', windowStartedAt: 0, windowEndedAt: 0 },
      { caller: { kind: 'any-account' }, suppressed: 1, codes: { FACILITY_ACCESS_DENIED: 1 }, correlationId: 'c-79',
        accountIds: [accountId(79)], accountsTruncated: false, windowStartedAt: 0, windowEndedAt: 0 },
    ]);
  });

  it('names at most 50 accounts in the accounts\' count, and says when it left some out', () => {
    const limits = limiter(1, 1);
    expect(limits.admit(`account:${accountId(0)}`, account(0), 'PERMISSION_DENIED', 'c')).toBe(true);
    for (let n = 1; n <= 60; n += 1) limits.admit(`account:${accountId(n)}`, account(n), 'PERMISSION_DENIED', 'c');
    limits.admit(`account:${accountId(1)}`, account(1), 'PERMISSION_DENIED', 'c');
    const [count] = limits.roll(true).filter((ended) => ended.caller.kind === 'any-account');
    expect(count).toEqual(expect.objectContaining({ suppressed: 61, accountsTruncated: true }));
    expect(count!.accountIds).toEqual(Array.from({ length: 50 }, (_, n) => accountId(n + 1)));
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

describe('callerOf', () => {
  it('keys an account by its id, an IPv4 address as it is, and an IPv6 address by its /64', () => {
    expect(callerOf({ kind: 'staff', subject: 'synthetic:unit', accountId: accountId(1) }, '2001:db8::1'))
      .toEqual({ key: `account:${accountId(1)}`,
        caller: { kind: 'account', actor: { kind: 'staff', subject: 'synthetic:unit', accountId: accountId(1) } } });
    expect(callerOf(undefined, '198.51.100.4')).toEqual({ key: 'address:198.51.100.4', caller: address('198.51.100.4') });
    const sameSlash64 = ['2001:db8:1:2::', '2001:DB8:1:2::257', '2001:0db8:0001:0002:ffff:ffff:ffff:ffff', '2001:db8:1:2:0:0:0:9%eth0',
      '2001:db8:1:2::192.0.2.1'];
    for (const ip of sameSlash64) {
      expect(callerOf(undefined, ip)).toEqual({ key: 'address:2001:db8:1:2::/64',
        caller: { kind: 'address', sourceIp: ip, addressPrefix: '2001:db8:1:2::/64' } });
    }
    expect(callerOf(undefined, '2001:db8:1:3::1').key).toBe('address:2001:db8:1:3::/64');
    expect(callerOf(undefined, '::1').key).toBe('address:0:0:0:0::/64');
    // An IPv4-mapped address is its IPv4 address, in either form.
    expect(callerOf(undefined, '::ffff:198.51.100.4')).toEqual({ key: 'address:198.51.100.4', caller: address('::ffff:198.51.100.4') });
    expect(callerOf(undefined, '::FFFF:c633:6404').key).toBe('address:198.51.100.4');
    expect(callerOf(undefined, undefined)).toEqual({ key: 'address:unknown', caller: { kind: 'address', sourceIp: undefined } });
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

  it('defaults to 10 rows per caller and 600 per kind of caller in a one-minute window, and waits 200 ms for a row', () => {
    expect(DEFAULT_REFUSAL_AUDIT_LIMITS).toEqual({ perCaller: 10, perWindow: 600, windowMs: 60_000, writeBudgetMs: 200 });
  });

  /** Settles with how long `work` took, or rejects when it takes more than `ms` (a refusal that waited on the database). */
  const within = async (ms: number, work: Promise<void>) => {
    const started = Date.now();
    let timer: ReturnType<typeof setTimeout> | undefined;
    try {
      await Promise.race([work, new Promise((_, reject) => { timer = setTimeout(() => reject(new Error(`still waiting after ${ms} ms`)), ms); })]);
    } finally { clearTimeout(timer); }
    return Date.now() - started;
  };

  it('answers the refusal that ends a window without waiting for the window\'s count rows (review F2, R2)', async () => {
    let now = 0;
    let release: () => void = () => undefined;
    const held = new Promise<void>((resolve) => { release = resolve; });
    const slow = { recordRefusal: jest.fn(async (event: AuditEventInput) => {
      if (event.action === 'auth.refusal.suppressed') await held;
      written.push(event);
    }) };
    const service = new GuardRefusalAuditService(slow as unknown as AuditService, undefined, () => now);
    const refused = new DomainProblem(403, 'PERMISSION_DENIED', 'x');
    for (let n = 0; n < 60; n += 1) {
      const actor = { kind: 'staff', subject: `synthetic:unit-${n}`, accountId: accountId(n), facilities: [] } as unknown as ActorContext;
      for (let k = 0; k < 11; k += 1) await service.record(incoming({ authenticatedActor: actor }), () => 'a', refused);
    }
    expect(written).toHaveLength(600);
    now = 60_000;
    // The database holds every count row; the next refusal is still answered, with its own row.
    await within(1_000, service.record(incoming({ ip: '198.51.100.9' }), () => 'b', new DomainProblem(401, 'AUTHENTICATION_REQUIRED', 'x')));
    expect(written.at(-1)).toEqual(expect.objectContaining({ action: 'auth.refusal.b', sourceIp: '198.51.100.9' }));
    expect(slow.recordRefusal).toHaveBeenCalledWith(expect.objectContaining({ action: 'auth.refusal.suppressed' }));
    release();
    await service.flush();
    expect(written.filter((event) => event.action === 'auth.refusal.suppressed')).toHaveLength(60);
  });

  it('answers a refusal within its write budget when the database does not answer, logs that, and writes the row after (review F2, R5)',
    async () => {
      let release: () => void = () => undefined;
      const held = new Promise<void>((resolve) => { release = resolve; });
      const silent = { recordRefusal: jest.fn(async (event: AuditEventInput) => { await held; written.push(event); }) };
      const service = new GuardRefusalAuditService(silent as unknown as AuditService,
        { perCaller: 10, perWindow: 600, windowMs: 60_000, writeBudgetMs: 50 });
      const took = await within(1_000, service.record(incoming(), () => 'lab.work-item.accept.request',
        new DomainProblem(401, 'AUTHENTICATION_REQUIRED', 'x')));
      expect(took).toBeGreaterThanOrEqual(45);
      expect(written).toEqual([]);
      expect(warned).toHaveBeenCalledWith({ message: 'Guard refusal answered before its audit row was written', status: 401,
        code: 'AUTHENTICATION_REQUIRED', correlationId: 'lab-refusal-unit-0001', waitedMs: 50 });
      // Shutdown waits for the row still being written.
      const stopped = service.onModuleDestroy();
      release();
      await stopped;
      expect(written.map((event) => event.action)).toEqual(['auth.refusal.lab.work-item.accept.request']);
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

  it('keeps an account\'s first refusal of a window as its own row through a 401 flood from one /64 and from many (review R1)', async () => {
    let now = 0;
    const service = new GuardRefusalAuditService(audit as unknown as AuditService, undefined, () => now);
    const refused = new DomainProblem(401, 'AUTHENTICATION_REQUIRED', 'x');
    for (let n = 0; n < 600; n += 1) await service.record(incoming({ ip: `2001:db8:1:2::${n.toString(16)}` }), () => 'a', refused);
    expect(written).toHaveLength(10);
    for (let n = 0; n < 1_000; n += 1) await service.record(incoming({ ip: `2001:db8:2:${n.toString(16)}::1` }), () => 'a', refused);
    expect(written).toHaveLength(600);
    const prober = { kind: 'staff', subject: 'synthetic:unit-prober', accountId: accountId(99), facilities: [] } as unknown as ActorContext;
    await service.record(incoming({ ip: '2001:db8:1:2::9', authenticatedActor: prober }), () => 'lab.probe.read.request',
      new DomainProblem(403, 'FACILITY_ACCESS_DENIED', 'x'));
    expect(written.at(-1)).toEqual(expect.objectContaining({ action: 'auth.refusal.lab.probe.read.request', actorAccountId: accountId(99),
      details: expect.objectContaining({ code: 'FACILITY_ACCESS_DENIED' }) }));
    now = 60_000;
    await service.flush();
    expect(written.slice(601).map((event) => [event.sourceIp, event.details])).toEqual([
      ['2001:db8:1:2::0', expect.objectContaining({ caller: 'address', addressPrefix: '2001:db8:1:2::/64', suppressed: 590 })],
      [undefined, expect.objectContaining({ caller: 'any-address', suppressed: 410 })],
    ]);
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

  it('writes a window\'s count when the windows\' clock reaches its end, though the timer fires a little early (review F5)', async () => {
    jest.useFakeTimers({ now: 0 });
    // The count rows are written off the timer's turn; a real setImmediate lets them land without ending another window.
    const settled = () => new Promise<void>((resolve) => { jest.requireActual<typeof import('node:timers')>('node:timers').setImmediate(resolve); });
    let lag = 0;
    const service = new GuardRefusalAuditService(audit as unknown as AuditService, { perCaller: 1, perWindow: 10, windowMs: 1_000 },
      () => Date.now() - lag);
    service.onModuleInit();
    lag = 1; // From here the timers run 1 ms ahead of the clock the windows are kept on.
    for (let n = 0; n < 3; n += 1) {
      await service.record(incoming(), () => 'lab.work-item.accept.request', new DomainProblem(401, 'AUTHENTICATION_REQUIRED', 'x'));
    }
    await jest.advanceTimersByTimeAsync(1_001);
    await settled();
    expect(written.map((event) => [event.action, event.details?.suppressed]))
      .toEqual([['auth.refusal.lab.work-item.accept.request', undefined], ['auth.refusal.suppressed', 2]]);
    // A refusal that ends a window starts the next one then; the timer is set for that window's end.
    await jest.advanceTimersByTimeAsync(1_499);
    for (let n = 0; n < 2; n += 1) {
      await service.record(incoming(), () => 'lab.work-item.accept.request', new DomainProblem(401, 'AUTHENTICATION_REQUIRED', 'x'));
    }
    await jest.advanceTimersByTimeAsync(1_001);
    await settled();
    expect(written.map((event) => event.details?.suppressed)).toEqual([undefined, 2, undefined, 1]);
    await service.onModuleDestroy();
    jest.useRealTimers();
  });
});
