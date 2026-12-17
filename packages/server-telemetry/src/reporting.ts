import type * as SentryModule from '@sentry/node';
import type { NodeOptions } from '@sentry/node';
import { scrubEvent } from './scrub';
import { isDeliberateUnavailable, resetOpsLogForTests } from './ops-log';
import { checkedTags, CODE_PATTERN, type ReportTags, sqlStateOf } from './tags';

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

let crashHandlersInstalled = false;

/**
 * Installs the safe process handlers (handleUncaughtException,
 * handleUnhandledRejection) once, whether or not SENTRY_DSN is set: without
 * them Node's default output for a crash prints the message, the stack and
 * the error's own properties (a pg `detail` echoes the offending values) to
 * stderr, and so to CloudWatch. Only the send to Sentry depends on the DSN.
 */
function installCrashHandlers(): void {
  if (crashHandlersInstalled) return;
  crashHandlersInstalled = true;
  process.on('uncaughtException', handleUncaughtException);
  process.on('unhandledRejection', handleUnhandledRejection);
}

/**
 * Installs the safe crash handlers, then starts privacy-scrubbed error
 * reporting when SENTRY_DSN is set. Returns false (and never loads the SDK)
 * when it is absent or empty.
 */
export function initErrorReporting(options: ErrorReportingOptions): boolean {
  installCrashHandlers();
  const dsn = (process.env.SENTRY_DSN ?? '').trim();
  if (!dsn || enabled) return enabled;
  const Sentry = loadSentry();
  Sentry.init(buildSentryOptions(dsn, options.transport));
  const scope = Sentry.getGlobalScope();
  scope.setTag('service', options.service);
  scope.setTag('release_id', fallbackReleaseId());
  enabled = true;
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
 * Sentry receives crashes only: an exception that is neither an
 * HttpException nor a DomainProblem (every service's DomainProblem extends
 * HttpException), i.e. a true unexpected 500, plus the uncaught exceptions and
 * unhandled rejections below and the captures a worker makes itself
 * (STARTUP_FAILED, ocr-worker's WORKER_INTERNAL_ERROR, and a worker failure
 * that isProgrammingError). A coded 5xx (an upstream that is down, a known
 * domain failure) is never sent: the filter writes it as the fixed
 * `hid.server_problem` line (reportServerProblemLine), which a CloudWatch
 * metric filter counts and a low-threshold alarm watches. support-api (plain
 * node:http, no filter) follows the same contract in its
 * failure-reporting.mjs: every 503 SUPPORT_BOT_UNAVAILABLE is the line, and
 * only a failure that isProgrammingError is also sent.
 */

/**
 * A code defect (TypeError, ReferenceError, RangeError, SyntaxError), as
 * opposed to a database, network or provider failure. A worker that catches a
 * failure it otherwise logs and counts sends it to crash reporting only when
 * this is true.
 */
export function isProgrammingError(error: unknown): boolean {
  return error instanceof TypeError || error instanceof ReferenceError || error instanceof RangeError
    || error instanceof SyntaxError;
}

/** True for an HttpException (or DomainProblem) by shape: it has a getStatus() method. */
export function isHttpExceptionLike(error: unknown): boolean {
  try {
    return typeof error === 'object' && error !== null
      && typeof (error as { getStatus?: unknown }).getStatus === 'function';
  } catch {
    return false;
  }
}

/*
 * A 503 the platform answers on purpose, because something is switched off,
 * paused or deferred rather than broken, is never reported:
 * PLATFORM_MAINTENANCE, OFFLINE_ESCROW_UNAVAILABLE (offline escrow switched
 * off), and any *_DISABLED, *_NOT_AVAILABLE, *_PAUSED or
 * *_DEFERRED code (QOREID_DISABLED, EMERGENCY_CONTACT_DELIVERY_DISABLED,
 * APPOINTMENTS_NOT_AVAILABLE, INTEGRATION_PAUSED, OCR_PUBLICATION_PAUSED,
 * NIN_PROVIDER_DEFERRED, ...). Those are HttpExceptions and so are not sent
 * anyway; the check stays as a second guard for a filter that answers one
 * from a plain error.
 */
export interface ServerProblem {
  /** The HTTP status the filter answers. */
  status: number;
  /** The problem code the filter answers. */
  code?: string;
  /** The Express route template, never the URL. */
  route?: string;
}

/**
 * For every ProblemDetailsFilter: reports an unexpected exception (not an
 * HttpException or DomainProblem) answered as a 5xx, once, unless the
 * interceptor already reported this error or request. Catches what the
 * interceptor never sees (a guard or middleware that throws a plain error).
 * Sends the route template, the code and the SQLSTATE only. Never throws.
 */
export function reportServerProblem(exception: unknown, problem: ServerProblem, request?: unknown): void {
  if (!enabled) return;
  try {
    if (!(problem.status >= 500) || isDeliberateUnavailable(problem.status, problem.code)) return;
    if (isHttpExceptionLike(exception)) return;
    if (wasReported(exception) || wasReported(request)) return;
    markReported(request);
    captureServerError(exception, problem.route, { code: problem.code });
  } catch {
    // Reporting must never affect the caller.
  }
}

let exitingOnRejection = false;

/**
 * Replaces Sentry's onUnhandledRejection integration, which silently ignores
 * AbortError (and, by registering a listener, would also disable Node's
 * default crash). Every unhandled rejection is reported through the scrubbed
 * path (when Sentry is on), flushed for at most 2s, summarized on stderr (type, code and SQLSTATE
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
 * exception is reported through the scrubbed path (when Sentry is on), summarized on stderr (type,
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
 * for queued crash events to be sent. Nest calls every
 * `onApplicationShutdown` hook after every `beforeApplicationShutdown` hook,
 * so an event captured while the shutdown waited for work in flight is sent
 * before Nest's enableShutdownHooks re-raises the signal and the process ends.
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
  crashHandlersInstalled = false;
  exitingOnRejection = false;
  exitingOnException = false;
  resetOpsLogForTests();
  enabled = false;
}
