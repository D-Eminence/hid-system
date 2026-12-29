import type { DataAccessContext } from '../../common/request-context';
import { LIST_READ_LIMIT_MS, OrderRouteReader, returnedByRowPatient, ROUTE_REPORTS_SQL, RouteReadTime,
  summariesByRowPatient } from './order-route-reader';
import { routeInForce, routeReturn, withOrderRoute, type OrderRouteSummary } from './order-route.mapping';

const patientId = '123e4567-e89b-42d3-a456-426614174001';
const orderA = '123e4567-e89b-42d3-a456-42661417000a';
const orderB = '123e4567-e89b-42d3-a456-42661417000b';
const routeId = '123e4567-e89b-42d3-a456-426614174008';
const context = (purposeOfUse: DataAccessContext['purposeOfUse']) =>
  ({ correlationId: 'correlation-123456', purposeOfUse }) as DataAccessContext;

const summary = { id: routeId, reference: '123E4567', kind: 'lab_request', version: 1, effectiveState: 'sent',
  receivingFacility: { id: orderB, name: 'Receiving Laboratory', available: true }, createdAt: '2026-10-25T09:00:00Z',
  respondBy: '2026-11-01T09:00:00Z', acceptedAt: null, completedAt: null, endedAt: null, endedKind: null,
  declineReason: null, acceptLocked: false, resendAllowed: false };

describe('OrderRouteReader', () => {
  const client = (answer: (sql: string) => unknown) => {
    const statements: string[] = [];
    return { statements, query: jest.fn(async (sql: string, _values?: unknown[]) => { statements.push(sql); return answer(sql); }) };
  };

  it('reads C4 for the listed orders in a savepoint of the caller\'s transaction, under direct care', async () => {
    const fake = client((sql) => (sql.includes('ehr.order_route_summaries')
      ? { rows: [{ order_id: orderA, summary }] } : { rows: [] }));
    const reader = new OrderRouteReader({} as never);
    const found = await reader.summaries(fake as never, context('direct-care'), 'lab_request', patientId, [orderA, orderB]);
    expect(fake.statements).toEqual(['savepoint order_route_summaries',
      'select order_id::text as order_id, summary from ehr.order_route_summaries($1, $2, $3::uuid[])',
      'release savepoint order_route_summaries']);
    expect(fake.query.mock.calls[1]?.[1]).toEqual(['lab_request', patientId, [orderA, orderB]]);
    expect(found?.get(orderA)).toMatchObject({ id: routeId, effectiveState: 'sent', receivingFacility: { available: true } });
    expect(found?.has(orderB)).toBe(false);
  });

  it('reads at most 200 orders per call (C4\'s limit)', async () => {
    const fake = client(() => ({ rows: [] }));
    const ids = Array.from({ length: 401 }, (_, index) => `123e4567-e89b-42d3-a456-${String(index).padStart(12, '0')}`);
    await new OrderRouteReader({} as never).summaries(fake as never, context('direct-care'), 'prescription', patientId, ids);
    const batches = fake.query.mock.calls.filter(([sql]) => String(sql).includes('ehr.order_route_summaries'))
      .map(([, values]) => ((values as unknown[])[2] as unknown[]).length);
    expect(batches).toEqual([200, 200, 1]);
  });

  it.each(['emergency', 'healthcare-operations'] as const)('reads nothing under %s (V7): the answer has no orderRoute', async (purpose) => {
    const fake = client(() => ({ rows: [] }));
    const found = await new OrderRouteReader({} as never).summaries(fake as never, context(purpose), 'lab_request',
      patientId, [orderA]);
    expect(found).toBeUndefined();
    expect(fake.statements).toEqual([]);
    expect(withOrderRoute({ id: orderA }, found)).toEqual({ id: orderA });
  });

  it('rolls back to its savepoint and answers undefined when C4 fails, so the clinical read goes on', async () => {
    const fake = client((sql) => {
      if (sql.includes('ehr.order_route_summaries')) throw Object.assign(new Error('x'), { code: '42883' });
      return { rows: [] };
    });
    const found = await new OrderRouteReader({} as never).summaries(fake as never, context('direct-care'), 'lab_request',
      patientId, [orderA]);
    expect(found).toBeUndefined();
    expect(fake.statements.at(-1)).toBe('rollback to savepoint order_route_summaries');
  });

  it('gives a list or chart read a time limit, and puts the transaction\'s own back after it', async () => {
    const fake = client((sql) => (sql.includes('current_setting') ? { rows: [{ usual: '15s' }] } : { rows: [] }));
    const found = await summariesByRowPatient(new OrderRouteReader({} as never), fake as never, context('direct-care'),
      'lab_request', patientId, [{ id: orderA }]);
    expect(found).toEqual(new Map());
    expect(fake.query.mock.calls.map(([sql, values]) => (sql.includes('set_config') ? values : sql.split(' ')[0]))).toEqual(
      ['savepoint', 'select', [`${LIST_READ_LIMIT_MS}ms`], 'select', ['15s'], 'release']);
  });

  it('a list read past its limit is undefined, and the rollback alone ends the limit', async () => {
    const fake = client((sql) => {
      if (sql.includes('ehr.order_route_summaries')) throw Object.assign(new Error('x'), { code: '57014' });
      return sql.includes('current_setting') ? { rows: [{ usual: '15s' }] } : { rows: [] };
    });
    // Two records: the second is not asked once the first is past the limit.
    await expect(summariesByRowPatient(new OrderRouteReader({} as never), fake as never, context('direct-care'),
      'lab_request', patientId, [{ id: orderA }, { id: orderB, patientId: orderB }])).resolves.toBeUndefined();
    expect(fake.statements.filter((sql) => sql.includes('ehr.order_route_summaries'))).toHaveLength(1);
    expect(fake.statements.at(-1)).toBe('rollback to savepoint order_route_summaries');
  });

  it('sets no limit for the writes that read a route', async () => {
    const fake = client(() => ({ rows: [] }));
    await new OrderRouteReader({} as never).summary(fake as never, context('direct-care'), 'lab_request', patientId, orderA);
    expect(fake.statements.some((sql) => sql.includes('statement_timeout'))).toBe(false);
  });

  it('answers an order with no route as null', async () => {
    const fake = client(() => ({ rows: [] }));
    await expect(new OrderRouteReader({} as never).summary(fake as never, context('direct-care'), 'lab_request', patientId,
      orderA)).resolves.toBeNull();
    expect(withOrderRoute({ id: orderA }, new Map())).toEqual({ id: orderA, orderRoute: null });
  });

  it('reads cross_facility_orders_enabled with a pool statement, never in a transaction, and closed when it fails', async () => {
    const database = { query: jest.fn().mockResolvedValue({ rows: [{ enabled: true }] }) };
    const reader = new OrderRouteReader(database as never);
    await expect(reader.crossFacilityOrdersEnabled()).resolves.toBe(true);
    expect(database.query).toHaveBeenCalledWith(`select platform.control_enabled('cross_facility_orders_enabled') as enabled`);
    database.query.mockResolvedValueOnce({ rows: [{ enabled: false }] });
    await expect(reader.crossFacilityOrdersEnabled()).resolves.toBe(false);
    database.query.mockRejectedValueOnce(Object.assign(new Error('unknown key'), { code: '22023' }));
    await expect(reader.crossFacilityOrdersEnabled()).resolves.toBe(false);
  });
});

describe('What came back by a completed route (C3)', () => {
  const released = { resultId: 'a', resultVersion: 1, kind: 'released', occurredAt: '2026-10-26T09:00:00Z' };
  const orders = [{ id: orderA, routeId }];
  const fake = (answer: () => unknown) => {
    const statements: [string, unknown][] = [];
    return { statements, query: jest.fn(async (sql: string, values?: unknown[]) => {
      statements.push([sql, values]);
      if (sql === ROUTE_REPORTS_SQL) return answer();
      return { rows: sql.includes('current_setting') ? [{ usual: '15s' }] : [] };
    }) };
  };
  const reader = new OrderRouteReader({} as never);

  it('is read in a savepoint with a time limit, which is put back, under direct care only', async () => {
    const client = fake(() => ({ rows: [{ order_id: orderA, reports: [released] }, { order_id: orderB, reports: null }] }));
    const found = await reader.returned(client as never, context('direct-care'), 'lab_request', patientId, orders, 700);
    expect(client.statements.map(([sql, values]) => (sql.includes('set_config') ? (values as unknown[])[0] : sql))).toEqual([
      'savepoint order_route_summaries', `select current_setting('statement_timeout') as usual`, '700ms', ROUTE_REPORTS_SQL,
      '15s', 'release savepoint order_route_summaries']);
    expect(client.statements[3]![1]).toEqual(['lab_request', patientId, [orderA], [routeId]]);
    // An order whose reports say nothing is not in the answer.
    expect([...found!]).toEqual([[orderA, { stands: true, at: null }]]);
    const emergency = fake(() => ({ rows: [] }));
    expect(await reader.returned(emergency as never, context('emergency'), 'lab_request', patientId, orders, 700)).toBeUndefined();
    expect(emergency.statements).toEqual([]);
  });

  it('is undefined after a failure, which is undone', async () => {
    const client = fake(() => { throw Object.assign(new Error('x'), { code: '57014' }); });
    expect(await reader.returned(client as never, context('direct-care'), 'prescription', patientId, orders, 700)).toBeUndefined();
    expect(client.statements.at(-1)![0]).toBe('rollback to savepoint order_route_summaries');
  });

  it('takes only what the rule needs from the database, never a value, and only the route asked about', () => {
    expect([...ROUTE_REPORTS_SQL.matchAll(/report\.value->'([A-Za-z]+)'/g)].map((match) => match[1])).toEqual(['resultId',
      'resultVersion', 'dispensingId', 'kind', 'occurredAt']);
    expect(ROUTE_REPORTS_SQL).toContain('where route.route_id = asked.route_id');
  });

  it('is not known from a report without its id or version', () => {
    expect(routeReturn('lab_request', [released, { ...released, resultId: null }])).toBeUndefined();
    expect(routeReturn('lab_request', [{ ...released, resultVersion: null }])).toBeUndefined();
    expect(routeReturn('prescription', [{ kind: 'dispensed', dispensingId: null }])).toBeUndefined();
    expect(routeReturn('prescription', [{ kind: 'reversed', dispensingId: 'a' }])).toBeUndefined();
    expect(routeReturn('lab_request', null)).toBeUndefined();
  });

  it('is asked under each order\'s own patient, within the time that is left', async () => {
    const source = '123e4567-e89b-42d3-a456-426614174002';
    const returned = jest.fn(async (..._call: unknown[]) => new Map([['x', { stands: true, at: null }]]));
    const asked = [{ id: orderA, routeId, patientId }, { id: orderB, routeId, patientId: source }];
    const read = (ms: number) => returnedByRowPatient({ returned } as never, {} as never, context('direct-care'), 'lab_request',
      patientId, asked, new RouteReadTime(ms));
    expect((await read(500))?.size).toBe(1);
    expect(returned.mock.calls.map((call) => [call[3], (call[4] as { id: string }[]).map((order) => order.id), call[5]]))
      .toEqual([[patientId, [orderA], expect.any(Number)], [source, [orderB], expect.any(Number)]]);
    expect(returned.mock.calls.every((call) => (call[5] as number) > 0 && (call[5] as number) <= 500)).toBe(true);
    returned.mockClear();
    // Nothing is left: no statement, since a limit of 0 would be none.
    expect(await read(0)).toBeUndefined();
    expect(returned).not.toHaveBeenCalled();
  });
});

describe('routeInForce (SPEC-FINAL §7.5)', () => {
  const at = (effectiveState: string, acceptedAt: string | null = null) =>
    ({ ...summary, effectiveState, acceptedAt }) as unknown as OrderRouteSummary;

  it.each(['sent', 'accepted', 'completed'])('holds the order while the route is %s', (state) => {
    expect(routeInForce(at(state, state === 'sent' ? null : '2026-10-25T10:00:00Z'))).toBe(true);
  });

  it('holds the order for good once any route was accepted (one work item per order, ever)', () => {
    expect(routeInForce(at('cancelled', '2026-10-25T10:00:00Z'))).toBe(true);
    expect(routeInForce(at('expired', '2026-10-25T10:00:00Z'))).toBe(true);
  });

  it.each(['declined', 'withdrawn', 'expired'])('releases the order when an unaccepted route is %s', (state) => {
    expect(routeInForce(at(state))).toBe(false);
  });

  it('releases it when there is no route, or routes could not be read', () => {
    expect(routeInForce(null)).toBe(false);
    expect(routeInForce(undefined)).toBe(false);
  });
});
