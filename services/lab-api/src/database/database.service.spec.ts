import type { PoolClient } from 'pg';
import { DomainProblem } from '../common/problem';
import type { DataAccessContext } from '../common/request-context';
import {
  DatabaseService, isRetryableConflict, OWN_FACILITY_WORK, REQUIRED_SCHEMA_QUERY, retryDelayMs, SERIALIZABLE_ATTEMPTS,
} from './database.service';

const context = { actor: { subject: 'synthetic:lab-scientist' }, facilityId: 'facility', correlationId: 'correlation',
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

describe('Lab DatabaseService transaction retry', () => {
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
      [new DomainProblem(409, 'IDEMPOTENCY_CONFLICT', 'Conflicting Lab request'), { isolationLevel: 'SERIALIZABLE' as const }],
    ] as const) {
      const { database } = service();
      let calls = 0;
      await expect(database.withTransaction(context, async () => { calls += 1; throw error; }, options)).rejects.toBe(error);
      expect(calls).toBe(1);
    }
  });

  it('recognises only the conflicts PostgreSQL resolves by cancelling a transaction', () => {
    expect(['40001', '40P01', '23505'].map((code) => isRetryableConflict({ code }))).toEqual([true, true, true]);
    expect([{ code: '42501' }, { code: '0A000' }, { code: 'LAB_IMPORT_ACCESS_DENIED' }, null, 'error']
      .map(isRetryableConflict)).toEqual([false, false, false, false, false]);
  });
});

describe('Lab DatabaseService staff session (0133 D13, owner\'s Q120 B)', () => {
  it('sets app.own_facility_work to 0133 in every staff transaction, beside the staff context', async () => {
    const calls: { sql: string; values: unknown[] }[] = [];
    const pool = {
      connect: async () => ({
        query: async (sql: string, values: unknown[] = []) => { calls.push({ sql, values }); return { rows: [], rowCount: 0 }; },
        release: () => undefined,
      }),
    };
    const database = Object.create(DatabaseService.prototype) as DatabaseService;
    Object.assign(database, { pool });
    await database.withTransaction(context, async () => 'done');
    const settings = calls.find((call) => call.sql.includes('set_config'))!;
    expect(OWN_FACILITY_WORK).toBe('0133');
    const parameter = /set_config\('app\.own_facility_work',\s*\$(\d+),\s*true\)/.exec(settings.sql);
    expect(parameter).not.toBeNull();
    expect(settings.values[Number(parameter![1]) - 1]).toBe('0133');
    expect(settings.values).toEqual(expect.arrayContaining(['synthetic:lab-scientist', 'facility', 'membership', 'direct-care']));
  });
  it('sets it again in every attempt of a retried SERIALIZABLE transaction, and in a read-only one', async () => {
    const attempts: { sql: string; values: unknown[] }[][] = [];
    const pool = {
      connect: async () => {
        const calls: { sql: string; values: unknown[] }[] = [];
        attempts.push(calls);
        return {
          query: async (sql: string, values: unknown[] = []) => { calls.push({ sql, values }); return { rows: [], rowCount: 0 }; },
          release: () => undefined,
        };
      },
    };
    const database = Object.create(DatabaseService.prototype) as DatabaseService;
    Object.assign(database, { pool, pauseBeforeRetry: async () => undefined });
    let runs = 0;
    await database.withTransaction(context, async () => {
      runs += 1;
      if (runs < 3) throw sqlError(runs === 1 ? '40001' : '40P01');
      return 'done';
    }, { isolationLevel: 'SERIALIZABLE' });
    await database.withTransaction(context, async () => 'read', { readOnly: true });
    expect(attempts).toHaveLength(4);
    for (const calls of attempts) {
      const settings = calls.find((call) => call.sql.includes('set_config'))!;
      const parameter = /set_config\('app\.own_facility_work',\s*\$(\d+),\s*true\)/.exec(settings.sql);
      expect(parameter).not.toBeNull();
      expect(settings.values[Number(parameter![1]) - 1]).toBe('0133');
    }
  });

  it('never sets it in a patient-self transaction', async () => {
    const calls: { sql: string; values: unknown[] }[] = [];
    const pool = {
      connect: async () => ({
        query: async (sql: string, values: unknown[] = []) => { calls.push({ sql, values });
          return { rows: sql.includes('patient_self_context(') ? [{ current: true, in_time: true }] : [], rowCount: 0 }; },
        release: () => undefined,
      }),
    };
    const database = Object.create(DatabaseService.prototype) as DatabaseService;
    Object.assign(database, { pool });
    await database.withPatientTransaction({ subject: 'synthetic:patient', accountId: 'account', patientId: 'patient',
      sessionId: 'session', expiresAt: new Date(Date.now() + 30_000).toISOString() }, 'correlation', async () => 'done');
    expect(calls.some((call) => call.sql.includes('set_config'))).toBe(true);
    expect(calls.some((call) => call.sql.includes('own_facility_work') || call.values.includes(OWN_FACILITY_WORK)))
      .toBe(false);
  });
});

describe('0179 and 0180: the schema this image needs (readiness)', () => {
  const withPool = (rows: unknown[]) => {
    const query = jest.fn().mockResolvedValue({ rows });
    const database = Object.create(DatabaseService.prototype) as DatabaseService;
    Object.assign(database, { pool: { query } });
    return { database, query };
  };

  it('reads the catalog for 0179\'s lab.result_verifications.self_check and lab.one_person_lab_enabled(), and for 0180\'s gate, opening no table', async () => {
    const { database, query } = withPool([{ present: true }]);
    await expect(database.requiredSchemaPresent()).resolves.toBe(true);
    expect(query).toHaveBeenCalledWith(REQUIRED_SCHEMA_QUERY);
    const flat = REQUIRED_SCHEMA_QUERY.replace(/\s+/g, ' ');
    expect(flat).toContain("pg_catalog.to_regclass('lab.result_verifications')");
    expect(flat).toContain("attribute.attname = 'self_check' and not attribute.attisdropped");
    expect(flat).toContain("pg_catalog.to_regprocedure('lab.one_person_lab_enabled()') is not null");
    expect(flat).toContain("pg_catalog.to_regprocedure('lab.patient_self_result_gates(uuid,uuid[],uuid[])') is not null");
    expect(flat).not.toMatch(/from lab\./);
    // It names the two functions as text and never calls one.
    expect(flat.match(/lab\.\w+\(/g)).toHaveLength(2);
    expect(flat).not.toMatch(/(?<!')lab\.\w+\(/);
  });

  it('is false on a database without 0179 or 0180', async () => {
    await expect(withPool([{ present: false }]).database.requiredSchemaPresent()).resolves.toBe(false);
    await expect(withPool([]).database.requiredSchemaPresent()).resolves.toBe(false);
  });
});
