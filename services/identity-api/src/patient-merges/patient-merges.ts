import { Injectable, Logger, type OnModuleInit } from '@nestjs/common';
import { getEnvironment } from '../config/environment';
import { DatabaseService } from '../database/database.service';
import { StartRefused } from '../common/start-refusal';

/**
 * ID-8a (0174): merge requests and the review list. A member asks to merge
 * this facility's unknown (ID-7) or NIN Not Verified record that nobody signs
 * in to into the record behind their own direct-care search matchRef; an
 * approver refuses, the member who asked cancels.
 * PATIENT_MERGE_REQUESTS_ENABLED switches the routes on.
 *
 * ID-8b (0175): approve links the source to the kept record (nothing moves:
 * the source's rows stay on it, and the reads follow the link), and undo
 * unlinks it within 30 days. PATIENT_MERGE_APPROVE_ENABLED switches the two
 * commands on; while it is off they answer 503 MERGE_UNAVAILABLE, as in ID-8a.
 */

/** Whether PATIENT_MERGE_REQUESTS_ENABLED is on (read each time, so tests can change it). */
export function patientMergeRequestsEnabled(): boolean {
  return getEnvironment().PATIENT_MERGE_REQUESTS_ENABLED;
}

/** Whether PATIENT_MERGE_APPROVE_ENABLED is on (read each time, so tests can change it). */
export function patientMergeApproveEnabled(): boolean {
  return getEnvironment().PATIENT_MERGE_APPROVE_ENABLED;
}

/** The five functions 0174 grants to the Identity runtime. */
export const PATIENT_MERGE_FUNCTIONS = Object.freeze([
  'identity.request_patient_merge(uuid,text,text,text,text)',
  'identity.list_patient_merges(text,text,integer,timestamp with time zone,uuid)',
  'identity.read_patient_merge(uuid)',
  'identity.refuse_patient_merge(uuid,bigint,text,text,text)',
  'identity.cancel_patient_merge(uuid,bigint,text,text)',
] as const);

/**
 * ID-8b's two commands (0175), by name: while PATIENT_MERGE_APPROVE_ENABLED is
 * off, approve and undo only ask whether the command of this name exists (for
 * the denied row) and answer 503 MERGE_UNAVAILABLE.
 */
export const PATIENT_MERGE_ID8B_FUNCTIONS = Object.freeze({
  approve: 'approve_patient_merge',
  undo: 'undo_patient_merge',
} as const);

/**
 * ID-8b's two commands (0175) with their argument lists, in order: the one
 * place they are written. The calls (patientMergeCommandSql and
 * patientMergeCommandValues) and the start-up check
 * (PATIENT_MERGE_ID8B_SIGNATURES) are made from it. They mirror 0174's cancel
 * (approve: the merge, the version, the key and the request's SHA-256) and
 * refuse (undo: the same with the typed reason after the version).
 */
export const PATIENT_MERGE_ID8B_COMMANDS = Object.freeze({
  approve: Object.freeze({ name: 'identity.approve_patient_merge', arguments: Object.freeze([
    ['mergeId', 'uuid'], ['expectedVersion', 'bigint'], ['idempotencyKey', 'text'], ['requestSha256', 'text'],
  ] as const) }),
  undo: Object.freeze({ name: 'identity.undo_patient_merge', arguments: Object.freeze([
    ['mergeId', 'uuid'], ['expectedVersion', 'bigint'], ['reason', 'text'], ['idempotencyKey', 'text'],
    ['requestSha256', 'text'],
  ] as const) }),
} as const);
export type PatientMergeId8bCommand = keyof typeof PATIENT_MERGE_ID8B_COMMANDS;
type CommandArguments<Command extends PatientMergeId8bCommand> =
  typeof PATIENT_MERGE_ID8B_COMMANDS[Command]['arguments'][number][0];

/** A command's signature as to_regprocedure and has_function_privilege take it. */
function commandSignature(command: PatientMergeId8bCommand): string {
  const { name, arguments: list } = PATIENT_MERGE_ID8B_COMMANDS[command];
  return `${name}(${list.map(([, type]) => type).join(',')})`;
}

export const PATIENT_MERGE_ID8B_SIGNATURES = Object.freeze({
  approve: commandSignature('approve'),
  undo: commandSignature('undo'),
} as const);

/** A command's call: `select merge, replayed from <name>($1::uuid, $2::bigint, ...)`. */
export function patientMergeCommandSql(command: PatientMergeId8bCommand): string {
  const { name, arguments: list } = PATIENT_MERGE_ID8B_COMMANDS[command];
  return `select merge, replayed\n  from ${name}(${list.map(([, type], index) => `$${index + 1}::${type}`).join(', ')})`;
}

/** A command's values, in the order of its argument list. */
export function patientMergeCommandValues<Command extends PatientMergeId8bCommand>(command: Command,
  values: Readonly<Record<CommandArguments<Command>, unknown>>): unknown[] {
  return PATIENT_MERGE_ID8B_COMMANDS[command].arguments
    .map(([key]) => (values as Readonly<Record<string, unknown>>)[key]);
}

/** The start-up read for these signatures: EXECUTE on each, asked separately (null for a missing function). */
export function patientMergeStartupSql(signatures: readonly string[]): string {
  return `select ${signatures.map((signature, index) =>
    `has_function_privilege(to_regprocedure('${signature}')::oid, 'EXECUTE') as function_${index}`).join(',\n       ')}`;
}

/**
 * The start-up check's one read with PATIENT_MERGE_APPROVE_ENABLED off:
 * EXECUTE on each of 0174's five functions, asked separately. For a missing
 * function the answer is null, never an error.
 */
export const PATIENT_MERGE_STARTUP_SQL = patientMergeStartupSql(PATIENT_MERGE_FUNCTIONS);

/** The same read with PATIENT_MERGE_APPROVE_ENABLED on: 0174's five, then approve and undo (0175). */
export const PATIENT_MERGE_APPROVE_STARTUP_FUNCTIONS = Object.freeze([...PATIENT_MERGE_FUNCTIONS,
  PATIENT_MERGE_ID8B_SIGNATURES.approve, PATIENT_MERGE_ID8B_SIGNATURES.undo] as const);
export const PATIENT_MERGE_APPROVE_STARTUP_SQL = patientMergeStartupSql(PATIENT_MERGE_APPROVE_STARTUP_FUNCTIONS);

/** How many times the start-up read is tried, and the pause between tries. */
export const PATIENT_MERGE_STARTUP_ATTEMPTS = 5;
export const PATIENT_MERGE_STARTUP_RETRY_MS = 2_000;

type StartupRow = Record<`function_${number}`, boolean | null>;

/**
 * With PATIENT_MERGE_REQUESTS_ENABLED=true, Identity refuses to start unless
 * it has a definite answer that it may execute each of 0174's five functions,
 * and, with PATIENT_MERGE_APPROVE_ENABLED=true as well, 0175's approve and
 * undo: the deploy then fails its health checks and rolls back, and the
 * running tasks keep serving. A failed read is tried again,
 * PATIENT_MERGE_STARTUP_ATTEMPTS times in all, PATIENT_MERGE_STARTUP_RETRY_MS
 * apart; a database still unreachable after the last one also refuses (as
 * OpenPatientStartupCheck). With PATIENT_MERGE_REQUESTS_ENABLED off it reads
 * nothing (every route answers 404, whatever the approve setting).
 */
@Injectable()
export class PatientMergeStartupCheck implements OnModuleInit {
  private readonly logger = new Logger(PatientMergeStartupCheck.name);

  constructor(private readonly database: DatabaseService) {}

  async onModuleInit(): Promise<void> {
    if (!patientMergeRequestsEnabled()) return;
    const approve = patientMergeApproveEnabled();
    const signatures: readonly string[] = approve ? PATIENT_MERGE_APPROVE_STARTUP_FUNCTIONS : PATIENT_MERGE_FUNCTIONS;
    const sql = approve ? PATIENT_MERGE_APPROVE_STARTUP_SQL : PATIENT_MERGE_STARTUP_SQL;
    let row: StartupRow | undefined;
    for (let attempt = 1; row === undefined; attempt += 1) {
      try {
        row = (await this.database.query<StartupRow>(sql)).rows[0];
        if (row === undefined) throw new Error('no answer');
      } catch {
        // No SQL diagnostics or identifiers may enter service logs.
        this.logger.warn({ event: 'identity.patient_merge.startup_check_unavailable', attempt });
        if (attempt >= PATIENT_MERGE_STARTUP_ATTEMPTS) {
          throw new StartRefused(`PATIENT_MERGE_REQUESTS_ENABLED is true${approve ? ' (and PATIENT_MERGE_APPROVE_ENABLED)' : ''}, `
            + `but whether ${approve ? '0174\'s and 0175\'s' : '0174\'s'} functions and grants are there `
            + `could not be read after ${PATIENT_MERGE_STARTUP_ATTEMPTS} attempts: Identity does not start without that answer`);
        }
        await this.pause(PATIENT_MERGE_STARTUP_RETRY_MS);
      }
    }
    const missing = signatures.filter((_signature, index) => row?.[`function_${index}`] !== true);
    const missing0174 = missing.filter((signature) => (PATIENT_MERGE_FUNCTIONS as readonly string[]).includes(signature));
    const missing0175 = missing.filter((signature) => !(PATIENT_MERGE_FUNCTIONS as readonly string[]).includes(signature));
    if (missing0174.length > 0) {
      throw new StartRefused(`PATIENT_MERGE_REQUESTS_ENABLED is true, but the Identity runtime cannot execute ${missing0174.join(', ')}: `
        + 'apply migration 0174 and its grants, or set PATIENT_MERGE_REQUESTS_ENABLED=false');
    }
    if (missing0175.length > 0) {
      throw new StartRefused(`PATIENT_MERGE_APPROVE_ENABLED is true, but the Identity runtime cannot execute ${missing0175.join(', ')}: `
        + 'apply migration 0175 and its grants, or set PATIENT_MERGE_APPROVE_ENABLED=false');
    }
  }

  /** The pause between tries (a method, so a test can make it immediate). */
  protected pause(milliseconds: number): Promise<void> {
    return new Promise((resolve) => setTimeout(resolve, milliseconds));
  }
}
