import { createHmac } from 'node:crypto';
import { Injectable, ServiceUnavailableException, UnauthorizedException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { getEnvironment } from '../config/environment';
import { DatabaseService } from '../database/database.service';

/**
 * The counters of auth.login_attempts one sign-in try belongs to, as HMACs:
 * the name that was typed and, for a patient, the person it names.
 */
export type LoginAttemptKeys = readonly string[];

/**
 * How a try ends: accepted; wrong, a wrong password; or locked, one of its
 * counters being locked by the time it is decided, whatever the password.
 */
export type LoginTryOutcome = 'accepted' | 'wrong' | 'locked';

/**
 * A sign-in try refused by LocalAuthProvider, already counted
 * (LoginAttemptsService.settle). It is the uniform 401; the caller only has
 * its login_failed row left to write (countedTry).
 */
export class RefusedLoginTry extends UnauthorizedException {
  constructor() {
    super('Invalid credentials');
  }
}

/** The event of a refused try, marked when the try is counted already, so that recordLoginFailure does not count it twice. */
export function countedTry<Event extends object>(error: unknown, event: Event): Event & { tryCounted?: true } {
  return error instanceof RefusedLoginTry ? { ...event, tryCounted: true } : event;
}

/** A counter's key: the HMAC of a name, or of a person (patientAccountCounter). */
export function loginCounterHmac(name: string): string {
  const pepper = getEnvironment().AUTH_LOGIN_PEPPER;
  if (!pepper) throw new Error('Login-attempt pepper is unavailable');
  return createHmac('sha256', pepper).update(name.trim().toLowerCase(), 'utf8').digest('hex');
}

/** The key of a patient's own counter, one for all the names the patient signs in with. */
export function patientAccountCounter(accountId: string): string {
  return loginCounterHmac(`patient-account:${accountId}`);
}

/**
 * Counts a failed try on a counter that exists: the fifth within 15 minutes
 * locks it for 15 minutes. While it is locked nothing about it changes, so the
 * lock ends 15 minutes after the try that made it, no sooner and no later.
 */
const COUNT_FAILED_TRY_SQL = `on conflict (principal_hmac, pepper_version) do update
       set failure_count = case
             when auth.login_attempts.window_started_at < clock_timestamp() - interval '15 minutes' then 1
             else auth.login_attempts.failure_count + 1
           end,
           window_started_at = case
             when auth.login_attempts.window_started_at < clock_timestamp() - interval '15 minutes'
             then clock_timestamp() else auth.login_attempts.window_started_at
           end,
           locked_until = case
             when (case
               when auth.login_attempts.window_started_at < clock_timestamp() - interval '15 minutes' then 1
               else auth.login_attempts.failure_count + 1
             end) >= 5 then clock_timestamp() + interval '15 minutes'
             else null
           end,
           last_failed_at = clock_timestamp(), updated_at = clock_timestamp()
       where coalesce(auth.login_attempts.locked_until <= clock_timestamp(), true)`;

/** Counts one failed try under one name, in the caller's transaction. */
export async function countFailedTry(client: PoolClient, key: string, pepperVersion: number): Promise<void> {
  await client.query(
    `insert into auth.login_attempts (
       principal_hmac, pepper_version, failure_count, window_started_at,
       locked_until, last_failed_at
     ) values ($1, $2, 1, clock_timestamp(), null, clock_timestamp())
     ${COUNT_FAILED_TRY_SQL}`,
    [key, pepperVersion],
  );
}

/** Clears one counter: $1 its key, $2 the pepper version. */
export const CLEAR_LOGIN_ATTEMPTS_SQL = 'delete from auth.login_attempts where principal_hmac = $1 and pepper_version = $2';

/**
 * Clears the counters a successful sign-in, password reset or password change
 * resets, in its transaction: one by one in the order settle writes them, so
 * that neither waits for the other in a circle. Its caller holds the account's
 * row by then (a new session's foreign key takes it too): the account first,
 * then the counters, in every transaction that touches both.
 */
export async function clearLoginAttempts(client: PoolClient, keys: LoginAttemptKeys, pepperVersion: number): Promise<void> {
  for (const key of [...keys].sort()) {
    await client.query(CLEAR_LOGIN_ATTEMPTS_SQL, [key, pepperVersion]);
  }
}

/**
 * The statements of settle, as one text without parameters: PostgreSQL
 * takes it in one round trip and runs it as one transaction, so the lock is
 * held only while the database works, never while this process is busy with
 * other people's password checks. The text holds only HMACs in hex, a whole
 * number and a boolean, each checked here; never anything a person typed.
 *
 * It takes the transaction lock of each counter first (a row lock cannot do it
 * for a counter that has no row yet), in the order of the locks' ids, so that
 * two tries that share some counters never wait for each other in a circle.
 * The decision is a statement of its own, so it sees every earlier try. That
 * needs READ COMMITTED, which the text asks for itself, as
 * DatabaseService.withTransaction does.
 *
 * A locked counter does not change. The try's other counters count it, whatever
 * its password: every name is locked by its own fifth try, whoever it belongs
 * to. When all of them are locked the statement only notes the time on one, so
 * that such a try writes, as any other refused one does, and takes as long.
 * Never both: PostgreSQL gives the two parts no order, and only rows written in
 * the keys' order keep a try and clearLoginAttempts out of a circle.
 */
export function settleSql(keys: LoginAttemptKeys, passwordRight: boolean, pepperVersion: number): string {
  if (keys.length === 0 || !keys.every((key) => /^[0-9a-f]{64}$/.test(key)) || !Number.isSafeInteger(pepperVersion)) {
    throw new Error('Not a login-attempt counter');
  }
  const counters = `array[${[...keys].sort().map((key) => `'${key}'`).join(', ')}]::char(64)[]`;
  return `set transaction isolation level read committed;
    select pg_advisory_xact_lock(counter.id)
      from (select distinct hashtextextended('login-attempts:${pepperVersion}:' || key, 0) as id
              from unnest(${counters}) key order by id) counter;
    with locked as materialized (
      select principal_hmac from auth.login_attempts
       where principal_hmac = any(${counters}) and pepper_version = ${pepperVersion}
         and locked_until > clock_timestamp()
    ), noted as (
      update auth.login_attempts set updated_at = clock_timestamp()
       where pepper_version = ${pepperVersion} and principal_hmac = (
         select min(principal_hmac) from locked having count(*) = ${keys.length})
    ), counted as (
      insert into auth.login_attempts (
        principal_hmac, pepper_version, failure_count, window_started_at,
        locked_until, last_failed_at
      ) select key, ${pepperVersion}, 1, clock_timestamp(), null, clock_timestamp()
          from unnest(${counters}) key
         where key not in (select principal_hmac from locked)
           and (exists (select from locked) or not ${passwordRight === true})
         order by key
      ${COUNT_FAILED_TRY_SQL}
    )
    select exists (select from locked) as locked`;
}

@Injectable()
export class LoginAttemptsService {
  private readonly environment = getEnvironment();
  constructor(private readonly database: DatabaseService) {}

  /**
   * Decides one sign-in try whose password has been checked (LoginTryOutcome).
   * A wrong password is counted here, and while one of the counters is locked
   * so is a right one, on those that are not (settleSql).
   *
   * Every try, right or wrong, ends here, in one short transaction under the
   * lock of its counters. So tries that arrive together, on any number of
   * service copies, are decided one by one: after the fifth wrong one the rest
   * are refused, a right password among them too, and a right password decided
   * before that signs in. A right and a wrong password do the same work under
   * a locked counter and get the same answer from it. The slow password check
   * comes before and holds neither a lock nor a database connection.
   */
  async settle(keys: LoginAttemptKeys, passwordRight: boolean): Promise<LoginTryOutcome> {
    let locked: boolean;
    try {
      const results = await this.database.query<{ locked: boolean }>(
        settleSql(keys, passwordRight, this.environment.AUTH_LOGIN_PEPPER_VERSION)) as unknown as
        { rows: { locked: boolean }[] }[];
      const answer = results.at(-1)?.rows[0]?.locked;
      if (typeof answer !== 'boolean') throw new Error('The try was not decided');
      locked = answer;
    } catch {
      throw new ServiceUnavailableException('Login-attempt protection is unavailable');
    }
    if (locked) return 'locked';
    return passwordRight ? 'accepted' : 'wrong';
  }
}
