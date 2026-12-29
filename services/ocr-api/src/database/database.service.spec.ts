import { EventEmitter } from 'node:events';
import type { Pool, PoolClient, PoolConfig } from 'pg';
import { DomainProblem } from '../common/problem';
import type { DataAccessContext } from '../common/request-context';
import { DatabaseService, isRetryableConflict, retryDelayMs, SERIALIZABLE_ATTEMPTS } from './database.service';

const context = { actor: { subject: 'synthetic:ocr-reviewer' }, facilityId: 'facility', correlationId: 'correlation',
  membershipId: 'membership', purposeOfUse: 'direct-care' } as unknown as DataAccessContext;

function sqlError(code: string) { return Object.assign(new Error(`synthetic ${code}`), { code }); }

/** A DatabaseService over a fake pool that records each transaction's statements. */
function service(commitFailures: string[] = []) {
  const transactions: string[][] = [];
  let released = 0;
  const pauses: number[] = [];
  const pool = {
    connect: async () => {
      const statements: string[] = [];
      transactions.push(statements);
      return {
        query: async (sql: string) => {
          statements.push(sql.trim().split(/\s+/)[0]!);
          if (sql === 'COMMIT' && commitFailures.length > 0) throw sqlError(commitFailures.shift()!);
          return { rows: [], rowCount: 0 };
        },
        release: () => { released += 1; },
      };
    },
  };
  const database = Object.create(DatabaseService.prototype) as DatabaseService;
  // The pause between attempts is recorded instead of waited for.
  Object.assign(database, { pool, pauseBeforeRetry: async (attempt: number) => { pauses.push(attempt); } });
  return { database, transactions, pauses, released: () => released };
}

describe('OCR DatabaseService transaction retry', () => {
  it.each(['40001', '40P01', '23505'])('runs a SERIALIZABLE transaction cancelled with %s again', async (code) => {
    const { database, transactions, released } = service();
    let calls = 0;
    const result = await database.withTransaction(context, async (_client: PoolClient) => {
      calls += 1;
      if (calls === 1) throw sqlError(code);
      return 'replayed';
    }, { isolationLevel: 'SERIALIZABLE' });
    expect(result).toBe('replayed');
    expect(calls).toBe(2);
    expect(transactions).toEqual([['BEGIN', 'SET', 'select', 'ROLLBACK'], ['BEGIN', 'SET', 'select', 'COMMIT']]);
    expect(released()).toBe(2);
  });

  it('runs a transaction again when COMMIT reports a serialization failure', async () => {
    const { database, transactions } = service(['40001']);
    await expect(database.withTransaction(context, async () => 'committed', { isolationLevel: 'SERIALIZABLE' }))
      .resolves.toBe('committed');
    expect(transactions).toHaveLength(2);
  });

  it(`gives up after ${SERIALIZABLE_ATTEMPTS} attempts with the last conflict, pausing in between`, async () => {
    const { database, transactions, pauses } = service();
    let calls = 0;
    await expect(database.withTransaction(context, async () => { calls += 1; throw sqlError('40001'); },
      { isolationLevel: 'SERIALIZABLE' })).rejects.toMatchObject({ code: '40001' });
    expect(calls).toBe(SERIALIZABLE_ATTEMPTS);
    expect(transactions.every((statements) => statements.at(-1) === 'ROLLBACK')).toBe(true);
    expect(pauses).toEqual(Array.from({ length: SERIALIZABLE_ATTEMPTS - 1 }, (_, index) => index + 1));
  });

  it('pauses for a random time within a window that doubles from 20 ms up to 1000 ms', () => {
    const longest = Array.from({ length: SERIALIZABLE_ATTEMPTS },
      (_, index) => retryDelayMs(index + 1, () => 0.999999));
    expect(longest[0]).toBe(19);
    expect(longest[1]).toBe(39);
    expect(Math.max(...longest)).toBe(999);
    expect(longest).toEqual([...longest].sort((left, right) => left - right));
    expect(retryDelayMs(SERIALIZABLE_ATTEMPTS, () => 0)).toBe(0);
  });

  it('runs a transaction again after a unique violation only once: a second one is a conflict', async () => {
    for (const [codes, outcome, attempts] of [
      [['23505', '23505'], '23505', 2],
      [['40001', '23505', '23505'], '23505', 3],
      [['23505', '40001', '40001'], 'committed', 4],
    ] as const) {
      const { database } = service();
      let calls = 0;
      const run = database.withTransaction(context, async () => {
        calls += 1;
        if (calls <= codes.length) throw sqlError(codes[calls - 1]!);
        return 'committed';
      }, { isolationLevel: 'SERIALIZABLE' });
      if (outcome === 'committed') await expect(run).resolves.toBe('committed');
      else await expect(run).rejects.toMatchObject({ code: outcome });
      expect(calls).toBe(attempts);
    }
  });

  it('runs other transactions and other failures once', async () => {
    for (const [error, options] of [
      [sqlError('40001'), {}],
      [sqlError('40001'), { isolationLevel: 'READ COMMITTED' as const }],
      [sqlError('42501'), { isolationLevel: 'SERIALIZABLE' as const }],
      [sqlError('23514'), { isolationLevel: 'SERIALIZABLE' as const }],
      [new DomainProblem(409, 'OCR_PATIENT_ALREADY_CONFIRMED', 'Already confirmed'), { isolationLevel: 'SERIALIZABLE' as const }],
    ] as const) {
      const { database } = service();
      let calls = 0;
      await expect(database.withTransaction(context, async () => { calls += 1; throw error; }, options)).rejects.toBe(error);
      expect(calls).toBe(1);
    }
  });

  it('recognises only the conflicts PostgreSQL resolves by cancelling a transaction', () => {
    expect(['40001', '40P01', '23505'].map((code) => isRetryableConflict({ code }))).toEqual([true, true, true]);
    expect([{ code: '42501' }, { code: '0A000' }, { code: 'OCR_VERSION_CONFLICT' }, null, 'error']
      .map(isRetryableConflict)).toEqual([false, false, false, false, false]);
  });
});

type Answer = (error: Error | null, result?: { rows: unknown[]; rowCount: number }) => void;

/** A client without a server. The pool treats it as usable until it is released with an error. */
class SyntheticClient extends EventEmitter {
  static opened: SyntheticClient[] = [];
  readonly _queryable = true;
  readonly statements: string[] = [];
  failing: string | undefined;
  lost = false;
  closed = false;
  constructor() { super(); SyntheticClient.opened.push(this); }
  connect(done: (error?: Error) => void) { process.nextTick(done); }
  query(sql: string, _values?: unknown[], done?: Answer) {
    this.statements.push(sql.trim().split(/\s+/)[0]!);
    const error = this.lost || sql === this.failing ? new Error('synthetic driver message') : null;
    const result = { rows: [], rowCount: 0 };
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

describe('OCR DatabaseService lost connections', () => {
  const logged = 'PostgreSQL pool failure (hid-ocr-api, code=57P01)\n';
  let stderr: jest.SpyInstance;
  let pool: Pool;
  let database: DatabaseService;

  /** A DatabaseService over its own pool, whose clients have no server. */
  beforeEach(() => {
    SyntheticClient.opened = [];
    stderr = jest.spyOn(process.stderr, 'write').mockImplementation(() => true);
    database = Object.create(DatabaseService.prototype) as DatabaseService;
    pool = (database as unknown as { createPool(config: PoolConfig): Pool }).createPool(
      { application_name: 'hid-ocr-api', max: 2, Client: SyntheticClient as unknown as PoolConfig['Client'] });
    Object.assign(database, { pool });
  });
  afterEach(async () => {
    stderr.mockRestore();
    await pool.end();
  });

  const transactions: [string, (operation: (client: PoolClient) => Promise<unknown>) => Promise<unknown>][] = [
    ['withTransaction', (operation) => database.withTransaction(context, operation, { isolationLevel: 'SERIALIZABLE' })],
    ['withSystemTransaction', (operation) => database.withSystemTransaction('correlation', operation)],
  ];

  it.each(transactions)('%s fails once, logs only the code and leaves the next request a new client', async (_name, run) => {
    let calls = 0;
    let unheard: unknown;
    await expect(run(async (client) => {
      calls += 1;
      // An error event nobody listens to is thrown here; from the driver it would end the process.
      try { (client as unknown as SyntheticClient).lose(); } catch (error) { unheard = error; }
      return 'not committed';
    })).rejects.toThrow('synthetic driver message');
    expect(calls).toBe(1);
    expect(unheard).toBeUndefined();
    expect(stderr.mock.calls.map(([line]) => line)).toEqual([logged]);
    await expect(run(async () => 'committed')).resolves.toBe('committed');
    expect(SyntheticClient.opened.map((client) => client.closed)).toEqual([true, false]);
    expect(pool.totalCount).toBe(1);
  });

  it.each(transactions)('%s closes a client whose ROLLBACK failed', async (_name, run) => {
    await expect(run(async (client) => {
      (client as unknown as SyntheticClient).failing = 'ROLLBACK';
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
    expect(stderr.mock.calls.map(([line]) => line)).toEqual([logged]);
    await database.query('select 1');
    expect(SyntheticClient.opened.map((client) => client.closed)).toEqual([true, false]);
  });

  it('listens to a checked-out client with the same single listener however often it is used', async () => {
    const listeners: number[] = [];
    for (let use = 0; use < 25; use += 1) {
      for (const [, run] of transactions) await run(async (client) => { listeners.push(client.listenerCount('error')); });
      await database.query('select 1');
    }
    expect(SyntheticClient.opened).toHaveLength(1);
    expect(listeners).toEqual(Array.from({ length: 50 }, () => 1));
  });
});
