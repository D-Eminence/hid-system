import { Injectable, OnApplicationShutdown } from '@nestjs/common';
import { Pool, type PoolClient, type PoolConfig, type QueryResult, type QueryResultRow } from 'pg';
import { failureOf } from '../common/broken-requests';
import { getEnvironment } from '../config/environment';
import type { DataAccessContext } from '../common/request-context';

export interface TransactionOptions {
  readOnly?: boolean;
  isolationLevel?: 'READ COMMITTED' | 'REPEATABLE READ' | 'SERIALIZABLE';
}

export const SERIALIZABLE_ATTEMPTS = 12;

/**
 * The pause before attempt `attempt + 1`: a random time within a window that
 * doubles from 20 ms up to 1000 ms. PostgreSQL tracks SERIALIZABLE reads by
 * index page, so on small tables requests for different rows also cancel each
 * other, and of a group that overlapped only one commits; spreading the
 * retries apart lets the others commit in turn.
 */
export function retryDelayMs(attempt: number, random: () => number = Math.random): number {
  return Math.floor(random() * Math.min(1000, 20 * 2 ** (attempt - 1)));
}

/**
 * Conflicts PostgreSQL resolves by cancelling one SERIALIZABLE transaction: a
 * serialization failure (40001), a deadlock (40P01), and a unique violation
 * (23505), which is how two transactions that each looked for a key and then
 * inserted it can surface (PostgreSQL manual, "Serialization Failure
 * Handling"). Domain problems carry their own non-SQLSTATE codes.
 */
export function isRetryableConflict(error: unknown): boolean {
  const code = sqlState(error);
  return code === '40001' || code === '40P01' || code === '23505';
}

function sqlState(error: unknown): unknown {
  return typeof error === 'object' && error !== null ? (error as { code?: unknown }).code : undefined;
}

@Injectable()
export class DatabaseService implements OnApplicationShutdown {
  private readonly pool: Pool;

  constructor() {
    const environment = getEnvironment();
    const ssl: PoolConfig['ssl'] = environment.DATABASE_SSL
      ? {
          rejectUnauthorized: true,
          ...(environment.DATABASE_SSL_ROOT_CERT_BASE64
            ? { ca: Buffer.from(environment.DATABASE_SSL_ROOT_CERT_BASE64, 'base64').toString('utf8') }
            : {}),
        }
      : false;
    this.pool = this.createPool({
      connectionString: environment.DATABASE_URL,
      max: environment.DATABASE_POOL_MAX,
      application_name: 'hid-ocr-api',
      ssl,
    });
  }

  query<Row extends QueryResultRow>(text: string, values: readonly unknown[] = []): Promise<QueryResult<Row>> {
    return this.pool.query<Row>(text, [...values]);
  }

  /**
   * Runs the operation in one transaction. A SERIALIZABLE transaction that
   * PostgreSQL cancels to keep concurrent requests serializable is run again
   * from the start, up to twelve attempts in all. The OCR commands lock the job
   * row first; a request that waited there for a concurrent one is cancelled
   * when that one changed the job (40001) or inserted the row it would insert
   * (40001 or 23505), and the retry sees the committed winner, so it replays it
   * or refuses the request instead of failing with a 5xx (Phase 4 Stage 9).
   */
  async withTransaction<Result>(
    context: DataAccessContext,
    operation: (client: PoolClient) => Promise<Result>,
    options: TransactionOptions = {},
  ): Promise<Result> {
    const attempts = options.isolationLevel === 'SERIALIZABLE' ? SERIALIZABLE_ATTEMPTS : 1;
    let uniqueViolations = 0;
    for (let attempt = 1; ; attempt += 1) {
      try {
        return await this.transaction(context, operation, options);
      } catch (error) {
        if (attempt >= attempts || !isRetryableConflict(error)) throw error;
        // A unique violation means the conflicting row has committed, so the
        // next attempt sees it and replays it; a second one is a conflict.
        if (sqlState(error) === '23505' && (uniqueViolations += 1) > 1) throw error;
        await this.pauseBeforeRetry(attempt);
      }
    }
  }

  /** Waits before the next attempt of a cancelled SERIALIZABLE transaction. */
  protected async pauseBeforeRetry(attempt: number): Promise<void> {
    await new Promise((resolve) => setTimeout(resolve, retryDelayMs(attempt)));
  }

  private async transaction<Result>(
    context: DataAccessContext,
    operation: (client: PoolClient) => Promise<Result>,
    options: TransactionOptions,
  ): Promise<Result> {
    const client = await this.pool.connect();
    let unusable: Error | undefined;
    try {
      await client.query('BEGIN');
      const isolationLevel = options.isolationLevel ?? 'READ COMMITTED';
      await client.query(`SET TRANSACTION ISOLATION LEVEL ${isolationLevel}`);
      if (options.readOnly) await client.query('SET TRANSACTION READ ONLY');
      await client.query(
        `select
           set_config('app.actor_subject', $1, true),
           set_config('app.facility_id', $2, true),
           set_config('app.correlation_id', $3, true),
           set_config('app.membership_id', $4, true),
           set_config('app.purpose_of_use', $5, true)`,
        [
          context.actor.subject,
          context.facilityId,
          context.correlationId,
          context.membershipId,
          context.purposeOfUse,
        ],
      );
      const result = await operation(client);
      await client.query('COMMIT');
      return result;
    } catch (error) {
      await client.query('ROLLBACK').catch((failure: Error) => { unusable = failure; throw failure; });
      throw failureOf(error);
    } finally {
      // Released with an error, the client is closed and the pool opens another one in its place.
      client.release(unusable);
    }
  }

  async withSystemTransaction<Result>(
    correlationId: string,
    operation: (client: PoolClient) => Promise<Result>,
  ): Promise<Result> {
    const client = await this.pool.connect();
    let unusable: Error | undefined;
    try {
      await client.query('BEGIN');
      await client.query(
        `select
           set_config('app.actor_subject', 'system:auth', true),
           set_config('app.correlation_id', $1, true)`,
        [correlationId],
      );
      const result = await operation(client);
      await client.query('COMMIT');
      return result;
    } catch (error) {
      await client.query('ROLLBACK').catch((failure: Error) => { unusable = failure; throw failure; });
      throw failureOf(error);
    } finally {
      // Released with an error, the client is closed and the pool opens another one in its place.
      client.release(unusable);
    }
  }

  async healthCheck(): Promise<void> {
    await this.pool.query('select 1');
  }

  async onApplicationShutdown(): Promise<void> {
    await this.pool.end();
  }

  private createPool(config: PoolConfig): Pool {
    const pool = new Pool({
      idleTimeoutMillis: 30_000,
      connectionTimeoutMillis: 5_000,
      statement_timeout: 15_000,
      query_timeout: 20_000,
      ...config,
    });
    // The pool listens to a client only while it is idle, so each client has its own listener for as long as it is
    // open. One lost connection can raise more than one error; it is logged once.
    pool.on('connect', (client) => {
      let logged = false;
      client.on('error', (error) => {
        if (logged) return;
        logged = true;
        // Never log driver messages: they may contain SQL, identifiers, hosts, or PHI.
        const code = typeof (error as Error & { code?: unknown }).code === 'string'
          ? (error as Error & { code: string }).code
          : 'unknown';
        process.stderr.write(`PostgreSQL pool failure (${config.application_name ?? 'hid'}, code=${code})\n`);
      });
    });
    // The pool raises an idle client's error again, after the client's own listener has it.
    pool.on('error', () => undefined);
    return pool;
  }
}
