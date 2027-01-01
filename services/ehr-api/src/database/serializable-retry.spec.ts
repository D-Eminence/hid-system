import type { PoolClient } from 'pg';
import type { DataAccessContext } from '../common/request-context';
import { orderRouteProblem } from '../ehr/order-routes/order-route.problems';
import { DatabaseService } from './database.service';

// The review of 0100: an order route send runs SERIALIZABLE so that a Pharmacy acceptance of
// the same prescription that overlaps it fails with 40001 (pharmacy-api retries it and the retry
// answers PRESCRIPTION_ROUTED) instead of leaving a live route and a dispensable work item. A
// SERIALIZABLE transaction PostgreSQL cancels (40001, 40P01) is run again from the start, and so is a
// REPEATABLE READ one (the chart summary's and Outstanding's). So is one whose caller asks for it (repeatWhenCancelled:
// a triage and a bill of the same visit saved at the same moment can wait for each other); other
// transactions and other errors are not.
const context = { correlationId: 'correlation-123456', facilityId: 'facility', membershipId: 'membership',
  purposeOfUse: 'direct-care', authorization: 'Bearer user',
  actor: { id: 'account', subject: 'staff:test', accountId: 'account' } } as unknown as DataAccessContext;
const failure = (code: string) => Object.assign(new Error(`database error ${code}`), { code });

function setup() {
  const statements: string[] = [];
  const query = jest.fn(async (sql: string) => { statements.push(sql); return { rows: [] }; });
  const release = jest.fn();
  const connect = jest.fn().mockResolvedValue({ query, release });
  const service = Object.create(DatabaseService.prototype) as DatabaseService;
  Object.assign(service, { pool: { connect } });
  jest.spyOn(service as unknown as { pauseBeforeRetry: (attempt: number) => Promise<void> }, 'pauseBeforeRetry')
    .mockResolvedValue(undefined);
  return { service, connect, release, statements };
}

describe('EHR DatabaseService SERIALIZABLE retry', () => {
  it.each(['40001', '40P01'])('runs a SERIALIZABLE transaction cancelled with %s again, in a new transaction', async (code) => {
    const { service, connect, release, statements } = setup();
    const operation = jest.fn<Promise<string>, [PoolClient]>()
      .mockRejectedValueOnce(failure(code))
      .mockResolvedValueOnce('sent');
    await expect(service.withTransaction(context, operation, { isolationLevel: 'SERIALIZABLE' })).resolves.toBe('sent');
    expect(operation).toHaveBeenCalledTimes(2);
    expect(connect).toHaveBeenCalledTimes(2);
    expect(release).toHaveBeenCalledTimes(2);
    expect(statements.filter((sql) => sql === 'SET TRANSACTION ISOLATION LEVEL SERIALIZABLE')).toHaveLength(2);
    expect(statements.filter((sql) => sql === 'ROLLBACK')).toHaveLength(1);
    expect(statements.filter((sql) => sql === 'COMMIT')).toHaveLength(1);
  });

  it('gives up after a bounded number of attempts and passes the last 40001 on', async () => {
    const { service, connect } = setup();
    const error = failure('40001');
    const operation = jest.fn().mockRejectedValue(error);
    await expect(service.withTransaction(context, operation, { isolationLevel: 'SERIALIZABLE' })).rejects.toBe(error);
    expect(operation.mock.calls.length).toBeGreaterThan(1);
    expect(operation.mock.calls.length).toBeLessThanOrEqual(12);
    expect(connect).toHaveBeenCalledTimes(operation.mock.calls.length);
  });

  it.each(['40001', '40P01'])('runs a send again whose own command was cancelled with %s, and answers its 503 only in the end', async (code) => {
    const answer = orderRouteProblem(failure(code), 'staff');
    const once = setup();
    const operation = jest.fn<Promise<string>, [PoolClient]>().mockRejectedValueOnce(answer).mockResolvedValueOnce('sent');
    await expect(once.service.withTransaction(context, operation, { isolationLevel: 'SERIALIZABLE' })).resolves.toBe('sent');
    expect(operation).toHaveBeenCalledTimes(2);
    const always = setup();
    const cancelled = jest.fn().mockRejectedValue(answer);
    await expect(always.service.withTransaction(context, cancelled, { isolationLevel: 'SERIALIZABLE' })).rejects.toBe(answer);
    expect(cancelled).toHaveBeenCalledTimes(12);
    const other = setup();
    const refused = jest.fn().mockRejectedValue(orderRouteProblem(failure('23505'), 'staff'));
    await expect(other.service.withTransaction(context, refused, { isolationLevel: 'SERIALIZABLE' })).rejects.toMatchObject({ code: 'ORDER_ROUTE_UNAVAILABLE' });
    expect(refused).toHaveBeenCalledTimes(1);
  });

  it('never runs a READ COMMITTED transaction again, and never retries another error', async () => {
    for (const [isolationLevel, error] of [[undefined, failure('40001')], ['READ COMMITTED', failure('40P01')],
      ['SERIALIZABLE', failure('23505')], ['SERIALIZABLE', failure('23514')], ['SERIALIZABLE', new Error('plain')],
      ['REPEATABLE READ', failure('57014')], ['REPEATABLE READ', failure('23503')], ['REPEATABLE READ', new Error('plain')]] as const) {
      const { service, connect } = setup();
      const operation = jest.fn().mockRejectedValue(error);
      await expect(service.withTransaction(context, operation, isolationLevel ? { isolationLevel } : {})).rejects.toBe(error);
      expect(operation).toHaveBeenCalledTimes(1);
      expect(connect).toHaveBeenCalledTimes(1);
    }
  });

  it('runs a cancelled READ COMMITTED transaction again where the caller asks for it, in a new transaction', async () => {
    const { service, connect, release, statements } = setup();
    const operation = jest.fn<Promise<string>, [PoolClient]>()
      .mockRejectedValueOnce(failure('40P01'))
      .mockResolvedValueOnce('saved');
    await expect(service.withTransaction(context, operation, { repeatWhenCancelled: true })).resolves.toBe('saved');
    expect(operation).toHaveBeenCalledTimes(2);
    expect(connect).toHaveBeenCalledTimes(2);
    expect(release).toHaveBeenCalledTimes(2);
    expect(statements.filter((sql) => sql === 'SET TRANSACTION ISOLATION LEVEL READ COMMITTED')).toHaveLength(2);
    expect(statements.filter((sql) => sql === 'ROLLBACK')).toHaveLength(1);
    expect(statements.filter((sql) => sql === 'COMMIT')).toHaveLength(1);
  });

  it('asks three times at most there, and still never repeats another error', async () => {
    for (const [error, times] of [[failure('40P01'), 3], [failure('23505'), 1], [failure('55P03'), 1],
      [new Error('plain'), 1]] as const) {
      const { service } = setup();
      const operation = jest.fn().mockRejectedValue(error);
      await expect(service.withTransaction(context, operation, { repeatWhenCancelled: true })).rejects.toBe(error);
      expect(operation).toHaveBeenCalledTimes(times);
    }
  });

  it.each([['SERIALIZABLE', 12], ['REPEATABLE READ', 3]] as const)('a %s transaction keeps its own number of attempts when its caller asks as well',
    async (isolationLevel, times) => {
      const { service } = setup();
      const operation = jest.fn().mockRejectedValue(failure('40P01'));
      await expect(service.withTransaction(context, operation, { isolationLevel, repeatWhenCancelled: true })).rejects.toThrow();
      expect(operation).toHaveBeenCalledTimes(times);
    });
});

// The chart summary reads all its lists in one REPEATABLE READ transaction. Its audit row locks the patient's, the
// account's and the membership's rows (KEY SHARE), so PostgreSQL cancels it when one of them was changed meanwhile under
// FOR UPDATE, as the registration desk does when it links a NIN.
describe('EHR DatabaseService REPEATABLE READ retry', () => {
  it.each(['40001', '40P01'])('runs a REPEATABLE READ transaction cancelled with %s again, in a new transaction', async (code) => {
    const { service, connect, release, statements } = setup();
    const pause = (service as unknown as { pauseBeforeRetry: jest.Mock }).pauseBeforeRetry;
    const operation = jest.fn<Promise<string>, [PoolClient]>()
      .mockRejectedValueOnce(failure(code))
      .mockRejectedValueOnce(failure(code))
      .mockResolvedValueOnce('the whole chart');
    await expect(service.withTransaction(context, operation, { isolationLevel: 'REPEATABLE READ' })).resolves.toBe('the whole chart');
    expect([operation, connect, release].map((call) => call.mock.calls.length)).toEqual([3, 3, 3]);
    expect(pause.mock.calls).toEqual([[1], [2]]);
    // Each attempt is a transaction of its own, at the same level; what a cancelled one wrote is gone.
    expect(statements.filter((sql) => !sql.includes('set_config'))).toEqual([...Array(2).fill([
      'BEGIN', 'SET TRANSACTION ISOLATION LEVEL REPEATABLE READ', 'ROLLBACK']).flat(),
    'BEGIN', 'SET TRANSACTION ISOLATION LEVEL REPEATABLE READ', 'COMMIT']);
  });

  it('gives up after three attempts and passes the last 40001 on', async () => {
    const { service, connect } = setup();
    const errors = [failure('40P01'), failure('40001'), failure('40001')];
    const operation = jest.fn();
    for (const error of errors) operation.mockRejectedValueOnce(error);
    await expect(service.withTransaction(context, operation, { isolationLevel: 'REPEATABLE READ' })).rejects.toBe(errors[2]);
    expect([operation, connect].map((call) => call.mock.calls.length)).toEqual([3, 3]);
  });
});
