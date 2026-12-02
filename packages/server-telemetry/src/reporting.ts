import type * as SentryModule from '@sentry/node';
import type { NodeOptions } from '@sentry/node';
import { scrubEvent } from './scrub';
import { checkedTags, CODE_PATTERN, MONITOR_SLUG_PATTERN, type ReportTags, sqlStateOf } from './tags';

type Sentry = typeof SentryModule;

/**
 * The SDK is loaded only when reporting is enabled: with SENTRY_DSN unset the
 * services never load (or execute any code from) @sentry/node.
 */
let sentry: Sentry | undefined;
function loadSentry(): Sentry {
  // eslint-disable-next-line @typescript-eslint/no-require-imports
  sentry ??= require('@sentry/node') as Sentry;
  return sentry;
}

export interface ErrorReportingOptions {
  /** Stable service name, sent as the `service` tag. */
  service: string;
  /**
   * Test seam only: replaces the network transport so tests can inspect the
   * exact envelopes without any network access. Never set in services.
   */
  transport?: NodeOptions['transport'];
}

const ECS_METADATA_TIMEOUT_MS = 2_000;

let enabled = false;

/** True once `initErrorReporting` has started Sentry in this process. */
export function isErrorReportingEnabled(): boolean {
  return enabled;
}

/** Exact Sentry options used by every backend service (exported for review and tests). */
export function buildSentryOptions(dsn: string, transport?: NodeOptions['transport']): NodeOptions {
  return {
    dsn,
    environment: process.env.SENTRY_ENVIRONMENT || 'production',
    sendDefaultPii: false,
    // No automatic integrations at all (http/express/console/context lines/
    // local variables/modules/request data, and the uncaught-exception and
    // unhandled-rejection handlers). Uncaught exceptions and unhandled
    // rejections use our own process handlers (handleUncaughtException,
    // handleUnhandledRejection): Sentry's uncaught-exception integration
    // prints any second error during its flush in full (message and stack)
    // to stderr, and its rejection integration ignores AbortError and would
    // suppress the crash.
    defaultIntegrations: false,
    integrations: [],
    includeLocalVariables: false,
    // Explicit 0 (rather than undefined) also overrides SENTRY_TRACES_SAMPLE_RATE.
    tracesSampleRate: 0,
    // No OpenTelemetry tracer/provider and no import-in-the-middle loader hooks.
    skipOpenTelemetrySetup: true,
    registerEsmLoaderHooks: false,
    maxBreadcrumbs: 0,
    beforeBreadcrumb: () => null,
    beforeSendTransaction: () => null,
    sendClientReports: false,
    includeServerName: false,
    beforeSend: (event, hint) => scrubEvent(event, hint),
    ...(transport ? { transport } : {}),
  };
}

/**
 * Starts privacy-scrubbed error reporting when SENTRY_DSN is set. Returns false
 * (and touches nothing) when it is absent or empty.
 */
export function initErrorReporting(options: ErrorReportingOptions): boolean {
  const dsn = (process.env.SENTRY_DSN ?? '').trim();
  if (!dsn || enabled) return enabled;
  const Sentry = loadSentry();
  Sentry.init(buildSentryOptions(dsn, options.transport));
  const scope = Sentry.getGlobalScope();
  scope.setTag('service', options.service);
  scope.setTag('release_id', fallbackReleaseId());
  enabled = true;
  process.on('uncaughtException', handleUncaughtException);
  process.on('unhandledRejection', handleUnhandledRejection);
  void resolveImageReleaseId().then((releaseId) => {
    if (releaseId) scope.setTag('release_id', releaseId);
  });
  return true;
}

function fallbackReleaseId(): string {
  return process.env.HID_RELEASE_ID || 'unknown';
}

/** `repo@sha256:<64 hex>` -> `sha256:<first 12 hex>`; anything else -> undefined. */
export function releaseIdFromImage(image: unknown): string | undefined {
  if (typeof image !== 'string') return undefined;
  const match = /@sha256:([0-9a-f]{64})$/i.exec(image.trim());
  return match ? `sha256:${match[1]!.slice(0, 12).toLowerCase()}` : undefined;
}

/**
 * Reads the running container's image digest from the ECS task metadata
 * endpoint (v4). Release automation only swaps image digests, so this is the
 * release identity. Never throws; resolves undefined when unavailable.
 */
export async function resolveImageReleaseId(
  fetchImpl: typeof fetch = globalThis.fetch,
): Promise<string | undefined> {
  const uri = process.env.ECS_CONTAINER_METADATA_URI_V4;
  if (!uri || typeof fetchImpl !== 'function') return undefined;
  try {
    const response = await fetchImpl(uri, { signal: AbortSignal.timeout(ECS_METADATA_TIMEOUT_MS) });
    if (!response.ok) return undefined;
    const metadata = (await response.json()) as { Image?: unknown } | null;
    return releaseIdFromImage(metadata?.Image);
  } catch {
    return undefined;
  }
}

/**
 * Errors (and requests) already reported, so that the interceptor, a
 * ProblemDetailsFilter and a worker's own catch never send one failure twice.
 */
const reported = new WeakSet<object>();

/** Marks an error or a request as reported (no-op for primitives). */
export function markReported(target: unknown): void {
  if (typeof target === 'object' && target !== null) reported.add(target);
}

/** True when markReported (or a capture) has already seen this error or request. */
export function wasReported(target: unknown): boolean {
  return typeof target === 'object' && target !== null && reported.has(target);
}

/**
 * Reports a server-side failure. No-op when reporting is disabled. Non-Error
 * throwables are replaced by a generic `NonErrorThrown` error so their content
 * is never serialized. An error already reported is not sent again. `tags`
 * are checked against the tag allow-list (tags.ts) and dropped when they do
 * not match; the SQLSTATE of a node-postgres error is added by itself.
 */
export function captureServerError(error: unknown, routeTemplate?: string, tags?: Omit<ReportTags, 'route'>): void {
  if (!enabled || wasReported(error)) return;
  markReported(error);
  capture(error, { type: 'generic', handled: true }, { sqlstate: sqlStateOf(error), ...tags, route: routeTemplate });
}

function capture(error: unknown, mechanism: { type: string; handled: boolean }, tags?: ReportTags): void {
  if (!enabled) return;
  try {
    const reportable = error instanceof Error ? error : nonErrorThrown();
    const eventTags = checkedTags(tags);
    // Tags go in the per-event capture context, never on a scope: with
    // skipOpenTelemetrySetup there is no async context strategy, so
    // withScope() would not fork and a tag could leak into later events.
    loadSentry().captureException(reportable, {
      mechanism,
      ...(Object.keys(eventTags).length > 0 ? { captureContext: { tags: eventTags } } : {}),
    });
  } catch {
    // Reporting must never affect the caller.
  }
}

/*
 * Abnormalities: something went wrong that no exception reached a reporter
 * for (a sweep failed, an after-response email was not sent, a provider gave
 * a definitive failure). Each is a synthetic AbnormalityError whose type is
 * the fixed code itself, so Sentry titles and groups the issue by the code;
 * it is thrown and caught so it carries the caller's stack frames, which the
 * scrub rule "an event must have an exception" also needs. There is never a
 * message: only the code and the allow-listed tags.
 */
export class AbnormalityError extends Error {
  constructor(code: string) {
    super('');
    this.name = code;
  }
}

/** Codes that are not CODE_PATTERN-shaped are reported as this, never as given. */
export const INVALID_ABNORMALITY_CODE = 'INVALID_ABNORMALITY_CODE';

/**
 * The same abnormality (code and tags) is sent at most once per this many
 * milliseconds per process, so a fault that repeats every few seconds (a sweep
 * on every replica, a renewal retried every 10 s) is one stream of events, not
 * a flood. The first is always sent.
 */
export const ABNORMALITY_INTERVAL_MS = 60_000;
const MAX_TRACKED_ABNORMALITIES = 500;
const lastSent = new Map<string, number>();

/**
 * Reports an abnormality under a fixed code (CODE_PATTERN, e.g.
 * SWEEP_FAILED) with allow-listed tags only. No-op when reporting is disabled.
 * Never throws.
 */
export function reportAbnormality(code: string, tags: Omit<ReportTags, 'code'> = {}, now: number = Date.now()): void {
  if (!enabled) return;
  try {
    const safeCode = CODE_PATTERN.test(code) ? code : INVALID_ABNORMALITY_CODE;
    const eventTags = checkedTags({ ...tags, code: safeCode });
    const key = JSON.stringify([safeCode, eventTags.route, eventTags.status, eventTags.sqlstate]);
    const previous = lastSent.get(key);
    if (previous !== undefined && now - previous < ABNORMALITY_INTERVAL_MS) return;
    if (lastSent.size >= MAX_TRACKED_ABNORMALITIES) lastSent.clear();
    lastSent.set(key, now);
    let error: AbnormalityError;
    try {
      throw new AbnormalityError(safeCode);
    } catch (thrown) {
      error = thrown as AbnormalityError;
    }
    capture(error, { type: 'abnormality', handled: true }, { ...tags, code: safeCode });
  } catch {
    // Reporting must never affect the caller.
  }
}

/*
 * Server problems (the 5xx a ProblemDetailsFilter answers). A 503 the
 * platform answers on purpose, because something is switched off, paused or
 * deferred rather than broken, is not an abnormality and is never reported:
 * PLATFORM_MAINTENANCE, and any *_DISABLED, *_NOT_AVAILABLE, *_PAUSED or
 * *_DEFERRED code (QOREID_DISABLED, EMERGENCY_CONTACT_DELIVERY_DISABLED,
 * APPOINTMENTS_NOT_AVAILABLE, INTEGRATION_PAUSED, OCR_PUBLICATION_PAUSED,
 * NIN_PROVIDER_DEFERRED, ...). A service that adds a deliberate 503 names its
 * code with one of these suffixes; any other 503 code is reported.
 */
const DELIBERATE_UNAVAILABLE_CODES = new Set(['PLATFORM_MAINTENANCE']);
const DELIBERATE_UNAVAILABLE_SUFFIX = /_(?:DISABLED|NOT_AVAILABLE|PAUSED|DEFERRED)$/;

/** True for a deliberate "switched off" 503 that must not be reported. */
export function isDeliberateUnavailable(status: number, code: unknown): boolean {
  return status === 503 && typeof code === 'string'
    && (DELIBERATE_UNAVAILABLE_CODES.has(code) || DELIBERATE_UNAVAILABLE_SUFFIX.test(code));
}

export interface ServerProblem {
  /** The HTTP status the filter answers. */
  status: number;
  /** The problem code the filter answers. */
  code?: string;
  /** The Express route template, never the URL. */
  route?: string;
  /** The request's correlation id (sent only when UUID-shaped). */
  correlationId?: string;
}

/**
 * For every ProblemDetailsFilter: reports a 5xx answer once, unless it is a
 * deliberate 503 or the interceptor already reported this error or request.
 * Catches the 5xx thrown where the interceptor never sees it (guards,
 * middleware, body parsing). Never throws.
 */
export function reportServerProblem(exception: unknown, problem: ServerProblem, request?: unknown): void {
  if (!enabled) return;
  try {
    if (!(problem.status >= 500) || isDeliberateUnavailable(problem.status, problem.code)) return;
    if (wasReported(exception) || wasReported(request)) return;
    markReported(request);
    captureServerError(exception, problem.route, {
      status: problem.status, code: problem.code, correlationId: problem.correlationId,
    });
  } catch {
    // Reporting must never affect the caller.
  }
}

/*
 * Cron monitors. A check-in carries only the monitor slug, its status, a
 * random check-in id, the duration and the monitor's schedule: Sentry sends
 * it as a check_in envelope item, with no tags, user, request or message.
 */
export type CheckInStatus = 'in_progress' | 'ok' | 'error';

export type MonitorSchedule = (
  | { /** Runs every this many minutes. */ intervalMinutes: number }
  | { /** A crontab expression (UTC). */ crontab: string }
) & {
  /**
   * Minutes after the expected time before a check-in counts as missed.
   * Default: 5 for a crontab, and the interval plus 5 for an interval
   * schedule, because a job run from setInterval first checks in one whole
   * interval after its process starts: across a deploy the gap between the
   * old task's last check-in and the new task's first is up to two intervals.
   */
  checkinMarginMinutes?: number;
  /** Minutes a run may stay in progress before it counts as failed (default 30). */
  maxRuntimeMinutes?: number;
};

export function monitorConfig(schedule: MonitorSchedule) {
  const interval = 'crontab' in schedule ? undefined : Math.max(1, Math.ceil(schedule.intervalMinutes));
  return {
    schedule: interval === undefined
      ? { type: 'crontab' as const, value: (schedule as { crontab: string }).crontab }
      : { type: 'interval' as const, value: interval, unit: 'minute' as const },
    checkinMargin: schedule.checkinMarginMinutes ?? (interval === undefined ? 5 : interval + 5),
    maxRuntime: schedule.maxRuntimeMinutes ?? 30,
    timezone: 'UTC',
    failureIssueThreshold: 1,
    recoveryThreshold: 1,
  };
}

/**
 * Sends one cron check-in. `in_progress` returns the check-in id to finish it
 * with (`ok` or `error`); without an id an `ok` or `error` is a heartbeat.
 * No-op (undefined) when reporting is disabled or the slug is not
 * MONITOR_SLUG_PATTERN-shaped. Never throws.
 */
export function captureCheckIn(slug: string, status: CheckInStatus, schedule?: MonitorSchedule,
  checkInId?: string, durationSeconds?: number): string | undefined {
  if (!enabled || !MONITOR_SLUG_PATTERN.test(slug)) return undefined;
  try {
    const checkIn = status === 'in_progress'
      ? { monitorSlug: slug, status }
      : checkInId
        ? { monitorSlug: slug, status, checkInId, ...(durationSeconds !== undefined ? { duration: durationSeconds } : {}) }
        : { monitorSlug: slug, status };
    return loadSentry().captureCheckIn(checkIn, schedule ? monitorConfig(schedule) : undefined);
  } catch {
    return undefined;
  }
}

/** A monitored run: finish it once with whether it succeeded. */
export interface MonitoredRun {
  finish(ok: boolean): void;
}

const NOT_MONITORED: MonitoredRun = { finish: () => undefined };
const lastMonitoredStart = new Map<string, number>();
/** A run is monitored when the last monitored one started at least this much less than an interval ago. */
const MONITOR_SLACK_MS = 30_000;

/**
 * Starts a monitored run of a periodic job: an `in_progress` check-in now and
 * `ok` or `error` from `finish`. A job that runs more often than its monitor's
 * interval (a 60 s sweep on several replicas against a 5-minute monitor) is
 * monitored at most once per interval per process, so it stays well inside
 * Sentry's check-in rate limit; the other runs return a handle that sends
 * nothing (their failures are still reported with reportAbnormality). A job
 * that stops running then shows as "missed". Never throws.
 */
export function beginMonitoredRun(slug: string, schedule: MonitorSchedule, now: number = Date.now()): MonitoredRun {
  if (!enabled || !MONITOR_SLUG_PATTERN.test(slug)) return NOT_MONITORED;
  if ('intervalMinutes' in schedule) {
    const previous = lastMonitoredStart.get(slug);
    if (previous !== undefined && now - previous < schedule.intervalMinutes * 60_000 - MONITOR_SLACK_MS) return NOT_MONITORED;
  }
  lastMonitoredStart.set(slug, now);
  const checkInId = captureCheckIn(slug, 'in_progress', schedule);
  if (!checkInId) return NOT_MONITORED;
  let finished = false;
  return {
    finish(ok: boolean): void {
      if (finished) return;
      finished = true;
      captureCheckIn(slug, ok ? 'ok' : 'error', schedule, checkInId, Math.max(0, (Date.now() - now) / 1000));
    },
  };
}

let exitingOnRejection = false;

/**
 * Replaces Sentry's onUnhandledRejection integration, which silently ignores
 * AbortError (and, by registering a listener, would also disable Node's
 * default crash). Every unhandled rejection is reported through the scrubbed
 * path, flushed for at most 2s, summarized on stderr (type, code and SQLSTATE
 * only: safeErrorSummary) and then the process exits with code 1 like Node's
 * default `--unhandled-rejections=throw`.
 */
export async function handleUnhandledRejection(reason: unknown): Promise<void> {
  capture(reason, { type: 'auto.node.onunhandledrejection', handled: false }, { sqlstate: sqlStateOf(reason) });
  if (exitingOnRejection) return;
  exitingOnRejection = true;
  await flushErrorReporting(2_000);
  writeSafeErrorLine('Unhandled rejection', reason);
  process.exit(1);
}

let exitingOnException = false;

/**
 * Replaces Sentry's onUncaughtException integration. The first uncaught
 * exception is reported through the scrubbed path, summarized on stderr (type,
 * code and SQLSTATE only: safeErrorSummary), flushed for at most 2s, and the
 * process exits with code 1 as Node would. Any further uncaught exception
 * while it flushes (a cascade from in-flight requests) is reported too but
 * never printed: Sentry's own handler printed such an error in full (message
 * and stack) to stderr.
 */
export function handleUncaughtException(error: unknown): void {
  capture(error, { type: 'auto.node.onuncaughtexception', handled: false }, { sqlstate: sqlStateOf(error) });
  if (exitingOnException) return;
  exitingOnException = true;
  writeSafeErrorLine('Uncaught exception', error);
  void flushErrorReporting(2_000).finally(() => process.exit(1));
}

const SAFE_TYPE = /^[A-Z][A-Za-z0-9_$]{0,99}$/;

/**
 * What may be logged about an error: its type, its code when CODE_PATTERN
 * shaped and the SQLSTATE of a node-postgres error, never its message or
 * stack. A message (Postgres echoes the offending values, a provider echoes a
 * phone number) or a stack (it starts with the message) can carry patient
 * data into CloudWatch. E.g. "QueryFailedError sqlstate=23505" or
 * "Error code=ECONNREFUSED". A code must start with a letter
 * (CODE_PATTERN), so a numeric value (a NIN, a phone number, an OTP) on an
 * error's `code` is never logged; a SQLSTATE goes only in `sqlstate=`.
 */
export function safeErrorSummary(error: unknown): string {
  // Error-like covers errors from another realm (a DOMException in a VM context).
  if (!(error instanceof Error) && !(typeof error === 'object' && error !== null
    && typeof (error as Error).name === 'string' && typeof (error as Error).message === 'string')) return 'NonErrorThrown';
  let type = 'Error';
  try {
    const { name } = error as Error;
    const constructorName = (error as Error).constructor?.name ?? '';
    if (SAFE_TYPE.test(name) && name !== 'Error') type = name;
    else if (SAFE_TYPE.test(constructorName)) type = constructorName;
  } catch {
    // Keep "Error".
  }
  const parts = [type];
  try {
    const code = (error as { code?: unknown }).code;
    if (typeof code === 'string' && CODE_PATTERN.test(code)) parts.push(`code=${code}`);
  } catch {
    // No code.
  }
  const sqlstate = sqlStateOf(error);
  if (sqlstate) parts.push(`sqlstate=${sqlstate}`);
  return parts.join(' ');
}

function writeSafeErrorLine(what: string, error: unknown): void {
  try {
    process.stderr.write(`${what}: ${safeErrorSummary(error)}\n`);
  } catch {
    // stderr unavailable: still exit.
  }
}

function nonErrorThrown(): Error {
  const error = new Error('Non-Error value thrown');
  error.name = 'NonErrorThrown';
  return error;
}

/** Waits (bounded) for queued events to be sent, e.g. before a worker exits. */
export async function flushErrorReporting(timeoutMs = 2_000): Promise<boolean> {
  if (!enabled) return true;
  try {
    return await loadSentry().flush(timeoutMs);
  } catch {
    return false;
  }
}

/**
 * A Nest provider (structurally typed: no decorator is needed, it has no
 * constructor dependencies) for the APIs: at shutdown it waits, at most 2s,
 * for queued events and check-ins to be sent. Nest calls every
 * `onApplicationShutdown` hook after every `beforeApplicationShutdown` hook,
 * so the check-in that finishes a sweep the shutdown waited for, or the
 * report of an after-response task it let finish, is sent before Nest's
 * enableShutdownHooks re-raises the signal and the process ends.
 */
export class ErrorReportingShutdown {
  async onApplicationShutdown(): Promise<void> {
    await flushErrorReporting(2_000);
  }
}

/** Test helper: shuts the client down and resets module state. */
export async function resetErrorReportingForTests(): Promise<void> {
  if (enabled) await loadSentry().close(0).catch(() => false);
  process.removeListener('unhandledRejection', handleUnhandledRejection);
  process.removeListener('uncaughtException', handleUncaughtException);
  exitingOnRejection = false;
  exitingOnException = false;
  lastSent.clear();
  lastMonitoredStart.clear();
  enabled = false;
}
