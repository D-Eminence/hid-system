import { EventEmitter } from 'node:events';
import type { Pool, PoolClient, PoolConfig } from 'pg';
import type { DataAccessContext } from '../common/request-context';
import { DatabaseService } from './database.service';

const context = { actor: { subject: 'synthetic:member' }, facilityId: 'facility', correlationId: 'correlation',
  membershipId: 'membership', purposeOfUse: 'direct-care' } as unknown as DataAccessContext;

function sqlError(code: string) { return Object.assign(new Error(`synthetic ${code}`), { code }); }

type Answer = (error: Error | null, result?: { rows: unknown[]; rowCount: number }) => void;

/** A client without a server. The pool treats it as usable until it is released with an error. */
class SyntheticClient extends EventEmitter {
  static opened: SyntheticClient[] = [];
  readonly _queryable = true;
  failing = false;
  lost = false;
  closed = false;
  constructor() { super(); SyntheticClient.opened.push(this); }
  connect(done: (error?: Error) => void) { process.nextTick(done); }
  query(sql: string, _values?: unknown[], done?: Answer) {
    const error = this.lost || (this.failing && /^rollback$/i.test(sql)) ? new Error('synthetic driver message') : null;
    const rows = sql.includes('ehr.card_share_view_context()') ? [{ view_id: 'view', scope: 'card' }] : [];
    const result = { rows, rowCount: rows.length };
    if (done) { process.nextTick(done, error, result); return undefined; }
    return error ? Promise.reject(error) : Promise.resolve(result);
  }
  /** The server's last message, then the closed socket: the driver raises an error for each. */
  lose() {
    this.lost = true;
    this.emit('error', sqlError('57P01'));
    this.emit('error', new Error('synthetic driver message'));
  }
  end(done: () => void) { this.closed = true; process.nextTick(done); }
}

describe('EHR DatabaseService lost connections', () => {
  const logged = 'PostgreSQL pool failure (hid-ehr-api, code=57P01)\n';
  let stderr: jest.SpyInstance;
  let pool: Pool;
  let database: DatabaseService;
  const written = () => stderr.mock.calls.map(([line]) => line as string);

  /** A DatabaseService over its own pool, whose clients have no server. */
  beforeEach(() => {
    SyntheticClient.opened = [];
    stderr = jest.spyOn(process.stderr, 'write').mockImplementation(() => true);
    database = Object.create(DatabaseService.prototype) as DatabaseService;
    pool = (database as unknown as { createPool(config: PoolConfig): Pool }).createPool(
      { application_name: 'hid-ehr-api', max: 2, Client: SyntheticClient as unknown as PoolConfig['Client'] });
    Object.assign(database, { pool, workloadPool: pool });
  });
  afterEach(async () => {
    stderr.mockRestore();
    await pool.end();
  });

  const transactions: [string, (operation: (client: PoolClient) => Promise<unknown>) => Promise<unknown>][] = [
    ['withTransaction', (operation) => database.withTransaction(context, operation, { isolationLevel: 'SERIALIZABLE' })],
    ['withStaffTransaction', (operation) => database.withStaffTransaction({ subject: 'synthetic:member', facilityId: 'facility',
      correlationId: 'correlation', membershipId: 'membership' }, operation)],
    ['withSystemTransaction', (operation) => database.withSystemTransaction('correlation', operation)],
    ['withPatientTransaction', (operation) => database.withPatientTransaction({ subject: 'synthetic:patient', accountId: 'account', sessionId: 'session', patientId: 'patient',
      expiresAt: new Date(Date.now() + 30_000).toISOString() }, 'correlation', operation)],
    ['withCardShareTransaction', (operation) => database.withCardShareTransaction('a'.repeat(64), 'correlation', operation)],
    ['withWorkloadTransaction', (operation) => database.withWorkloadTransaction('workload:synthetic', 'correlation', operation)],
  ];

  it.each(transactions)('%s fails once, logs only the code and leaves the next one a new client', async (_name, run) => {
    let calls = 0;
    let unheard: unknown;
    await expect(run(async (client) => {
      calls += 1;
      // An error event without a listener is thrown here, so the test fails.
      try { (client as unknown as SyntheticClient).lose(); } catch (error) { unheard = error; }
      return 'not committed';
    })).rejects.toThrow('synthetic driver message');
    expect(calls).toBe(1);
    expect(unheard).toBeUndefined();
    expect(written()).toEqual([logged]);
    await expect(run(async () => 'committed')).resolves.toBe('committed');
    expect(SyntheticClient.opened.map((client) => client.closed)).toEqual([true, false]);
  });

  it.each(transactions)('%s closes a client whose ROLLBACK failed', async (_name, run) => {
    await expect(run(async (client) => {
      (client as unknown as SyntheticClient).failing = true;
      throw sqlError('42501');
    })).rejects.toThrow('synthetic driver message');
    await expect(run(async () => 'committed')).resolves.toBe('committed');
    expect(SyntheticClient.opened.map((client) => client.closed)).toEqual([true, false]);
  });

  it.each(transactions)('%s keeps the client after a ROLLBACK that worked', async (_name, run) => {
    await expect(run(async () => { throw sqlError('42501'); })).rejects.toMatchObject({ code: '42501' });
    await expect(run(async () => 'committed')).resolves.toBe('committed');
    expect(SyntheticClient.opened.map((client) => client.closed)).toEqual([false]);
  });

  it('logs the loss of an idle client once and replaces it', async () => {
    await database.query('select 1');
    SyntheticClient.opened[0]!.lose();
    expect(written()).toEqual([logged]);
    await database.query('select 1');
    expect(SyntheticClient.opened.map((client) => client.closed)).toEqual([true, false]);
  });
});
