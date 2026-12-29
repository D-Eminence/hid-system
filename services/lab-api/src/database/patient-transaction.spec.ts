import type { PoolClient } from 'pg';
import { DatabaseService, PATIENT_SELF_STILL_CURRENT_SQL } from './database.service';

const fresh = () => ({ subject: 'patient-subject', accountId: 'account', sessionId: 'session',
  patientId: 'patient', expiresAt: new Date(Date.now() + 30_000).toISOString() });
function setup(last: unknown[] = [{ current: true, in_time: true }]) {
  const query = jest.fn(async (sql: string): Promise<{ rows: unknown[] }> => ({ rows: sql === PATIENT_SELF_STILL_CURRENT_SQL ? last : [] }));
  const release = jest.fn();
  const connect = jest.fn().mockResolvedValue({ query, release });
  const service = Object.create(DatabaseService.prototype) as DatabaseService;
  Object.assign(service, { pool: { connect } });
  return { service, connect, query, release };
}
describe('Patient read transaction boundary', () => {
  it.each([-1_000, 120_000])('refuses expired or overly long authorization (%d ms) before database access', async (offset) => {
    const { service, connect } = setup();
    await expect(service.withPatientTransaction({ ...fresh(), expiresAt: new Date(Date.now() + offset).toISOString() },
      'patient-transaction-test', jest.fn())).rejects.toThrow('Patient authorization is stale');
    expect(connect).not.toHaveBeenCalled();
  });
  it('rolls back and releases the clinical read when durable audit fails before serialization', async () => {
    const { service, query, release } = setup();
    await expect(service.withPatientTransaction(fresh(), 'patient-transaction-test', async (client: PoolClient) => {
      await client.query('select released_clinical_content');
      throw new Error('audit persistence unavailable');
    })).rejects.toThrow('audit persistence unavailable');
    expect(query.mock.calls.at(-1)).toEqual(['rollback']);
    expect(query.mock.calls.some(([sql]) => sql === 'commit')).toBe(false);
    expect(release).toHaveBeenCalledTimes(1);
  });
  it('asks once more, after everything was read and before the commit, whether the session still holds', async () => {
    const { service, query, release } = setup();
    await expect(service.withPatientTransaction(fresh(), 'patient-transaction-test', async (client: PoolClient) => {
      await client.query('select first_part');
      await client.query('select second_part');
      return 'whole';
    })).resolves.toBe('whole');
    expect(query.mock.calls.slice(-4)).toEqual([['select first_part'], ['select second_part'],
      [PATIENT_SELF_STILL_CURRENT_SQL, ['patient']], ['commit']]);
    expect(release).toHaveBeenCalledTimes(1);
  });
  // The policies answer a statement after the end with no rows and no error, so the operation itself can't notice.
  it.each([
    ['ran out of time', [{ current: false, in_time: false }], { code: 'PATIENT_TIME_LIMIT_REACHED', status: 503 }],
    ['got no answer to it', [], { code: 'PATIENT_TIME_LIMIT_REACHED', status: 503 }],
    ['got an empty answer to it', [{ current: null, in_time: null }], { code: 'PATIENT_TIME_LIMIT_REACHED', status: 503 }],
    ['outlived the session', [{ current: false, in_time: true }], { code: 'AUTHENTICATION_REQUIRED', status: 401 }],
  ])('sends nothing of an operation that %s, and rolls it back', async (_name, last, problem) => {
    const { service, query, release } = setup(last);
    await expect(service.withPatientTransaction(fresh(), 'patient-transaction-test', async () => ['first part only']))
      .rejects.toMatchObject(problem);
    expect(query.mock.calls.at(-1)).toEqual(['rollback']);
    expect(query.mock.calls.some(([sql]) => sql === 'commit')).toBe(false);
    expect(release).toHaveBeenCalledTimes(1);
  });
});
