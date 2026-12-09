import { CODE_PATTERN, SQLSTATE_PATTERN } from './tags';

/*
 * Operational log lines. Something went wrong that is not a crash (an
 * after-response email was not sent, the workload token agent is down, a
 * sweep failed), or a periodic sweep finished. Each is ONE fixed JSON line on
 * stderr. ECS (awslogs) sends stdout and stderr to the same CloudWatch log
 * group, where a metric filter counts the line and an alarm tells the
 * operations topic. stderr, not stdout: a script that runs service code
 * in-process and prints its own result as JSON on stdout (the runtime
 * verifiers the migration rehearsal parses) must not get a hid.* line mixed
 * into that result. Nothing is sent to a third party, and a line never carries
 * a message, an identifier, a correlation id, a status or free text: only the
 * fixed fields below, each checked against its shape. The lines are written
 * whether or not Sentry is configured.
 *
 *   {"event":"hid.abnormality","code":"<CODE>","sqlstate":"<SQLSTATE>"}
 *   {"event":"hid.sweep.completed","sweep":"<sweep>"}
 *   {"event":"hid.sweep.failed","sweep":"<sweep>","step":"<step>","code":"<CODE>","sqlstate":"<SQLSTATE>"}
 *   {"event":"hid.server_problem","status":<5xx>,"code":"<CODE>"}
 *
 * `sqlstate` is present only when the failure was a PostgreSQL error.
 * `hid.server_problem` is the one line that carries a status: the HTTP status
 * a request was answered with (a number from 500 to 599), never a deliberate
 * "switched off" 503 (isDeliberateUnavailable).
 */

export const ABNORMALITY_EVENT = 'hid.abnormality';
export const SWEEP_COMPLETED_EVENT = 'hid.sweep.completed';
export const SWEEP_FAILED_EVENT = 'hid.sweep.failed';
export const SERVER_PROBLEM_EVENT = 'hid.server_problem';

/**
 * Every periodic sweep that writes a heartbeat. Terraform's metric filters
 * and heartbeat alarms match these names exactly; adding a sweep means adding
 * its name here and its alarm there.
 */
export const SWEEP_NAMES = [
  'consultation-draft-sweep',
  'appointment-reminder-sweep',
  'outreach-retention-sweep',
  'patient-lifecycle-sweep',
  'verification-quota-prune',
] as const;
export type SweepName = (typeof SWEEP_NAMES)[number];

/** A sweep step: lower-case words joined by underscores (`share_invitation_expiry`). */
export const STEP_PATTERN = /^[a-z][a-z0-9_]{0,63}$/;

/** Codes that are not CODE_PATTERN-shaped are written as this, never as given. */
export const INVALID_ABNORMALITY_CODE = 'INVALID_ABNORMALITY_CODE';
/** A step that is not STEP_PATTERN-shaped is written as this, never as given. */
export const INVALID_STEP = 'invalid_step';
/** A server problem with no code, or one that is not CODE_PATTERN-shaped, is written with this code. */
export const UNCODED_SERVER_PROBLEM = 'UNCODED_SERVER_PROBLEM';

/**
 * Deliberate 503 codes that do not end in one of the suffixes below:
 * PLATFORM_MAINTENANCE, and ehr-api's OFFLINE_ESCROW_UNAVAILABLE (answered
 * while OFFLINE_ESCROW_ENABLED is off, which production holds off on purpose),
 * LAB_REQUEST_GROUPS_UNAVAILABLE (while LAB_REQUEST_GROUPS_ENABLED is off) and
 * ORDER_NOTICES_UNAVAILABLE (while ORDER_NOTICES_ENABLED is off; release J-3,
 * both off in production until switched on).
 * test/service-sources.spec.ts lists every 503 code the services answer and
 * how it is classified, so a new one cannot page by accident.
 */
const DELIBERATE_UNAVAILABLE_CODES: ReadonlySet<string> = new Set([
  'PLATFORM_MAINTENANCE',
  'OFFLINE_ESCROW_UNAVAILABLE',
  'LAB_REQUEST_GROUPS_UNAVAILABLE',
  'ORDER_NOTICES_UNAVAILABLE',
]);
const DELIBERATE_UNAVAILABLE_SUFFIX = /_(?:DISABLED|NOT_AVAILABLE|PAUSED|DEFERRED)$/;

/** True for a deliberate "switched off" 503 that must not be reported. */
export function isDeliberateUnavailable(status: number, code: unknown): boolean {
  return status === 503 && typeof code === 'string'
    && (DELIBERATE_UNAVAILABLE_CODES.has(code) || DELIBERATE_UNAVAILABLE_SUFFIX.test(code));
}

/**
 * The same abnormality (code and SQLSTATE) is written at most once per this
 * many milliseconds per process, so a fault that repeats every few seconds (a
 * renewal retried every 10 s, a send failing for every request) is one line a
 * minute, not a flood. The first is always written. An alarm on the count
 * therefore counts minutes with failures per process, not single failures.
 */
export const ABNORMALITY_INTERVAL_MS = 60_000;
const MAX_TRACKED_ABNORMALITIES = 500;
const lastWritten = new Map<string, number>();

function writeLine(fields: Record<string, string | number>): void {
  try {
    process.stderr.write(`${JSON.stringify(fields)}\n`);
  } catch {
    // Logging must never affect the caller.
  }
}

function safeCode(code: unknown): string {
  return typeof code === 'string' && CODE_PATTERN.test(code) ? code : INVALID_ABNORMALITY_CODE;
}

function safeSqlState(sqlstate: unknown): string | undefined {
  return typeof sqlstate === 'string' && SQLSTATE_PATTERN.test(sqlstate) ? sqlstate : undefined;
}

/**
 * Writes `{"event":"hid.abnormality","code":...,"sqlstate":...}` under a
 * fixed code (CODE_PATTERN, e.g. OTP_SEND_FAILED), at most once a minute per
 * code and SQLSTATE per process. Never throws.
 */
export function reportAbnormality(code: string, facts: { sqlstate?: string } = {}, now: number = Date.now()): void {
  try {
    const fixedCode = safeCode(code);
    const sqlstate = safeSqlState(facts.sqlstate);
    const key = `${fixedCode}:${sqlstate ?? ''}`;
    const previous = lastWritten.get(key);
    if (previous !== undefined && now - previous < ABNORMALITY_INTERVAL_MS) return;
    if (lastWritten.size >= MAX_TRACKED_ABNORMALITIES) lastWritten.clear();
    lastWritten.set(key, now);
    writeLine({ event: ABNORMALITY_EVENT, code: fixedCode, ...(sqlstate ? { sqlstate } : {}) });
  } catch {
    // Logging must never affect the caller.
  }
}

function isSweepName(sweep: unknown): sweep is SweepName {
  return typeof sweep === 'string' && (SWEEP_NAMES as readonly string[]).includes(sweep);
}

/**
 * The heartbeat: `{"event":"hid.sweep.completed","sweep":...}`, written when a
 * run of the sweep finished with every step done. A sweep whose heartbeat
 * stops (the timer died, every run fails) trips its CloudWatch alarm, which
 * treats missing data as breaching. Never throws.
 */
export function reportSweepCompleted(sweep: SweepName): void {
  if (!isSweepName(sweep)) return;
  writeLine({ event: SWEEP_COMPLETED_EVENT, sweep });
}

/**
 * `{"event":"hid.sweep.failed","sweep":...,"step":...,"code":...,"sqlstate":...}`
 * for one failed step of a sweep run (no throttle: a sweep runs at most once a
 * minute per process). Never throws.
 */
export function reportSweepFailed(sweep: SweepName, failure: { step: string; code: string; sqlstate?: string }): void {
  if (!isSweepName(sweep)) return;
  try {
    const step = typeof failure.step === 'string' && STEP_PATTERN.test(failure.step) ? failure.step : INVALID_STEP;
    const sqlstate = safeSqlState(failure.sqlstate);
    writeLine({ event: SWEEP_FAILED_EVENT, sweep, step, code: safeCode(failure.code), ...(sqlstate ? { sqlstate } : {}) });
  } catch {
    // Logging must never affect the caller.
  }
}

/**
 * `{"event":"hid.server_problem","status":<n>,"code":"<CODE>"}` for a request
 * answered with a server error (status 500 to 599), written by every
 * ProblemDetailsFilter, by notification-api's error filter and by support-api, coded
 * HttpExceptions and DomainProblems included (they are not sent to Sentry). A
 * deliberate "switched off" 503 is not written, nor is any other status. No
 * throttle: the CloudWatch alarm counts single answers (3 in 15 minutes). The
 * line carries no route, URL, correlation id or message. Never throws.
 */
export function reportServerProblemLine(status: number, code: string | undefined): void {
  try {
    if (typeof status !== 'number' || !Number.isInteger(status) || status < 500 || status > 599) return;
    if (isDeliberateUnavailable(status, code)) return;
    const fixedCode = typeof code === 'string' && CODE_PATTERN.test(code) ? code : UNCODED_SERVER_PROBLEM;
    writeLine({ event: SERVER_PROBLEM_EVENT, status, code: fixedCode });
  } catch {
    // Logging must never affect the caller.
  }
}

/** Test helper: forgets the abnormality throttle. */
export function resetOpsLogForTests(): void {
  lastWritten.clear();
}
