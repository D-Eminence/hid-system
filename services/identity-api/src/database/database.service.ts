import { Injectable, OnApplicationShutdown } from '@nestjs/common';
import { Pool, type PoolClient, type PoolConfig, type QueryResult, type QueryResultRow } from 'pg';
import { getEnvironment } from '../config/environment';
import { UnauthorizedException } from '@nestjs/common';
import type { DataAccessContext, PlatformAdminContext, StaffAccountContext } from '../common/request-context';

export interface TransactionOptions {
  readOnly?: boolean;
  isolationLevel?: 'READ COMMITTED' | 'REPEATABLE READ' | 'SERIALIZABLE';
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
      application_name: 'hid-identity-api',
      ssl,
    });
  }

  query<Row extends QueryResultRow>(text: string, values: readonly unknown[] = []): Promise<QueryResult<Row>> {
    return this.pool.query<Row>(text, [...values]);
  }

  async withTransaction<Result>(
    context: DataAccessContext,
    operation: (client: PoolClient) => Promise<Result>,
    options: TransactionOptions = {},
  ): Promise<Result> {
    return this.runTransaction(context, operation, options);
  }

  async withPlatformTransaction<Result>(
    context: PlatformAdminContext,
    operation: (client: PoolClient) => Promise<Result>,
    options: TransactionOptions = {},
  ): Promise<Result> {
    if (context.actor.kind === 'patient' || !context.actor.platformPermissions?.includes('platform.admin.access')
        || context.purposeOfUse !== 'healthcare-operations') {
      throw new UnauthorizedException('Platform administration authority is required');
    }
    return this.runTransaction(context, operation, options);
  }

  /**
   * A staff member's own-account transaction (requireStaffAccountContext):
   * the same settings as withTransaction, with the facility and membership
   * only when the request resolved one ('' otherwise) and no purpose of use
   * (''). For SECURITY DEFINER functions that read the caller from
   * app.actor_subject and decide on their own what a missing facility means.
   */
  async withStaffAccountTransaction<Result>(
    context: StaffAccountContext,
    operation: (client: PoolClient) => Promise<Result>,
    options: TransactionOptions = {},
  ): Promise<Result> {
    if (context.actor.kind === 'patient') {
      throw new UnauthorizedException('A staff session is required');
    }
    return this.runTransaction(context, operation, options);
  }

  private async runTransaction<Result>(
    context: DataAccessContext | PlatformAdminContext | StaffAccountContext,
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
          context.facilityId ?? '',
          context.correlationId,
          context.membershipId ?? '',
          'purposeOfUse' in context ? context.purposeOfUse : '',
        ],
      );
      const result = await operation(client);
      await client.query('COMMIT');
      return result;
    } catch (error) {
      await client.query('ROLLBACK').catch((failure: Error) => { unusable = failure; throw failure; });
      throw error;
    } finally {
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
      throw error;
    } finally {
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
