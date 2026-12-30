import { Injectable, OnApplicationShutdown } from '@nestjs/common';
import { Pool, type PoolClient, type PoolConfig, type QueryResult, type QueryResultRow } from 'pg';
import { DomainProblem } from '../common/problem';
import { getEnvironment } from '../config/environment';
import type { DataAccessContext } from '../common/request-context';

/**
 * 0133 D13 (owner's Q120 B): the own-facility pharmacy and lab work answers
 * only a staff session that sets app.own_facility_work to this value. This
 * image always sets it; an older image never does, so it keeps today's view
 * whichever schema it meets. On a schema without 0133 the setting is unused.
 */
export const OWN_FACILITY_WORK = '0133';

/**
 * Migrations 0181 (owner decision 33.3) and 0182: the schema this image needs. Every check names
 * lab.result_verifications.self_check, every Lab staff result read calls lab.one_person_lab_enabled(), and the
 * patient's own Lab read asks lab.patient_self_result_gates, so on a database without either file those requests would
 * answer 500. A catalog read (no table is opened, no function is called, no privilege needed); GET /health/ready
 * answers not ready (503) while it is false, so a deploy that reaches a database before 0182, the later of the two,
 * fails its health check and the running tasks stay. Exported for the tests.
 */
export const REQUIRED_SCHEMA_QUERY = `select exists (select 1 from pg_catalog.pg_attribute attribute
  where attribute.attrelid = pg_catalog.to_regclass('lab.result_verifications') and attribute.attname = 'self_check'
    and not attribute.attisdropped)
  and pg_catalog.to_regprocedure('lab.one_person_lab_enabled()') is not null
  and pg_catalog.to_regprocedure('lab.patient_self_result_gates(uuid,uuid[],uuid[])') is not null as present`;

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
 * The patient's own transaction, asked last: is this still their live session, and within the time Identity gave it?
 * The row-level policies ask the same for each statement, so a statement that runs after the end reads no rows and
 * raises nothing. Without this last question an answer read in several statements could be cut short and look complete.
 * A session that has ended does not come back, so one yes at the end covers every statement before it.
 */
export const PATIENT_SELF_STILL_CURRENT_SQL = `select ehr.patient_self_context($1) as current,
  nullif(current_setting('app.self_authorized_until',true),'')::timestamptz > statement_timestamp() as in_time`;
interface PatientSelfStillCurrent { current: boolean | null; in_time: boolean | null }

/**
 * Refuses the answer when the last question does not say yes; the caller then rolls back, so nothing was saved and
 * asking again is safe. Out of time: 503, "can't be shown now". The session ended, or was renewed meanwhile (a renewal
 * ends the old session): the 401 of any ended session, which the website answers with a renewed session and one repeat,
 * or with its sign-in page.
 */
function assertPatientSelfStillCurrent(answer: PatientSelfStillCurrent | undefined): void {
  if (answer?.in_time !== true) {
    throw new DomainProblem(503, 'PATIENT_TIME_LIMIT_REACHED', 'The request took longer than the patient authorization lasts');
  }
  if (answer.current !== true) throw new DomainProblem(401, 'AUTHENTICATION_REQUIRED', 'Valid authentication is required');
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
      application_name: 'hid-lab-api',
      ssl,
    });
  }

  query<Row extends QueryResultRow>(text: string, values: readonly unknown[] = []): Promise<QueryResult<Row>> {
    return this.pool.query<Row>(text, [...values]);
  }

  async withPatientTransaction<T>(auth:{subject:string;accountId:string;patientId:string;sessionId:string;expiresAt:string},correlationId:string,operation:(client:PoolClient)=>Promise<T>):Promise<T> {
    const expiry=Date.parse(auth.expiresAt);
    if (!Number.isFinite(expiry) || expiry<=Date.now() || expiry>Date.now()+60_000) throw new Error('Patient authorization is stale');
    const client=await this.pool.connect();
    let unusable: Error | undefined;
    try {
      await client.query('begin');
      await client.query(`select set_config('app.actor_subject',$1,true),set_config('app.account_id',$2,true),
        set_config('app.patient_id',$3,true),set_config('app.session_id',$4,true),set_config('app.self_authorized_until',$5,true),
        set_config('app.correlation_id',$6,true),set_config('app.purpose_of_use','patient-self',true),
        set_config('app.facility_id','',true),set_config('app.membership_id','',true)`,
        [auth.subject,auth.accountId,auth.patientId,auth.sessionId,auth.expiresAt,correlationId]);
      const result=await operation(client);
      const still=await client.query<PatientSelfStillCurrent>(PATIENT_SELF_STILL_CURRENT_SQL,[auth.patientId]);
      assertPatientSelfStillCurrent(still.rows[0]);
      await client.query('commit');return result;
    } catch(error) {await client.query('rollback').catch((failure: Error) => { unusable = failure; throw failure; });throw error;} finally {client.release(unusable);}
  }

  /**
   * Runs the operation in one transaction. A SERIALIZABLE transaction that
   * PostgreSQL cancels to keep concurrent requests serializable is run again
   * from the start, up to twelve attempts in all: the Lab create commands take
   * no row locks on their insert-only rows, and the retry sees the committed
   * winner, so it replays it or refuses the request instead of failing with a
   * 5xx (Phase 4 Stage 9).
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
           set_config('app.purpose_of_use', $5, true),
           set_config('app.own_facility_work', $6, true)`,
        [
          context.actor.subject,
          context.facilityId,
          context.correlationId,
          context.membershipId,
          context.purposeOfUse,
          OWN_FACILITY_WORK,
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

  /** Whether the database has the schema this image needs (REQUIRED_SCHEMA_QUERY). */
  async requiredSchemaPresent(): Promise<boolean> {
    const result = await this.pool.query<{ present: boolean }>(REQUIRED_SCHEMA_QUERY);
    return result.rows[0]?.present === true;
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
