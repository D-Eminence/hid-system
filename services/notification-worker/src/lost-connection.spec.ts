import { EventEmitter } from 'node:events';
import type { PoolClient, PoolConfig } from 'pg';
import type { NotificationWorkerConfig } from './config';
import { NotificationRepository } from './repository';
import type { HidEventEnvelope, OrchestrationResult } from './types';

const mockDriver: { Client?: unknown } = {};
jest.mock('pg', () => {
  const driver = jest.requireActual<typeof import('pg')>('pg');
  return { ...driver, Pool: class extends driver.Pool {
    constructor(config: PoolConfig) { super({ ...config, Client: mockDriver.Client } as PoolConfig); }
  } };
});

function sqlError(code: string) { return Object.assign(new Error(`synthetic ${code}`), { code }); }

type Answer = (error: Error | null, result?: { rows: unknown[]; rowCount: number }) => void;

/** A client without a server. The pool treats it as usable until it is released with an error. */
class SyntheticClient extends EventEmitter {
  static opened: SyntheticClient[] = [];
  readonly _queryable = true;
  /** What happens while the repository holds the client, at its first insert. */
  static work: ((client: SyntheticClient) => Promise<void>) | undefined;
  failing = false;
  lost = false;
  closed = false;
  constructor() { super(); SyntheticClient.opened.push(this); }
  connect(done: (error?: Error) => void) { process.nextTick(done); }
  query(sql: string, _values?: unknown[], done?: Answer) {
    const error = this.lost || (this.failing && /^rollback$/i.test(sql)) ? new Error('synthetic driver message') : null;
    const result = { rows: [], rowCount: 0 };
    if (done) { process.nextTick(done, error, result); return undefined; }
    const work = SyntheticClient.work;
    if (work && /^\s*insert /.test(sql)) { SyntheticClient.work = undefined; return work(this).then(() => result); }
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

describe('Notification worker lost connections', () => {
  const logged = { level: 'error', event: 'notification_worker.db_pool_error', code: '57P01' };
  let stderr: jest.SpyInstance;
  let repository: NotificationRepository;
  const written = () => stderr.mock.calls.map(([line]) => {
    const { timestamp, ...rest } = JSON.parse(line as string) as { timestamp: string };
    expect(Number.isNaN(Date.parse(timestamp))).toBe(false);
    return rest;
  });

  beforeEach(() => {
    SyntheticClient.opened = [];
    mockDriver.Client = SyntheticClient;
    stderr = jest.spyOn(process.stderr, 'write').mockImplementation(() => true);
    repository = new NotificationRepository({ NOTIFICATION_WORKER_DATABASE_URL: 'postgresql://unused', NOTIFICATION_WORKER_DATABASE_POOL_MAX: 2 } as unknown as NotificationWorkerConfig);
  });
  afterEach(async () => {
    stderr.mockRestore();
    await repository.close();
  });

  const event = { id: 'event', type: 'patient.registered.v1', correlationId: 'correlation' } as unknown as HidEventEnvelope;
  const transactions: [string, (operation: (client: PoolClient) => Promise<unknown>) => Promise<unknown>][] = [
    ['complete', async (operation) => {
      let answer: unknown;
      SyntheticClient.work = async (client) => { answer = await operation(client as unknown as PoolClient); };
      await repository.complete(event, 'claim', { outcome: 'accepted' } as unknown as OrchestrationResult);
      return answer;
    }],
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
    await repository.readiness();
    SyntheticClient.opened[0]!.lose();
    expect(written()).toEqual([logged]);
    await repository.readiness();
    expect(SyntheticClient.opened.map((client) => client.closed)).toEqual([true, false]);
  });
});
